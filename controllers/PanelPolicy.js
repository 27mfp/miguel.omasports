.pragma library

// Pure polling/status policy shared by Panel.qml. Keeping these decisions out
// of the declarative component makes them easy to reason about and test, and
// leaves Panel.qml responsible for signal wiring and QML state mutation.

function relativeAge(nowMs, lastUpdatedMs) {
  var mins = Math.floor(Math.max(0, Number(nowMs) - Number(lastUpdatedMs)) / 60000)
  if (mins < 1) return "just now"
  if (mins < 60) return mins + " min ago"
  var h = Math.floor(mins / 60)
  return h + "h" + (mins % 60 > 0 ? (mins % 60) + "m" : "") + " ago"
}

function statusLine(state) {
  var s = state || {}
  if (s.loading && !s.hasData) return "󰥔 Loading " + s.activeSportLabel + "…"
  if (s.loading) return "󰥔 Updating scores…"
  if (s.persistenceError) return s.persistenceError
  if (s.errorMessage) return s.errorMessage
  if (!s.hasData) {
    return s.fetchedOnce
      ? "Nothing scheduled in the next few days."
      : "Follow teams or leagues to track " + s.activeSportLabel + "."
  }
  var age = relativeAge(s.nowMs, s.lastUpdatedMs)
  if (s.fastPolling) return "● LIVE · updated " + age
  if (s.loadedFromCache) return "Cached · updated " + age
  return "Updated " + age
}

function hasLiveFollowedMatch(teamMatches) {
  var matches = teamMatches || []
  for (var i = 0; i < matches.length; i++) {
    if (matches[i] && matches[i].status === "live") return true
  }
  return false
}

function shouldFastPoll(monitoringAllowed, liveCount, followedLive) {
  if (followedLive) return true
  return !!monitoringAllowed && Number(liveCount) > 0
}

function livePollIntervalMs(sport) {
  if (sport === "nba" || sport === "nfl" || sport === "mlb" || sport === "nhl") {
    return 15000 // ESPN direct JSON API
  }
  return 20000 // FotMob & F1: safe edge-cache floor
}

function nextPollDelay(monitoringAllowed, opened, slowRefreshMs, fastPolling, sport) {
  if (!monitoringAllowed) return 0
  if (fastPolling) return livePollIntervalMs(sport)
  if (opened) return Math.min(slowRefreshMs, 60000)
  return slowRefreshMs
}

// How long the scheduler may sleep before a followed event needs it: 14 minutes
// ahead (inside the 15 minute "starting soon" window) and again at the start.
// Returns Infinity when nothing is coming up.
function nextStartDelay(matches, nowMs) {
  var lead = 14 * 60000
  var best = Infinity
  var list = matches || []
  for (var i = 0; i < list.length; i++) {
    if (!list[i] || list[i].status !== "upcoming") continue
    var left = Date.parse(String(list[i].time || "")) - Number(nowMs)
    if (isNaN(left) || left < -3 * 3600000) continue
    best = Math.min(best, left > lead ? left - lead : Math.max(60000, left))
  }
  return best
}

// Failed rounds are retried after 1, 2, 4… minutes, never later than usual.
function retryDelay(delayMs, failures) {
  if (!(failures > 0)) return delayMs
  return Math.min(Number(delayMs), 60000 * Math.pow(2, Math.min(failures, 10) - 1))
}

// What to tell the user about the sources a round could not refresh.
function sourceProblem(failed, stale, failedLeagueCount) {
  var list = failed || []
  if (list.indexOf("matches") !== -1) {
    if (stale) return "Scores could not be refreshed."
    return failedLeagueCount > 0 ? "Some leagues could not be refreshed." : "Some scores could not be refreshed."
  }
  return list.indexOf("standings") !== -1 ? "Standings could not be refreshed." : ""
}

// Footer label: what the scores on screen are, and how old they are.
function footerLabel(state) {
  var s = state || {}
  if (s.persistenceError) return s.persistenceError
  if (s.loading && !(s.lastUpdatedMs > 0)) return "LOADING…"
  var age = s.lastUpdatedMs > 0 ? " · " + relativeAge(s.nowMs, s.lastUpdatedMs) : ""
  if (s.errorMessage) return s.errorMessage + age
  if (!age) return "WAITING"
  if (s.loadedFromCache) return "CACHED" + age
  return (s.live ? "LIVE" : "SYNCED") + age
}

function ipcAllowed(lastIpcAt, nowMs, minGapMs) {
  return (Number(nowMs) - Number(lastIpcAt || 0)) >= Number(minGapMs || 250)
}
