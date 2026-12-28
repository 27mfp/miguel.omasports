import QtQuick
import Quickshell
import Quickshell.Io
import "SportsModel.js" as Model
import "controllers/PanelPolicy.js" as Policy
import "controllers/PanelDiagnostics.js" as Diagnostics
import "stores/ServiceStore.js" as Store
import "stores/Formatters.js" as Fmt

// Singleton service of OmaSports. Owns the persistent NDJSON worker, the
// per-sport snapshots, polling, notifications, preferences, the IPC target and
// the lazily loaded HUD and command palette.
Item {
  id: root

  property string omarchyPath: ""
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  readonly property string pluginVersion: "2.0.0"

  // ---- Navigation ----------------------------------------------------------
  property bool matchdayMode: false
  property string matchdayFilter: "all"       // "all" | "live" | "today" | "upcoming" | "results"
  property string activeSport: "football"
  property int tabIndex: 0                    // 0=Schedule, 1=Live, 2=Standings, 3=News
  property bool showingSettings: false
  property string scheduleSubSection: "all"   // "all" | "upcoming" | "recent" | "news"
  property string standingsGroup: ""
  property string standingsLeagueId: "47"

  // ---- Preferences (persisted; change them through setPreference) ----------
  property var savedState: Model.defaultState()
  property bool stateLoaded: false
  property bool stateReadFailed: false
  property string persistenceError: ""
  property var selectedLeagueIds: ["47"]
  property var selectedTeamIds: []
  property bool antiSpoiler: false
  property int spoilerWindowHours: 0
  property bool enableNotifications: true
  property bool backgroundUpdates: true
  property bool showBarTicker: true
  property bool showSpotlight: true
  property bool showNewsWire: true
  property bool reduceMotion: false
  property bool autoShowHudOnLive: false
  property string hudPosition: "top-right"
  property bool openf1TokenEnabled: false
  property string openf1Token: ""
  property var broadcastUrls: ({})
  property var revealedMatchIds: ({})
  // Values this widget's shell.json entry pins, as last seen from the bar.
  property var widgetSettings: ({})
  signal preferenceChanged(string key, var value)

  // ---- Surfaces and testing hooks ------------------------------------------
  property bool hudVisible: false
  property bool hudAutoShown: false
  property var hudDismissedIds: ({})
  property int hudCarouselIndex: 0
  property bool paletteVisible: false
  property bool spotlightExpanded: false
  property bool recentExpanded: false
  property string activePitchSubTab: "overview"
  property string activeF1SubTab: "tower"
  property bool suppressFocus: false
  property string targetScreenName: ""
  property bool mockModeOverride: false
  readonly property bool mockMode: mockModeOverride || Quickshell.env("OMASPORTS_MOCK") === "1"

  // ---- Data ----------------------------------------------------------------
  property var sportSnapshots: ({})           // sport -> last round, as the worker sent it
  property var sportStatus: ({})              // sport -> { updatedMs, stale, error, failedLeagues, failedSources }
  property var matchBundles: ({})             // match id -> { state, stale, rev, details, events, stats, … }
  property var watchedDetails: ({})           // match id -> cards showing it
  property var knownLogoKeys: ({})
  property var failedLogoKeys: ({})
  property bool crestsInFlight: false

  readonly property var activeSnapshot: sportSnapshots[activeSport] || ({})
  readonly property var allMatches: activeSnapshot.matches || []
  readonly property var standingsMap: activeSnapshot.standings || ({})
  readonly property bool hasNews: activeSport !== "football" && activeSport !== "f1" // ESPN only
  onHasNewsChanged: if (!hasNews && tabIndex === 3) tabIndex = 0
  readonly property var leagueNews: activeSnapshot.news || []
  readonly property var f1Live: (sportSnapshots.f1 && sportSnapshots.f1.f1Live) || ({})
  readonly property var f1Stints: (sportSnapshots.f1 && sportSnapshots.f1.f1Stints) || []
  readonly property var matchBroadcasts: mergeSnapshotMaps("broadcasts")
  readonly property var matchLeaders: mergeSnapshotMaps("leaders")
  onStandingsMapChanged: ensureStandingsSelection()

  // ---- Status, polling and diagnostics -------------------------------------
  property bool loading: false
  property bool fetchedOnce: false
  property int failedRounds: 0
  property double lastRoundMs: 0
  property int requestSerial: 0
  property bool notificationBaselinePending: true
  property var seenBySport: ({})
  property double lastIpcMutationMs: 0
  property string lastExportedIcsPath: ""
  property string statusBannerText: ""
  property int tickerRotateIndex: 0
  property string scoreFlashMatchId: ""
  property string scoreFlashLabel: ""
  // Wall clock for ages and time windows; only ticks while something is on screen.
  property double nowMs: Date.now()

  readonly property bool surfaceVisible: panelOpened || hudVisible
  readonly property var shownSports: (matchdayMode && followedSports.length > 0) ? followedSports : [activeSport]
  readonly property var shownStatus: {
    var out = { updatedMs: 0, stale: false, error: "", failedLeagues: [], failedSources: 0 }
    for (var i = 0; i < shownSports.length; i++) {
      var st = sportStatus[shownSports[i]]
      if (!st) continue
      // Several sports share one label: it states the oldest of them.
      if (st.updatedMs > 0 && (out.updatedMs === 0 || st.updatedMs < out.updatedMs)) out.updatedMs = st.updatedMs
      out.stale = out.stale || st.stale
      out.error = out.error || st.error
      out.failedLeagues = out.failedLeagues.concat(st.failedLeagues)
      out.failedSources += st.failedSources
    }
    return out
  }
  readonly property string errorMessage: shownStatus.error
  readonly property var failedLeagues: shownStatus.failedLeagues
  readonly property bool loadedFromCache: shownStatus.stale
  readonly property double lastUpdatedMs: shownStatus.updatedMs
  readonly property string footerText: statusBannerText || Policy.footerLabel({
    persistenceError: persistenceError,
    errorMessage: errorMessage,
    loading: loading,
    live: liveCount > 0,
    loadedFromCache: loadedFromCache,
    lastUpdatedMs: lastUpdatedMs,
    nowMs: nowMs
  })

  // ---- Computed Projections -----------------------------------------------
  property var panels: []                     // one per bar
  property var activePanel: null              // the one opened last
  readonly property bool panelOpened: !!(activePanel && activePanel.opened === true)
  readonly property var followedSports: Fmt.followedSportsList(savedState)
  readonly property bool hasFollowedTeams: followedSports.length > 0

  readonly property var followedMatches: Fmt.buildMatchdayFeed(sportSnapshots, savedState, "all", 0)
  readonly property var matchdayMatches: matchdayFilter === "all"
    ? followedMatches
    : Fmt.buildMatchdayFeed(sportSnapshots, savedState, matchdayFilter, matchdayFilter === "today" ? nowMs : 0)

  readonly property var followedLiveMatches: {
    var out = []
    for (var i = 0; i < Fmt.SPORT_ORDER.length; i++) {
      var live = liveMatchesFor(Fmt.SPORT_ORDER[i])
      for (var j = 0; j < live.length; j++) {
        if (Fmt.isFollowedInState(live[j], savedState)) out.push(live[j])
      }
    }
    return out
  }
  readonly property var activeSportLiveMatches: liveMatchesFor(activeSport)
  readonly property int liveCount: matchdayMode ? followedLiveMatches.length : activeSportLiveMatches.length

  readonly property var featuredMatch: {
    if (matchdayMode) return followedLiveMatches[0] || matchdayMatches[0] || null
    var followed = allMatches.filter(function(m) { return Fmt.isFollowedInState(m, savedState) })
    return Model.featuredMatchForTeam(followed) || activeSportLiveMatches[0]
      || Model.featuredMatchForTeam(allMatches) || allMatches[0] || null
  }

  // Only a followed team or driver may claim the bar.
  readonly property bool favoriteLive: followedLiveMatches.length > 0
  readonly property var barTickerMatch: favoriteLive ? followedLiveMatches[tickerRotateIndex % followedLiveMatches.length] : null
  readonly property string favoriteLiveState: {
    var m = barTickerMatch
    if (!m || isMatchScoreHidden(m)) return ""
    return Model.matchLiveStateForTeams(m, (savedState[m.sport] || {}).teamIds || []) || ""
  }
  readonly property string favoriteSummary: {
    var m = barTickerMatch
    return m ? Fmt.formatBarTicker(m, m.sport, isMatchScoreHidden(m), m.sport === "f1" ? f1Live : null) : ""
  }
  readonly property var verticalPill: {
    var m = barTickerMatch
    return m ? Fmt.formatVerticalPill(m, m.sport, isMatchScoreHidden(m), m.sport === "f1" ? f1Live : null) : { top: "", bottom: "" }
  }
  readonly property string barSportKey: {
    if (barTickerMatch && barTickerMatch.sport) return String(barTickerMatch.sport)
    return matchdayMode ? "matchday" : activeSport
  }

  readonly property var hudMatches: {
    if (hudPinnedMatch && !followedLiveMatches.some(function(m) { return String(m.id) === hudPinnedId })) return [hudPinnedMatch].concat(followedLiveMatches)
    if (followedLiveMatches.length > 0) return followedLiveMatches
    if (activeSportLiveMatches.length > 0) return activeSportLiveMatches
    return featuredMatch ? [featuredMatch] : []
  }
  readonly property var hudActiveMatch: hudMatches.length > 0 ? hudMatches[hudCarouselIndex % hudMatches.length] : null
  property string hudPinnedId: ""
  readonly property var hudPinnedMatch: hudPinnedId ? findMatch(hudPinnedId) : null

  function findMatch(matchId) {
    for (var sport in sportSnapshots) {
      var list = sportSnapshots[sport].matches || []
      for (var i = 0; i < list.length; i++) {
        if (list[i] && String(list[i].id) === matchId) return list[i]
      }
    }
    return null
  }

  function mergeSnapshotMaps(field) {
    var out = {}
    for (var sport in sportSnapshots) Object.assign(out, sportSnapshots[sport][field] || {})
    return out
  }

  // Scores that stopped refreshing must not keep claiming to be live. The worker
  // dates (asOf) the live matches whose own source failed in an otherwise good round.
  function liveMatchesFor(sport) {
    var snap = sportSnapshots[sport]
    var st = sportStatus[sport]
    if (!snap || !st || (st.stale && Date.now() - st.updatedMs > 30 * 60000)) return []
    return Model.liveMatches(snap.matches).filter(function(m) { return !(m.asOf > 0) || Date.now() - m.asOf * 1000 <= 30 * 60000 })
  }

  function liveCountForSport(sportId) {
    return liveMatchesFor(sportId).length
  }

  function isMatchScoreHidden(match) {
    return Fmt.isScoreHidden(match, antiSpoiler, spoilerWindowHours, revealedMatchIds, spoilerWindowHours > 0 ? nowMs : 0)
  }

  function toggleRevealScore(matchId) {
    var id = String(matchId || "")
    if (!id) return
    var next = Object.assign({}, revealedMatchIds)
    if (next[id]) delete next[id]
    else next[id] = true
    revealedMatchIds = next
  }

  // ---- Persistent NDJSON Worker (`worker/omasports_worker.py`) -----------
  readonly property string workerScriptPath: {
    var value = String(Qt.resolvedUrl("worker/omasports_worker.py") || "")
    if (value.indexOf("file://") === 0) value = value.slice(7)
    try { return decodeURIComponent(value) } catch (e) { return value }
  }
  readonly property int workerMinBackoffMs: 1500
  property int workerBackoffMs: workerMinBackoffMs
  property bool workerReady: false
  property int nextReqId: 1
  property var pendingCallbacks: ({})
  property var queuedRequests: []
  property bool shuttingDown: false

  Process {
    id: workerProc
    command: ["/usr/bin/python3", "-I", "-S", root.workerScriptPath]
    stdinEnabled: true
    clearEnvironment: true
    environment: ({
      "HOME": String(Quickshell.env("HOME") || ""),
      "LANG": "C.UTF-8",
      "LC_ALL": "C.UTF-8",
      "XDG_RUNTIME_DIR": String(Quickshell.env("XDG_RUNTIME_DIR") || ""),
      "DBUS_SESSION_BUS_ADDRESS": String(Quickshell.env("DBUS_SESSION_BUS_ADDRESS") || ""),
      "DISPLAY": String(Quickshell.env("DISPLAY") || ""),
      "WAYLAND_DISPLAY": String(Quickshell.env("WAYLAND_DISPLAY") || "")
    })

    stdout: SplitParser {
      onRead: function(line) {
        var text = String(line || "").trim()
        if (!text) return
        if (text.length > 8 * 1024 * 1024) { console.warn("OmaSports: oversized worker message dropped"); return }
        var msg = null
        try { msg = JSON.parse(text) } catch (e) { console.warn("OmaSports: unreadable worker message") }
        root.handleWorkerMessage(msg)
      }
    }

    // Covers both a worker that exited and one that could not be started.
    onRunningChanged: if (!running && !root.shuttingDown) root.handleWorkerExit()
  }

  Timer {
    id: workerRestartTimer
    onTriggered: workerProc.running = true
  }

  // A worker that stops answering would otherwise freeze every later round.
  Timer {
    id: workerWatchdog
    interval: 90000
    onTriggered: {
      console.warn("OmaSports: worker stopped answering; restarting it")
      if (workerProc.running) workerProc.signal(9)
    }
  }

  function handleWorkerExit() {
    workerReady = false
    workerWatchdog.stop()
    workerRestartTimer.interval = workerBackoffMs
    workerRestartTimer.restart()
    workerBackoffMs = Math.min(60000, workerBackoffMs * 2)
    var orphans = pendingCallbacks
    pendingCallbacks = {}
    queuedRequests = []
    for (var id in orphans) runCallback(orphans[id], { ok: false, error: "WorkerExited" })
  }

  function sendWorkerRequest(op, params, callback) {
    var id = nextReqId++
    if (typeof callback === "function") pendingCallbacks[id] = callback
    var line = JSON.stringify(Object.assign({ id: id, op: op }, params || {})) + "\n"
    if (workerProc.running && workerReady) {
      workerProc.write(line)
    } else if (queuedRequests.length >= 64) {
      delete pendingCallbacks[id]
      if (callback) runCallback(callback, { ok: false, error: "WorkerBusy" })
    } else {
      queuedRequests.push(line)
    }
  }

  function runCallback(callback, response) {
    try { callback(response) } catch (e) { console.warn("OmaSports: " + e) }
  }

  function handleWorkerMessage(msg) {
    if (!msg || typeof msg !== "object") return
    if (msg.event === "ready") {
      workerReady = true
      if (workerWatchdog.running) workerWatchdog.restart()
      var queued = queuedRequests
      queuedRequests = []
      for (var i = 0; i < queued.length; i++) workerProc.write(queued[i])
      return
    }
    workerBackoffMs = workerMinBackoffMs
    var callback = pendingCallbacks[msg.id]
    if (!callback) return
    delete pendingCallbacks[msg.id]
    runCallback(callback, msg)
  }

  // ---- Preferences ---------------------------------------------------------
  function loadState() {
    workerWatchdog.restart()
    sendWorkerRequest("state-read", {}, function(resp) {
      // Defaults must never be saved over preferences that were not read.
      if (resp.error === "WorkerExited") { loadState(); return }
      workerWatchdog.stop()
      stateReadFailed = !(resp.ok && resp.data)
      persistenceError = stateReadFailed ? "Preferences could not be read." : ""
      applySavedState(Model.parseState(stateReadFailed ? "" : resp.data.data))
      stateLoaded = true
      scanLogoCache()
      if (mockMode) finishMockRound()
      else hydrateThenRound()
    })
  }

  function applySavedState(st) {
    savedState = st
    activeSport = st.sport
    antiSpoiler = st.antiSpoiler
    spoilerWindowHours = st.spoilerWindowHours
    enableNotifications = st.notifications
    backgroundUpdates = st.backgroundUpdates
    showBarTicker = st.showBarTicker
    showSpotlight = st.showSpotlight
    showNewsWire = st.showNewsWire
    reduceMotion = st.reduceMotion
    autoShowHudOnLive = st.autoShowHudOnLive
    hudPosition = st.hudPosition
    openf1TokenEnabled = st.openf1TokenEnabled
    openf1Token = st.openf1Token
    broadcastUrls = st.broadcastUrls
    for (var key in widgetSettings) assignPreference(key, widgetSettings[key])
    syncSportSelectionFromState(activeSport)
  }

  function syncSportSelectionFromState(sport) {
    var cfg = savedState[sport] || {}
    selectedTeamIds = Model.normalizeTeamIds(cfg.teamIds)
    if (sport === "football") {
      selectedLeagueIds = Model.normalizeLeagueIds(cfg.leagueIds || ["47"])
      standingsLeagueId = String(cfg.standingsLeagueId || selectedLeagueIds[0] || "47")
    } else {
      standingsGroup = String(cfg.standingsGroup || "")
    }
  }

  function persistState() {
    var next = Object.assign({}, savedState)
    next.sport = activeSport
    next.antiSpoiler = antiSpoiler
    next.spoilerWindowHours = spoilerWindowHours
    next.notifications = enableNotifications
    next.backgroundUpdates = backgroundUpdates
    next.showBarTicker = showBarTicker
    next.showSpotlight = showSpotlight
    next.showNewsWire = showNewsWire
    next.reduceMotion = reduceMotion
    next.autoShowHudOnLive = autoShowHudOnLive
    next.hudPosition = hudPosition
    next.openf1TokenEnabled = openf1TokenEnabled
    next.openf1Token = openf1Token
    next.broadcastUrls = broadcastUrls
    var sCfg = Object.assign({}, next[activeSport] || {})
    sCfg.teamIds = selectedTeamIds
    if (activeSport === "football") {
      sCfg.leagueIds = selectedLeagueIds
      sCfg.standingsLeagueId = standingsLeagueId
    } else {
      sCfg.standingsGroup = standingsGroup
    }
    next[activeSport] = sCfg
    savedState = next
    writeState()
  }

  function writeState() {
    if (!stateLoaded || stateReadFailed) return
    sendWorkerRequest("state-write", { payload: JSON.stringify(savedState) }, function(resp) {
      // finishRound() retries while this is set.
      persistenceError = resp.ok ? "" : "Preferences could not be saved."
    })
  }

  readonly property var widgetSettingKeys: ["showBarTicker", "backgroundUpdates", "autoShowHudOnLive", "hudPosition",
    "spoilerWindowHours", "reduceMotion", "openf1TokenEnabled"]

  function assignPreference(key, value) {
    if (key === "hudPosition") hudPosition = Model.normalizeHudPosition(value)
    else if (key === "spoilerWindowHours") spoilerWindowHours = Model.clampSpoilerHours(value)
    else root[key] = value === true
  }

  // The bar's own settings sheet edits shell.json. Every bar reports its entry,
  // so only values that changed since the last report are applied.
  function applyWidgetSettings(settings) {
    var next = {}
    var changed = false
    for (var i = 0; i < widgetSettingKeys.length; i++) {
      var key = widgetSettingKeys[i]
      var value = settings ? settings[key] : undefined
      if (value === undefined || value === null) continue
      next[key] = value
      if (widgetSettings[key] === value) continue
      assignPreference(key, value)
      changed = true
    }
    widgetSettings = next
    if (changed && stateLoaded) {
      persistState()
      reconcileMonitoring()
    }
  }

  function setPreference(key, value) {
    if (root[key] === value) return
    assignPreference(key, value)
    if (key === "antiSpoiler" && value) revealedMatchIds = ({})
    persistState()
    preferenceChanged(key, root[key])
    if (key === "showNewsWire" || key === "openf1TokenEnabled") startRound()
    else reconcileMonitoring()
  }

  // Poll interval for a closed or idle panel; live games always poll faster.
  function setRefreshMinutes(minutes) {
    savedState = Object.assign({}, savedState, { refreshMinutes: Model.clampRefreshMinutes(minutes) })
    persistState()
    reconcileMonitoring()
  }

  function togglePreference(key) {
    setPreference(key, !root[key])
  }

  // ---- Crest Cache ---------------------------------------------------------
  function scanLogoCache() {
    sendWorkerRequest("cache-scan", {}, function(resp) {
      if (!resp.ok || !resp.data || !Array.isArray(resp.data.keys)) return
      var map = {}
      for (var i = 0; i < resp.data.keys.length; i++) map[resp.data.keys[i]] = true
      knownLogoKeys = map
    })
  }

  function missingLogos(limit) {
    var items = []
    var seen = {}
    function queueTeam(sport, team) {
      if (!team || !team.logo || items.length >= limit) return
      var key = Model.crestCacheKey(sport, team.id, team.abbr)
      if (!key || knownLogoKeys[key] || failedLogoKeys[key] || seen[key]) return
      if (!Model.isTrustedCrestUrl(team.logo, sport)) return
      seen[key] = true
      items.push({ key: key, url: String(team.logo) })
    }
    for (var sport in sportSnapshots) {
      var matches = sportSnapshots[sport].matches || []
      for (var i = 0; i < matches.length; i++) {
        queueTeam(sport, matches[i].home)
        queueTeam(sport, matches[i].away)
      }
      var standings = sportSnapshots[sport].standings || {}
      for (var group in standings) {
        for (var r = 0; r < standings[group].length; r++) queueTeam(sport, standings[group][r])
      }
    }
    return items
  }

  function downloadMissingLogos() {
    if (mockMode || crestsInFlight) return
    var items = missingLogos(48)
    if (items.length === 0) return
    crestsInFlight = true
    sendWorkerRequest("crest-batch", { items: items }, function(resp) {
      crestsInFlight = false
      if (!resp.ok || !resp.data) return
      var known = Object.assign({}, knownLogoKeys)
      for (var k = 0; k < resp.data.ok.length; k++) known[resp.data.ok[k]] = true
      knownLogoKeys = known
      // Not asked for again until a manual refresh.
      for (var i = 0; i < items.length; i++) {
        if (!known[items[i].key]) failedLogoKeys[items[i].key] = true
      }
      downloadMissingLogos()
    })
  }

  // ---- Rounds --------------------------------------------------------------
  function roundSports() {
    var sports = shownSports.slice()
    for (var i = 0; i < followedSports.length; i++) {
      if (sports.indexOf(followedSports[i]) === -1) sports.push(followedSports[i])
    }
    return sports
  }

  // Shows what SQLite remembers first, then asks the providers.
  function hydrateThenRound() {
    var missing = roundSports().filter(function(sport) { return !sportSnapshots[sport] })
    if (missing.length === 0) { startRound(); return }
    loading = monitoringAllowed()
    var left = missing.length
    missing.forEach(function(sport) {
      sendWorkerRequest("snapshot-get", { sport: sport }, function(resp) {
        var snap = resp.ok && resp.data ? resp.data.snapshot : null
        if (snap && !sportSnapshots[sport] && !mockMode) {
          setSportStatus(sport, { updatedMs: Number(snap.updatedAt || 0) * 1000, stale: true, error: "", failedLeagues: [], failedSources: 0 })
          setSportSnapshot(sport, snap)
        }
        if (--left === 0) startRound()
      })
    })
  }

  function setSportSnapshot(sport, snap) {
    var next = Object.assign({}, sportSnapshots)
    next[sport] = snap
    sportSnapshots = next
  }

  function setSportStatus(sport, status) {
    var next = Object.assign({}, sportStatus)
    next[sport] = status
    sportStatus = next
  }

  function ensureStandingsSelection() {
    var keys = Object.keys(standingsMap)
    if (keys.length > 0 && !standingsMap[standingsGroup]) standingsGroup = keys[0]
  }

  function monitoringAllowed() {
    return surfaceVisible || backgroundUpdates
  }

  function reconcileMonitoring() {
    if (!monitoringAllowed()) {
      requestSerial++
      refreshTimer.stop()
      workerWatchdog.stop()
      loading = false
      seenBySport = {}
      notificationBaselinePending = true
      return
    }
    if (!stateLoaded || loading) return
    // Opening a surface should not wait for the slow background interval.
    if (notificationBaselinePending || (surfaceVisible && Date.now() - lastRoundMs > 15000)) hydrateThenRound()
    else scheduleNextPoll()
  }

  function startRound(force) {
    if (mockMode) {
      requestSerial++
      finishMockRound()
      return
    }
    if (!stateLoaded || !monitoringAllowed()) { loading = false; return }
    var serial = ++requestSerial
    var sports = roundSports()
    var round = { left: sports.length, failed: false }
    loading = true
    lastRoundMs = Date.now()
    workerWatchdog.restart()
    for (var i = 0; i < sports.length; i++) requestSport(sports[i], serial, round, force === true)
  }

  function requestSport(sport, serial, round, force) {
    var cfg = savedState[sport] || {}
    var known = sportSnapshots[sport]
    sendWorkerRequest("fetch-sport", {
      sport: sport,
      leagueIds: cfg.leagueIds || [],
      teamIds: cfg.teamIds || [],
      rev: (known && known.rev) || "",
      force: force,
      visible: surfaceVisible,
      includeNews: showNewsWire,
      openf1TokenEnabled: openf1TokenEnabled,
      openf1Token: openf1TokenEnabled ? openf1Token : ""
    }, function(resp) {
      if (serial !== root.requestSerial) return
      round.left--
      receiveSport(sport, resp, round)
      if (round.left === 0) finishRound(round)
      else if (!matchdayMode && sport === activeSport) loading = false
    })
  }

  function receiveSport(sport, resp, round) {
    var data = resp.ok ? resp.data : null
    if (!data) {
      round.failed = true
      var previous = sportStatus[sport] || { updatedMs: 0, failedLeagues: [], failedSources: 0 }
      setSportStatus(sport, Object.assign({}, previous, { stale: true, error: "Scores could not be loaded." }))
      return
    }
    var failed = data.failed || []
    round.failed = round.failed || failed.length > 0
    var snap = data.unchanged ? sportSnapshots[sport] : data
    var leagues = (snap && snap.failedLeagues) || []
    setSportStatus(sport, {
      updatedMs: Number(data.updatedAt || 0) * 1000,
      stale: data.stale === true,
      error: Policy.sourceProblem(failed, data.stale === true, leagues.length),
      failedLeagues: leagues,
      failedSources: failed.length
    })
    if (!data.unchanged) setSportSnapshot(sport, data)
    if (!data.stale) checkNotifications(sport)
  }

  function finishRound(round) {
    loading = false
    fetchedOnce = true
    notificationBaselinePending = false
    failedRounds = round.failed ? failedRounds + 1 : 0
    nowMs = Date.now()
    workerWatchdog.stop()
    if (persistenceError) writeState()
    pruneBundles()
    if (surfaceVisible) for (var id in watchedDetails) fetchMatchDetail(id)
    downloadMissingLogos()
    scheduleNextPoll()
  }

  // ---- Match Details -------------------------------------------------------
  // Expanded cards register here; their pages are refreshed with every round.
  function watchDetail(matchId, watching) {
    var id = String(matchId || "")
    if (!id) return
    var count = (watchedDetails[id] || 0) + (watching ? 1 : -1)
    if (count > 0) watchedDetails[id] = count
    else delete watchedDetails[id]
    if (watching && count === 1) fetchMatchDetail(id)
  }

  function setBundle(id, bundle) {
    var next = Object.assign({}, matchBundles)
    next[id] = bundle
    matchBundles = next
  }

  function fetchMatchDetail(id) {
    if (mockMode) return
    var known = matchBundles[id]
    if (!known || known.state === "unavailable") setBundle(id, { state: "loading" })
    sendWorkerRequest("fetch-detail", { matchId: id, rev: (known && known.rev) || "" }, function(resp) {
      var data = resp.ok ? resp.data : null
      var current = matchBundles[id]
      if (data && data.unchanged && current && current.rev) {
        if (current.stale !== data.stale) setBundle(id, Object.assign({}, current, { stale: data.stale }))
      } else if (data && data.bundle) {
        setBundle(id, Object.assign({}, data.bundle, { state: "ready", rev: data.rev, stale: data.stale }))
      } else {
        setBundle(id, current && current.rev
          ? Object.assign({}, current, { stale: true })
          : { state: "unavailable" })
      }
    })
  }

  function pruneBundles() {
    var ids = Object.keys(matchBundles)
    if (ids.length <= 24) return
    var next = {}
    for (var id in watchedDetails) if (matchBundles[id]) next[id] = matchBundles[id]
    matchBundles = next
  }

  // ---- Rich, Consistent Deterministic Mock Mode (OMASPORTS_MOCK=1) --------
  function finishMockRound() {
    var now = Date.now()
    var snaps = {}
    var bcasts = {}
    var lds = {}
    var statuses = {}
    var bundles = {}

    for (var si = 0; si < Fmt.SPORT_ORDER.length; si++) {
      var sp = Fmt.SPORT_ORDER[si]
      var mock = Model.mockRound(sp, now)
      var ms = mock.matches || []

      for (var mi = 0; mi < ms.length; mi++) {
        var m = ms[mi]
        if (!m) continue
        var mid = String(m.id)
        bcasts[mid] = sp === "football" ? (mi === 0 ? "Sky Sports" : "Sport TV 1") : (sp === "f1" ? "F1 TV Pro" : "ESPN")
        m.broadcast = bcasts[mid]

        if (sp === "football" && m.status !== "upcoming") {
          // 100% timeline-consistent goals! At 25' Arsenal leads 1-0 (18' Saka ONLY — never a 68' goal at 25'!)
          var goals = []
          if (m.homeScore >= 1) goals.push({ minute: "18'", minuteNum: 18, player: "B. Saka", assist: "M. Ødegaard", isHome: true })
          if (m.awayScore >= 1) goals.push({ minute: "32'", minuteNum: 32, player: "E. Eze", assist: "J. Mateta", isHome: false })
          if (m.homeScore >= 2) goals.push({ minute: "61'", minuteNum: 61, player: "K. Havertz", assist: "D. Rice", isHome: true })
          var bundle = { state: "ready", rev: "mock", stale: false }
          bundles[mid] = bundle
          bundle.events = { goals: goals, redCards: [] }
          bundle.details = {
            stadium: mid === "mock-fb-1" ? "Emirates Stadium" : "Estádio da Luz",
            city: mid === "mock-fb-1" ? "London" : "Lisbon",
            referee: "M. Oliver",
            attendance: 60240,
            hasPendingVAR: false
          }
          bundle.form = { home: ["W", "W", "D", "W", "W"], away: ["W", "L", "W", "D", "L"] }
          bundle.stats = {
            possession: [62, 38],
            xG: ["1.48", "0.42"],
            shotsOnTarget: [5, 2],
            all: { possession: [62, 38], xG: ["1.48", "0.42"], shotsOnTarget: [5, 2] },
            firstHalf: { possession: [62, 38], xG: ["1.48", "0.42"], shotsOnTarget: [5, 2] },
            secondHalf: { possession: [55, 45], xG: ["0.65", "0.31"], shotsOnTarget: [3, 1] }
          }
          var mPts = []
          var momVals = [18, 32, 45, 22, -15, -28, 12, 54, 72, 65, 38, 20, -10, 42, 68, 84, 55, 30, 15, -22, -18, 28, 44, 62, 51]
          for (var mp = 0; mp < momVals.length; mp++) mPts.push({ minute: mp + 1, value: momVals[mp] })
          bundle.momentum = mPts
          bundle.shotmap = [
            // Home (ARS): 7 shots, 5 on target, 1 goal, total xG = 1.48
            { x: 95, y: 31, xG: 0.44, isGoal: true,  onTarget: true,  eventType: "Goal",         isHome: true,  minute: 18, player: "B. Saka" },
            { x: 96, y: 38, xG: 0.31, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: true,  minute: 24, player: "G. Martinelli" },
            { x: 91, y: 27, xG: 0.24, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: true,  minute: 11, player: "K. Havertz" },
            { x: 89, y: 42, xG: 0.19, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: true,  minute: 15, player: "L. Trossard" },
            { x: 84, y: 34, xG: 0.14, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: true,  minute: 22, player: "M. Ødegaard" },
            { x: 81, y: 22, xG: 0.09, isGoal: false, onTarget: false, eventType: "Miss",         isHome: true,  minute: 7,  player: "D. Rice" },
            { x: 86, y: 49, xG: 0.07, isGoal: false, onTarget: false, eventType: "Blocked",      isHome: true,  minute: 20, player: "B. White" },
            // Away (CPA): 4 shots, 2 on target, 0 goals, total xG = 0.42
            { x: 91, y: 36, xG: 0.18, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: false, minute: 9,  player: "E. Eze" },
            { x: 88, y: 28, xG: 0.11, isGoal: false, onTarget: true,  eventType: "AttemptSaved", isHome: false, minute: 21, player: "J. Mateta" },
            { x: 82, y: 44, xG: 0.08, isGoal: false, onTarget: false, eventType: "Miss",         isHome: false, minute: 14, player: "I. Sarr" },
            { x: 77, y: 33, xG: 0.05, isGoal: false, onTarget: false, eventType: "Blocked",      isHome: false, minute: 5,  player: "A. Wharton" }
          ]
          bundle.lineup = {
            home: {
              formation: "4-3-3",
              players: [
                { name: "D. Raya", shirt: "22", rating: "7.2", goals: 0 },
                { name: "W. Saliba", shirt: "2", rating: "7.5", goals: 0 },
                { name: "Gabriel", shirt: "6", rating: "7.4", goals: 0 },
                { name: "D. Rice", shirt: "41", rating: "7.8", goals: 0 },
                { name: "M. Ødegaard", shirt: "8", rating: "8.1", goals: 0 },
                { name: "B. Saka", shirt: "7", rating: "8.6", goals: 1 }
              ]
            },
            away: {
              formation: "3-4-2-1",
              players: [
                { name: "D. Henderson", shirt: "1", rating: "6.9", goals: 0 },
                { name: "M. Guéhi", shirt: "6", rating: "6.8", goals: 0 },
                { name: "J. Andersen", shirt: "16", rating: "6.6", goals: 0 },
                { name: "A. Wharton", shirt: "20", rating: "7.1", goals: 0 },
                { name: "E. Eze", shirt: "10", rating: "7.3", goals: 0 },
                { name: "J. Mateta", shirt: "14", rating: "6.7", goals: 0 }
              ]
            }
          }
        }

        if (sp === "mlb" && m.status === "live") {
          m.liveTime = "▲7th"
          m.situation = {
            sport: "mlb",
            onFirst: false, onSecond: true, onThird: true,
            balls: 2, strikes: 1, outs: 1,
            pitcher: "G. Cole", pitcherSummary: "6.1 IP · 8 K",
            batter: "R. Devers", batterSummary: "2-3 · HR, 2 RBI",
            lastPlayText: "Devers doubles to deep right-center; Duran advances to third.",
            homeWinProb: 63.4, awayWinProb: 36.6
          }
        }

        if (sp === "nfl" && m.status === "live") {
          m.situation = {
            sport: "nfl",
            down: 2, distance: 6, yardLine: 86,
            downDistanceText: "2nd & 6",
            possessionTeamId: "3", possessionText: "ATL 14",
            isRedZone: true,
            homeTimeouts: 3, awayTimeouts: 2,
            lastPlayText: "C. Williams pass short middle to D. Moore for 11 yds to ATL 14.",
            homeWinProb: 71.2, awayWinProb: 28.8
          }
        }

        if (sp === "nba") {
          lds[mid] = [
            { category: "PTS", player: "L. James", displayValue: "31 PTS" },
            { category: "REB", player: "A. Davis", displayValue: "13 REB" },
            { category: "AST", player: "J. Tatum", displayValue: "8 AST" }
          ]
        }
      }

      // Add form arrays to mock football standings for 5-dot form strips
      if (sp === "football" && mock.standings && mock.standings["Premier League"]) {
        var fForms = [
          ["W", "W", "D", "W", "W"], ["W", "W", "W", "D", "W"], ["W", "D", "W", "L", "W"],
          ["D", "W", "L", "W", "D"], ["W", "L", "W", "D", "L"], ["L", "D", "W", "L", "W"],
          ["L", "L", "D", "W", "L"], ["L", "D", "L", "L", "D"]
        ]
        var tbl = mock.standings["Premier League"]
        for (var ti = 0; ti < tbl.length; ti++) tbl[ti].form = fForms[ti % fForms.length]
      }

      if (sp === "f1") {
        // Use authentic real Grand Prix names in deterministic mock mode
        if (ms.length > 1) {
          ms[1].raceName = "Italian Grand Prix"
          ms[1].circuitName = "Autodromo Nazionale Monza"
          ms[1].locality = "Monza"
          ms[1].country = "Italy"
          ms[1].countryFlag = "it"
          ms[1].home.name = "Italian Grand Prix"
          ms[1].home.shortName = "Italian GP"
          ms[1].home.record = "Monza, Italy"
          ms[1].away.name = "Autodromo Nazionale Monza"
          ms[1].away.shortName = "Italy"
          ms[1].liveTime = "LAP 42"
        }
        if (ms.length > 2) {
          ms[2].raceName = "Austrian Grand Prix"
          ms[2].circuitName = "Red Bull Ring"
          ms[2].locality = "Spielberg"
          ms[2].country = "Austria"
          ms[2].countryFlag = "at"
          ms[2].home.name = "Austrian Grand Prix"
          ms[2].home.shortName = "Austrian GP"
          ms[2].home.record = "Spielberg, Austria"
          ms[2].away.name = "Red Bull Ring"
          ms[2].away.shortName = "Austria"
        }
      }

      snaps[sp] = {
        sport: sp,
        matches: ms,
        standings: mock.standings || {},
        broadcasts: bcasts,
        leaders: lds
      }
    }

    snaps.f1.f1Live = {
      eventName: "Italian Grand Prix",
      circuitName: "Autodromo Nazionale Monza",
      isLive: true,
      activeSession: "RACE",
      lap: 42,
      totalLaps: 53,
      sessions: [
        { name: "Practice 1", shortName: "FP1", state: "post", detail: "DONE" },
        { name: "Practice 2", shortName: "FP2", state: "post", detail: "DONE" },
        { name: "Practice 3", shortName: "FP3", state: "post", detail: "DONE" },
        { name: "Qualifying", shortName: "QUALI", state: "post", detail: "NOR POLE" },
        { name: "Grand Prix", shortName: "RACE", state: "in", detail: "L42/53" }
      ],
      runningOrder: [
        { pos: 1, driverName: "Max Verstappen", shortName: "Verstappen", code: "VER", constructorId: "red_bull", constructorName: "Red Bull Racing", gap: "LDR" },
        { pos: 2, driverName: "Lando Norris", shortName: "Norris", code: "NOR", constructorId: "mclaren", constructorName: "McLaren", gap: "+1.4s" },
        { pos: 3, driverName: "Charles Leclerc", shortName: "Leclerc", code: "LEC", constructorId: "ferrari", constructorName: "Ferrari", gap: "+3.8s" },
        { pos: 4, driverName: "Oscar Piastri", shortName: "Piastri", code: "PIA", constructorId: "mclaren", constructorName: "McLaren", gap: "+6.2s" },
        { pos: 5, driverName: "Lewis Hamilton", shortName: "Hamilton", code: "HAM", constructorId: "ferrari", constructorName: "Ferrari", gap: "+9.5s" },
        { pos: 6, driverName: "George Russell", shortName: "Russell", code: "RUS", constructorId: "mercedes", constructorName: "Mercedes", gap: "+12.1s" },
        { pos: 7, driverName: "Kimi Antonelli", shortName: "Antonelli", code: "ANT", constructorId: "mercedes", constructorName: "Mercedes", gap: "+15.4s" },
        { pos: 8, driverName: "Carlos Sainz", shortName: "Sainz", code: "SAI", constructorId: "williams", constructorName: "Williams", gap: "+18.9s" }
      ]
    }
    snaps.f1.f1Stints = [
      { code: "VER", stints: [{ compound: "M", lapStart: 1, lapEnd: 22 }, { compound: "H", lapStart: 23, lapEnd: 42 }] },
      { code: "NOR", stints: [{ compound: "M", lapStart: 1, lapEnd: 19 }, { compound: "H", lapStart: 20, lapEnd: 42 }] },
      { code: "LEC", stints: [{ compound: "S", lapStart: 1, lapEnd: 14 }, { compound: "M", lapStart: 15, lapEnd: 35 }, { compound: "S", lapStart: 36, lapEnd: 42 }] },
      { code: "PIA", stints: [{ compound: "M", lapStart: 1, lapEnd: 24 }, { compound: "H", lapStart: 25, lapEnd: 42 }] }
    ]

    var news = [
      {
        headline: "Title Race Tightens Across Europe & North America This Weekend",
        description: "Key matchups in London, Lisbon, Monza, and Boston headline a packed broadcast slate.",
        published: new Date(now - 3600000 * 2).toISOString(),
        url: "https://www.espn.com"
      },
      {
        headline: "Tactical Breakdown: High-Press Midfields & Tire Degradation Strategy",
        description: "How pressing triggers and one-stop Monza strategies are deciding tight margins.",
        published: new Date(now - 3600000 * 5).toISOString(),
        url: "https://www.espn.com"
      }
    ]

    for (var name in snaps) {
      snaps[name].news = news
      statuses[name] = { updatedMs: now, stale: false, error: "", failedLeagues: [], failedSources: 0 }
    }

    matchBundles = bundles
    sportStatus = statuses
    sportSnapshots = snaps
    nowMs = now
    lastRoundMs = now
    fetchedOnce = true
    failedRounds = 0
    loading = false
    notificationBaselinePending = false
    scheduleNextPoll()
  }

  // ---- Notifications & Anti-Spoiler Diffing -------------------------------
  function checkNotifications(sport) {
    var cfg = savedState[sport] || {}
    var matches = sportSnapshots[sport] ? sportSnapshots[sport].matches : []
    var diff = Model.diffMatchNotifications(matches, seenBySport[sport], {
      activeSport: sport,
      favoriteIds: cfg.teamIds || [],
      antiSpoiler: antiSpoiler || spoilerWindowHours > 0,
      nowMs: Date.now()
    })
    seenBySport[sport] = diff.nextSeen
    for (var i = 0; i < diff.notifications.length; i++) {
      var a = diff.notifications[i]
      // A basket every few seconds is noise, not news.
      var wanted = enableNotifications && !(a.kind === "score" && sport === "nba")
      if (wanted) sendWorkerRequest("notify", { title: a.title, body: a.body, urgency: a.urgency })
      if (a.kind === "score") {
        scoreFlashMatchId = a.matchId
        scoreFlashLabel = a.title
        flashResetTimer.restart()
      }
    }
  }

  Timer {
    id: flashResetTimer
    interval: 4500
    onTriggered: {
      root.scoreFlashMatchId = ""
      root.scoreFlashLabel = ""
    }
  }

  // ---- Polling Scheduler --------------------------------------------------
  Timer {
    id: refreshTimer
    onTriggered: root.startRound()
  }

  Timer {
    interval: 30000
    repeat: true
    running: root.surfaceVisible
    triggeredOnStart: true
    onTriggered: root.nowMs = Date.now()
  }

  Timer {
    id: tickerRotateTimer
    interval: 7500
    repeat: true
    running: root.showBarTicker && root.followedLiveMatches.length > 1
    onTriggered: root.tickerRotateIndex = (root.tickerRotateIndex + 1) % Math.max(1, root.followedLiveMatches.length)
  }

  function scheduleNextPoll() {
    if (!monitoringAllowed()) {
      refreshTimer.stop()
      return
    }
    var live = (surfaceVisible && !matchdayMode ? activeSportLiveMatches : []).concat(followedLiveMatches)
    var fast = Policy.shouldFastPoll(true, live.length, favoriteLive)
    var quickest = live.find(function(m) { return Policy.livePollIntervalMs(m.sport) === 15000 })
    var delay = Policy.nextPollDelay(true, surfaceVisible, savedState.refreshMinutes * 60000, fast, quickest ? quickest.sport : "football")
    delay = Math.min(delay, Policy.nextStartDelay(followedMatches, Date.now()))
    refreshTimer.interval = Math.max(15000, Policy.retryDelay(delay, failedRounds))
    refreshTimer.restart()
  }

  // ---- Actions & Controls -------------------------------------------------
  function switchSport(name) {
    var s = String(name || "").toLowerCase()
    if (s !== "matchday" && Fmt.SPORT_ORDER.indexOf(s) === -1) return
    matchdayMode = s === "matchday"
    showingSettings = false
    if (!matchdayMode && s !== activeSport) {
      activeSport = s
      syncSportSelectionFromState(s)
      ensureStandingsSelection()
      persistState()
    }
    if (!stateLoaded || mockMode) return
    if (monitoringAllowed()) hydrateThenRound()
  }

  function cycleSport(delta) {
    var ring = ["matchday"].concat(Fmt.SPORT_ORDER)
    var idx = Math.max(0, ring.indexOf(matchdayMode ? "matchday" : activeSport))
    switchSport(ring[(idx + delta + ring.length) % ring.length])
  }

  function refresh() {
    failedLogoKeys = {}
    startRound(true)
  }

  function setMockMode(enabled) {
    if (mockModeOverride === enabled) return
    mockModeOverride = enabled
    requestSerial++
    sportSnapshots = ({})
    sportStatus = ({})
    matchBundles = ({})
    seenBySport = {}
    notificationBaselinePending = true
    if (mockMode) finishMockRound()
    else hydrateThenRound()
  }

  function setHudVisible(visible) {
    var next = Boolean(visible)
    var dismissed = {}
    if (!next) for (var i = 0; i < followedLiveMatches.length; i++) dismissed[followedLiveMatches[i].id] = true
    hudDismissedIds = dismissed
    hudAutoShown = false
    if (!next) hudPinnedId = ""
    hudVisible = next
    if (next && !hudActiveMatch) showBanner("The HUD appears once there is a match to show")
  }

  // Opens the HUD for a followed match that went live, unless it was closed by
  // hand, and closes what it opened once nothing followed is live.
  function syncAutoHud() {
    if (!autoShowHudOnLive) return
    var wanted = followedLiveMatches.some(function(m) { return !hudDismissedIds[m.id] })
    if (wanted && !hudVisible) {
      hudAutoShown = true
      hudVisible = true
    } else if (hudAutoShown && !favoriteLive) {
      hudAutoShown = false
      hudVisible = false
    }
  }
  onFollowedLiveMatchesChanged: syncAutoHud()
  onAutoShowHudOnLiveChanged: syncAutoHud()
  onSurfaceVisibleChanged: reconcileMonitoring()

  function toggleHud() {
    setHudVisible(!hudVisible)
  }

  function nextHudMatch() {
    if (hudMatches.length > 1) hudCarouselIndex = (hudCarouselIndex + 1) % hudMatches.length
  }

  function prevHudMatch() {
    if (hudMatches.length > 1) hudCarouselIndex = (hudCarouselIndex - 1 + hudMatches.length) % hudMatches.length
  }

  function pinMatchToHud(matchId) {
    hudPinnedId = String(matchId || "")
    hudCarouselIndex = Math.max(0, hudMatches.findIndex(function(m) { return String(m.id) === hudPinnedId }))
    setHudVisible(true)
  }

  function togglePalette() {
    paletteVisible = !paletteVisible
  }

  function registerPanel(panel) {
    if (panels.indexOf(panel) === -1) panels = panels.concat([panel])
    activePanel = panel
  }

  function unregisterPanel(panel) {
    panels = panels.filter(function(p) { return p !== panel })
    if (activePanel === panel) activePanel = panels.length > 0 ? panels[panels.length - 1] : null
  }

  function toggleFollowTeam(sport, teamId) {
    var tid = String(teamId || "")
    if (!tid) return
    var ids = ((savedState[sport] || {}).teamIds || []).slice()
    var idx = ids.indexOf(tid)
    if (idx >= 0) ids.splice(idx, 1)
    else ids.push(tid)
    var next = Object.assign({}, savedState)
    next[sport] = Object.assign({}, next[sport], { teamIds: ids, teamId: ids[0] || "", teamName: "" })
    savedState = next
    if (sport === activeSport) selectedTeamIds = ids
    persistState()
    startRound()
  }

  function toggleFollowLeague(leagueId) {
    var lid = String(leagueId || "")
    if (!lid) return
    var ids = selectedLeagueIds.slice()
    var idx = ids.indexOf(lid)
    if (idx >= 0) {
      if (ids.length === 1) { showBanner("Keep at least one league"); return }
      ids.splice(idx, 1)
    } else {
      if (ids.length >= Model.MAX_LEAGUES) { showBanner("Up to " + Model.MAX_LEAGUES + " leagues at a time"); return }
      ids.push(lid)
    }
    selectedLeagueIds = ids
    persistState()
    startRound()
  }

  function setStandingsGroup(group) {
    standingsGroup = String(group || "")
    persistState()
  }

  function openMatchExternal(match) {
    if (!match) return
    var bc = match.broadcast || matchBroadcasts[match.id] || ""
    openExternalUrl(broadcastUrls[bc] || Model.matchExternalUrl(match))
  }

  function openExternalUrl(url) {
    var u = String(url || "").trim()
    if (u.indexOf("https://") !== 0) { showBanner("No page for this match"); return }
    sendWorkerRequest("open-url", { url: u }, function(resp) {
      if (!resp.ok) showBanner("The page could not be opened")
    })
  }

  function exportMatchIcs(match) {
    if (!match) return
    if (!match.time) { showBanner("The start time is not announced yet"); return }
    var title = match.sport === "f1"
      ? (match.raceName || "Formula 1 Grand Prix")
      : ((match.home ? match.home.name : "Home") + " vs " + (match.away ? match.away.name : "Away"))
    sendWorkerRequest("export-ics", {
      eventId: String(match.id || "match"),
      title: title,
      startIso: String(match.time),
      durationMinutes: match.sport === "mlb" ? 180 : 120,
      location: String(match.venue || match.circuitName || ""),
      description: String(match.leagueName || Fmt.sportLabel(match.sport))
    }, function(resp) {
      if (resp.ok && resp.data && resp.data.path) lastExportedIcsPath = String(resp.data.path)
      showBanner(resp.ok ? "Exported .ics calendar file" : "The calendar file could not be saved")
    })
  }

  function showBanner(text) {
    statusBannerText = text
    bannerClearTimer.restart()
  }

  Timer {
    id: bannerClearTimer
    interval: 3500
    onTriggered: root.statusBannerText = ""
  }

  function diagnosticInfo() {
    return Diagnostics.build({
      pluginVersion: pluginVersion,
      qtVersion: "6.x",
      sport: activeSport,
      provider: activeSport === "football" ? "FotMob" : (activeSport === "f1" ? "Jolpica" : "ESPN"),
      opened: panelOpened,
      mock: mockMode,
      platform: Qt.platform.os,
      loading: loading,
      persistenceError: persistenceError,
      errorMessage: errorMessage,
      hasData: allMatches.length > 0,
      fetchedOnce: fetchedOnce,
      loadedFromCache: loadedFromCache,
      lastUpdatedMs: lastUpdatedMs,
      failedSources: shownStatus.failedSources,
      knownCrests: Object.keys(knownLogoKeys).length,
      pendingCrests: missingLogos(500).length,
      backgroundUpdates: backgroundUpdates,
      showBarTicker: showBarTicker,
      showSpotlight: showSpotlight,
      showNewsWire: showNewsWire,
      antiSpoiler: antiSpoiler,
      enableNotifications: enableNotifications
    })
  }

  function copyDiagnosticInfo() {
    Quickshell.clipboardText = diagnosticInfo()
    showBanner("Diagnostic info copied")
  }

  function ipcThrottle() {
    var now = Date.now()
    if (now - lastIpcMutationMs < 200) return false
    lastIpcMutationMs = now
    return true
  }

  // ---- IpcHandler (preserves 100% of v1.5 IPC + adds v2.0 commands) -------
  IpcHandler {
    target: "miguel.omasports"

    function open(): void { if (root.activePanel) root.activePanel.openFromHotkey() }
    function close(): void { if (root.activePanel) root.activePanel.close() }
    function show(): void { if (root.activePanel) root.activePanel.openFromHotkey() }
    function hide(): void { if (root.activePanel) root.activePanel.close() }
    function toggle(): void { if (root.activePanel) root.activePanel.toggle() }
    function refresh(): void { if (root.ipcThrottle()) root.refresh() }
    function toggleSpoiler(): void { if (root.ipcThrottle()) root.togglePreference("antiSpoiler") }
    function toggleHud(): void { if (root.ipcThrottle()) root.toggleHud() }
    function hud(): void { root.toggleHud() }
    function getHudVisible(): bool { return root.hudVisible }
    function setHudVisible(v: bool): void { root.setHudVisible(v) }
    function palette(): void { root.togglePalette() }
    function togglePalette(): void { root.togglePalette() }
    function matchday(): void { root.switchSport("matchday") }
    function setMatchday(enabled: bool): void { root.switchSport(enabled ? "matchday" : root.activeSport) }
    function setMatchdayFilter(filterName: string): void { root.matchdayFilter = filterName }
    function setSubTab(name: string): void { root.activePitchSubTab = name; root.activeF1SubTab = name }
    function setSpoilerWindow(hours: int): void { root.setPreference("spoilerWindowHours", hours) }
    function toggleBackgroundUpdates(): void { if (root.ipcThrottle()) root.togglePreference("backgroundUpdates") }
    function toggleBarTicker(): void { if (root.ipcThrottle()) root.togglePreference("showBarTicker") }
    function toggleSpotlight(): void { if (root.ipcThrottle()) root.togglePreference("showSpotlight") }
    function toggleNewsWire(): void { if (root.ipcThrottle()) root.togglePreference("showNewsWire") }
    function setNotifications(enabled: bool): void { root.setPreference("enableNotifications", enabled) }
    function setMockMode(enabled: bool): void { root.setMockMode(enabled) }
    function sport(name: string): void { if (root.ipcThrottle()) root.switchSport(name) }
    function setSuppressFocus(suppress: bool): void { root.suppressFocus = suppress }
    function setTargetScreen(screenName: string): void { root.targetScreenName = screenName }
    function getActiveSport(): string { return root.matchdayMode ? "matchday" : root.activeSport }
    function getMockMode(): bool { return root.mockMode }
    function getPanelGeometry(): string { return root.activePanel && root.activePanel.getPanelGeometry ? root.activePanel.getPanelGeometry() : "{}" }
    function getUiRevision(): string { return root.pluginVersion }
    function getSpotlightDetails(): bool { return root.spotlightExpanded }
    function setSpotlightDetails(expanded: bool): void { root.spotlightExpanded = expanded }
    function getRecentExpanded(): bool { return root.recentExpanded }
    function setRecentExpanded(expanded: bool): void { root.recentExpanded = expanded }
    function getRoute(): string {
      if (root.showingSettings) return "settings"
      if (root.tabIndex === 1) return "live"
      if (root.tabIndex === 2) return "standings"
      if (root.tabIndex === 3) return "news"
      return "fixtures"
    }
    function getAntiSpoiler(): bool { return root.antiSpoiler }
    function getNotifications(): bool { return root.enableNotifications }
    function getBackgroundUpdates(): bool { return root.backgroundUpdates }
    function getBarTicker(): bool { return root.showBarTicker }
    function getSpotlight(): bool { return root.showSpotlight }
    function getNewsWire(): bool { return root.showNewsWire }
    function getSuppressFocus(): bool { return root.suppressFocus }
    function getTargetScreen(): string { return root.targetScreenName }
    function getOpened(): bool { return root.panelOpened }
    function getDiagnostics(): string { return root.diagnosticInfo() }
    function copyDiagnostics(): void { root.copyDiagnosticInfo() }
    function testNotification(): void { root.sendWorkerRequest("notify", { title: "OmaSports", body: "Live score notifications are active.", urgency: "normal" }) }
    function getScheduleSection(): string { return root.scheduleSubSection }
    function scheduleSection(sub: string): void {
      root.showingSettings = false
      root.matchdayMode = false
      root.tabIndex = 0
      root.scheduleSubSection = String(sub || "all")
    }
    function route(tabName: string): void {
      var t = String(tabName || "fixtures").toLowerCase()
      if (root.activePanel && !root.activePanel.opened) root.activePanel.open()
      if (t === "settings") { root.showingSettings = true; return }
      root.showingSettings = false
      root.matchdayMode = false
      if (t === "live") root.tabIndex = 1
      else if (t === "standings") root.tabIndex = 2
      else if (t === "news" && root.hasNews) root.tabIndex = 3
      else { root.tabIndex = 0; root.scheduleSubSection = t === "results" ? "recent" : "all" }
    }
    function exportIcs(): string {
      if (root.featuredMatch) root.exportMatchIcs(root.featuredMatch)
      return root.lastExportedIcsPath
    }
    function testMonitoringState(): string {
      return JSON.stringify({
        serial: root.requestSerial,
        loading: root.loading,
        baselinePending: root.notificationBaselinePending,
        polling: refreshTimer.running,
        retries: root.failedRounds > 0
      })
    }
    function testPausedCallbacks(): void { if (root.monitoringAllowed()) root.startRound() }
    function testMoveCursor(delta: int): void { if (root.activePanel && root.activePanel.activeView) root.activePanel.activeView.moveCursor(delta) }
    function testScrollY(): real { return root.activePanel && root.activePanel.activeView ? Number(root.activePanel.activeView.scrollY || 0) : 0 }
    function testSetStandingsGroup(group: string): void { root.setStandingsGroup(group) }
    function testStandingsGroup(): string { return root.standingsGroup }
  }

  // ---- Lazy Overlay Surfaces (Zero idle cost; fixes Omarchy 4.5 summon!) --
  Loader {
    id: hudLoader
    active: root.hudVisible
    source: Qt.resolvedUrl("components/MatchdayHud.qml")
    onLoaded: {
      if (item) item.service = root
    }
  }

  Loader {
    id: paletteLoader
    active: root.paletteVisible
    source: Qt.resolvedUrl("components/CommandPalette.qml")
    onLoaded: {
      if (item) item.service = root
    }
  }

  Component.onCompleted: {
    Store.registerService(root)
    workerProc.running = true
    loadState()
  }

  Component.onDestruction: {
    shuttingDown = true
    refreshTimer.stop()
    if (workerProc.running) {
      workerProc.write('{"id":0,"op":"shutdown"}\n')
    }
    Store.unregisterService(root)
  }
}
