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

import json
import re
import time
from typing import TYPE_CHECKING, Any

from worker.providers.football_scores import LIVE_FIELDS, fetch_scores, fetch_summary, find_match
from worker.resources import (
    KICKOFF_LEAD,
    OVERDUE_WINDOW,
    ProviderUnavailable,
    Resource,
    ResourceCache,
    dated,
    parse_time,
    round_result,
    schedule_ttl,
)

if TYPE_CHECKING:
    from concurrent.futures import ThreadPoolExecutor

POLL_FLOOR = 20.0
# League and team pages are edge-cached for up to an hour, so polling them faster
# than this only returns the same copy; match pages carry the live score.
PAGE_FLOOR = 60.0
MAX_LIVE_PAGES = 4
GOAL_LEAD = 240  # a match page with more goals than ESPN counts as this much newer: ESPN was seen 160 s late
NOT_STARTED_GRACE = 600.0
LINEUP_LEAD = 90 * 60.0  # lineups come out about an hour before kickoff
STATUS_ORDER = {"upcoming": 0, "live": 1, "finished": 2, "cancelled": 2}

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


def _match_page(match_id: Any) -> str:
    """Page of one match; `pageUrl` in the payload is shared by every meeting of two teams."""
    clean = str(match_id or "")
    return f"/match/{clean}" if clean.isdigit() else ""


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
        "pageUrl": _match_page(raw.get("id")) if raw.get("pageUrl") else "",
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
    team_form_map = _as_dict(table_block.get("teamForm") or data.get("teamForm"))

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


def parse_team_page(raw: str | bytes, requested_team_id: str) -> list[dict[str, Any]] | None:
    props = extract_page_props(raw)
    team_data: dict[str, Any] = {}
    fixtures = _as_dict(props.get("fixtures"))
    if _as_dict(fixtures.get("allFixtures")):
        team_data = props
    else:
        fallback = _as_dict(props.get("fallback"))
        team_data = _as_dict(fallback.get(f"team-{requested_team_id}"))
    if not team_data:
        return None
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
        if player == "<TBD>":  # a goal is listed before its scorer is known
            player = "Player"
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
    # Until the teams announce theirs, FotMob sends a guess or the previous eleven.
    if not lineup or lineup.get("lineupType") in {"predicted", "lastStarting11"}:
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


def parse_match_detail_bundle(raw: str | bytes | dict[str, Any]) -> dict[str, Any]:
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

    live = parse_match({"status": status}, {})
    return {
        "live": {key: live[key] for key in (*LIVE_FIELDS, "time")},
        "teams": [str(_as_dict(team).get("name") or "") for team in teams[:2]],
        "details": details,
        "events": _parse_events(content),
        "form": _parse_form(content),
        "stats": _parse_stats(content),
        "momentum": _parse_momentum(content),
        "shotmap": _parse_shotmap(content, home_id),
        "lineup": _parse_lineup(content),
        "hasPendingVAR": has_pending_var,
    }


def _get_page(resources: ResourceCache, path: str, parse: Any, ttl: Any, floor: float, force: bool) -> Resource | None:
    return resources.get(
        f"https://www.fotmob.com{path}",
        parse,
        ttl=ttl,
        floor=floor,
        force=force,
        max_bytes=MAX_HTML_BYTES,
        timeout=14.0,
        user_agent=FOTMOB_UA,
    )


def _parse_detail_page(raw: bytes) -> dict[str, Any] | None:
    props = extract_page_props(raw)
    return parse_match_detail_bundle({"props": {"pageProps": props}}) if props.get("header") else None


def _detail_ttl(bundle: dict[str, Any], now: float) -> float:
    live = bundle["live"]
    return 3600.0 if STATUS_ORDER[live["status"]] == 2 else schedule_ttl([live], now, 300.0)


def _get_detail(resources: ResourceCache, path: str, force: bool = False) -> Resource | None:
    return _get_page(resources, path, _parse_detail_page, _detail_ttl, POLL_FLOOR, force)


def _goals(live: dict[str, Any]) -> int:
    return _to_int(live["homeScore"]) + _to_int(live["awayScore"])


def _overlay_live_scores(
    resources: ResourceCache,
    executor: ThreadPoolExecutor,
    matches: dict[str, dict[str, Any]],
    sources: dict[str, Resource],
    followed: set[str],
    visible: bool,
) -> tuple[list[Resource | None], list[float]]:
    """Replace the hour-old state of matches in play with the newest one available.

    ESPN's scoreboard covers most of them with one request. The others use their own
    FotMob page. `sources` is the page each match came from. Returns the pages read and
    the time of every live score shown.
    """
    now = time.time()
    due: list[dict[str, Any]] = []
    for match in matches.values():
        start = parse_time(match["time"])
        in_window = start is not None and now - OVERDUE_WINDOW <= start <= now + KICKOFF_LEAD
        if match["pageUrl"] and (match["status"] == "live" or (match["status"] == "upcoming" and in_window)):
            due.append(match)

    def is_followed(match: dict[str, Any]) -> bool:
        return bool({match["home"]["id"], match["away"]["id"]} & followed)

    due.sort(key=lambda m: not is_followed(m))
    boards = fetch_scores(resources, executor, due) if due else []

    found: dict[str, list[tuple[dict[str, Any], Resource]]] = {match["id"]: [] for match in due}
    pages: list[tuple[dict[str, Any], Any]] = []
    for match in due:
        cached = resources.peek(f"https://www.fotmob.com{match['pageUrl']}")
        if cached and STATUS_ORDER[cached.data["live"]["status"]] == 2:
            matches[match["id"]] = {**match, **cached.data["live"]}
            continue
        answered = False
        for board in boards:
            row = find_match(match, board.data)
            if row is None:
                continue
            score = row["live"]
            found[match["id"]].append((score, board))
            # Some competitions are listed but not followed live there.
            late = match["status"] == "live" or now - (parse_time(match["time"]) or 0.0) > NOT_STARTED_GRACE
            answered = not board.stale and (score["status"] != "upcoming" or not late)
        if not answered and (is_followed(match) or (visible and len(pages) < MAX_LIVE_PAGES)):
            pages.append((match, executor.submit(_get_detail, resources, match["pageUrl"])))
        elif cached:
            found[match["id"]].append((cached.data["live"], cached))

    read = [(match, future.result()) for match, future in pages]
    for match, page in read:
        if page:
            found[match["id"]].append((page.data["live"], page))
    scored_at: list[float] = []
    for match in due:
        least = max(1, STATUS_ORDER[match["status"]])
        usable = [c for c in found[match["id"]] if STATUS_ORDER[c[0]["status"]] >= least]
        board_goals = max((_goals(live) for live, page in usable if page in boards), default=99)
        ranked = [
            (page.as_of + (GOAL_LEAD if page not in boards and _goals(live) > board_goals else 0), live, page)
            for live, page in usable
        ]
        if match["status"] == "live":
            own_page = sources[match["id"]]
            ranked.append((own_page.as_of - 60, match, own_page))  # a whole league's page can lag its own date
        if not ranked:
            continue
        _, score, source = max(ranked, key=lambda c: (STATUS_ORDER[c[1]["status"]], c[0]))
        own = {k: v for k, v in match.items() if k != "asOf"}
        matches[match["id"]] = dated([{**own, **score}], source)[0]
        if score["status"] == "live":
            scored_at.append(source.as_of)
    return [page for _, page in read], scored_at


def fetch_football_round(
    resources: ResourceCache,
    executor: ThreadPoolExecutor,
    *,
    league_ids: list[str],
    team_ids: list[str],
    visible: bool = False,
    force: bool = False,
) -> dict[str, Any]:
    """Fetch selected FotMob leagues + followed team pages in parallel."""
    clean_leagues = [str(lid) for lid in league_ids if str(lid).isdigit()][:6]
    if not clean_leagues:
        clean_leagues = ["47"]
    clean_teams = [str(tid) for tid in team_ids if str(tid).isdigit()][:6]

    league_futs = {
        lid: executor.submit(
            _get_page,
            resources,
            f"/leagues/{lid}/overview",
            lambda raw, lid=lid: parse_league_page(raw, lid),
            lambda page, now: schedule_ttl(page["matches"], now, 600.0),
            PAGE_FLOOR,
            force,
        )
        for lid in clean_leagues
    }
    team_futs = [
        executor.submit(
            _get_page,
            resources,
            f"/teams/{tid}/overview",
            lambda raw, tid=tid: parse_team_page(raw, tid),
            lambda matches, now: schedule_ttl(matches, now, 600.0),
            PAGE_FLOOR,
            force,
        )
        for tid in clean_teams
    ]

    matches_by_id: dict[str, dict[str, Any]] = {}
    sources: dict[str, Resource] = {}
    standings: dict[str, list[dict[str, Any]]] = {}
    leagues = {lid: fut.result() for lid, fut in league_futs.items()}
    teams = [fut.result() for fut in team_futs]

    for page in leagues.values():
        if page is None:
            continue
        if page.data["standings"]:
            standings[page.data["league"]["name"]] = page.data["standings"]
        for m in dated(page.data["matches"], page):
            matches_by_id[m["id"]], sources[m["id"]] = m, page

    for team in teams:
        if team is None:
            continue
        for m in dated(team.data, team):
            existing = matches_by_id.get(m["id"])
            if existing is None or STATUS_ORDER[m["status"]] > STATUS_ORDER[existing["status"]]:
                matches_by_id[m["id"]], sources[m["id"]] = m, team

    live_pages, scored_at = _overlay_live_scores(
        resources, executor, matches_by_id, sources, set(clean_teams), visible
    )

    body = round_result(
        {
            "sport": "football",
            "matches": sorted(matches_by_id.values(), key=lambda x: str(x.get("time") or "")),
            "standings": standings,
            "failedLeagues": [lid for lid, page in leagues.items() if page is None or page.stale],
        },
        {"matches": [*leagues.values(), *teams, *live_pages]},
        "matches",
    )
    # A score is as old as the copy it came from, not as the request that read it.
    return {**body, "updatedAt": min(scored_at)} if scored_at else body


def _with_summary(bundle: dict[str, Any], summary: dict[str, Any]) -> dict[str, Any]:
    """The FotMob bundle with the parts ESPN renews faster; xG, momentum and shots stay."""
    out = dict(bundle)
    if summary["events"]:
        out["events"] = summary["events"]
    if summary["stats"]:
        stats = bundle["stats"] or {}
        out["stats"] = {**stats, **summary["stats"], "all": {**stats.get("all", {}), **summary["stats"]}}
    if summary["lineup"]:
        out["lineup"] = summary["lineup"]
        if bundle["lineup"]:  # the same eleven, with ratings
            scored = {
                side: {p["shirt"]: p["goals"] for p in team["players"]} for side, team in summary["lineup"].items()
            }
            out["lineup"] = {
                side: {
                    **team,
                    "players": [{**p, "goals": scored[side].get(p["shirt"], p["goals"])} for p in team["players"]],
                }
                for side, team in bundle["lineup"].items()
            }
    return out


def fetch_football_detail(
    resources: ResourceCache, executor: ThreadPoolExecutor, match_id: str, *, force: bool = False
) -> Resource | None:
    """Match page bundle, or None for a match that has no page.

    While the page can be behind the match, ESPN's newer events, stats and lineup replace its own.
    """
    clean = _match_page(match_id)
    if not clean:
        return None
    page = _get_detail(resources, clean, force)
    if page is None:
        raise ProviderUnavailable("match page unreachable and nothing cached")
    live, teams = page.data["live"], page.data.get("teams") or []
    start = parse_time(live["time"])
    in_window = start is not None and -LINEUP_LEAD <= time.time() - start <= OVERDUE_WINDOW
    if STATUS_ORDER[live["status"]] == 2 or not in_window or len(teams) != 2:
        return page
    match = {"time": live["time"], "home": {"name": teams[0]}, "away": {"name": teams[1]}}
    summary = fetch_summary(resources, executor, match, force)
    # A page made this minute says the same; switching back and forth would only redraw it.
    if summary is None or summary.as_of < page.as_of - 60:
        return page
    parts = dict(summary.data)
    recent = summary.as_of < page.as_of + GOAL_LEAD
    ahead = bool(recent and parts["events"] and len(page.data["events"]["goals"]) > len(parts["events"]["goals"]))
    if ahead:
        parts["events"] = {**parts["events"], "goals": page.data["events"]["goals"]}
        parts["lineup"] = None if page.data["lineup"] else parts["lineup"]
    rev = f"{page.digest}-{summary.digest}{'-ahead' if ahead else ''}"
    merged = Resource(_with_summary(page.data, parts), rev, "", summary.checked_at)
    merged.as_of, merged.stale = summary.as_of, summary.stale or page.stale
    return merged
