#!/usr/bin/env node
// Resilience contract of the persistent worker: nothing here touches the
// network or the user's home. Each case is a Python snippet run under -I -S
// against scripted HTTP responses and a private cache database.
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"
import { fileURLToPath } from "node:url"

const root = fileURLToPath(new URL("../", import.meta.url))

const PRELUDE = `
import concurrent.futures, http.client, json, os, sys, tempfile, threading, time
from datetime import datetime, timedelta, timezone
sys.path.insert(0, ${JSON.stringify(root)})
import worker.cache as cache_mod, worker.security as security
home = tempfile.mkdtemp(prefix="omasports-worker-test-")
security.canonical_home = cache_mod.canonical_home = lambda: home
import worker.omasports_worker as w
import worker.http_pool
from worker.http_pool import KeepAliveHTTPSPool

class FakePool(KeepAliveHTTPSPool):
    """Answers every URL through route(url, headers); counts what was sent."""
    def __init__(self, route):
        super().__init__(); self.route = route; self.calls = []; self.lock = threading.Lock()
    def _single_hop(self, parsed, *, max_bytes, timeout, headers):
        with self.lock: self.calls.append(parsed.geturl())
        return self.route(parsed.geturl(), headers)

_offset = [0.0]
_real_time = time.time
time.time = lambda: _real_time() + _offset[0]
def age(seconds): _offset[0] += seconds

def daemon(route):
    d = w.WorkerDaemon(); d._start_network()
    d._pool = d._resources._pool = FakePool(route); return d

def iso(hours): return (datetime.now(timezone.utc) + timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%MZ")

def espn(url, state="pre", hours=30, score="0"):
    if "/standings" in url:
        return {"children": [{"name": "East", "standings": {"entries": [{"team": {"id": "1", "displayName": "A"}, "stats": [{"name": "wins", "displayValue": "3"}]}]}}]}
    if "/news" in url: return {"articles": [{"headline": "H"}]}
    day = url.split("dates=")[1][:8]
    return {"events": [{"id": day, "date": iso(hours), "status": {"type": {"state": state, "name": "X"}}, "competitions": [{"competitors": [
        {"homeAway": "home", "score": score, "team": {"id": "1", "displayName": "A"}}, {"homeAway": "away", "score": "0", "team": {"id": "2", "displayName": "B"}}]}]}]}

def ok(body, **headers): return 200, headers, json.dumps(body).encode()
def offline(url, headers): raise OSError("offline")
def next_data(props): return 200, {}, ('<script id="__NEXT_DATA__">' + json.dumps({"props": {"pageProps": props}}) + '</script>').encode()
def hour_old(props):
    status, _, raw = next_data(props); return status, {"cache-control": "s-maxage=3600", "age": "3000"}, raw
def fetch(d, sport, **kw): return d._dispatch({"op": "fetch-sport", "sport": sport, **kw})
`

function py(name, body, timeout = 20000) {
  test(name, () => {
    const res = spawnSync("/usr/bin/python3", ["-I", "-S", "-c", `${PRELUDE}\n${body}\nprint("CASE_OK", flush=True)\nos._exit(0)`], { encoding: "utf8", timeout })
    assert.match(res.stdout || "", /CASE_OK/, (res.error ? `${res.error.message}\n` : "") + res.stderr)
  })
}

py("a refresh works as soon as the network is back, but never hammers a failing provider", `
import errno, socket
answer = lambda url, h: ok(espn(url))
for sport, error in (("nba", socket.gaierror(-3, "name resolution")), ("nfl", OSError(errno.ENETUNREACH, "unreachable"))):
    def down(url, h, error=error): raise error
    d = daemon(down)
    try: fetch(d, sport); assert False, "no data can exist yet"
    except Exception as e: assert "unreachable" in str(e), e
    d._pool.route = answer
    assert len(fetch(d, sport, force=True)["matches"]) > 0, "still blocked after the network came back"
d = daemon(offline)
try: fetch(d, "nhl")
except Exception: pass
sent = len(d._pool.calls)
try: fetch(d, "nhl", force=True)
except Exception: pass
assert len(d._pool.calls) == sent, "a failing provider was asked again within its minimum"
`)

py("going offline keeps the last good data and says so", `
d = daemon(lambda url, h: ok(espn(url)))
good = fetch(d, "nba")
assert len(good["matches"]) == 5 and good["standings"] and good["news"] and not good.get("stale")
age(20)
d._pool.route = offline
stale = fetch(d, "nba", force=True)
assert [m["id"] for m in stale["matches"]] == [m["id"] for m in good["matches"]], "matches wiped offline"
assert stale["standings"] == good["standings"] and stale["news"] == good["news"]
assert stale["stale"] is True and stale["updatedAt"] <= good["updatedAt"]
# A new worker process (same home) that starts offline still has the data.
d2 = daemon(offline)
again = fetch(d2, "nba", force=True)
assert len(again["matches"]) == 5 and again["stale"] is True
assert len(d2._dispatch({"op": "snapshot-get", "sport": "nba"})["snapshot"]["matches"]) == 5
`)

py("a source that never answered is an error, not an empty schedule", `
for sport in ("football", "f1", "nba"):
    d = daemon(offline)
    try: fetch(d, sport)
    except Exception as exc: assert type(exc).__name__ == "ProviderUnavailable", repr(exc)
    else: raise AssertionError(sport + " reported success while offline")
    assert d._dispatch({"op": "snapshot-get", "sport": sport})["snapshot"] is None
`)

py("one failing part does not discard the rest", `
d = daemon(lambda url, h: ok(espn(url)))
fetch(d, "nhl")
def partial(url, headers):
    if "/standings" in url: raise OSError("standings down")
    return ok(espn(url, state="post", score="4"))
age(20)
d._pool.route = partial
r = fetch(d, "nhl", force=True)
assert r["standings"] and r["matches"][0]["status"] == "finished"
assert r["failed"] == ["standings"] and not r["stale"]
`)

py("an error page never replaces good data", `
d = daemon(lambda url, h: ok(espn(url)))
fetch(d, "mlb")
age(20)
d._pool.route = lambda url, h: (200, {}, b"<html>maintenance</html>")
r = fetch(d, "mlb", force=True)
assert len(r["matches"]) == 5 and r["stale"] is True
`)

py("live rounds only refetch what can change", `
today = datetime.now(timezone.utc).strftime("%Y%m%d")
def route(url, headers):
    if "scoreboard" not in url: return ok(espn(url))
    day = url.split("dates=")[1][:8]
    return ok(espn(url, state="in") if day == today else espn(url, state="post", hours=-40) if day < today else espn(url))
d = daemon(route)
fetch(d, "nba"); first = len(d._pool.calls)
assert first == 7, first
age(16)
fetch(d, "nba")
again = d._pool.calls[first:]
assert len(again) == 1 and today in again[0], again
`)

py("an idle schedule is served without network until it can change", `
d = daemon(lambda url, h: ok(espn(url)))
fetch(d, "nba"); first = len(d._pool.calls)
age(60)
assert fetch(d, "nba") and len(d._pool.calls) == first
fetch(d, "nba", force=True)
assert len(d._pool.calls) == first * 2, "manual refresh must reach the provider"
fetch(d, "nba", force=True)
assert len(d._pool.calls) == first * 2, "repeated manual refresh must respect the provider floor"
`)

py("a match about to start or overdue is polled, an abandoned fixture is not", `
from worker.resources import schedule_ttl
now = time.time()
def m(status, hours): return {"status": status, "time": iso(hours)}
assert schedule_ttl([m("live", -1)], now) == 0
assert schedule_ttl([m("upcoming", 0)], now) == 0
assert schedule_ttl([m("upcoming", -1)], now) == 0
assert schedule_ttl([m("upcoming", -9)], now) > 60
assert schedule_ttl([m("finished", -9)], now) > 60
assert 60 <= schedule_ttl([m("upcoming", 0.1)], now) <= 360
`)

py("unchanged rounds answer with a revision instead of the payload", `
d = daemon(lambda url, h: ok(espn(url, state="in")))
a = fetch(d, "nba")
b = fetch(d, "nba", rev=a["rev"])
assert b["unchanged"] is True and "matches" not in b and b["rev"] == a["rev"]
age(16)
d._pool.route = lambda url, h: ok(espn(url, state="in", score="2"))
c = fetch(d, "nba", rev=a["rev"])
assert c["rev"] != a["rev"] and c["matches"][0]["homeScore"] == 2
`)

py("304 keeps the parsed body and permanent redirects are followed once", `
seen = []
def route(url, headers):
    if url.endswith("/overview"): return 308, {"location": "/leagues/47/overview/premier-league"}, b""
    seen.append(headers.get("If-None-Match"))
    if headers.get("If-None-Match") == 'W/"v1"': return 304, {}, b""
    s, _, raw = next_data({"details": {"id": 47, "name": "Premier League"}, "fixtures": {"allMatches": [
        {"id": 1, "home": {"id": 1, "name": "A"}, "away": {"id": 2, "name": "B"}, "status": {"utcTime": iso(-1), "started": True, "scoreStr": "1 - 0"}, "pageUrl": ""}]}})
    return s, {"etag": 'W/"v1"'}, raw
d = daemon(route)
fetch(d, "football", leagueIds=["47"])
age(61)
r = fetch(d, "football", leagueIds=["47"])
assert seen == [None, 'W/"v1"'], seen
assert r["matches"][0]["scoreText"] == "1\\u20130"
assert sum(u.endswith("/overview") for u in d._pool.calls) == 1, d._pool.calls
`)

py("a dead pooled connection is retried on a fresh one", `
import ssl
class Resp:
    status = 200; will_close = False
    def __init__(self): self.parts = [b"ok", b""]
    def getheaders(self): return []
    def read(self, n): return self.parts.pop(0)
    read1 = read
    def close(self): pass
class Conn:
    sock = None
    def __init__(self, dead): self.dead = dead; self.timeout = 0
    def request(self, *a, **k):
        if self.dead: raise self.dead
    def connect(self): pass
    def getresponse(self): return Resp()
    def close(self): pass
pool = KeepAliveHTTPSPool()
for err in (http.client.RemoteDisconnected("x"), ssl.SSLEOFError("x"), ConnectionResetError()):
    for _ in range(3): pool._release("www.fotmob.com", Conn(err))
    http.client.HTTPSConnection = lambda *a, **k: Conn(None)
    assert pool.get("https://www.fotmob.com/", allowed_hosts=security.DATA_HOSTS, max_bytes=10)[2] == b"ok"
`)

py("a response that trickles cannot outlive the request deadline", `
class Resp:
    status = 200; will_close = False
    def getheaders(self): return []
    def read(self, n): time.sleep(0.05); return b"x"
    read1 = read
    def close(self): pass
class Conn:
    sock = None; timeout = 0
    def request(self, *a, **k): pass
    def connect(self): pass
    def getresponse(self): return Resp()
    def close(self): pass
http.client.HTTPSConnection = lambda *a, **k: Conn()
start = time.time()
try: KeepAliveHTTPSPool().get("https://www.fotmob.com/", allowed_hosts=security.DATA_HOSTS, max_bytes=100000, timeout=0.4)
except TimeoutError: pass
else: raise AssertionError("no deadline")
assert time.time() - start < 2
`)

py("a corrupt cache database is rebuilt instead of blocking the plugin", `
os.makedirs(home + "/.cache/omarchy-omasports", 0o700)
os.chmod(home + "/.cache", 0o700)
open(home + "/.cache/omarchy-omasports/cache.sqlite", "wb").write(b"not a database" * 500)
d = daemon(lambda url, h: ok(espn(url)))
fetch(d, "nba")
assert d._dispatch({"op": "snapshot-get", "sport": "nba"})["snapshot"]["matches"]
`)

py("links open: xdg-open receives the URL with no option it rejects", `
sent = []
security._trusted_executable = lambda tool: "/usr/bin/" + tool
security.subprocess.Popen = lambda argv, **k: sent.append(argv)
security.launch_external_url("https://www.fotmob.com/matches/1")
assert sent == [["/usr/bin/xdg-open", "https://www.fotmob.com/matches/1"]], sent
`)

py("F1 ids follow the season, half points survive and drivers keep their flag", `
from worker.providers.f1 import parse_jolpica_calendar, parse_jolpica_drivers, parse_espn_f1_live
cal = {"MRData": {"RaceTable": {"Races": [{"season": "2027", "round": "1", "raceName": "Australian Grand Prix", "date": "2027-03-07", "Circuit": {}}]}}}
assert parse_jolpica_calendar(json.dumps(cal), {}, {})[0]["id"] == "f1-2027-1"
def drv(n): return {"position": "1", "points": "12.5", "wins": "0", "Driver": {"driverId": "x", "nationality": n}, "Constructors": []}
def row(n): return parse_jolpica_drivers(json.dumps({"MRData": {"StandingsTable": {"StandingsLists": [{"DriverStandings": [drv(n)]}]}}}))[0]
assert row("Dutch")["pointsNum"] == 12.5
assert [row(n)["flag"] for n in ("Dutch", "British", "Monegasque", "Italian", "New Zealander")] == ["nl", "gb", "mc", "it", "nz"]
events = [{"name": "Old", "competitions": [{"status": {"type": {"state": "post"}}}]}, {"name": "Now", "competitions": [{"status": {"type": {"state": "in"}}}]}]
assert parse_espn_f1_live(json.dumps({"events": events}))["eventName"] == "Now"
`)

py("match details refresh by state and survive an outage", `
def page(status): return next_data({"header": {"teams": [{"id": 1}], "status": status}, "content": {"matchFacts": {}}})
live = {"started": True, "scoreStr": "1 - 0", "liveTime": {"short": "50"}}
d = daemon(lambda url, h: page(live))
req = {"op": "fetch-detail", "matchId": "9"}
d._dispatch(req); d._dispatch(req)
assert len(d._pool.calls) == 1
age(25)
d._pool.route = lambda url, h: page({"finished": True, "scoreStr": "2 - 0"})
assert d._dispatch(req)["bundle"]["details"]["finished"] is True
age(600)
d._dispatch(req)
assert len(d._pool.calls) == 2, "a finished match must not be refetched every poll"
d._pool.route = offline
assert d._dispatch({**req, "force": True})["bundle"]["details"]["finished"] is True
`)

py("a followed match in play takes its score from its own page", `
def match(mid, home, status): return {"id": mid, "home": {"id": home, "name": "H"}, "away": {"id": 99, "name": "A"}, "status": {"utcTime": iso(-1), **status}, "pageUrl": f"/matches/h-vs-a/same#{mid}"}
page_status = {"started": True, "scoreStr": "2 - 0", "liveTime": {"short": "61"}}
def route(url, headers):
    if "/leagues/" in url:
        return next_data({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [match(1, 10, {}), match(2, 20, {"started": True, "scoreStr": "0 - 0"})]}})
    if "/teams/" in url: return next_data({"fixtures": {"allFixtures": {"fixtures": [match(1, 10, {})]}}})
    return next_data({"header": {"teams": [{"id": 10}], "status": {"utcTime": iso(-1), **page_status}}, "content": {}})
d = daemon(route)
def by_id(**kw): return {m["id"]: m for m in fetch(d, "football", leagueIds=["47"], teamIds=["10"], **kw)["matches"]}
got = by_id()
assert (got["1"]["status"], got["1"]["scoreText"], got["1"]["liveTime"]) == ("live", "2\\u20130", "61"), got["1"]
assert not any(u.endswith("/match/2") for u in d._pool.calls), "a match nobody follows is only polled while visible"
by_id(visible=True)
assert any(u.endswith("/match/2") for u in d._pool.calls)
# Finished on its page, still "upcoming" on the cached league page: stays finished, no more requests.
page_status = {"finished": True, "scoreStr": "3 - 0"}
age(21)
assert by_id()["1"]["status"] == "finished"
before = sum("/match/1" in u for u in d._pool.calls)
age(300)
assert by_id()["1"]["scoreText"] == "3\\u20130" and sum("/match/1" in u for u in d._pool.calls) == before
`)

py("league form is read next to the table and F1 rows carry their constructor", `
from worker.providers import f1, fotmob
row = {"id": 10, "name": "A", "played": 1, "pts": 3}
props = {"table": [{"data": {"table": {"all": [row]}}, "teamForm": {"10": [{"resultString": "W"}, {"resultString": "L"}]}}]}
assert fotmob.parse_standings(props)[0]["form"], fotmob.parse_standings(props)
assert f1._driver_code("Hülkenberg") == "HUL"
tower = {"isLive": True, "runningOrder": [{"code": "HUL", "constructorId": "", "constructorName": ""}, {"code": "XXX", "constructorId": "", "constructorName": ""}]}
rows = f1.with_constructors(tower, [{"abbr": "HUL", "teamId": "audi", "teamName": "Audi"}])["runningOrder"]
assert [r["constructorId"] for r in rows] == ["audi", ""], rows
assert tower["runningOrder"][0]["constructorId"] == "", "the cached tower is not modified"
`)

py("a live score that stopped refreshing is dated, whichever part of the round failed", `
today = datetime.now(timezone.utc).strftime("%Y%m%d")
def slate(url, headers):
    live = "scoreboard" in url and "dates=" + today in url
    return ok(espn(url, state="in", score="2") if live else espn(url))
d = daemon(slate)
first = fetch(d, "nba")
assert not any("asOf" in m for m in first["matches"])
age(20)
def today_down(url, headers):
    if "dates=" + today in url: raise OSError("down")
    return slate(url, headers)
d._pool.route = today_down
r = fetch(d, "nba", force=True)
live = [m for m in r["matches"] if m["status"] == "live"]
assert "matches" in r["failed"] and abs(live[0]["asOf"] - first["updatedAt"]) < 5, (r["failed"], live)
assert not any("asOf" in m for m in r["matches"] if m["status"] != "live")

league = {"id": 1, "home": {"id": 10, "name": "H"}, "away": {"id": 99, "name": "A"}, "status": {"utcTime": iso(-1), "started": True, "scoreStr": "0 - 0"}, "pageUrl": "/matches/x/1#1"}
def route(url, headers):
    if "/leagues/" in url: return hour_old({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [league]}})
    if "/teams/" in url: return hour_old({"fixtures": {"allFixtures": {"fixtures": [league]}}})
    if down[0]: raise OSError("match page down")
    return next_data({"header": {"teams": [{"id": 10}], "status": {"utcTime": iso(-1), "started": True, "scoreStr": "2 - 0"}}, "content": {}})
down = [True]
d = daemon(route)
kw = dict(leagueIds=["47"], teamIds=["10"])
assert fetch(d, "football", **kw)["failed"] == ["matches"], "the match page is part of the round"
down[0] = False; age(61)
seen = fetch(d, "football", **kw)
assert seen["failed"] == [] and "asOf" not in seen["matches"][0] and seen["matches"][0]["scoreText"] == "2\\u20130"
down[0] = True; age(61)
r = fetch(d, "football", **kw)
assert r["failed"] == ["matches"] and r["failedLeagues"] == [] and abs(r["matches"][0]["asOf"] - seen["updatedAt"]) < 5, r
`)

py("a copy held by the provider's edge is asked again only once it can change, and is shown with its real age", `
from worker.resources import edge_copy
assert edge_copy({"cache-control": "public, max-age=600, s-maxage=600", "age": "141"}) == (141.0, 459.0)
assert edge_copy({"cache-control": "s-maxage=600", "age": "659"}) == (659.0, 0.0), "expired: the next copy may be there already"
assert edge_copy({"cache-control": "s-maxage=99999999"}) == (0.0, 600.0) and edge_copy({"cache-control": "max-age=4", "age": "x"}) == (0.0, 0.0)
league = {"id": 1, "home": {"id": 10, "name": "H"}, "away": {"id": 99, "name": "A"}, "status": {"utcTime": iso(-1), "started": True, "scoreStr": "0 - 0"}, "pageUrl": "/matches/x/1#1"}
copy = {"age": 141, "score": "1 - 0"}
def route(url, headers):
    if "/leagues/" in url: return hour_old({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [league]}})
    status, _, raw = next_data({"header": {"teams": [{"id": 10}], "status": {"utcTime": iso(-1), "started": True, "scoreStr": copy["score"]}}, "content": {}})
    return status, {"cache-control": "public, max-age=600, s-maxage=600", "age": str(copy["age"])}, raw
d = daemon(route)
kw = dict(leagueIds=["47"], visible=True)
def asked(): return sum("/match/" in u for u in d._pool.calls)
assert abs(time.time() - fetch(d, "football", **kw)["updatedAt"] - 141) < 5, "the score is as old as the copy"
for _ in range(7):
    age(60); fetch(d, "football", force=True, **kw)
assert asked() == 1, asked()
copy.update(age=1, score="2 - 0"); age(45)
r = fetch(d, "football", **kw)
assert asked() == 2 and r["matches"][0]["homeScore"] == 2 and time.time() - r["updatedAt"] < 6, r["matches"]
`)

py("live football scores come from the fastest source that knows the match", `
from worker.providers.football_scores import find_match, _parse
ko = iso(-1)
def event(home, away, score, state="in", clock="62'", when=ko, name="STATUS_SECOND_HALF"):
    side = lambda where, team, goals: {"homeAway": where, "score": goals, "team": {"displayName": team, "abbreviation": team[:3].upper()}}
    return {"id": "9", "date": when[:16] + "Z", "status": {"type": {"state": state, "name": name, "shortDetail": clock}}, "competitions": [{"competitors": [side("home", home, score[0]), side("away", away, score[1])]}]}
def rows(*events): return _parse(json.dumps({"events": events}).encode())
def score_of(match, board):
    row = find_match(match, board); return row and row["live"]
def ours(home, away, when=ko): return {"time": when, "home": {"name": home, "shortName": home}, "away": {"name": away, "shortName": away}}
board = rows(event("FC Porto", "C.D. Nacional", "21"), event("Manchester City", "Leeds United", "10"), event("Maritimo", "Braga", "00"))
assert score_of(ours("FC Porto", "Nacional"), board)["scoreText"] == "2\u20131"
assert score_of(ours("Marítimo", "SC Braga"), board)["scoreText"] == "0\u20130" and score_of(ours("Man City", "Leeds"), board)["homeScore"] == 1
assert score_of(ours("Nacional", "FC Porto"), board) is None, "home and away are not interchangeable"
assert score_of(ours("FC Porto", "Benfica"), board) is None and score_of(ours("Bristol City", "Newcastle United"), board) is None, "common words do not make a match"
lone = rows(event("Manchester City", "Leeds United", "10"), event("Arsenal Women", "Chelsea Women", "30"), event("Sporting CP", "Vitória SC", "11"))
assert score_of(ours("Manchester United", "Newcastle United"), lone) is None, "one shared word is not the other team"
assert score_of(ours("Arsenal", "Chelsea"), lone) is None and score_of(ours("Arsenal (W)", "Chelsea (W)"), lone)["homeScore"] == 3
womens = event("Arsenal", "Chelsea", "40"); womens["season"] = {"slug": "2026-27-english-womens-super-league"}
assert score_of(ours("Arsenal", "Chelsea"), rows(womens)) is None and score_of(ours("Arsenal (W)", "Chelsea (W)"), rows(womens))["homeScore"] == 4
assert score_of(ours("Sporting CP", "Vitória de Guimarães"), lone)["scoreText"] == "1\u20131", "a name made of common words"
assert score_of(ours("FC Porto", "Nacional", iso(3)), board) is None, "another meeting of the same teams"
assert score_of(ours("FC Porto", "Nacional"), board + board) is None, "in doubt, no score"
clock = lambda text, **kw: rows(event("A1x", "B1x", "11", clock=text, **kw))[0]["live"]
assert clock("45'+2'")["liveTime"] == "45+2\u2019" and clock("HT")["liveTime"] == "HT"
assert clock("FT-Pens", state="post", name="STATUS_FINAL_PEN")["statusReason"] == "Pen"
assert clock("Abandoned", state="post", name="STATUS_ABANDONED")["status"] == "cancelled"

league = {"id": 1, "home": {"id": 10, "name": "Marítimo"}, "away": {"id": 99, "name": "SC Braga"}, "status": {"utcTime": ko}, "pageUrl": "/matches/x/1#1"}
feed = {"events": [event("Maritimo", "Braga", "20")], "down": False}; league_age = {}; match_age = {"age": "300"}
def route(url, headers):
    if "/leagues/" in url:
        status, _, raw = next_data({"details": {"id": 61, "name": "L"}, "fixtures": {"allMatches": [league]}})
        return status, {"cache-control": "s-maxage=3600", **league_age}, raw
    if "espn" in url:
        if feed["down"]: raise OSError("espn down")
        return ok({"events": feed["events"]})
    status, _, raw = next_data({"header": {"teams": [{"id": 10}], "status": {"utcTime": ko, "started": True, "scoreStr": "1 - 0"}}, "content": {}})
    return status, {"cache-control": "s-maxage=600", **match_age}, raw
def pages(d): return sum("/match/" in u for u in d._pool.calls)
def score(d, **kw):
    r = fetch(d, "football", leagueIds=["61"], **{"visible": True, **kw}); return r, r["matches"][0]
d = daemon(route)
r, m = score(d)
assert (m["status"], m["scoreText"], m["liveTime"], pages(d)) == ("live", "2\u20130", "62\u2019", 0), m
assert "asOf" not in m and time.time() - r["updatedAt"] < 5 and m["id"] == "1" and m["home"]["name"] == "Marítimo"
# ESPN fails: the page is older than its last answer, so the newer score stays, then the page takes over.
feed["down"] = True; age(61)
r, m = score(d)
assert m["scoreText"] == "2\u20130" and pages(d) == 1 and 55 < time.time() - m["asOf"] < 70, m
# ESPN does not know the match, or lists it without following it: its FotMob page is used.
feed["down"] = False
for events in ([], [event("Maritimo", "Braga", "00", state="pre", clock="Scheduled")]):
    feed["events"] = events; age(61)
    d = daemon(route); r, m = score(d)
    assert (m["scoreText"], pages(d)) == ("1\u20130", 1) and 295 < time.time() - r["updatedAt"] < 310, m
# With the panel closed, a score nobody follows (the bar may show it) keeps moving and asks for no match page.
feed["events"] = [event("Maritimo", "Braga", "20")]; age(61)
d = daemon(route); score(d); feed["events"] = [event("Maritimo", "Braga", "30")]; age(61)
r, m = score(d, visible=False)
assert (m["scoreText"], pages(d)) == ("3\u20130", 0) and time.time() - r["updatedAt"] < 5, m
# ESPN does not know it and the league page is older: the match page already read still counts, with its age.
league["status"] = {"utcTime": ko, "started": True, "scoreStr": "0 - 0"}; feed["events"] = []; league_age["age"] = "3000"; age(4000)
d = daemon(route); assert score(d)[1]["scoreText"] == "1\u20130" and pages(d) == 1
r, m = score(d, visible=False)
assert (m["scoreText"], pages(d)) == ("1\u20130", 1) and 295 < time.time() - r["updatedAt"] < 310, m
# Once the league page is the newer one, it wins, with its own age.
league["status"]["scoreStr"] = "1 - 1"; league_age["age"] = "10"; age(4000)
r, m = score(d, visible=False)
assert (m["scoreText"], pages(d)) == ("1\u20131", 1) and 5 < time.time() - r["updatedAt"] < 20, m
# ESPN can take minutes to add a goal a recent match page already has; an older page may show one since disallowed.
feed["events"] = [event("Maritimo", "Braga", "00")]; league_age["age"] = "3000"
for page_age, shown in (("100", "1\u20130"), ("300", "0\u20130")):
    age(4000); match_age["age"] = page_age; d = daemon(route); d._dispatch({"op": "fetch-detail", "matchId": "1"})
    r, m = score(d)
    assert m["scoreText"] == shown and (time.time() - r["updatedAt"] > 95) == (shown[0] == "1"), (page_age, m)
league_age["age"] = "10"
# Read seconds after ESPN's board, the league page does not win.
feed["events"] = [event("Maritimo", "Braga", "21")]; age(4000); d = daemon(route); score(d)
d._resources.peek("https://www.fotmob.com/leagues/61/overview").as_of = time.time() + 15
assert score(d)[1]["scoreText"] == "2\u20131"
feed["events"] = [event("Maritimo", "Braga", "21", state="post", clock="FT", name="STATUS_FULL_TIME")]; age(61)
r, m = score(daemon(route), teamIds=["10"], visible=False)
assert (m["status"], m["scoreText"], m["statusReason"]) == ("finished", "2\u20131", "FT"), m
`)

py("live match details take ESPN's newer parts and keep what only FotMob has", `
ko = iso(-1)
def side(where, team, tid, goals, **kw): return {"homeAway": where, "score": str(goals), "id": tid, "team": {"id": tid, "displayName": team}, **kw}
def play(kind, clock, team, *names, goal=False, **kw): return {"type": {"type": kind}, "clock": {"displayValue": clock}, "scoringPlay": goal, "shootout": False, "team": {"id": team}, "participants": [{"athlete": {"displayName": n}} for n in names], **kw}
def stats(*pairs): return [{"name": n, "displayValue": v} for n, v in pairs]
def squad(where, scorer): return {"homeAway": where, "formation": "4-4-2", "roster": [{"starter": n < 12, "jersey": str(n), "formationPlace": str(n), "athlete": {"displayName": f"P{n}"}, "stats": [{"name": "totalGoals", "value": float(n == scorer)}]} for n in range(14, 0, -1)]}
plays = [play("kickoff", "", ""), play("goal---header", "12'", "h", "Ana", "Rui", goal=True), play("own-goal", "45'+2'", "a", "Zé", goal=True),
    play("penalty---scored", "60'", "h", "Eva", goal=True), play("yellow-card", "61'", "h", "Eva"), play("red-card", "62'", "a", "Gil"), play("penalty---missed", "70'", "a", "Ivo"), {**play("penalty---scored", "120'", "h", "Eva", goal=True), "shootout": True}]
feed = {"state": "in", "score": (2, 1), "plays": plays, "down": False, "share": ("55.5", "44.5")}
page = {"status": {"utcTime": ko, "started": True, "scoreStr": "1 - 0"}, "xi": True, "age": "300"}
def route(url, headers):
    if "/match/" in url:
        starters = [{"name": "Eva Real", "shirtNumber": "9", "performance": {"rating": 8.1}}]
        content = {"momentum": {"main": {"data": [{"minute": 1, "value": 5}]}}, "matchFacts": {"events": [{"type": "Goal", "time": 12, "nameStr": "Ana", "isHome": True}]},
            "stats": {"Periods": {"All": {"stats": [{"stats": [{"key": "BallPossesion", "stats": [50, 50]}, {"key": "expected_goals", "stats": ["0.9", "0.1"]}, {"key": "ShotsOnTarget", "stats": [1, 0]}]}]}}}}
        if page["xi"]: content["lineup"] = {"lineupType": page.get("guess"), "homeTeam": {"formation": "4-3-3", "starters": starters}, "awayTeam": {"formation": "4-3-3", "starters": starters}}
        status, _, raw = next_data({"header": {"teams": [{"id": 1, "name": "Marítimo"}, {"id": 2, "name": "SC Braga"}], "status": page["status"]}, "content": content})
        return status, {"cache-control": "s-maxage=600", "age": page["age"]}, raw
    if feed["down"]: raise OSError("espn down")
    home, away = side("home", "Maritimo", "h", feed["score"][0]), side("away", "Braga", "a", feed["score"][1])
    comp = {"date": ko, "status": {"type": {"state": feed["state"]}}, "competitors": [home, away]}
    if "/scoreboard" in url: return ok({"events": [{"id": "77", "date": ko, "status": comp["status"], "competitions": [comp]}]})
    assert url.endswith("summary?event=77"), url
    return ok({"header": {"competitions": [comp]}, "keyEvents": feed["plays"], "rosters": [squad("home", 9), squad("away", 0)],
        "boxscore": {"teams": [side("home", "", "h", 0, statistics=stats(("possessionPct", feed["share"][0]), ("shotsOnTarget", "6"))), side("away", "", "a", 0, statistics=stats(("possessionPct", feed["share"][1]), ("shotsOnTarget", "3")))]}})
def detail(d, **kw): return d._dispatch({"op": "fetch-detail", "matchId": "5", **kw})
d = daemon(route); r = detail(d); b = r["bundle"]
assert [(g["minute"], g["minuteNum"], g["player"], g["assist"], g["isHome"]) for g in b["events"]["goals"]] == [("12'", 12, "Ana", "Rui", True), ("45+2'", 45, "Zé (OG)", "", False), ("60'", 60, "Eva (P)", "", True)], b["events"]
assert [(c["minute"], c["player"], c["isHome"]) for c in b["events"]["redCards"]] == [("62'", "Gil", False)]
assert b["stats"]["all"]["possession"] == [56, 44] and b["stats"]["all"]["shotsOnTarget"] == [6, 3] and b["stats"]["all"]["xG"] == ["0.9", "0.1"], b["stats"]
eva = b["lineup"]["home"]["players"][0]
assert (eva["name"], eva["rating"], eva["goals"], b["lineup"]["home"]["formation"], len(b["momentum"])) == ("Eva Real", "8.1", 1, "4-3-3", 1), b["lineup"]
assert r["stale"] is False and detail(d, rev=r["rev"]).get("unchanged") is True
age(30); n = len(d._pool.calls); detail(d, rev=r["rev"])
assert not any("/match/" in u for u in d._pool.calls[n:]) and any("summary" in u for u in d._pool.calls[n:]), "only the fast feed is asked again"
# ESPN fails: its last answer is still newer than the page.
feed["down"] = True; age(61); r = detail(d)
assert r["stale"] is True and len(r["bundle"]["events"]["goals"]) == 3
# Where ESPN collects no statistics it lists zeros for all of them.
feed.update(down=False, share=("0", "0")); age(30)
assert detail(d)["bundle"]["stats"]["shotsOnTarget"] == [1, 0]
# A score without all its plays never hides a goal, and FotMob's missing eleven is filled in.
age(700); feed.update(share=("55.5", "44.5"), plays=plays[:2]); page["xi"] = False
b = detail(daemon(route))["bundle"]
assert [g["player"] for g in b["events"]["goals"]] == ["Ana"] and b["events"]["goals"][0]["assist"] == "", b["events"]
assert [p["shirt"] for p in b["lineup"]["away"]["players"]] == [str(n) for n in range(1, 12)], b["lineup"]
# A goal only a recent page has stays; one ESPN dropped minutes later goes. ESPN's red card counts meanwhile.
feed.update(score=(0, 0), plays=[plays[0], plays[5]])
for page["age"], left in (("100", 1), ("300", 0)):
    age(700); b = detail(daemon(route))["bundle"]; assert (len(b["events"]["goals"]), len(b["events"]["redCards"])) == (left, 1), b["events"]
age(700); page["age"] = "100"; d = daemon(route); r = detail(d); age(200)
assert detail(d, rev=r["rev"])["bundle"]["events"]["goals"] == [], "the panel is told even if neither source changed"
page["age"] = "300"
# FotMob's guess is not a lineup: the announced one replaces it.
page.update(xi=True, guess="predicted"); age(700)
assert detail(daemon(route))["bundle"]["lineup"]["home"]["formation"] == "4-4-2"
page.update(xi=False, guess="")
# Before kickoff ESPN's numbers are season averages, and only the elevens count.
feed["state"] = "pre"; age(700)
b = detail(daemon(route))["bundle"]
assert b["stats"]["possession"] == [50, 50] and len(b["events"]["goals"]) == 1 and b["lineup"], b
# A restart remembers how old the copy was.
d = daemon(route); detail(d); url = "https://www.fotmob.com/match/5"
assert 295 < time.time() - daemon(route)._resources.peek(url).as_of < 310
from worker.providers.fotmob import parse_match_detail_bundle
assert parse_match_detail_bundle(next_data({"content": {"matchFacts": {"events": [{"type": "Goal", "time": 28, "nameStr": "<TBD>"}]}}})[2])["events"]["goals"][0]["player"] == "Player"
# Once FotMob's page has the final result it is used as it is.
age(700); page["status"] = {"utcTime": ko, "finished": True, "scoreStr": "2 - 1"}
d = daemon(route); b = detail(d)["bundle"]
assert b["details"]["finished"] is True and b["stats"]["possession"] == [50, 50] and not any("espn" in u for u in d._pool.calls)
`)

py("two meetings of the same teams never share a page", `
def match(mid, status): return {"id": mid, "home": {"id": 10, "name": "H"}, "away": {"id": 99, "name": "A"}, "status": status, "pageUrl": f"/matches/h-vs-a/same#{mid}"}
first, second = {"utcTime": iso(-2000), "finished": True, "scoreStr": "1 - 1"}, {"utcTime": iso(-1), "started": True, "scoreStr": "0 - 2"}
def route(url, headers):
    if "/leagues/" in url: return next_data({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [match(1, first), match(2, {"utcTime": iso(-1)})]}})
    return next_data({"header": {"teams": [], "status": first if url.endswith("/match/1") else second}, "content": {}})
d = daemon(route)
old = d._dispatch({"op": "fetch-detail", "matchId": "1"})["bundle"]
new = d._dispatch({"op": "fetch-detail", "matchId": "2"})["bundle"]
assert old["details"]["finished"] is True and new["details"]["liveScore"] == "0 - 2"
got = {m["id"]: m for m in fetch(d, "football", leagueIds=["47"], visible=True)["matches"]}
assert got["1"]["scoreText"] == "1\\u20131" and (got["2"]["status"], got["2"]["awayScore"]) == ("live", 2), got
`)

py("a race keeps to its clock when the live feed has been down for long", `
start = iso(-1)
cal = {"MRData": {"RaceTable": {"Races": [{"season": "2026", "round": "1", "raceName": "Australian Grand Prix", "date": start[:10], "time": start[11:16] + ":00Z", "Circuit": {}}]}, "StandingsTable": {}}}
feed = {"events": [{"name": "Australian Grand Prix", "competitions": [{"status": {"type": {"state": "in"}}, "competitors": []}]}]}
d = daemon(lambda url, h: ok(feed if "espn" in url else [] if "openf1" in url else cal))
r = fetch(d, "f1"); assert r["f1Live"]["isLive"] and r["matches"][0]["status"] == "live"
def down(url, h):
    if "espn" in url: raise OSError("down")
    return ok([] if "openf1" in url else cal)
d._pool.route = down
age(1900)
r = fetch(d, "f1", force=True)
assert r["matches"][0]["status"] == "live" and r["f1Live"] == {}, "frozen lap and order still shown"
age(3 * 3600)
assert fetch(d, "f1", force=True)["matches"][0]["status"] == "finished", "a frozen feed must not keep the race live"
start = iso(0.2 + _offset[0] / 3600)
cal["MRData"]["RaceTable"]["Races"][0].update(date=start[:10], time=start[11:16] + ":00Z")
def session(state): return {"events": [{"name": "Australian Grand Prix", "competitions": [{"status": {"type": {"state": state}}, "competitors": [{"order": 1, "athlete": {"displayName": "A B", "abbreviation": "ABC"}}]}]}]}
d = daemon(lambda url, h: ok(session("post") if "espn" in url else [] if "openf1" in url else cal))
assert fetch(d, "f1", force=True)["f1Live"]["runningOrder"]
d._pool.route = down
age(1900)
r = fetch(d, "f1", force=True)
assert r["matches"][0]["status"] == "live" and r["f1Live"] == {}, "practice order shown as the race"
age(4 * 3600)
r = fetch(d, "f1", force=True)
assert r["matches"][0]["status"] == "finished" and r["f1Live"]["runningOrder"], "a finished session keeps its order through an outage"
`)

py("every followed match in play is polled, up to the six teams that can be followed", `
def match(i): return {"id": i, "home": {"id": i, "name": "H"}, "away": {"id": 90 + i, "name": "A"}, "status": {"utcTime": iso(-1), "started": True, "scoreStr": "0 - 0"}, "pageUrl": f"/matches/x/{i}"}
def route(url, headers):
    if "/leagues/" in url: return next_data({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [match(i) for i in range(1, 10)]}})
    if "/teams/" in url: return next_data({"fixtures": {"allFixtures": {"fixtures": []}}})
    return next_data({"header": {"teams": [], "status": {"utcTime": iso(-1), "started": True, "scoreStr": "1 - 0"}}, "content": {}})
d = daemon(route)
r = fetch(d, "football", leagueIds=["47"], teamIds=[str(i) for i in range(1, 7)], visible=True)
assert [m["homeScore"] for m in sorted(r["matches"], key=lambda m: int(m["id"]))] == [1] * 6 + [0] * 3
`)

py("a damaged cache row is fetched again", `
d2 = daemon(lambda url, h: ok(espn(url)))
d2._cache.get_resource = lambda url: ("{bad", "", time.time())
assert len(fetch(d2, "nba")["matches"]) == 5
`)

py("a schedule is fetched again at kickoff and not before", `
start = iso(1)
from worker.resources import ResourceCache, schedule_ttl
pool = FakePool(lambda url, h: ok({"time": start}))
cache = ResourceCache(pool)
def get(): return cache.get("https://site.api.espn.com/x", json.loads, ttl=lambda m, now: schedule_ttl([{"status": "upcoming", **m}], now, 7200.0), floor=15.0)
get()
for _ in range(11): age(300); get()
assert len(pool.calls) == 1, len(pool.calls)
age(240); get()
assert len(pool.calls) == 2
`)

py("an F1 error object keeps the season that was known", `
from worker.providers import f1
cal = {"MRData": {"RaceTable": {"Races": [{"season": "2026", "round": "1", "raceName": "Australian Grand Prix", "date": "2026-03-07", "Circuit": {}}]}, "StandingsTable": {"StandingsLists": [{"DriverStandings": [{"position": "1", "points": "9", "wins": "1", "Driver": {"driverId": "x"}, "Constructors": []}]}]}}}
def good(url, h): return ok({"events": []} if "espn" in url else [] if "openf1" in url else cal)
d = daemon(good)
assert len(fetch(d, "f1")["matches"]) == 1
age(30)
d._pool.route = lambda url, h: ok({"detail": "throttled"})
r = fetch(d, "f1", force=True)
assert len(r["matches"]) == 1 and r["standings"]["Drivers"] and r["stale"] is True and set(r["failed"]) == {"matches", "standings", "stints"}, r["failed"]
`)

py("redirects and slow headers share one deadline", `
import socket
def hop(url, headers): time.sleep(0.25); return 302, {"location": "/again"}, b""
seen = []
class P(FakePool):
    def _single_hop(self, parsed, *, max_bytes, timeout, headers):
        seen.append(timeout); return super()._single_hop(parsed, max_bytes=max_bytes, timeout=timeout, headers=headers)
try: P(hop).get("https://www.fotmob.com/", allowed_hosts=security.DATA_HOSTS, max_bytes=10, timeout=0.6)
except TimeoutError: pass
else: raise AssertionError("no deadline")
assert seen == sorted(seen, reverse=True) and seen[1] < 0.4, seen
a, b = socket.socketpair()
def trickle():
    b.recv(4096); b.sendall(b"HTTP/1.1 200 OK\\r\\n")
    try:
        while True: b.sendall(b"X: 1\\r\\n"); time.sleep(0.1)
    except OSError: pass
threading.Thread(target=trickle, daemon=True).start()
class Conn(http.client.HTTPConnection):
    def connect(self): self.sock = a
http.client.HTTPSConnection = lambda *x, **k: Conn("www.fotmob.com")
start = time.time()
try: KeepAliveHTTPSPool().get("https://www.fotmob.com/", allowed_hosts=security.DATA_HOSTS, max_bytes=10, timeout=0.5)
except OSError: pass
else: raise AssertionError("no deadline")
assert time.time() - start < 1.5
`)

test("SIGTERM ends the worker promptly while a request hangs", async () => {
  const dir = mkdtempSync(join(tmpdir(), "omasports-worker-sig-"))
  try {
    cpSync(join(root, "worker"), join(dir, "worker"), { recursive: true })
    const home = join(dir, "home")
    mkdirSync(home, { mode: 0o700 })
    const security = join(dir, "worker", "security.py")
    writeFileSync(security, readFileSync(security, "utf8").replace("path = os.path.abspath(entry.pw_dir)", `path = ${JSON.stringify(home)}`))
    // Every fetch hangs for longer than the test allows.
    const pool = join(dir, "worker", "http_pool.py")
    writeFileSync(pool, `${readFileSync(pool, "utf8")}\nimport time\ndef _hang(self, *a, **k):\n    time.sleep(30)\nKeepAliveHTTPSPool._single_hop = _hang\n`)
    const child = spawn("/usr/bin/python3", ["-I", "-S", join(dir, "worker", "omasports_worker.py")], { stdio: ["pipe", "pipe", "inherit"], env: {} })
    await new Promise(resolve => child.stdout.once("data", resolve))
    child.stdin.write('{"id":1,"op":"fetch-sport","sport":"nba"}\n')
    await new Promise(resolve => setTimeout(resolve, 500))
    const started = Date.now()
    const exited = new Promise(resolve => child.once("exit", resolve))
    child.kill("SIGTERM")
    const code = await Promise.race([exited, new Promise(resolve => setTimeout(() => resolve("timeout"), 4000))])
    child.kill("SIGKILL")
    assert.equal(code, 0)
    assert.ok(Date.now() - started < 1500, `took ${Date.now() - started} ms`)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
