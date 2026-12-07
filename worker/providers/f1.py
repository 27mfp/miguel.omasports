"""3-Layer Empirically Verified Formula 1 Provider.

Layer 1: Live free/keyless ESPN F1 scoreboard
         (https://site.api.espn.com/apis/site/v2/sports/racing/f1/scoreboard)
         -> All weekend sessions with real pre|in|post state, live lap counter,
            live 22-driver running order, broadcast network.
Layer 2: Jolpica Ergast API (https://api.jolpi.ca/ergast/f1/)
         -> Full season calendar, Driver & Constructor standings, season winners,
            latest podium & pole position.
Layer 3: Free post-session OpenF1 stints (https://api.openf1.org/v1/stints)
         -> Tire compounds (S/M/H/I/W), lap ranges, tyre age after session end,
            with optional opt-in BYO OpenF1 token (disabled by default).
"""

from __future__ import annotations

import concurrent.futures
import json
import time
from datetime import datetime
from typing import Any

from worker.http_pool import KeepAliveHTTPSPool
from worker.security import DATA_HOSTS

OPENF1_HOSTS = frozenset({"api.openf1.org"})

COMPOUND_CODE = {
    "SOFT": "S",
    "MEDIUM": "M",
    "HARD": "H",
    "INTERMEDIATE": "I",
    "WET": "W",
}

COUNTRY_ISO = {
    "australia": "au",
    "china": "cn",
    "japan": "jp",
    "bahrain": "bh",
    "saudi": "sa",
    "united states": "us",
    "usa": "us",
    "miami": "us",
    "las vegas": "us",
    "austin": "us",
    "italy": "it",
    "imola": "it",
    "monza": "it",
    "monaco": "mc",
    "spain": "es",
    "madrid": "es",
    "catalunya": "es",
    "canada": "ca",
    "austria": "at",
    "spielberg": "at",
    "uk": "gb",
    "great britain": "gb",
    "british": "gb",
    "silverstone": "gb",
    "belgium": "be",
    "spa": "be",
    "hungary": "hu",
    "netherlands": "nl",
    "zandvoort": "nl",
    "azerbaijan": "az",
    "baku": "az",
    "singapore": "sg",
    "mexico": "mx",
    "brazil": "br",
    "interlagos": "br",
    "qatar": "qa",
    "lusail": "qa",
    "uae": "ae",
    "abu dhabi": "ae",
    "portugal": "pt",
    "portim": "pt",
}


def _as_dict(v: Any) -> dict[str, Any]:
    return v if isinstance(v, dict) else {}


def _as_list(v: Any) -> list[Any]:
    return v if isinstance(v, list) else []


def _country_iso(country: str, race_name: str) -> str:
    hay = f"{country} {race_name}".lower()
    for token, iso in COUNTRY_ISO.items():
        if token in hay:
            return iso
    return ""


def _to_int(v: Any, default: int = 0) -> int:
    try:
        return int(v)
    except (TypeError, ValueError):
        return default


def parse_espn_f1_live(raw: bytes | str) -> dict[str, Any]:
    """Parse ESPN's free F1 scoreboard for live sessions and 22-driver running order."""
    try:
        data = json.loads(raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw)
    except (json.JSONDecodeError, TypeError):
        return {}
    if not isinstance(data, dict):
        return {}
    events = _as_list(data.get("events"))
    if not events:
        return {}

    ev = _as_dict(events[0])
    if not ev:
        return {}
    circuit = _as_dict(ev.get("circuit"))
    comps = _as_list(ev.get("competitions"))

    sessions: list[dict[str, Any]] = []
    active_comp: dict[str, Any] = {}
    last_post_comp: dict[str, Any] = {}

    for comp_raw in comps:
        comp = _as_dict(comp_raw)
        if not comp:
            continue
        ctype = _as_dict(comp.get("type"))
        st = _as_dict(comp.get("status"))
        st_type = _as_dict(st.get("type"))
        state = str(st_type.get("state") or "pre").lower()
        name = str(ctype.get("text") or ctype.get("abbreviation") or "Session")
        short = str(ctype.get("abbreviation") or name[:4]).upper()
        bc = ""
        for b_raw in _as_list(comp.get("broadcasts")):
            names = _as_list(_as_dict(b_raw).get("names"))
            if names:
                bc = str(names[0])
                break
        sessions.append(
            {
                "name": name,
                "shortName": short,
                "state": state,
                "time": str(comp.get("date") or ""),
                "detail": str(st_type.get("shortDetail") or st_type.get("description") or ""),
                "broadcast": bc,
            }
        )
        if state == "in":
            active_comp = comp
        elif state == "post":
            last_post_comp = comp

    target_comp = active_comp or last_post_comp or (_as_dict(comps[-1]) if comps else {})
    running_order: list[dict[str, Any]] = []
    lap = 0
    total_laps = 0
    active_session = ""
    is_live = bool(active_comp)

    if target_comp:
        ctype = _as_dict(target_comp.get("type"))
        active_session = str(ctype.get("abbreviation") or ctype.get("text") or "RACE")
        st = _as_dict(target_comp.get("status"))
        lap = _to_int(st.get("period"), 0)
        total_laps = _to_int(st.get("laps"), 0)

        for idx, c_raw in enumerate(_as_list(target_comp.get("competitors"))):
            c = _as_dict(c_raw)
            if not c:
                continue
            ath = _as_dict(c.get("athlete"))
            veh = _as_dict(c.get("vehicle"))
            pos = _to_int(c.get("order"), idx + 1)
            full_name = str(ath.get("displayName") or ath.get("fullName") or "Driver")
            short_name = str(ath.get("shortName") or full_name)
            abbr = str(ath.get("abbreviation") or full_name.split()[-1][:3]).upper()[:3]
            team_name = str(veh.get("manufacturer") or veh.get("team") or "")
            flag_obj = _as_dict(ath.get("flag"))
            running_order.append(
                {
                    "pos": pos,
                    "driverName": full_name,
                    "shortName": short_name,
                    "code": abbr,
                    "constructorName": team_name,
                    "constructorId": team_name.lower().replace(" ", "_"),
                    "flagAlt": str(flag_obj.get("alt") or ""),
                    "winner": bool(c.get("winner")),
                }
            )
        running_order.sort(key=lambda r: int(r["pos"]))

    return {
        "eventName": str(ev.get("name") or ev.get("shortName") or ""),
        "circuitName": str(circuit.get("fullName") or ""),
        "isLive": is_live,
        "activeSession": active_session,
        "lap": lap,
        "totalLaps": total_laps,
        "sessions": sessions,
        "runningOrder": running_order[:22],
    }


def parse_jolpica_winners(raw: bytes | str) -> dict[str, dict[str, Any]]:
    try:
        data = json.loads(raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw)
    except (json.JSONDecodeError, TypeError):
        return {}
    races = _as_list(_as_dict(_as_dict(_as_dict(data).get("MRData")).get("RaceTable")).get("Races"))
    out: dict[str, dict[str, Any]] = {}
    for r_raw in races:
        r = _as_dict(r_raw)
        if not r.get("round"):
            continue
        results = _as_list(r.get("Results"))
        if not results:
            continue
        res = _as_dict(results[0])
        if not res:
            continue
        drv = _as_dict(res.get("Driver"))
        con = _as_dict(res.get("Constructor"))
        out[str(r["round"])] = {
            "round": str(r["round"]),
            "driverId": str(drv.get("driverId") or ""),
            "driverName": f"{drv.get('givenName', '')} {drv.get('familyName', '')}".strip(),
            "familyName": str(drv.get("familyName") or ""),
            "code": str(drv.get("code") or drv.get("familyName") or "")[:3].upper(),
            "constructorId": str(con.get("constructorId") or ""),
            "constructorName": str(con.get("name") or ""),
            "time": str(_as_dict(res.get("Time")).get("time") or ""),
            "laps": str(res.get("laps") or ""),
            "grid": str(res.get("grid") or ""),
            "points": str(res.get("points") or "25"),
        }
    return out


def parse_jolpica_calendar(
    raw: bytes | str,
    winners: dict[str, dict[str, Any]],
    espn_live: dict[str, Any],
) -> list[dict[str, Any]]:
    try:
        data = json.loads(raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw)
    except (json.JSONDecodeError, TypeError):
        return []
    races = _as_list(_as_dict(_as_dict(_as_dict(data).get("MRData")).get("RaceTable")).get("Races"))
    now = time.time()
    matches: list[dict[str, Any]] = []
    live_name = str(espn_live.get("eventName") or "").lower()

    for r_raw in races:
        r = _as_dict(r_raw)
        if not r:
            continue
        round_num = str(r.get("round") or "")
        race_iso = f"{r.get('date', '')}T{r.get('time') or '14:00:00Z'}"
        winner = winners.get(round_num)
        status = "upcoming"
        if winner:
            status = "finished"
        else:
            try:
                dt = datetime.fromisoformat(race_iso.replace("Z", "+00:00"))
                ts = dt.timestamp()
                if now > ts + 3 * 3600:
                    status = "finished"
                elif now >= ts:
                    status = "live"
            except ValueError:
                pass

        race_name = str(r.get("raceName") or "Grand Prix")
        circuit = _as_dict(r.get("Circuit"))
        loc = _as_dict(circuit.get("Location"))
        country = str(loc.get("country") or "")
        locality = str(loc.get("locality") or "")
        iso = _country_iso(country, race_name)

        if espn_live.get("isLive") and (
            race_name.lower() in live_name or (country and country.lower() in live_name)
        ):
            status = "live"

        sessions: list[dict[str, Any]] = []
        for field, label, short in (
            ("FirstPractice", "Practice 1", "FP1"),
            ("SprintQualifying", "Sprint Qualifying", "SQ"),
            ("SecondPractice", "Practice 2", "FP2"),
            ("Sprint", "Sprint Race", "Sprint"),
            ("ThirdPractice", "Practice 3", "FP3"),
            ("Qualifying", "Qualifying", "Quali"),
        ):
            s = _as_dict(r.get(field))
            if s.get("date"):
                sessions.append(
                    {
                        "name": label,
                        "shortName": short,
                        "time": f"{s['date']}T{s.get('time') or '12:00:00Z'}",
                    }
                )
        sessions.append({"name": "Grand Prix (Race)", "shortName": "Race", "time": race_iso})

        m_obj: dict[str, Any] = {
            "id": f"f1-2026-{round_num}",
            "sport": "f1",
            "leagueId": "f1",
            "leagueName": "Formula 1",
            "round": f"Round {round_num}",
            "raceName": race_name,
            "circuitId": str(circuit.get("circuitId") or ""),
            "circuitName": str(circuit.get("circuitName") or "Circuit"),
            "locality": locality,
            "country": country,
            "countryFlag": iso,
            "sessions": sessions,
            "home": {
                "id": f"f1-gp-{round_num}",
                "name": race_name,
                "shortName": race_name.replace(" Grand Prix", " GP"),
                "record": f"{locality}, {country}" if locality else country,
                "logo": "",
            },
            "away": {
                "id": f"f1-circuit-{round_num}",
                "name": str(circuit.get("circuitName") or "Circuit"),
                "shortName": country or str(circuit.get("circuitName") or ""),
                "record": "",
                "logo": "",
            },
            "status": status,
            "homeScore": 0,
            "awayScore": 0,
            "scoreText": (
                f"P1 {winner['code']}"
                if winner
                else ("Official" if status == "finished" else ("RACE DAY" if status == "live" else f"R{round_num}"))
            ),
            "statusReason": (
                f"Winner: {winner['driverName']}"
                if winner
                else ("LIVE" if status == "live" else "Scheduled")
            ),
            "liveTime": str(espn_live.get("activeSession") or "RACE") if status == "live" else "",
            "time": race_iso,
            "pageUrl": "https://www.formula1.com",
        }
        if winner:
            m_obj["winner"] = winner
        matches.append(m_obj)
    return matches


def parse_jolpica_drivers(raw: bytes | str) -> list[dict[str, Any]]:
    try:
        data = json.loads(raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw)
    except (json.JSONDecodeError, TypeError):
        return []
    lists = _as_list(_as_dict(_as_dict(_as_dict(data).get("MRData")).get("StandingsTable")).get("StandingsLists"))
    entries = _as_list(_as_dict(lists[0]).get("DriverStandings")) if lists else []
    rows: list[dict[str, Any]] = []
    for i, d_raw in enumerate(entries):
        d = _as_dict(d_raw)
        if not d:
            continue
        drv = _as_dict(d.get("Driver"))
        cons = _as_list(d.get("Constructors"))
        con = _as_dict(cons[0]) if cons else {}
        pos = _to_int(d.get("position"), i + 1)
        con_id = str(con.get("constructorId") or con.get("name") or "").lower()
        code = str(drv.get("code") or drv.get("familyName") or "DRV")[:3].upper()
        rows.append(
            {
                "pos": str(pos),
                "id": str(drv.get("driverId") or ""),
                "name": f"{drv.get('givenName', '')} {drv.get('familyName', '')}".strip(),
                "shortName": code,
                "abbr": code,
                "flag": _country_iso(str(drv.get("nationality") or ""), ""),
                "teamId": con_id,
                "teamName": str(con.get("name") or ""),
                "played": _to_int(d.get("wins")),
                "wins": _to_int(d.get("wins")),
                "draws": 0,
                "losses": 0,
                "gd": str(con.get("name") or ""),
                "pts": f"{d.get('points', '0')} PTS",
                "pointsNum": _to_int(d.get("points")),
                "zone": "europe" if pos == 1 else ("playin" if pos <= 3 else ""),
            }
        )
    return rows


def parse_jolpica_constructors(raw: bytes | str) -> list[dict[str, Any]]:
    try:
        data = json.loads(raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw)
    except (json.JSONDecodeError, TypeError):
        return []
    lists = _as_list(_as_dict(_as_dict(_as_dict(data).get("MRData")).get("StandingsTable")).get("StandingsLists"))
    entries = _as_list(_as_dict(lists[0]).get("ConstructorStandings")) if lists else []
    rows: list[dict[str, Any]] = []
    for i, c_raw in enumerate(entries):
        c = _as_dict(c_raw)
        if not c:
            continue
        con = _as_dict(c.get("Constructor"))
        pos = _to_int(c.get("position"), i + 1)
        con_id = str(con.get("constructorId") or con.get("name") or "").lower()
        name = str(con.get("name") or "Constructor")
        rows.append(
            {
                "pos": str(pos),
                "id": con_id,
                "name": name,
                "shortName": name,
                "abbr": name[:3].upper(),
                "teamId": con_id,
                "teamName": name,
                "played": _to_int(c.get("wins")),
                "wins": _to_int(c.get("wins")),
                "draws": 0,
                "losses": 0,
                "gd": str(con.get("nationality") or ""),
                "pts": f"{c.get('points', '0')} PTS",
                "pointsNum": _to_int(c.get("points")),
                "zone": "europe" if pos == 1 else ("playin" if pos <= 3 else ""),
            }
        )
    return rows


def parse_openf1_stints(stints_raw: bytes | str, drivers_raw: bytes | str) -> list[dict[str, Any]]:
    """Aggregate free post-session OpenF1 stints into per-driver compound bars."""
    try:
        stints_data = json.loads(stints_raw.decode("utf-8", errors="replace") if isinstance(stints_raw, bytes) else stints_raw)
    except (json.JSONDecodeError, TypeError):
        return []
    if not isinstance(stints_data, list):
        return []

    drv_map: dict[int, str] = {}
    try:
        drivers_data = json.loads(drivers_raw.decode("utf-8", errors="replace") if isinstance(drivers_raw, bytes) else drivers_raw)
        if isinstance(drivers_data, list):
            for d_raw in drivers_data:
                d = _as_dict(d_raw)
                if d.get("driver_number") is not None:
                    num = _to_int(d.get("driver_number"), -1)
                    code = str(d.get("name_acronym") or "").upper()
                    if num >= 0 and code:
                        drv_map[num] = code
    except (json.JSONDecodeError, TypeError):
        pass

    by_driver: dict[str, list[dict[str, Any]]] = {}
    for s_raw in stints_data:
        s = _as_dict(s_raw)
        if not s:
            continue
        num = _to_int(s.get("driver_number"), -1)
        code = drv_map.get(num, f"#{num}" if num >= 0 else "")
        if not code:
            continue
        comp_raw = str(s.get("compound") or "").upper()
        comp = COMPOUND_CODE.get(comp_raw, comp_raw[:1] or "?")
        by_driver.setdefault(code, []).append(
            {
                "stint": _to_int(s.get("stint_number"), 1),
                "compound": comp,
                "lapStart": _to_int(s.get("lap_start"), 1),
                "lapEnd": _to_int(s.get("lap_end"), 1),
                "tyreAge": _to_int(s.get("tyre_age_at_start"), 0),
            }
        )

    out: list[dict[str, Any]] = []
    for code, items in by_driver.items():
        items.sort(key=lambda x: int(x["stint"]))
        out.append({"code": code, "stints": items})
    return out[:22]


def fetch_f1_round(
    pool: KeepAliveHTTPSPool,
    executor: concurrent.futures.ThreadPoolExecutor,
    *,
    openf1_token: str = "",
) -> dict[str, Any]:
    """Fetch 3-layer F1 snapshot (ESPN Live + Jolpica Season + OpenF1 Stints)."""

    def get_espn_live() -> dict[str, Any]:
        try:
            _, _, raw = pool.get(
                "https://site.api.espn.com/apis/site/v2/sports/racing/f1/scoreboard",
                allowed_hosts=DATA_HOSTS,
                max_bytes=2 * 1024 * 1024,
                timeout=10.0,
            )
            return parse_espn_f1_live(raw)
        except Exception:
            return {}

    def get_jolpica(path: str) -> bytes:
        try:
            _, _, raw = pool.get(
                f"https://api.jolpi.ca/ergast/f1/{path}",
                allowed_hosts=DATA_HOSTS,
                max_bytes=2 * 1024 * 1024,
                timeout=12.0,
            )
            return raw
        except Exception:
            return b""

    def get_openf1_stints() -> list[dict[str, Any]]:
        hdrs = {"Authorization": f"Bearer {openf1_token}"} if openf1_token else None
        try:
            _, _, st_raw = pool.get(
                "https://api.openf1.org/v1/stints?session_key=latest",
                allowed_hosts=OPENF1_HOSTS,
                max_bytes=1024 * 1024,
                timeout=8.0,
                extra_headers=hdrs,
            )
            _, _, drv_raw = pool.get(
                "https://api.openf1.org/v1/drivers?session_key=latest",
                allowed_hosts=OPENF1_HOSTS,
                max_bytes=1024 * 1024,
                timeout=8.0,
                extra_headers=hdrs,
            )
            return parse_openf1_stints(st_raw, drv_raw)
        except Exception:
            return []

    f_espn = executor.submit(get_espn_live)
    f_cal = executor.submit(get_jolpica, "current.json")
    f_win = executor.submit(get_jolpica, "current/results.json?limit=100")
    f_drv = executor.submit(get_jolpica, "current/driverStandings.json")
    f_con = executor.submit(get_jolpica, "current/constructorStandings.json")
    f_stints = executor.submit(get_openf1_stints)

    espn_live = f_espn.result()
    winners = parse_jolpica_winners(f_win.result())
    matches = parse_jolpica_calendar(f_cal.result(), winners, espn_live)
    drivers = parse_jolpica_drivers(f_drv.result())
    constructors = parse_jolpica_constructors(f_con.result())
    stints = f_stints.result()

    return {
        "sport": "f1",
        "matches": matches,
        "standings": {"Drivers": drivers, "Constructors": constructors},
        "f1Live": espn_live,
        "f1Stints": stints,
    }
