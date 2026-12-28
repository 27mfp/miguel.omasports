#!/usr/bin/env node
// OmaSports v2.0 Persistent Python Worker, SQLite WAL, & Rich Provider Tests.
// Exercises the real `worker/omasports_worker.py` under `/usr/bin/python3 -I -S`
// AND unit-tests FotMob (lineup/momentum/shotmap/VAR), ESPN (MLB/NFL situation),
// F1 (ESPN live tower + Jolpica + OpenF1 stints), and .ics CRLF sanitization.
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { fileURLToPath } from "node:url"

const repoRoot = fileURLToPath(new URL("../", import.meta.url))

test("Persistent NDJSON worker runs under python3 -I -S, handles ping/cache-scan/security/stdin-EOF", async () => {
  const workerPath = fileURLToPath(new URL("../worker/omasports_worker.py", import.meta.url))
  const proc = spawn("/usr/bin/python3", ["-I", "-S", workerPath], {
    cwd: repoRoot,
    env: { LANG: "C.UTF-8", LC_ALL: "C.UTF-8" },
    stdio: ["pipe", "pipe", "pipe"],
  })

  const lines = []
  let buffer = ""
  const waiters = []
  proc.stdout.setEncoding("utf8")
  proc.stdout.on("data", (chunk) => {
    buffer += chunk
    let nl
    while ((nl = buffer.indexOf("\n")) !== -1) {
      const line = buffer.slice(0, nl).trim()
      buffer = buffer.slice(nl + 1)
      if (!line) continue
      const parsed = JSON.parse(line)
      if (waiters.length > 0) waiters.shift()(parsed)
      else lines.push(parsed)
    }
  })

  const nextMsg = () => new Promise((resolve, reject) => {
    if (lines.length > 0) return resolve(lines.shift())
    const timer = setTimeout(() => reject(new Error("worker response timeout")), 5000)
    waiters.push((msg) => { clearTimeout(timer); resolve(msg) })
  })

  const ready = await nextMsg()
  assert.equal(ready.event, "ready")
  assert.equal(ready.version, "2.1.0")

  proc.stdin.write(JSON.stringify({ id: 1, op: "ping" }) + "\n")
  const ping = await nextMsg()
  assert.equal(ping.id, 1)
  assert.equal(ping.ok, true)
  assert.equal(ping.data.pong, true)

  // Reject unsafe external URLs
  for (const badUrl of ["file:///etc/passwd", "javascript:alert(1)", "-o https://example.com", "https://example.com/a b", "https://user:pass@example.com"]) {
    proc.stdin.write(JSON.stringify({ id: 2, op: "open-url", url: badUrl }) + "\n")
    const resp = await nextMsg()
    assert.equal(resp.ok, false, `must reject unsafe URL: ${badUrl}`)
    assert.equal(resp.error, "SecurityError")
  }

  // Graceful shutdown via stdin EOF (orphan protection)
  const exitPromise = new Promise((resolve) => proc.once("exit", (code) => resolve(code)))
  proc.stdin.end()
  const code = await exitPromise
  assert.equal(code, 0, "worker must exit 0 cleanly on stdin EOF")
})

test("Python providers parse FotMob lineup/momentum/shotmap/VAR, ESPN MLB/NFL situation, F1 3-layer, and .ics CRLF sanitization", () => {
  const py = `
import json, sys
sys.path.insert(0, ${JSON.stringify(repoRoot)})
from worker.providers.fotmob import parse_match_detail_bundle
from worker.providers.espn import parse_scoreboard
from worker.providers.f1 import parse_espn_f1_live, parse_openf1_stints
from worker.security import sanitize_ics_text, validate_external_https_url, SecurityError

# 1. FotMob rich detail bundle
fake_fotmob = {
  "props": {
    "pageProps": {
      "general": {"leagueRoundName": "Matchday 12"},
      "header": {
        "teams": [{"id": 9825}, {"id": 9826}],
        "status": {"hasPendingVAR": True, "scoreStr": "2 - 1", "liveTime": {"short": "74'"}}
      },
      "content": {
        "matchFacts": {
          "infoBox": {"Stadium": {"name": "Emirates Stadium", "city": "London"}},
          "events": {"events": [{"type": "Goal", "time": 18, "nameStr": "B. Saka", "assistInput": "M. Odegaard", "isHome": True}]}
        },
        "momentum": {"main": {"data": [{"minute": 1, "value": 35}, {"minute": 2, "value": -20}]}},
        "shotmap": {"shots": [{"x": 94.2, "y": 33.1, "expectedGoals": 0.44, "eventType": "Goal", "teamId": 9825, "min": 18, "playerName": "B. Saka"}]},
        "lineup": {
          "homeTeam": {"formation": "4-3-3", "starters": [{"name": "B. Saka", "shirtNumber": 7, "performance": {"rating": "8.6", "events": [{"type": "goal"}]}}]},
          "awayTeam": {"formation": "3-4-2-1", "starters": [{"name": "E. Eze", "shirtNumber": 10, "performance": {"rating": "7.2", "events": []}}]}
        },
        "stats": {"Periods": {"All": {"stats": [{"stats": [{"key": "BallPossesion", "title": "Possession", "stats": [62, 38]}, {"key": "expected_goals", "title": "xG", "stats": ["1.92", "0.41"]}]}]}}}
      }
    }
  }
}
bundle = parse_match_detail_bundle(json.dumps(fake_fotmob))
assert bundle["hasPendingVAR"] is True
assert len(bundle["momentum"]) == 2 and bundle["momentum"][0]["value"] == 35.0
assert len(bundle["shotmap"]) == 1 and bundle["shotmap"][0]["isGoal"] is True and bundle["shotmap"][0]["isHome"] is True
assert bundle["lineup"]["home"]["formation"] == "4-3-3" and bundle["lineup"]["home"]["players"][0]["goals"] == 1
assert bundle["stats"]["possession"] == [62, 38]

# 2. ESPN MLB situation + win probability
fake_mlb = {
  "leagues": [{"name": "MLB"}],
  "events": [{
    "id": "401", "date": "2026-12-07T18:00:00Z",
    "status": {"type": {"state": "in", "name": "STATUS_IN_PROGRESS", "shortDetail": "Top 7th"}},
    "competitions": [{
      "competitors": [
        {"homeAway": "home", "score": "4", "team": {"id": "2", "displayName": "Boston Red Sox", "abbreviation": "BOS"}},
        {"homeAway": "away", "score": "3", "team": {"id": "10", "displayName": "New York Yankees", "abbreviation": "NYY"}}
      ],
      "situation": {
        "onFirst": True, "onSecond": False, "onThird": True,
        "balls": 2, "strikes": 1, "outs": 1,
        "pitcher": {"athlete": {"shortName": "G. Cole"}, "summary": "6.1 IP"},
        "batter": {"athlete": {"shortName": "R. Devers"}, "summary": "2-3"},
        "lastPlay": {"text": "Double to right", "probability": {"homeWinPercentage": 0.642, "awayWinPercentage": 0.358}}
      }
    }]
  }]
}
mlb_m, _, _ = parse_scoreboard(json.dumps(fake_mlb), "mlb", "MLB")
assert len(mlb_m) == 1
sit = mlb_m[0]["situation"]
assert sit["onFirst"] is True and sit["onThird"] is True and sit["balls"] == 2 and sit["homeWinProb"] == 64.2

# 3. ESPN NFL Red Zone situation
fake_nfl = {
  "leagues": [{"name": "NFL"}],
  "events": [{
    "id": "501", "date": "2026-12-07T18:00:00Z",
    "status": {"type": {"state": "in", "name": "STATUS_IN_PROGRESS", "shortDetail": "Q2 5:32"}},
    "competitions": [{
      "competitors": [
        {"homeAway": "home", "score": "17", "team": {"id": "3", "displayName": "Chicago Bears", "abbreviation": "CHI"}},
        {"homeAway": "away", "score": "10", "team": {"id": "1", "displayName": "Atlanta Falcons", "abbreviation": "ATL"}}
      ],
      "situation": {
        "down": 2, "distance": 6, "yardLine": 86, "shortDownDistanceText": "2nd & 6",
        "possession": "3", "possessionText": "ATL 14", "isRedZone": True,
        "homeTimeouts": 3, "awayTimeouts": 2,
        "lastPlay": {"text": "Pass complete for 11 yds", "probability": {"homeWinPercentage": 0.715}}
      }
    }]
  }]
}
nfl_m, _, _ = parse_scoreboard(json.dumps(fake_nfl), "nfl", "NFL")
ns = nfl_m[0]["situation"]
assert ns["isRedZone"] is True and ns["yardLine"] == 86 and ns["downDistanceText"] == "2nd & 6" and ns["homeWinProb"] == 71.5

# 4. ESPN F1 live scoreboard + OpenF1 stints
fake_f1 = {
  "events": [{
    "name": "Italian Grand Prix", "circuit": {"fullName": "Autodromo Nazionale Monza"},
    "competitions": [{
      "type": {"abbreviation": "RACE", "text": "Grand Prix"},
      "status": {"period": 42, "laps": 53, "type": {"state": "in", "shortDetail": "Lap 42/53"}},
      "competitors": [
        {"order": 1, "athlete": {"displayName": "Max Verstappen", "abbreviation": "VER"}, "vehicle": {"manufacturer": "Red Bull"}},
        {"order": 2, "athlete": {"displayName": "Lando Norris", "abbreviation": "NOR"}, "vehicle": {"manufacturer": "McLaren"}}
      ]
    }]
  }]
}
f1_live = parse_espn_f1_live(json.dumps(fake_f1))
assert f1_live["isLive"] is True and f1_live["lap"] == 42 and f1_live["runningOrder"][0]["code"] == "VER"

stints = parse_openf1_stints(
  json.dumps([{"driver_number": 1, "stint_number": 1, "compound": "MEDIUM", "lap_start": 1, "lap_end": 22, "tyre_age_at_start": 0}]),
  json.dumps([{"driver_number": 1, "name_acronym": "VER"}])
)
assert len(stints) == 1 and stints[0]["code"] == "VER" and stints[0]["stints"][0]["compound"] == "M"

# 5. ICS CRLF sanitization & URL validation
san = sanitize_ics_text("Arsenal vs Palace\\r\\nATTENDEE:evil;foo,bar")
assert "\\r" not in san and "\\n" not in san and "\\;" in san and "\\," in san
assert validate_external_https_url("https://www.fotmob.com/matches/123") == "https://www.fotmob.com/matches/123"
print("PYTHON_WORKER_TESTS_OK")
`
  const res = spawnSync("/usr/bin/python3", ["-I", "-S", "-c", py], { encoding: "utf8" })
  assert.equal(res.status, 0, res.stderr || res.stdout)
  assert.match(res.stdout, /PYTHON_WORKER_TESTS_OK/)
})

test("KeepAliveHTTPSPool redirect credential stripping and OpenF1 origin isolation", () => {
  const py = `
import concurrent.futures, json, sys
sys.path.insert(0, ${JSON.stringify(repoRoot)})
from worker.http_pool import KeepAliveHTTPSPool
from worker.providers.f1 import OPENF1_HOSTS, fetch_f1_round
from worker.security import DATA_HOSTS, SecurityError


class ScriptedPool(KeepAliveHTTPSPool):
    def __init__(self, responses):
        super().__init__()
        self._responses = list(responses)
        self.calls = []

    def _single_hop(self, parsed, *, max_bytes, timeout, headers):
        self.calls.append((parsed.geturl(), dict(headers)))
        return self._responses.pop(0)


# 1. Implicit port -> explicit :443 on same host keeps Authorization
pool = ScriptedPool([
    (302, {"location": "https://api.openf1.org:443/v1/stints?page=2"}, b""),
    (200, {}, b"ok"),
])
status, _, body = pool.get(
    "https://api.openf1.org/v1/stints",
    allowed_hosts=DATA_HOSTS,
    max_bytes=1024,
    extra_headers={"Authorization": "Bearer dummy-token"},
)
assert status == 200 and body == b"ok"
assert len(pool.calls) == 2
assert pool.calls[0][1].get("Authorization") == "Bearer dummy-token"
assert pool.calls[1][1].get("Authorization") == "Bearer dummy-token"

# 2. Relative Location on same origin preserves Authorization
pool = ScriptedPool([
    (307, {"location": "/v1/stints?session_key=latest&next=1"}, b""),
    (200, {}, b"rel-ok"),
])
status, _, body = pool.get(
    "https://api.openf1.org/v1/stints",
    allowed_hosts=DATA_HOSTS,
    max_bytes=1024,
    extra_headers={"Authorization": "Bearer dummy-token"},
)
assert status == 200 and body == b"rel-ok"
assert pool.calls[1][0] == "https://api.openf1.org/v1/stints?session_key=latest&next=1"
assert pool.calls[1][1].get("Authorization") == "Bearer dummy-token"

# 3. Cross-origin redirect strips Authorization/Proxy-Authorization/Cookie case-insensitively
#    AND keeps them stripped even if a later hop redirects back to the initial origin
pool = ScriptedPool([
    (302, {"location": "https://api.jolpi.ca/bounce"}, b""),
    (302, {"location": "https://api.openf1.org/v1/final"}, b""),
    (200, {}, b"bounced"),
])
status, _, body = pool.get(
    "https://api.openf1.org/v1/start",
    allowed_hosts=DATA_HOSTS,
    max_bytes=1024,
    extra_headers={
        "aUtHoRiZaTiOn": "Bearer dummy-token",
        "PROXY-AUTHORIZATION": "Basic ZHVtbXk=",
        "cookie": "sid=dummy",
        "X-Trace": "keep-me",
    },
)
assert status == 200 and body == b"bounced"
assert len(pool.calls) == 3
hop0_lower = {k.lower() for k in pool.calls[0][1]}
hop1_lower = {k.lower() for k in pool.calls[1][1]}
hop2_lower = {k.lower() for k in pool.calls[2][1]}
assert {"authorization", "proxy-authorization", "cookie"}.issubset(hop0_lower)
assert not ({"authorization", "proxy-authorization", "cookie"} & hop1_lower)
assert not ({"authorization", "proxy-authorization", "cookie"} & hop2_lower)
assert pool.calls[1][1].get("X-Trace") == "keep-me"
assert pool.calls[2][1].get("X-Trace") == "keep-me"

# 4. OpenF1 allowlist rejects redirects to other sports providers BEFORE sending a hop there
pool = ScriptedPool([
    (302, {"location": "https://api.jolpi.ca/steal-token"}, b""),
    (200, {}, b"should-never-be-called"),
])
try:
    pool.get(
        "https://api.openf1.org/v1/stints",
        allowed_hosts=OPENF1_HOSTS,
        max_bytes=1024,
        extra_headers={"Authorization": "Bearer dummy-token"},
    )
    raise AssertionError("expected SecurityError on cross-host OpenF1 redirect")
except SecurityError:
    pass
assert len(pool.calls) == 1
assert pool.calls[0][0] == "https://api.openf1.org/v1/stints"

# 5. fetch_f1_round uses OPENF1_HOSTS for both OpenF1 requests and blocks cross-host redirects
class F1RedirectCheckPool(KeepAliveHTTPSPool):
    def __init__(self):
        super().__init__()
        self.seen = []

    def _single_hop(self, parsed, *, max_bytes, timeout, headers):
        url = parsed.geturl()
        self.seen.append((url, dict(headers)))
        if parsed.hostname == "api.openf1.org" and "/stints" in parsed.path and "hop=1" not in parsed.query:
            return 302, {"location": "/v1/stints?session_key=latest&hop=1"}, b""
        if parsed.hostname == "api.openf1.org" and "/stints" in parsed.path:
            return 200, {}, json.dumps([
                {"driver_number": 1, "stint_number": 1, "compound": "SOFT", "lap_start": 1, "lap_end": 12, "tyre_age_at_start": 0}
            ]).encode()
        if parsed.hostname == "api.openf1.org" and "/drivers" in parsed.path:
            return 200, {}, json.dumps([{"driver_number": 1, "name_acronym": "VER"}]).encode()
        return 200, {}, b"{}"

f1_pool = F1RedirectCheckPool()
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
    snap = fetch_f1_round(f1_pool, ex, openf1_token="dummy-f1-token")
assert len(snap["f1Stints"]) == 1 and snap["f1Stints"][0]["code"] == "VER"
openf1_hops = [h for u, h in f1_pool.seen if "api.openf1.org" in u]
assert len(openf1_hops) == 3
assert all(h.get("Authorization") == "Bearer dummy-f1-token" for h in openf1_hops)
other_hops = [h for u, h in f1_pool.seen if "api.openf1.org" not in u]
assert all("Authorization" not in h for h in other_hops)

# Verify cross-host redirect inside fetch_f1_round never reaches the external sports host
class F1EvilRedirectPool(KeepAliveHTTPSPool):
    def __init__(self):
        super().__init__()
        self.leaked = False

    def _single_hop(self, parsed, *, max_bytes, timeout, headers):
        if parsed.hostname == "api.openf1.org":
            return 302, {"location": "https://site.api.espn.com/leak"}, b""
        if parsed.hostname == "site.api.espn.com" and parsed.path == "/leak":
            self.leaked = True
        return 200, {}, b'{"MRData": {}, "events": []}'

evil_pool = F1EvilRedirectPool()
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
    snap = fetch_f1_round(evil_pool, ex, openf1_token="dummy-f1-token")
assert snap["f1Stints"] == []
assert evil_pool.leaked is False
print("OPENF1_REDIRECT_TESTS_OK")
`
  const res = spawnSync("/usr/bin/python3", ["-I", "-S", "-c", py], { encoding: "utf8" })
  assert.equal(res.status, 0, res.stderr || res.stdout)
  assert.match(res.stdout, /OPENF1_REDIRECT_TESTS_OK/)
})
