.pragma library

// Formatting, smart time-window spoiler shield, cross-sport ticker builders,
// hero deduplication, and unified Matchday aggregation helpers.

var SPORT_ORDER = ["football", "f1", "nba", "nfl", "mlb", "nhl"]

var SPORT_LABELS = {
  matchday: "Matchday",
  football: "Football",
  f1: "F1",
  nba: "NBA",
  nfl: "NFL",
  mlb: "MLB",
  nhl: "NHL"
}

function sportLabel(id) {
  return SPORT_LABELS[String(id || "football")] || "Sports"
}

function isScoreHidden(match, antiSpoiler, spoilerWindowHours, revealedMatchIds, nowMs) {
  if (!match) return false
  var st = String(match.status || "")
  if (st !== "live" && st !== "finished") return false
  var id = String(match.id || "")
  if (id && revealedMatchIds && revealedMatchIds[id] === true) return false
  if (antiSpoiler === true) return true
  var winHours = Number(spoilerWindowHours || 0)
  if (winHours > 0 && match.time) {
    var startMs = Date.parse(String(match.time))
    var now = Number(nowMs) || Date.now()
    if (!isNaN(startMs) && startMs <= now && (now - startMs) <= winHours * 3600000) {
      return true
    }
  }
  return false
}

function teamCode(team) {
  if (!team) return "TBC"
  if (team.abbr && String(team.abbr).trim() !== "") return String(team.abbr).trim().toUpperCase().slice(0, 3)
  var raw = String(team.shortName || team.name || "").trim()
  if (!raw) return "TBC"
  var cleaned = raw.normalize ? raw.normalize("NFD").replace(/[\u0300-\u036f]/g, "") : raw
  cleaned = cleaned.replace(/[^A-Za-z0-9\s]/g, " ").trim()
  if (!cleaned) return raw.slice(0, 3).toUpperCase()
  var parts = cleaned.split(/\s+/)
  if (parts.length === 1) return parts[0].slice(0, 3).toUpperCase()
  if (parts.length === 2) {
    var p0 = parts[0].toUpperCase()
    var p1 = parts[1].toUpperCase()
    var prefixes = { "FC": 1, "SC": 1, "CF": 1, "SL": 1, "AC": 1, "AS": 1, "CD": 1 }
    var suffixes = { "FC": 1, "SC": 1, "CF": 1, "CP": 1 }
    if (p0.length === 2 && prefixes[p0]) return (p0 + p1.charAt(0)).slice(0, 3)
    if (p1.length === 2 && suffixes[p1]) return (p0.charAt(0) + p1).slice(0, 3)
    return (p0.charAt(0) + p1.slice(0, 2)).slice(0, 3)
  }
  return (parts[0].charAt(0) + parts[1].charAt(0) + parts[2].charAt(0)).toUpperCase()
}

function mlbBasesGlyph(sit) {
  if (!sit) return ""
  var b1 = sit.onFirst ? "●" : "○"
  var b2 = sit.onSecond ? "●" : "○"
  var b3 = sit.onThird ? "●" : "○"
  return b1 + b2 + b3
}

function formatBarTicker(match, sport, antiSpoiler, f1Live) {
  if (!match) return ""
  var s = String(sport || match.sport || "football")
  if (s === "f1") {
    if (!antiSpoiler && f1Live && f1Live.runningOrder && f1Live.runningOrder.length > 0) {
      var ldr = f1Live.runningOrder[0]
      var lapStr = f1Live.lap > 0 ? (" L" + f1Live.lap) : ""
      return (ldr.code || "P1") + " P1" + lapStr
    }
    return (match.home && match.home.shortName ? match.home.shortName : "F1 GP") + " LIVE"
  }
  var hc = teamCode(match.home)
  var ac = teamCode(match.away)
  if (antiSpoiler) {
    return hc + " vs " + ac + (match.liveTime ? " · " + match.liveTime : "")
  }
  var score = String(match.homeScore) + "-" + String(match.awayScore)
  if (s === "mlb" && match.situation) {
    var bases = mlbBasesGlyph(match.situation)
    return hc + " " + score + " " + (match.liveTime || "LIVE") + (bases ? " " + bases : "")
  }
  var clk = String(match.liveTime || "").replace(/[\u200e\u200f]/g, "").trim()
  return hc + " " + score + " " + ac + (clk ? " · " + clk : "")
}

function formatVerticalPill(match, sport, antiSpoiler, f1Live) {
  if (!match) return { top: "", bottom: "" }
  var s = String(sport || match.sport || "football")
  if (s === "f1") {
    var code = (!antiSpoiler && f1Live && f1Live.runningOrder && f1Live.runningOrder.length > 0) ? (f1Live.runningOrder[0].code || "P1") : "F1"
    var lap = (f1Live && f1Live.lap > 0) ? ("L" + f1Live.lap) : "GP"
    return { top: code, bottom: lap }
  }
  var hc = teamCode(match.home)
  var ac = teamCode(match.away)
  if (antiSpoiler) return { top: hc, bottom: ac }
  return {
    top: hc + " " + String(match.homeScore !== undefined ? match.homeScore : ""),
    bottom: ac + " " + String(match.awayScore !== undefined ? match.awayScore : "")
  }
}

function matchProgressRatio(match) {
  if (!match) return 0
  if (match.status === "finished") return 1.0
  if (match.status !== "live") return 0.0
  var s = String(match.sport || "football")
  var clk = String(match.liveTime || "").replace(/[\u200e\u200f]/g, "")
  if (s === "football") {
    if (clk === "HT") return 0.5
    var m = clk.match(/(\d+)/)
    return m ? Math.min(1.0, Math.max(0.05, parseInt(m[1], 10) / 90.0)) : 0.35
  }
  if (s === "mlb") {
    var inn = clk.match(/(\d+)/)
    return inn ? Math.min(1.0, Math.max(0.08, parseInt(inn[1], 10) / 9.0)) : 0.5
  }
  if (s === "nba" || s === "nfl") {
    var q = clk.match(/Q(\d)/i)
    return q ? Math.min(1.0, Math.max(0.1, parseInt(q[1], 10) / 4.0)) : 0.5
  }
  if (s === "nhl") {
    var p = clk.match(/(\d)/)
    return p ? Math.min(1.0, Math.max(0.15, parseInt(p[1], 10) / 3.0)) : 0.5
  }
  return 0.55
}

// Suppresses the Hero Stage match from the list immediately below (zero duplicates!).
function dedupeMatches(matches, heroMatchId) {
  if (!Array.isArray(matches)) return []
  var hid = String(heroMatchId || "")
  if (!hid) return matches
  var out = []
  for (var i = 0; i < matches.length; i++) {
    if (matches[i] && String(matches[i].id || "") !== hid) out.push(matches[i])
  }
  return out
}

function isFollowedInState(match, savedState) {
  if (!match || !savedState) return false
  var s = String(match.sport || "football")
  var cfg = savedState[s]
  if (!cfg || !Array.isArray(cfg.teamIds) || cfg.teamIds.length === 0) return false
  if (s === "f1") return true
  var hId = String(match.home && match.home.id || "")
  var aId = String(match.away && match.away.id || "")
  for (var i = 0; i < cfg.teamIds.length; i++) {
    var tid = String(cfg.teamIds[i])
    if (tid && (tid === hId || tid === aId)) return true
  }
  return false
}

function followedSportsList(savedState) {
  var list = []
  if (!savedState) return list
  for (var i = 0; i < SPORT_ORDER.length; i++) {
    var s = SPORT_ORDER[i]
    var cfg = savedState[s]
    if (cfg && Array.isArray(cfg.teamIds) && cfg.teamIds.length > 0) list.push(s)
  }
  return list
}

function buildMatchdayFeed(sportSnapshots, savedState, filterMode, nowMs) {
  var now = Number(nowMs) || Date.now()
  var mode = String(filterMode || "all")
  var items = []
  var seen = {}

  for (var i = 0; i < SPORT_ORDER.length; i++) {
    var s = SPORT_ORDER[i]
    var snap = sportSnapshots && sportSnapshots[s]
    var matches = (snap && Array.isArray(snap.matches)) ? snap.matches : []
    for (var j = 0; j < matches.length; j++) {
      var m = matches[j]
      if (!m || !m.id || seen[m.id]) continue
      if (!isFollowedInState(m, savedState)) continue
      seen[m.id] = true

      var st = String(m.status || "upcoming")
      var tMs = Date.parse(String(m.time || ""))
      var isToday = !isNaN(tMs) && Math.abs(tMs - now) <= 18 * 3600000

      if (mode === "live" && st !== "live") continue
      if (mode === "today" && !(st === "live" || isToday)) continue
      if (mode === "upcoming" && st !== "upcoming") continue
      if (mode === "results" && st !== "finished") continue

      items.push(m)
    }
  }

  return byRelevance(items)
}

// Live first, then what comes next, then the latest results.
function byRelevance(matches) {
  var rank = { live: 0, upcoming: 1, finished: 2, cancelled: 3 }
  return matches.slice().sort(function(a, b) {
    var ra = rank[a.status] !== undefined ? rank[a.status] : 9
    var rb = rank[b.status] !== undefined ? rank[b.status] : 9
    if (ra !== rb) return ra - rb
    var ta = Date.parse(String(a.time || "")) || 0
    var tb = Date.parse(String(b.time || "")) || 0
    return ra === 2 ? (tb - ta) : (ta - tb)
  })
}

// "" for today, otherwise the local day a row belongs to: "28 Dec".
function rowDay(time, nowMs) {
  var t = new Date(String(time || ""))
  if (isNaN(t.getTime()) || t.toDateString() === new Date(Number(nowMs) || Date.now()).toDateString()) return ""
  return t.getDate() + " " + ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][t.getMonth()]
}

// The providers' own text for a scheduled game is a US clock ("12/28 - 7:00 PM EST").
function matchStateText(match, dateText, hidden) {
  if (!match) return ""
  if (match.status === "live") return match.liveTime || "LIVE"
  if (match.status === "upcoming") return dateText
  var reason = hidden ? "" : String(match.statusReason || "")
  return (reason || (match.status === "finished" ? "Final" : "Cancelled")) + " · " + dateText
}

function relativeAgeText(dateVal, nowMs) {
  if (!dateVal) return "Just now"
  var ts = dateVal instanceof Date ? dateVal.getTime() : Number(dateVal)
  if (!isFinite(ts) || ts <= 0) return "Syncing"
  var sec = Math.max(0, Math.floor(((Number(nowMs) || Date.now()) - ts) / 1000))
  if (sec < 5) return "now"
  if (sec < 60) return sec + "s"
  var min = Math.floor(sec / 60)
  if (min < 60) return min + "m"
  return Math.floor(min / 60) + "h"
}

// Lower case without accents, so "maritimo" finds "Marítimo".
function searchText(value) {
  return String(value || "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "")
}

// Every word of the query has to appear somewhere in the text.
function searchMatch(query, haystack) {
  var h = searchText(haystack)
  return searchText(query).split(/\s+/).every(function(word) { return h.indexOf(word) !== -1 })
}

// Live, then closest to now: a season of old results must not fill a short list.
function nearestFirst(items, nowMs) {
  function distance(item) {
    if (item.match.status === "live") return -1
    var ts = Date.parse(item.match.time)
    return isFinite(ts) ? Math.abs(ts - nowMs) : Infinity
  }
  return items.slice().sort(function(a, b) {
    var da = distance(a), db = distance(b)
    return da === db ? 0 : da - db
  })
}

// What an empty list says: loading and failures never read as "nothing scheduled".
function listStateText(service, emptyText) {
  if (!service || !emptyText) return ""
  if (service.loading) return "Loading…"
  if (service.errorMessage) return String(service.errorMessage)
  return service.fetchedOnce ? emptyText : "Loading…"
}

// "Q3", "P2", "OT", "2OT" or "SO" for a zero-based linescore column.
function periodLabel(sport, index, statusReason) {
  var regulation = sport === "nhl" ? 3 : 4
  if (index < regulation) return (sport === "nhl" ? "P" : "Q") + (index + 1)
  var extra = index - regulation + 1
  if (sport === "nhl" && extra === 2 && /\bSO\b/i.test(String(statusReason || ""))) return "SO"
  return extra === 1 ? "OT" : extra + "OT"
}

function lineScore(match, side, index) {
  var line = match && match.linescores && match.linescores[side]
  var value = line ? line[index] : null
  return value === null || value === undefined ? "–" : String(value)
}

function f1Key(text) {
  return String(text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "_")
}

// Followed F1 ids are Jolpica slugs ("max_verstappen", "rb"); the live tower carries ESPN
// driver names ("Max Verstappen") and a team from either source ("rb", "Racing Bulls").
function f1RowFollowed(row, ids) {
  if (!row || !Array.isArray(ids)) return false
  var driver = f1Key(row.driverName || row.shortName)
  var team = f1Key(row.constructorId || row.constructorName)
  if (team === "rb") team = "racing_bulls"
  for (var i = 0; i < ids.length; i++) {
    var id = f1Key(ids[i])
    if (!id) continue
    if (id === "rb") id = "racing_bulls"
    if (("_" + driver + "_").indexOf("_" + id + "_") !== -1) return true
    if (team && (team === id || team.indexOf(id + "_") === 0)) return true
  }
  return false
}

// The live tower describes one Grand Prix; other calendar rows must not borrow it.
function f1LiveForRace(f1Live, race) {
  if (!f1Live || !race) return null
  if (race.status === "live") return f1Live
  var event = f1Key(f1Live.eventName)
  var name = f1Key(race.raceName)
  return event && name && event.indexOf(name) !== -1 ? f1Live : null
}
