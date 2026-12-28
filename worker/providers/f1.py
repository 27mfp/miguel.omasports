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

import json
import time
import unicodedata
from typing import TYPE_CHECKING, Any

from worker.resources import (
    Resource,
    ResourceCache,
    fixed_ttl,
    load_json,
    parse_time,
    round_result,
    schedule_ttl,
)

if TYPE_CHECKING:
    from concurrent.futures import ThreadPoolExecutor

    from worker.http_pool import KeepAliveHTTPSPool

POLL_FLOOR = 20.0
LIVE_FEED_MAX_AGE = 1800.0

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

# Jolpica reports a driver's nationality, never a country.
NATIONALITY_ISO = {
    "american": "us",
    "argentine": "ar",
    "argentinian": "ar",
    "australian": "au",
    "austrian": "at",
    "belgian": "be",
    "brazilian": "br",
    "british": "gb",
    "canadian": "ca",
    "chinese": "cn",
    "danish": "dk",
    "dutch": "nl",
    "finnish": "fi",
    "french": "fr",
    "german": "de",
    "italian": "it",
    "japanese": "jp",
    "mexican": "mx",
    "monegasque": "mc",
    "new zealander": "nz",
    "polish": "pl",
    "portuguese": "pt",
    "spanish": "es",
    "swedish": "se",
    "swiss": "ch",
    "thai": "th",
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


def _to_points(v: Any) -> int | float:
    """Championship points come in halves after a shortened race."""
    try:
        points = float(v)
    except (TypeError, ValueError):
        return 0
    return int(points) if points.is_integer() else points


def _is_live(event: Any) -> bool:
    return any(
        _as_dict(_as_dict(_as_dict(comp).get("status")).get("type")).get("state") == "in"
        for comp in _as_list(_as_dict(event).get("competitions"))
    )


def parse_espn_f1_live(raw: bytes | str | dict[str, Any]) -> dict[str, Any]:
    """Parse ESPN's free F1 scoreboard for live sessions and 22-driver running order."""
    try:
        data = load_json(raw)
    except ValueError:
        return {}
    events = _as_list(data.get("events"))
    if not events:
        return {}

    ev = _as_dict(next((e for e in events if _is_live(e)), events[0]))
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
            abbr = _driver_code(ath.get("abbreviation") or full_name.split()[-1])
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


def _driver_code(name: Any) -> str:
    """"Hülkenberg" -> "HUL", the form Jolpica and OpenF1 use."""
    plain = unicodedata.normalize("NFKD", str(name)).encode("ascii", "ignore").decode()
    return plain.upper()[:3]


def parse_jolpica_winners(raw: bytes | str | dict[str, Any]) -> dict[str, dict[str, Any]]:
    try:
        data = load_json(raw)
    except ValueError:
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
    raw: bytes | str | dict[str, Any],
    winners: dict[str, dict[str, Any]],
    espn_live: dict[str, Any],
) -> list[dict[str, Any]]:
    try:
        data = load_json(raw)
    except ValueError:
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
            ts = parse_time(race_iso)
            if ts is not None and now > ts + 3 * 3600:
                status = "finished"
            elif ts is not None and now >= ts:
                status = "live"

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
            "id": f"f1-{r.get('season') or race_iso[:4]}-{round_num}",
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
                else ("LIVE" if status == "live" else ("Official" if status == "finished" else "Scheduled"))
            ),
            "liveTime": str(espn_live.get("activeSession") or "RACE") if status == "live" else "",
            "time": race_iso,
            "pageUrl": "https://www.formula1.com",
        }
        if winner:
            m_obj["winner"] = winner
        matches.append(m_obj)
    return matches


def parse_jolpica_drivers(raw: bytes | str | dict[str, Any]) -> list[dict[str, Any]]:
    try:
        data = load_json(raw)
    except ValueError:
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
                "flag": NATIONALITY_ISO.get(str(drv.get("nationality") or "").strip().lower(), ""),
                "teamId": con_id,
                "teamName": str(con.get("name") or ""),
                "played": _to_int(d.get("wins")),
                "wins": _to_int(d.get("wins")),
                "draws": 0,
                "losses": 0,
                "gd": str(con.get("name") or ""),
                "pts": f"{d.get('points', '0')} PTS",
                "pointsNum": _to_points(d.get("points")),
                "zone": "europe" if pos == 1 else ("playin" if pos <= 3 else ""),
            }
        )
    return rows


def with_constructors(live: dict[str, Any], drivers: list[dict[str, Any]]) -> dict[str, Any]:
    """ESPN's tower rarely names the team, so take it from the driver standings."""
    by_code = {str(d["abbr"]): d for d in drivers}
    order: list[dict[str, Any]] = []
    for row in live.get("runningOrder") or []:
        driver = by_code.get(str(row["code"]))
        if driver and not row["constructorId"]:
            row = {**row, "constructorId": driver["teamId"], "constructorName": driver["teamName"]}
        order.append(row)
    return {**live, "runningOrder": order} if order else live


def parse_jolpica_constructors(raw: bytes | str | dict[str, Any]) -> list[dict[str, Any]]:
    try:
        data = load_json(raw)
    except ValueError:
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
                "pointsNum": _to_points(c.get("points")),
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


def _live_ttl(live: dict[str, Any], now: float) -> float:
    state = {"in": "live", "pre": "upcoming"}
    sessions = [{"status": state.get(s["state"], "finished"), "time": s["time"]} for s in live.get("sessions", [])]
    return schedule_ttl(sessions, now)


def _jolpica(raw: bytes) -> dict[str, Any]:
    return load_json(raw, "MRData")


def _calendar_text(raw: bytes) -> str:
    """Keep the body as text once it is known to be good; its parser needs other parts too."""
    _jolpica(raw)
    return raw.decode("utf-8", errors="replace")


def _openf1_text(raw: bytes) -> str:
    if not isinstance(json.loads(raw), list):
        raise ValueError("unexpected provider response")
    return raw.decode("utf-8", errors="replace")


def fetch_f1_round(
    source: ResourceCache | KeepAliveHTTPSPool,
    executor: ThreadPoolExecutor,
    *,
    openf1_token: str = "",
    force: bool = False,
) -> dict[str, Any]:
    """Fetch 3-layer F1 snapshot (ESPN Live + Jolpica Season + OpenF1 Stints)."""
    resources = source if isinstance(source, ResourceCache) else ResourceCache(source)

    def jolpica(path: str, parse: Any, seconds: float) -> Resource | None:
        return resources.get(
            f"https://api.jolpi.ca/ergast/f1/{path}",
            parse,
            ttl=fixed_ttl(seconds),
            floor=POLL_FLOOR,
            force=force,
            timeout=12.0,
        )

    def openf1(path: str) -> Resource | None:
        return resources.get(
            f"https://api.openf1.org/v1/{path}?session_key=latest",
            _openf1_text,
            ttl=fixed_ttl(300.0),
            floor=POLL_FLOOR,
            force=force,
            max_bytes=1024 * 1024,
            timeout=8.0,
            allowed_hosts=OPENF1_HOSTS,
            extra_headers={"Authorization": f"Bearer {openf1_token}"} if openf1_token else None,
        )

    f_live = executor.submit(
        resources.get,
        "https://site.api.espn.com/apis/site/v2/sports/racing/f1/scoreboard",
        lambda raw: parse_espn_f1_live(load_json(raw, "events")),
        ttl=_live_ttl,
        floor=POLL_FLOOR,
        force=force,
    )
    f_cal = executor.submit(jolpica, "current.json", _calendar_text, 6 * 3600.0)
    f_win = executor.submit(
        jolpica, "current/results/1.json?limit=100", lambda raw: parse_jolpica_winners(_jolpica(raw)), 900.0
    )
    f_drv = executor.submit(
        jolpica, "current/driverStandings.json", lambda raw: parse_jolpica_drivers(_jolpica(raw)), 900.0
    )
    f_con = executor.submit(
        jolpica, "current/constructorStandings.json", lambda raw: parse_jolpica_constructors(_jolpica(raw)), 900.0
    )
    f_stints = executor.submit(openf1, "stints")
    f_names = executor.submit(openf1, "drivers")

    live, calendar, winners = f_live.result(), f_cal.result(), f_win.result()
    drivers, constructors = f_drv.result(), f_con.result()
    stints, names = f_stints.result(), f_names.result()
    feed = live.data if live else {}
    outdated = bool(live and live.stale and time.time() - live.checked_at > LIVE_FEED_MAX_AGE)
    if outdated and feed.get("isLive"):
        feed = {}  # a frozen lap and order; the race clock decides from here on
    live_data = with_constructors(feed, drivers.data if drivers else [])

    races = parse_jolpica_calendar(calendar.data, winners.data if winners else {}, live_data) if calendar else []
    if outdated and any(race["status"] == "live" for race in races):
        live_data = {}  # an earlier session's order is not this race's

    return round_result(
        {
            "sport": "f1",
            "matches": races,
            "standings": {
                "Drivers": drivers.data if drivers else [],
                "Constructors": constructors.data if constructors else [],
            },
            "f1Live": live_data,
            "f1Stints": parse_openf1_stints(stints.data, names.data) if stints and names else [],
        },
        {
            "matches": [calendar, live, winners],
            "standings": [drivers, constructors],
            "stints": [stints, names],
        },
        "matches",
    )
