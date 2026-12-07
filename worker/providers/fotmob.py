"""Off-thread FotMob HTML/__NEXT_DATA__ parser and rich match detail extractor.

Moves all heavy HTML scanning and JSON parsing off the Qt QV4 GUI thread and
exposes already-fetched FotMob match detail structures:
- lineup (formations, players, ratings, goals, cards)
- momentum (minute-by-minute pressure series)
- shotmap (x/y coordinates, xG, isGoal, isHome, minute, player)
- stats (All / 1H / 2H metrics + backward-compatible possession/xG/shotsOnTarget)
- events (goals with numeric minuteNum, redCards)
- hasPendingVAR
"""

from __future__ import annotations

import concurrent.futures
import json
import re
from typing import Any

from worker.http_pool import KeepAliveHTTPSPool
from worker.security import DATA_HOSTS

MAX_HTML_BYTES = 4 * 1024 * 1024
FOTMOB_UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

_NEXT_DATA_RE = re.compile(
    r'<script\b[^>]*\bid=["\']__NEXT_DATA__["\'][^>]*>(.*?)</script>',
    re.IGNORECASE | re.DOTALL,
)
_BIDI_RE = re.compile(r"[\u200e\u200f]")


def _as_dict(v: Any) -> dict[str, Any]:
    return v if isinstance(v, dict) else {}


def _as_list(v: Any) -> list[Any]:
    return v if isinstance(v, list) else []


def _to_int(v: Any, default: int = 0) -> int:
    try:
        return int(v)
    except (TypeError, ValueError):
        return default


def _to_float(v: Any, default: float = 0.0) -> float:
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def _as_bool(v: Any) -> bool:
    return v is True or v == "true"


def _clean_page_url(url: Any) -> str:
    s = str(url or "").strip()
    if not s:
        return ""
    if s.startswith("/"):
        return s.split("#", 1)[0]
    return ""


def extract_page_props(raw: str | bytes | dict[str, Any]) -> dict[str, Any]:
    if isinstance(raw, dict):
        props = _as_dict(raw.get("props"))
        page_props = _as_dict(props.get("pageProps"))
        return page_props if page_props else raw
    if isinstance(raw, bytes):
        text = raw.decode("utf-8", errors="replace")
    elif isinstance(raw, str):
        text = raw
    else:
        return {}
    if not text or len(text) > MAX_HTML_BYTES:
        return {}
    stripped = text.strip()
    if stripped.startswith("{") and stripped.endswith("}"):
        try:
            direct = json.loads(stripped)
            if isinstance(direct, dict):
                props = _as_dict(direct.get("props"))
                page_props = _as_dict(props.get("pageProps"))
                return page_props if page_props else direct
        except json.JSONDecodeError:
            pass
    m = _NEXT_DATA_RE.search(text)
    if not m:
        return {}
    try:
        parsed = json.loads(m.group(1))
    except json.JSONDecodeError:
        return {}
    if isinstance(parsed, dict):
        props = _as_dict(parsed.get("props"))
        return _as_dict(props.get("pageProps"))
    return {}


def _parse_score(status: dict[str, Any]) -> tuple[int, int, str]:
    score_str = status.get("scoreStr")
    if isinstance(score_str, str) and "-" in score_str:
        parts = score_str.split("-", 1)
        try:
            home = int(parts[0].strip())
        except ValueError:
            home = 0
        try:
            away = int(parts[1].strip())
        except ValueError:
            away = 0
        return home, away, f"{home}\u2013{away}"
    agg = str(status.get("aggregateStr") or "")
    return 0, 0, agg


def parse_match(raw: dict[str, Any], league: dict[str, str]) -> dict[str, Any]:
    status = _as_dict(raw.get("status"))
    home_score, away_score, score_text = _parse_score(status)
    reason = _as_dict(status.get("reason"))
    reason_short = str(reason.get("short") or "").upper()
    reason_long = str(reason.get("long") or "").upper()

    is_finished = (
        reason_short in {"FT", "AET", "PEN"}
        or "FULL" in reason_long
        or "AFTER EXTRA" in reason_long
        or "PENALTIES" in reason_long
        or _as_bool(status.get("finished"))
    )
    is_cancelled = (
        reason_short in {"CANC", "POSTP", "ABD"}
        or "CANCEL" in reason_long
        or "POSTP" in reason_long
        or "ABANDON" in reason_long
        or _as_bool(status.get("cancelled"))
    )

    state = "upcoming"
    if is_cancelled:
        state = "cancelled"
    elif is_finished:
        state = "finished"
    elif _as_bool(status.get("ongoing")) or (_as_bool(status.get("started")) and not is_finished):
        state = "live"

    home = _as_dict(raw.get("home"))
    away = _as_dict(raw.get("away"))
    home_id = str(home.get("id") or "")
    away_id = str(away.get("id") or "")
    live_time_obj = _as_dict(status.get("liveTime"))
    lt_short = _BIDI_RE.sub("", str(live_time_obj.get("short") or "")).strip()

    return {
        "id": str(raw.get("id") or ""),
        "sport": "football",
        "leagueId": str(league.get("id") or ""),
        "leagueName": str(league.get("name") or ""),
        "round": str(raw.get("round") or ""),
        "home": {
            "id": home_id,
            "name": str(home.get("name") or ""),
            "shortName": str(home.get("shortName") or home.get("name") or ""),
            "logo": f"https://images.fotmob.com/image_resources/logo/teamlogo/{home_id}.png" if home_id else "",
        },
        "away": {
            "id": away_id,
            "name": str(away.get("name") or ""),
            "shortName": str(away.get("shortName") or away.get("name") or ""),
            "logo": f"https://images.fotmob.com/image_resources/logo/teamlogo/{away_id}.png" if away_id else "",
        },
        "status": state,
        "homeScore": home_score,
        "awayScore": away_score,
        "scoreText": score_text,
        "statusReason": str(reason.get("short") or ""),
        "liveTime": lt_short if lt_short else ("LIVE" if state == "live" else ""),
        "time": str(status.get("utcTime") or ""),
        "pageUrl": _clean_page_url(raw.get("pageUrl")),
    }


def _classify_zone(title: Any) -> str:
    key = str(title or "").lower()
    if any(tok in key for tok in ("champions league", "promotion", "qualification", "playoff")):
        return "europe"
    if any(tok in key for tok in ("relegation", "bottom")):
        return "relegation"
    return ""


def parse_standings(props: dict[str, Any]) -> list[dict[str, Any]]:
    table = props.get("table")
    table_block: dict[str, Any] = {}
    if isinstance(table, list) and table:
        table_block = _as_dict(table[0])
    elif isinstance(table, dict):
        table_block = table
    data = _as_dict(table_block.get("data"))
    table_values = _as_dict(data.get("table"))
    rows = _as_list(table_values.get("all"))
    team_form_map = _as_dict(data.get("teamForm"))

    zone_by_idx: dict[int, str] = {}
    for entry in _as_list(data.get("legend")):
        ed = _as_dict(entry)
        zone = _classify_zone(ed.get("title"))
        if not zone:
            continue
        for idx in _as_list(ed.get("indices")):
            try:
                i = int(idx)
            except (TypeError, ValueError):
                continue
            zone_by_idx.setdefault(i, zone)

    out: list[dict[str, Any]] = []
    for i, item_raw in enumerate(rows):
        r = _as_dict(item_raw)
        if not r:
            continue
        tid = str(r.get("id") or "")
        raw_form = _as_list(team_form_map.get(tid))
        form: list[str] = []
        for fitem in raw_form[:5]:
            fd = _as_dict(fitem)
            if fd.get("resultString"):
                form.append(str(fd["resultString"]).upper()[:1])
        out.append(
            {
                "pos": str(r.get("idx") or (i + 1)),
                "id": tid,
                "name": str(r.get("name") or ""),
                "shortName": str(r.get("shortName") or r.get("name") or ""),
                "logo": f"https://images.fotmob.com/image_resources/logo/teamlogo/{tid}.png" if tid else "",
                "played": _to_int(r.get("played")),
                "wins": _to_int(r.get("wins")),
                "draws": _to_int(r.get("draws")),
                "losses": _to_int(r.get("losses")),
                "gd": _to_int(r.get("goalConDiff")),
                "pts": _to_int(r.get("pts")),
                "zone": zone_by_idx.get(i, ""),
                "form": form,
            }
        )
    return out


def parse_league_page(raw: str | bytes, requested_id: str) -> dict[str, Any] | None:
    props = extract_page_props(raw)
    if not props.get("details") and not props.get("fixtures") and not props.get("table"):
        return None
    details = _as_dict(props.get("details"))
    fixtures = _as_dict(props.get("fixtures"))
    league = {
        "id": str(details.get("id") or requested_id or ""),
        "name": str(details.get("name") or f"League {requested_id}"),
        "country": str(details.get("country") or ""),
    }
    matches: list[dict[str, Any]] = []
    for item in _as_list(fixtures.get("allMatches")):
        md = _as_dict(item)
        if not md:
            continue
        m = parse_match(md, league)
        if m["id"] and m["home"]["name"] and m["away"]["name"]:
            matches.append(m)
    return {"league": league, "matches": matches, "standings": parse_standings(props)}


def parse_team_page(raw: str | bytes, requested_team_id: str) -> list[dict[str, Any]]:
    props = extract_page_props(raw)
    team_data: dict[str, Any] = {}
    fixtures = _as_dict(props.get("fixtures"))
    if _as_dict(fixtures.get("allFixtures")):
        team_data = props
    else:
        fallback = _as_dict(props.get("fallback"))
        team_data = _as_dict(fallback.get(f"team-{requested_team_id}"))
    if not team_data:
        return []
    all_fix = _as_dict(_as_dict(team_data.get("fixtures")).get("allFixtures"))
    raw_list = _as_list(all_fix.get("fixtures"))
    matches: list[dict[str, Any]] = []
    for f_raw in raw_list:
        f = _as_dict(f_raw)
        if not f:
            continue
        t = _as_dict(f.get("tournament"))
        league = {
            "id": str(t.get("leagueId") or ""),
            "name": str(t.get("name") or "Competition"),
            "country": "",
        }
        m = parse_match(f, league)
        if m["id"] and m["home"]["name"] and m["away"]["name"]:
            matches.append(m)
    return matches


def _parse_events(content: dict[str, Any]) -> dict[str, list[dict[str, Any]]]:
    mf = _as_dict(content.get("matchFacts"))
    ev_obj = mf.get("events")
    ev_list: list[Any] = _as_list(ev_obj.get("events")) if isinstance(ev_obj, dict) else _as_list(ev_obj)

    goals: list[dict[str, Any]] = []
    red_cards: list[dict[str, Any]] = []
    for e_raw in ev_list:
        e = _as_dict(e_raw)
        if not e:
            continue
        etype = str(e.get("type") or "")
        min_raw = e.get("time") if e.get("time") is not None else e.get("timeStr", "")
        minute_num = _to_int(min_raw, 0)
        min_str = str(min_raw) if min_raw != "" else ""
        if e.get("overloadTime"):
            min_str = f"{min_str}+{e['overloadTime']}"
        player_obj = _as_dict(e.get("player"))
        player = str(e.get("nameStr") or player_obj.get("name") or player_obj.get("fullName") or "Player")
        is_home = bool(e.get("isHome"))

        if etype == "Goal":
            suffix = (
                " (OG)"
                if e.get("ownGoal")
                else (" (P)" if (e.get("isPenaltyShootoutEvent") or e.get("suffix") == "Pen") else "")
            )
            assist = str(e.get("assistInput") or "")
            if not assist and e.get("assistStr"):
                assist = re.sub(r"^assist by\s+", "", str(e["assistStr"]), flags=re.IGNORECASE)
            goals.append(
                {
                    "minute": f"{min_str}'" if min_str else "",
                    "minuteNum": minute_num,
                    "player": player + suffix,
                    "assist": assist,
                    "isHome": is_home,
                }
            )
        elif etype == "Card" and e.get("card") in {"Red", "YellowRed"}:
            red_cards.append(
                {
                    "minute": f"{min_str}'" if min_str else "",
                    "minuteNum": minute_num,
                    "player": player,
                    "isHome": is_home,
                }
            )
    return {"goals": goals, "redCards": red_cards}


def _parse_stats_period(period_obj: Any) -> dict[str, Any]:
    period = _as_dict(period_obj)
    if not period:
        return {}
    groups = _as_list(period.get("stats"))
    possession: list[int] | None = None
    xg: list[str] | None = None
    sot: list[int] | None = None
    metrics: list[dict[str, Any]] = []

    for g_raw in groups:
        g = _as_dict(g_raw)
        for it_raw in _as_list(g.get("stats")):
            it = _as_dict(it_raw)
            key = str(it.get("key") or "").lower()
            vals = _as_list(it.get("stats"))
            if len(vals) < 2:
                continue
            title = str(it.get("title") or key)
            if key in {"ballpossesion", "possession"}:
                possession = [_to_int(vals[0], 50), _to_int(vals[1], 50)]
            elif key in {"expected_goals", "xg"}:
                xg = [str(vals[0]), str(vals[1])]
            elif key in {"shotsontarget", "shots_on_target"}:
                sot = [_to_int(vals[0], 0), _to_int(vals[1], 0)]
            if key in {
                "ballpossesion",
                "possession",
                "expected_goals",
                "xg",
                "total_shots",
                "shotsontarget",
                "shots_on_target",
                "big_chance",
                "accurate_passes",
                "corners",
                "fouls",
            }:
                metrics.append(
                    {
                        "key": key,
                        "label": title,
                        "home": str(vals[0]),
                        "away": str(vals[1]),
                    }
                )
    out: dict[str, Any] = {}
    if possession:
        out["possession"] = possession
    if xg:
        out["xG"] = xg
    if sot:
        out["shotsOnTarget"] = sot
    if metrics:
        out["metrics"] = metrics[:8]
    return out


def _parse_stats(content: dict[str, Any]) -> dict[str, Any] | None:
    stats = _as_dict(content.get("stats"))
    if not stats:
        return None
    periods = _as_dict(stats.get("Periods"))
    all_p = _parse_stats_period(periods.get("All"))
    first_p = _parse_stats_period(periods.get("FirstHalf"))
    second_p = _parse_stats_period(periods.get("SecondHalf"))
    if not all_p and not first_p and not second_p:
        return None
    return {
        "possession": all_p.get("possession", [50, 50]),
        "xG": all_p.get("xG", ["0.0", "0.0"]),
        "shotsOnTarget": all_p.get("shotsOnTarget", [0, 0]),
        "all": all_p,
        "firstHalf": first_p,
        "secondHalf": second_p,
    }


def _parse_momentum(content: dict[str, Any]) -> list[dict[str, Any]]:
    mom = _as_dict(content.get("momentum"))
    if not mom:
        return []
    main = _as_dict(mom.get("main")) or mom
    points: list[dict[str, Any]] = []
    for item_raw in _as_list(main.get("data"))[:120]:
        item = _as_dict(item_raw)
        if not item:
            continue
        minute = _to_int(item.get("minute"), -1)
        val = _to_float(item.get("value"), 0.0)
        if minute >= 0:
            points.append({"minute": minute, "value": max(-100.0, min(100.0, val))})
    return points


def _parse_shotmap(content: dict[str, Any], home_id: str) -> list[dict[str, Any]]:
    sm = _as_dict(content.get("shotmap"))
    if not sm:
        return []
    out: list[dict[str, Any]] = []
    for s_raw in _as_list(sm.get("shots"))[:60]:
        s = _as_dict(s_raw)
        if not s:
            continue
        x = _to_float(s.get("x"), -1.0)
        y = _to_float(s.get("y"), -1.0)
        if x < 0 or y < 0:
            continue
        team_id = str(s.get("teamId") or "")
        is_home = (team_id == home_id) if (team_id and home_id) else bool(s.get("isHome"))
        ev_type = str(s.get("eventType") or "")
        out.append(
            {
                "x": round(x, 2),
                "y": round(y, 2),
                "xG": round(_to_float(s.get("expectedGoals"), 0.0), 3),
                "isGoal": ev_type == "Goal" or bool(s.get("isGoal")),
                "isHome": is_home,
                "minute": _to_int(s.get("min"), 0),
                "player": str(s.get("playerName") or ""),
                "situation": str(s.get("situation") or ""),
            }
        )
    return out


def _parse_lineup_side(side_raw: Any) -> dict[str, Any]:
    side = _as_dict(side_raw)
    if not side:
        return {"formation": "", "players": []}
    formation = str(side.get("formation") or "")
    players: list[dict[str, Any]] = []
    for p_raw in _as_list(side.get("starters"))[:11]:
        p = _as_dict(p_raw)
        if not p:
            continue
        perf = _as_dict(p.get("performance"))
        events = _as_list(perf.get("events"))
        goals = sum(1 for ev in events if isinstance(ev, dict) and ev.get("type") == "goal")
        cards = [
            str(ev.get("type"))
            for ev in events
            if isinstance(ev, dict) and str(ev.get("type") or "") in {"yellowCard", "redCard", "secondYellow"}
        ]
        layout = _as_dict(p.get("verticalLayout"))
        players.append(
            {
                "name": str(p.get("name") or ""),
                "shirt": str(p.get("shirtNumber") or ""),
                "rating": str(perf.get("rating") or ""),
                "x": round(_to_float(layout.get("x"), 0.5), 3),
                "y": round(_to_float(layout.get("y"), 0.5), 3),
                "goals": goals,
                "cards": cards,
            }
        )
    return {"formation": formation, "players": players}


def _parse_lineup(content: dict[str, Any]) -> dict[str, Any] | None:
    lineup = _as_dict(content.get("lineup"))
    if not lineup:
        return None
    home_side = _parse_lineup_side(lineup.get("homeTeam"))
    away_side = _parse_lineup_side(lineup.get("awayTeam"))
    if not home_side["players"] and not away_side["players"]:
        return None
    return {"home": home_side, "away": away_side}


def _parse_form(content: dict[str, Any]) -> dict[str, list[str]]:
    mf = _as_dict(content.get("matchFacts"))
    tf = _as_list(mf.get("teamForm"))
    if len(tf) < 2:
        return {"home": [], "away": []}
    home = [str(r.get("resultString")).upper() for r in _as_list(tf[0])[:5] if isinstance(r, dict) and r.get("resultString")]
    away = [str(r.get("resultString")).upper() for r in _as_list(tf[1])[:5] if isinstance(r, dict) and r.get("resultString")]
    return {"home": home, "away": away}


def parse_match_detail_bundle(raw: str | bytes) -> dict[str, Any]:
    props = extract_page_props(raw)
    content = _as_dict(props.get("content"))
    facts = _as_dict(content.get("matchFacts"))
    box = _as_dict(facts.get("infoBox"))
    header = _as_dict(props.get("header"))
    status = _as_dict(header.get("status"))
    general = _as_dict(props.get("general"))

    teams = _as_list(header.get("teams"))
    home_id = str(_as_dict(teams[0]).get("id") or "") if teams else ""

    details: dict[str, Any] = {}
    stadium = _as_dict(box.get("Stadium"))
    if stadium.get("name"):
        details["stadium"] = str(stadium["name"])
        if stadium.get("city"):
            details["city"] = str(stadium["city"])
    referee = _as_dict(box.get("Referee"))
    if referee.get("text"):
        details["referee"] = str(referee["text"])
    if isinstance(box.get("Attendance"), int) and box["Attendance"] > 0:
        details["attendance"] = box["Attendance"]
    if general.get("leagueRoundName"):
        details["round"] = str(general["leagueRoundName"])
    if status.get("halftimeScore"):
        details["halftimeScore"] = str(status["halftimeScore"])
    reason = _as_dict(status.get("reason"))
    if reason.get("long"):
        details["statusLong"] = str(reason["long"])
    if reason.get("short"):
        details["reason"] = str(reason["short"])
    if status.get("finished") is True:
        details["finished"] = True
    live_time_obj = _as_dict(status.get("liveTime"))
    if live_time_obj.get("short"):
        details["liveTime"] = _BIDI_RE.sub("", str(live_time_obj["short"])).strip()
    if not status.get("finished") and status.get("scoreStr"):
        details["liveScore"] = str(status["scoreStr"])

    has_pending_var = bool(
        status.get("hasPendingVAR")
        or general.get("hasPendingVAR")
        or facts.get("hasPendingVAR")
        or status.get("ongoingVAR")
    )
    details["hasPendingVAR"] = has_pending_var

    return {
        "details": details,
        "events": _parse_events(content),
        "form": _parse_form(content),
        "stats": _parse_stats(content),
        "momentum": _parse_momentum(content),
        "shotmap": _parse_shotmap(content, home_id),
        "lineup": _parse_lineup(content),
        "hasPendingVAR": has_pending_var,
    }


def fetch_football_round(
    pool: KeepAliveHTTPSPool,
    executor: concurrent.futures.ThreadPoolExecutor,
    *,
    league_ids: list[str],
    team_ids: list[str],
) -> dict[str, Any]:
    """Fetch selected FotMob leagues + followed team pages in parallel."""
    clean_leagues = [str(lid) for lid in league_ids if str(lid).isdigit()][:6]
    if not clean_leagues:
        clean_leagues = ["47"]
    clean_teams = [str(tid) for tid in team_ids if str(tid).isdigit()][:6]

    def get_league(lid: str) -> tuple[str, dict[str, Any] | None]:
        url = f"https://www.fotmob.com/leagues/{lid}/overview"
        try:
            _, _, raw = pool.get(url, allowed_hosts=DATA_HOSTS, max_bytes=MAX_HTML_BYTES, timeout=14.0, user_agent=FOTMOB_UA)
            return lid, parse_league_page(raw, lid)
        except Exception:
            return lid, None

    def get_team(tid: str) -> list[dict[str, Any]]:
        url = f"https://www.fotmob.com/teams/{tid}/overview"
        try:
            _, _, raw = pool.get(url, allowed_hosts=DATA_HOSTS, max_bytes=MAX_HTML_BYTES, timeout=14.0, user_agent=FOTMOB_UA)
            return parse_team_page(raw, tid)
        except Exception:
            return []

    league_futs = [executor.submit(get_league, lid) for lid in clean_leagues]
    team_futs = [executor.submit(get_team, tid) for tid in clean_teams]

    matches_by_id: dict[str, dict[str, Any]] = {}
    standings: dict[str, list[dict[str, Any]]] = {}
    failed_leagues: list[str] = []

    for fut in league_futs:
        lid, parsed = fut.result()
        if not parsed:
            failed_leagues.append(lid)
            continue
        lname = parsed["league"]["name"]
        if parsed["standings"]:
            standings[lname] = parsed["standings"]
        for m in parsed["matches"]:
            matches_by_id[m["id"]] = m

    for team_fut in team_futs:
        for m in team_fut.result():
            existing = matches_by_id.get(m["id"])
            if existing is None or (m["status"] == "live" and existing["status"] != "live"):
                matches_by_id[m["id"]] = m

    matches = sorted(matches_by_id.values(), key=lambda x: str(x.get("time") or ""))
    return {
        "sport": "football",
        "matches": matches,
        "standings": standings,
        "failedLeagues": failed_leagues,
    }


def fetch_football_detail(pool: KeepAliveHTTPSPool, page_url: str) -> dict[str, Any] | None:
    clean = _clean_page_url(page_url)
    if not clean:
        return None
    url = f"https://www.fotmob.com{clean}"
    _, _, raw = pool.get(url, allowed_hosts=DATA_HOSTS, max_bytes=MAX_HTML_BYTES, timeout=12.0, user_agent=FOTMOB_UA)
    return parse_match_detail_bundle(raw)
