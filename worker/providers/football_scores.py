"""Live football scores, events, stats and lineups from ESPN.

FotMob pages are up to ten minutes old during a match; these feeds are renewed
every few seconds. They carry no FotMob ids, so a match is recognised by its
kickoff and by both team names. A match that is not recognised, or that ESPN
does not cover, keeps its FotMob data.
"""

from __future__ import annotations

import re
import unicodedata
from datetime import datetime, timedelta, timezone
from typing import TYPE_CHECKING, Any

from worker.providers.espn import _as_dict, _as_list, _to_int, parse_scoreboard
from worker.resources import Resource, ResourceCache, fixed_ttl, load_json, parse_time, schedule_ttl

if TYPE_CHECKING:
    from collections.abc import Iterable
    from concurrent.futures import ThreadPoolExecutor

POLL_FLOOR = 20.0
MAX_BYTES = 8 * 1024 * 1024
SCOREBOARD = "https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard?limit=500&dates="
SUMMARY = "https://site.api.espn.com/apis/site/v2/sports/soccer/all/summary?event="

LIVE_FIELDS = ("status", "homeScore", "awayScore", "scoreText", "statusReason", "liveTime")
# Shared by many clubs: they support a match between two names but cannot make one.
_COMMON = frozenset(
    [
        "ac",
        "afc",
        "athletic",
        "atletico",
        "bk",
        "cd",
        "cf",
        "city",
        "club",
        "cp",
        "de",
        "fc",
        "fk",
        "if",
        "real",
        "sc",
        "sk",
        "sporting",
        "the",
        "town",
        "united",
    ]
)
# Women's, youth and reserve sides carry the name of the first team.
_SQUAD_RE = re.compile(r"women|w|ladies|u\d\d|ii|b")
_LETTERS = str.maketrans({"ø": "o", "ß": "ss", "ı": "i", "ł": "l", "đ": "d", "æ": "ae"})


def _words(team: dict[str, Any]) -> list[str]:
    names = " ".join(str(team.get(key) or "") for key in ("name", "shortName", "abbr")).lower().translate(_LETTERS)
    plain = unicodedata.normalize("NFKD", names).encode("ascii", "ignore").decode()
    plain = plain.replace("koln", "cologne")  # the one top-flight club ESPN translates
    return sorted(set(re.findall(r"[a-z0-9]+", plain)))


def _likeness(ours: list[str], theirs: list[str]) -> float:
    score = 0.0
    for word in ours:
        if len(word) >= 3 and any(o.startswith(word) or (len(o) >= 3 and word.startswith(o)) for o in theirs):
            score += 0.25 if word in _COMMON else 1.0
        elif word in theirs and word not in _COMMON:
            score += 0.5
    return score


def _squad(words: list[str]) -> set[str]:
    return {"w" if word in {"women", "ladies"} else word for word in words if _SQUAD_RE.fullmatch(word)}


def _same_team(ours: list[str], theirs: list[str]) -> float:
    """How alike two names are; 0 when only words shared by many clubs agree."""
    score = _likeness(ours, theirs)
    distinctive = any(len(word) >= 3 and word not in _COMMON for word in ours)
    return 0.0 if _squad(ours) != _squad(theirs) or (distinctive and score < 1.0) else score


def _is_womens(event: dict[str, Any]) -> bool:
    """ESPN names a women's side like the men's; only the competition tells them apart."""
    notes = [_as_dict(c).get("altGameNote") for c in _as_list(event.get("competitions"))]
    return "women" in f"{notes} {_as_dict(event.get('season')).get('slug')}".lower()


def _parse(raw: bytes) -> list[dict[str, Any]]:
    data = load_json(raw, "events")
    womens = {str(event.get("id")) for event in map(_as_dict, _as_list(data["events"])) if _is_womens(event)}
    matches, _, _ = parse_scoreboard(data, "football", "")
    rows = []
    for match in matches:
        reason = match["statusReason"].upper()
        final = "Pen" if "PEN" in reason else "AET" if "AET" in reason else "FT"
        match["statusReason"] = final if match["status"] == "finished" else ""
        match["liveTime"] = match["liveTime"].replace("'+", "+").replace("'", "\u2019")
        squad = ["w"] if match["id"] in womens else []
        rows.append(
            {
                "event": match["id"],
                "kickoff": match["time"][:16],
                "home": _words(match["home"]) + squad,
                "away": _words(match["away"]) + squad,
                "live": {key: match[key] for key in LIVE_FIELDS},
            }
        )
    return rows


def find_match(match: dict[str, Any], rows: Iterable[dict[str, Any]]) -> dict[str, Any] | None:
    """The one row that is this match, or None when in doubt."""
    home, away = _words(match["home"]), _words(match["away"])
    kickoff = str(match["time"])[:16]
    ranked: list[tuple[float, dict[str, Any]]] = []
    for row in rows:
        if row["kickoff"] != kickoff:
            continue
        sides = _same_team(home, row["home"]), _same_team(away, row["away"])
        if min(sides) >= 0.25 and sum(sides) >= 1.0:
            ranked.append((sum(sides), row))
    ranked.sort(key=lambda item: item[0], reverse=True)
    if not ranked or (len(ranked) > 1 and ranked[0][0] == ranked[1][0]):
        return None
    return ranked[0][1]


def fetch_scores(
    resources: ResourceCache, executor: ThreadPoolExecutor, matches: Iterable[dict[str, Any]], force: bool = False
) -> list[Resource]:
    """Scoreboards of the days these matches belong to; ESPN's day follows New York."""
    days: set[str] = set()
    for match in matches:
        start = parse_time(match["time"])
        if start is not None:
            kickoff = datetime.fromtimestamp(start, timezone.utc)
            days.update((kickoff - timedelta(hours=offset)).strftime("%Y%m%d") for offset in (4, 5))
    futures = [
        executor.submit(
            resources.get,
            SCOREBOARD + day,
            _parse,
            ttl=fixed_ttl(0.0),
            floor=POLL_FLOOR,
            force=force,
            max_bytes=MAX_BYTES,
        )
        for day in sorted(days)[-3:]
    ]
    return [page for page in (future.result() for future in futures) if page]


def _parse_events(data: dict[str, Any], home_id: str) -> dict[str, list[dict[str, Any]]]:
    goals: list[dict[str, Any]] = []
    red_cards: list[dict[str, Any]] = []
    for raw in _as_list(data.get("keyEvents")):
        event = _as_dict(raw)
        kind = str(_as_dict(event.get("type")).get("type") or "")
        is_goal = event.get("scoringPlay") is True and not event.get("shootout")
        if not is_goal and "red-card" not in kind:
            continue
        minute = str(_as_dict(event.get("clock")).get("displayValue") or "").replace("'+", "+")
        people = [
            str(_as_dict(_as_dict(p).get("athlete")).get("displayName") or "")
            for p in _as_list(event.get("participants"))
        ]
        entry: dict[str, Any] = {
            "minute": minute,
            "minuteNum": _to_int(re.split(r"\D", minute)[0]),
            "player": (people[0] if people else "") or "Player",
            "isHome": str(_as_dict(event.get("team")).get("id") or "") == home_id,
        }
        if is_goal:
            suffix = " (OG)" if kind == "own-goal" else " (P)" if kind.startswith("penalty") else ""
            assist = people[1] if len(people) > 1 and not suffix else ""
            goals.append({**entry, "player": entry["player"] + suffix, "assist": assist})
        else:
            red_cards.append(entry)
    return {"goals": goals, "redCards": red_cards}


def _parse_team_stats(data: dict[str, Any]) -> dict[str, list[int]]:
    sides: dict[str, dict[str, Any]] = {}
    for raw in _as_list(_as_dict(data.get("boxscore")).get("teams")):
        team = _as_dict(raw)
        values = [_as_dict(item) for item in _as_list(team.get("statistics"))]
        sides[str(team.get("homeAway") or "")] = {str(v.get("name")): v.get("displayValue") for v in values}
    home, away = sides.get("home", {}), sides.get("away", {})
    out: dict[str, list[int]] = {}
    try:
        share = float(home["possessionPct"]), float(away["possessionPct"])
        if 99 <= sum(share) <= 101:  # all zeros where ESPN does not collect them
            out["possession"] = [int(share[0] + 0.5), 100 - int(share[0] + 0.5)]
            out["shotsOnTarget"] = [int(home["shotsOnTarget"]), int(away["shotsOnTarget"])]
    except (KeyError, TypeError, ValueError, OverflowError):
        pass
    return out


def _parse_lineup(data: dict[str, Any]) -> dict[str, Any] | None:
    lineup: dict[str, Any] = {side: {"formation": "", "players": []} for side in ("home", "away")}
    for raw in _as_list(data.get("rosters")):
        team = _as_dict(raw)
        if team.get("homeAway") not in lineup:
            continue
        starters = [p for p in map(_as_dict, _as_list(team.get("roster"))) if p.get("starter") is True]
        starters.sort(key=lambda p: _to_int(p.get("formationPlace"), 99))
        lineup[team["homeAway"]] = {
            "formation": str(team.get("formation") or ""),
            "players": [
                {
                    "name": str(_as_dict(p.get("athlete")).get("displayName") or ""),
                    "shirt": str(p.get("jersey") or ""),
                    "rating": "",
                    "goals": next(
                        (
                            _to_int(s.get("value"))
                            for s in map(_as_dict, _as_list(p.get("stats")))
                            if s.get("name") == "totalGoals"
                        ),
                        0,
                    ),
                }
                for p in starters[:11]
            ],
        }
    return lineup if lineup["home"]["players"] and lineup["away"]["players"] else None


def _parse_summary(raw: bytes) -> dict[str, Any]:
    data = load_json(raw, "header")
    competitions = _as_list(_as_dict(data["header"]).get("competitions"))
    competition = _as_dict(competitions[0]) if competitions else {}
    teams = {str(c.get("homeAway")): c for c in map(_as_dict, _as_list(competition.get("competitors")))}
    home, away = teams.get("home", {}), teams.get("away", {})
    state = str(_as_dict(_as_dict(competition.get("status")).get("type")).get("state") or "")
    events = _parse_events(data, str(home.get("id") or ""))
    # Some competitions publish the score without the plays behind it.
    complete = len(events["goals"]) == _to_int(home.get("score")) + _to_int(away.get("score"))
    started = state in {"in", "post"}
    return {
        "status": {"in": "live", "post": "finished"}.get(state, "upcoming"),
        "time": str(competition.get("date") or ""),
        "events": events if started and complete and data.get("keyEvents") else None,
        "stats": _parse_team_stats(data) if started else {},  # season averages until kickoff
        "lineup": _parse_lineup(data),
    }


def fetch_summary(
    resources: ResourceCache, executor: ThreadPoolExecutor, match: dict[str, Any], force: bool = False
) -> Resource | None:
    """What ESPN knows about this match, or None when it does not list it."""
    for board in fetch_scores(resources, executor, [match], force):
        row = find_match(match, board.data)
        if row and str(row["event"]).isdigit():
            return resources.get(
                f"{SUMMARY}{row['event']}",
                _parse_summary,
                ttl=lambda summary, now: schedule_ttl([summary], now, 300.0),
                floor=POLL_FLOOR,
                force=force,
                max_bytes=MAX_BYTES,
            )
    return None
