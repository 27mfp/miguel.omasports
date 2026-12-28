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
    if "/leagues/" in url: return next_data({"details": {"id": 47, "name": "L"}, "fixtures": {"allMatches": [league]}})
    if "/teams/" in url: return next_data({"fixtures": {"allFixtures": {"fixtures": [league]}}})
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
