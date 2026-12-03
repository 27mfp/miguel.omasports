import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "SportsModel.js" as Model
import "controllers/PanelPolicy.js" as Policy
import "controllers/PanelDiagnostics.js" as Diagnostics
import "controllers/PanelState.js" as PanelState
import "controllers/PanelDetails.js" as PanelDetails
import "ServiceBridge.js" as ServiceBridge

Panel {
  id: root
  moduleName: "miguel.omasports"
  ipcTarget: "miguel.omasports"
  manageIpc: false

  // Keep in sync with manifest.json (tests/manifest.mjs enforces this).
  readonly property string pluginVersion: "1.5.1"

  Theme { id: theme }

  property var anchorItem: null
  property bool openedFromHotkey: false
  property bool routedExplicitly: false
  property bool hudVisible: false
  property string hudDismissedMatchId: ""
  readonly property bool autoShowHudOnLive: setting("autoShowHudOnLive", false) === true
  readonly property string hudPositionSetting: {
    var pos = String(setting("hudPosition", "top-right") || "top-right")
    return (pos === "bottom-right" || pos === "top-center") ? pos : "top-right"
  }

  function publishHudSnapshot() {
    var fm = root.featuredMatch
    var fmId = fm && fm.id ? String(fm.id) : ""
    if (root.autoShowHudOnLive && root.favoriteTeamLive === true && !root.hudVisible && fmId !== "" && root.hudDismissedMatchId !== fmId) {
      root.hudVisible = true
    } else if (!root.favoriteTeamLive && root.hudDismissedMatchId !== "") {
      root.hudDismissedMatchId = ""
    }
    ServiceBridge.publish({
      favoriteLive: root.favoriteTeamLive === true,
      favoriteSummary: root.favoriteSummaryText || "",
      favoriteLiveState: root.favoriteLiveState || "",
      activeSportIcon: root.activeSportIcon || "⚽",
      antiSpoiler: root.antiSpoiler === true,
      hudVisible: root.hudVisible === true,
      hudPosition: root.hudPositionSetting,
      homeName: fm && fm.home ? (fm.home.shortName || fm.home.name || "") : "",
      awayName: fm && fm.away ? (fm.away.shortName || fm.away.name || "") : "",
      scoreText: fm ? (fm.scoreText || "") : "",
      liveTime: fm ? (fm.liveTime || "") : "",
      leagueName: fm ? (fm.leagueName || "") : ""
    })
  }

  function setHudVisible(visible) {
    var next = Boolean(visible)
    if (!next && root.featuredMatch && root.featuredMatch.id) {
      root.hudDismissedMatchId = String(root.featuredMatch.id)
    } else if (next) {
      root.hudDismissedMatchId = ""
    }
    root.hudVisible = next
    root.publishHudSnapshot()
  }

  function toggleHud() {
    root.setHudVisible(!root.hudVisible)
  }

  function openFromHud() {
    if (root.liveCount > 0) root.tabIndex = 1
    root.showingSettings = false
    root.open()
  }

  onFavoriteTeamLiveChanged: publishHudSnapshot()
  onFavoriteSummaryTextChanged: publishHudSnapshot()
  onFavoriteLiveStateChanged: publishHudSnapshot()
  onActiveSportIconChanged: publishHudSnapshot()
  onFeaturedMatchChanged: publishHudSnapshot()
  onAutoShowHudOnLiveChanged: publishHudSnapshot()
  onHudPositionSettingChanged: publishHudSnapshot()

  // Long slates (a full MLB week, an F1 season) must scroll instead of
  // stretching the card to the whole screen: cap content at ~72% of the
  // usable height (floor guards tiny/unknown geometries)
  readonly property double maxPanelContentHeight: panel && panel.availableCardHeight > 0
    ? Math.max(Style.space(320), Math.round(panel.availableCardHeight * 0.72))
    : Infinity

  // The bar tracks the widget mounted in its slot — BarWidget.qml — not this
  // nested panel, so popout coordination and switchPanelFrom must identify
  // the host widget (same contract as omarchy.weather).
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  // Theme colors
  readonly property color fgColor: root.bar && root.bar.barForeground ? root.bar.barForeground : Commons.Color.foreground
  readonly property color bgColor: Commons.Color.background
  readonly property color urgentColor: root.bar && root.bar.urgent ? root.bar.urgent : Commons.Color.urgent

  readonly property string userHome: {
    var h = ""
    try {
      if (typeof Quickshell !== "undefined" && Quickshell && typeof Quickshell.env === "function") {
        h = Quickshell.env("HOME") || ""
      }
    } catch (e) {}
    return h || Model.safeHome()
  }
  property string secureHome: ""

  readonly property string secureHelperPath: {
    var value = String(Qt.resolvedUrl("secure_io.py") || "")
    if (value.indexOf("file://") === 0) value = value.slice(7)
    try { return decodeURIComponent(value) } catch (e) { return value }
  }

  function secureCommand(args) {
    return ["/usr/bin/python3", "-I", "-S", root.secureHelperPath].concat(args || [])
  }

  function secureFetchCommand(url, maxBytes, timeoutSeconds, userAgent, noCache) {
    var args = ["fetch", "--url", String(url), "--max-bytes", String(maxBytes), "--timeout", String(timeoutSeconds || 12)]
    if (userAgent) args.push("--user-agent", String(userAgent))
    if (noCache) args.push("--no-cache")
    return secureCommand(args)
  }

  function secureToolCommand(tool, args) {
    return secureCommand(["exec-tool", String(tool)].concat(args || []))
  }

  // Optional background polling (from user favorites state or widget settings)
  property bool backgroundUpdates: (savedState && savedState.backgroundUpdates !== undefined)
    ? (savedState.backgroundUpdates === true)
    : (setting("backgroundUpdates", true) === true)
  property bool notificationBaselinePending: true
  onBackgroundUpdatesChanged: if (root.stateLoaded) root.reconcileMonitoring()

  function monitoringAllowed() {
    return root.opened || root.backgroundUpdates
  }

  function reconcileMonitoring() {
    if (!monitoringAllowed()) {
      // Invalidate deferred callbacks as well as stopping the current jobs.
      requestSerial++
      stopNetworkWorkers()
      cancelPendingNotifications()
      refreshTimer.stop()
      loading = false
      notificationBaselinePending = true
      return
    }
    scheduleNextPoll()
    if (stateLoaded && !loading && (notificationBaselinePending || needsAutoRefresh() || allMatches.length === 0))
      refresh()
  }

  function toggleBackgroundUpdates() {
    backgroundUpdates = !backgroundUpdates
    persistState()
    scheduleNextPoll()
  }

  // Live score on bar and spotlight cards display preferences
  property bool showBarTicker: (savedState && savedState.showBarTicker !== undefined)
    ? (savedState.showBarTicker === true)
    : (setting("showBarTicker", true) === true)
  property bool showSpotlight: (savedState && savedState.showSpotlight !== undefined)
    ? (savedState.showSpotlight === true)
    : true

  function toggleBarTicker() {
    showBarTicker = !showBarTicker
    persistState()
  }

  function toggleSpotlight() {
    showSpotlight = !showSpotlight
    persistState()
  }

  // Bar positioning: "auto" (render under icon if placed on edges, center if near screen center),
  // "icon" (always anchor under the bar icon), or "center" (always center on screen)
  readonly property string panelPositionSetting: setting("panelPosition", "auto")
  readonly property bool shouldCenterOnBar: {
    if (panelPositionSetting === "center") return true
    if (panelPositionSetting === "icon" || panelPositionSetting === "anchor") return false
    if (!panel || panel.screenW <= 0 || !root.anchorItem) return true
    var iconCenterX = panel.anchorScreenPos.x + panel.anchorW / 2
    var screenCenterX = panel.screenW / 2
    return Math.abs(iconCenterX - screenCenterX) < (panel.screenW * 0.15)
  }

  // Mock mode: OMASPORTS_MOCK=1 runs the whole panel on a deterministic built-in
  // simulation (no network) — live matches evolve, a goal is scored mid-session,
  // and a kickoff happens 12 minutes in. For development and UI testing.
  property bool mockModeOverride: false
  property var mockPreTestState: null
  readonly property bool mockMode: mockModeOverride || Quickshell.env("OMASPORTS_MOCK") === "1"

  // Testing & focus suppression for headless/autonomous runs
  property bool suppressFocus: false
  property string targetScreenName: ""
  property var targetScreen: {
    if (!targetScreenName) return null
    var screens = Quickshell.screens || []
    for (var i = 0; i < screens.length; i++) {
      if (screens[i].name === targetScreenName) return screens[i]
    }
    return null
  }

  // ---- Active Sport & Saved State ---------------------------------------
  property string activeSport: "football"
  readonly property var activeSportMeta: Model.sportMeta(activeSport)
  readonly property string activeSportIcon: activeSportMeta.icon
  property string scheduleSubSection: "all"

  property var savedState: Model.defaultState()
  property bool stateLoaded: false
  // Snapshot of the last state we wrote ourselves, so our own FileView writes
  // can be distinguished from external edits (which trigger a fresh round)
  property string ignoredStateSignature: ""
  property var selectedLeagueIds: ["47"]
  property var selectedTeamIds: []
  property string standingsLeagueId: "47"
  property bool antiSpoiler: false
  onAntiSpoilerChanged: {
    if (antiSpoiler) {
      revealedMatchIds = ({})
      cancelPendingNotifications()
    }
    publishHudSnapshot()
  }
  property bool enableNotifications: true
  property var revealedMatchIds: ({})
  property var lastSeenMatches: ({})
  property var notificationQueue: []
  property bool notificationToolAvailable: true
  property bool notificationWarningShown: false
  property string persistenceError: ""
  property string pendingStatePayload: ""

  // Match and standings storage
  property var allMatches: []
  property var teamMatchesRaw: []
  property bool loading: false
  property string errorMessage: ""
  property var failedLeagues: []
  property date lastUpdated: new Date(0)
  property bool loadedFromCache: false

  // Standings data
  property var lastPages: []
  property var multiSportStandings: ({})
  property var f1RaceWinners: ({})
  property double f1WinnersFetchedAt: 0
  property double f1DriversFetchedAt: 0
  property double f1ConstructorsFetchedAt: 0
  property string f1CalendarRaw: ""

  // Per-match enrichment for football
  property var matchDetails: ({})
  property var detailQueue: []

  // Multi-feature enrichment properties
  property var matchBroadcasts: ({})
  property var matchLeaders: ({})
  property var matchEvents: ({})
  property var matchForm: ({})
  property var matchStats: ({})
  property var f1Podium: []
  property var f1Pole: null
  property var leagueNews: []
  property bool showNewsWire: true

  function toggleNewsWire() {
    showNewsWire = !showNewsWire
    persistState()
  }

  // Runtime-only override used by the headless visual harness. It avoids
  // restarting the user's shell just to select deterministic mock payloads;
  // the override is never persisted.
  function setMockModeForTesting(enabled) {
    var next = enabled === true
    if (mockModeOverride === next) return
    if (next) {
      mockPreTestState = {
        allMatches: allMatches,
        teamMatchesRaw: teamMatchesRaw,
        lastPages: lastPages,
        multiSportStandings: multiSportStandings,
        f1RaceWinners: f1RaceWinners,
        f1CalendarRaw: f1CalendarRaw,
        f1WinnersFetchedAt: f1WinnersFetchedAt,
        f1DriversFetchedAt: f1DriversFetchedAt,
        f1ConstructorsFetchedAt: f1ConstructorsFetchedAt,
        matchDetails: matchDetails,
        matchBroadcasts: matchBroadcasts,
        matchLeaders: matchLeaders,
        matchEvents: matchEvents,
        matchForm: matchForm,
        matchStats: matchStats,
        f1Podium: f1Podium,
        f1Pole: f1Pole,
        leagueNews: leagueNews,
        lastSeenMatches: lastSeenMatches,
        // Pending external sends are transient and must not be replayed.
        detailQueue: detailQueue,
        loading: loading,
        lastUpdated: lastUpdated,
        loadedFromCache: loadedFromCache,
        errorMessage: errorMessage,
        failedLeagues: failedLeagues
      }
      cancelPendingNotifications()
      Model.resetMockClock(Date.parse("2026-10-08T18:00:00Z"))
      mockModeOverride = true
      nowMs = Date.parse("2026-10-08T18:00:00Z")
      requestSerial++
      stopNetworkWorkers()
      loading = false
      allMatches = []
      teamMatchesRaw = []
      lastUpdated = new Date(0)
      errorMessage = ""
      return
    }

    mockModeOverride = false
    Model.resetMockClock(0)
    nowMs = Date.now()
    var prior = mockPreTestState
    mockPreTestState = null
    if (!prior) return
    allMatches = prior.allMatches
    teamMatchesRaw = prior.teamMatchesRaw
    lastPages = prior.lastPages
    multiSportStandings = prior.multiSportStandings
    f1RaceWinners = prior.f1RaceWinners
    f1CalendarRaw = prior.f1CalendarRaw
    f1WinnersFetchedAt = prior.f1WinnersFetchedAt
    f1DriversFetchedAt = prior.f1DriversFetchedAt
    f1ConstructorsFetchedAt = prior.f1ConstructorsFetchedAt
    matchDetails = prior.matchDetails
    matchBroadcasts = prior.matchBroadcasts
    matchLeaders = prior.matchLeaders
    matchEvents = prior.matchEvents
    matchForm = prior.matchForm
    matchStats = prior.matchStats
    f1Podium = prior.f1Podium
    f1Pole = prior.f1Pole
    leagueNews = prior.leagueNews
    lastSeenMatches = prior.lastSeenMatches
    cancelPendingNotifications()
    detailQueue = prior.detailQueue
    // The snapshotted request was canceled on entry; never revive its flag.
    loading = false
    lastUpdated = prior.lastUpdated
    loadedFromCache = prior.loadedFromCache
    errorMessage = prior.errorMessage
    failedLeagues = prior.failedLeagues
    if (prior.loading) forceRefresh()
    else scheduleNextPoll()
  }

  // Crest disk-cache bookkeeping: keys already on disk are never re-downloaded
  property var knownLogoKeys: ({})
  property var pendingLogoKeys: []
  property bool tearingDown: false
  property bool logoScanDone: false

  readonly property bool hasData: allMatches.length > 0
  // A completed fetch with zero games (off-season, quiet window) must read as
  // "nothing scheduled", never as "you haven't configured anything yet"
  readonly property bool fetchedOnce: root.lastUpdated.getTime() > 0
  readonly property var baseTeamOptions: Model.teamOptionsForSport(activeSport, allMatches)

  function teamNameFor(id) {
    var str = String(id || "").toLowerCase()
    if (!str) return ""
    for (var i = 0; i < baseTeamOptions.length; i++) {
      if (String(baseTeamOptions[i].value).toLowerCase() === str) return baseTeamOptions[i].label
    }
    for (var j = 0; j < allMatches.length; j++) {
      var m = allMatches[j]
      if (m && m.home && String(m.home.id).toLowerCase() === str) return m.home.name
      if (m && m.away && String(m.away.id).toLowerCase() === str) return m.away.name
    }
    // Standings rows carry display names for ids outside the static catalog
    // (e.g. F1 drivers), so a favorite never falls back to its raw id.
    for (var group in multiSportStandings) {
      var rows = Model.arrayFrom(multiSportStandings[group])
      for (var r = 0; r < rows.length; r++) {
        if (rows[r] && String(rows[r].id).toLowerCase() === str && rows[r].name) return rows[r].name
      }
    }
    return String(id)
  }

  // Combined team options ensuring saved favorites are always present and searchable
  readonly property var combinedTeamOptions: {
    var base = Model.arrayFrom(baseTeamOptions)
    var ids = Model.arrayFrom(selectedTeamIds)
    var seen = {}
    for (var b = 0; b < base.length; b++) seen[String(base[b].value).toLowerCase()] = true

    for (var k = 0; k < ids.length; k++) {
      var curId = String(ids[k]).toLowerCase()
      if (!seen[curId]) {
        seen[curId] = true
        base.unshift({ value: ids[k], label: root.teamNameFor(ids[k]), description: "Saved favorite" })
      }
    }
    return base
  }

  // ---- Fixtures League / Matchday / Team Filter --------------------------
  property string fixtureFilterId: activeSport === "f1" ? "all" : (selectedTeamIds.length > 0 ? "team" : "all")

  readonly property var fixtureFilterOptions: {
    var opts = []
    if (activeSport === "f1") {
      opts.push({ value: "all", label: "🏁 Grand Prix Calendar" })
      if (selectedTeamIds.length > 0) {
        opts.push({ value: "team", label: "★ " + (root.teamNameFor(selectedTeamIds[0]) || "Followed Driver") })
      }
      return opts
    }

    if (selectedTeamIds.length > 0) {
      if (selectedTeamIds.length === 1) {
        opts.push({ value: "team", label: "★ " + root.teamNameFor(selectedTeamIds[0]) })
      } else {
        opts.push({ value: "team", label: "★ All followed (" + selectedTeamIds.length + ")" })
        for (var f = 0; f < selectedTeamIds.length; f++) {
          opts.push({ value: "fav_" + selectedTeamIds[f], label: "★ " + root.teamNameFor(selectedTeamIds[f]) })
        }
      }
    }
    opts.push({ value: "all", label: "🏆 All " + activeSportMeta.label })
    if (activeSport === "football") {
      var ids = Model.arrayFrom(selectedLeagueIds)
      for (var i = 0; i < ids.length; i++) {
        opts.push({ value: String(ids[i]), label: Model.leagueLabel(ids[i]) })
      }
    }
    return opts
  }

  // Derived lists are plain properties refreshed through refreshDerivedLists()
  // instead of auto-re-evaluating bindings: provider refreshes build fresh
  // arrays even when nothing visible changed, and a new array identity makes
  // every Repeater destroy and recreate all of its delegates
  readonly property var latestMatchesById: {
    var map = {}
    for (var i = 0; i < allMatches.length; i++) {
      var m = allMatches[i]
      if (m && m.id) map[String(m.id)] = m
    }
    return map
  }
  property var activeFixturesList: []
  property var matchGroups: []
  property var liveList: []
  property var teamMatches: []
  property double nextKickoffMs: -1
  property var nextKickoffMatch: null

  function refreshDerivedLists() {
    // Followed-team schedule (multi-competition). F1 uses the full calendar
    // once a driver/constructor is followed: every favourite contests every GP.
    var tm
    if (activeSport === "f1") tm = selectedTeamIds.length > 0 ? allMatches : []
    else if (teamMatchesRaw && teamMatchesRaw.length > 0) tm = teamMatchesRaw
    else if (selectedTeamIds.length > 0) tm = Model.matchesForTeam(allMatches, selectedTeamIds, activeSport)
    else tm = []
    if (!Model.sameMatches(teamMatches, tm)) teamMatches = tm

    // Fixtures under the current filter
    var fx
    if (activeSport === "f1") fx = allMatches
    else if (fixtureFilterId === "team" && selectedTeamIds.length > 0) fx = tm
    else if (fixtureFilterId.indexOf("fav_") === 0) fx = Model.matchesForTeam(allMatches, fixtureFilterId.slice(4), activeSport)
    else if (fixtureFilterId === "all") fx = allMatches
    else fx = Model.matchesForLeague(allMatches, fixtureFilterId)
    if (!Model.sameMatches(activeFixturesList, fx)) activeFixturesList = fx

    var groups = Model.groupMatches(fx)
    if (!Model.sameGroups(matchGroups, groups)) matchGroups = groups

    var live = Model.liveMatches(allMatches, matchDetails, root.mockModeOverride ? root.nowMs : Date.now())
    if (!Model.sameMatches(liveList, live)) liveList = live

    // Standings table for the active selection
    var rows = computeStandingsRows()
    if (!Model.sameRows(standingsRows, rows)) standingsRows = rows

    refreshNextKickoff()
  }

  function refreshNextKickoff() {
    // Reconsider only when data changes or the selected kickoff passes.
    var bestT = Infinity
    var bestM = null
    for (var i = 0; i < allMatches.length; i++) {
      var m = allMatches[i]
      if (!m || m.status !== "upcoming") continue
      var t = Date.parse(m.time || "")
      if (isNaN(t) || t <= root.nowMs || t >= bestT) continue
      bestT = t
      bestM = m
    }
    if (bestT !== root.nextKickoffMs) root.nextKickoffMs = bestT
    if (bestM !== root.nextKickoffMatch) root.nextKickoffMatch = bestM
  }

  // Recompute derived state whenever any input changes. Qt.callLater coalesces
  // bursts (e.g. 16 detail responses landing back-to-back) into one pass.
  onAllMatchesChanged: Qt.callLater(refreshDerivedLists)
  onTeamMatchesRawChanged: Qt.callLater(refreshDerivedLists)
  onSelectedTeamIdsChanged: Qt.callLater(refreshDerivedLists)
  onFixtureFilterIdChanged: Qt.callLater(refreshDerivedLists)
  onActiveSportChanged: {
    focusSection = 0
    resetContentScroll()
    Qt.callLater(refreshDerivedLists)
  }
  onMatchDetailsChanged: Qt.callLater(refreshDerivedLists)
  onMultiSportStandingsChanged: Qt.callLater(refreshDerivedLists)
  onLastPagesChanged: Qt.callLater(refreshDerivedLists)
  onStandingsLeagueIdChanged: {
    resetContentScroll()
    Qt.callLater(refreshDerivedLists)
  }

  readonly property string activeFixtureHeader: {
    if (activeSport === "f1") return "RACE CALENDAR"
    if (fixtureFilterId === "team" && selectedTeamIds.length > 0) return "MATCH SCHEDULE"
    if (fixtureFilterId === "all") return "SCHEDULE"
    var lName = Model.leagueLabel(fixtureFilterId).toUpperCase()
    var list = Model.matchesForLeague(allMatches, fixtureFilterId)
    var nextRound = ""
    for (var i = 0; i < list.length; i++) {
      if (list[i].status === "upcoming" && list[i].round) {
        nextRound = list[i].round
        break
      }
    }
    if (nextRound) return lName + " · MATCHDAY " + nextRound
    return lName + " FIXTURES"
  }

  property bool setupExpanded: false
  readonly property bool setupEditorVisible: setupExpanded
    || selectedTeamIds.length === 0
    || (activeSport === "football" && selectedLeagueIds.length === 0)

  // ---- Tabs ---------------------------------------------------------------
  property int tabIndex: 0
  property bool showingSettings: false
  function toggleSettingsTab() {
    showingSettings = !showingSettings
  }

  function resetContentScroll() {
    if (scroll) scroll.contentY = 0
  }

  onShowingSettingsChanged: resetContentScroll()

  onTabIndexChanged: {
    resetContentScroll()
    focusSection = 0
    if (stateLoaded) persistState()
  }
  readonly property var tabOptions: [
    { value: "team", label: "Fixtures", icon: "★" },
    { value: "live", label: "Live" + (root.liveCount > 0 ? " (" + root.liveCount + ")" : ""), icon: "●" },
    { value: "table", label: "Standings", icon: "󰝘" }
  ]
  readonly property int liveCount: liveList.length

  // Live Adaptive Clock: 1s with live matches for smooth clock ticks,
  // 15s when open with no live games (saves 93% idle wakeups), 60s when closed
  property double nowMs: Date.now()
  Timer {
    id: clockTicker
    interval: root.opened ? (root.liveCount > 0 ? 1000 : 15000) : (root.favoriteTeamLive ? 10000 : 60000)
    running: true
    repeat: true
    onTriggered: {
      if (!root.mockModeOverride) root.nowMs = Date.now()
      if (root.nextKickoffMatch && root.nextKickoffMs <= root.nowMs) root.refreshNextKickoff()
      if (root.enableNotifications && root.backgroundUpdates && root.allMatches.length > 0 && !root.notificationBaselinePending && !root.loading) {
        root.checkScoreNotifications()
      }
    }
  }

  readonly property string nextKickoffText: {
    // Nearest kickoff resolved once per data change (see refreshDerivedLists);
    // this binding only re-formats the countdown as the clock ticks
    var best = root.nextKickoffMatch
    if (!best || !(root.nextKickoffMs > root.nowMs)) return ""
    var countdown = Model.formatCountdown(best.time, root.nowMs)
    return Model.matchLine(best) + (countdown ? " (in " + countdown + ")" : "")
  }

  readonly property var standingsOptions: {
    var opts = []
    if (activeSport === "football") {
      var ids = Model.arrayFrom(selectedLeagueIds)
      for (var i = 0; i < ids.length; i++) {
        var id = String(ids[i])
        opts.push({ value: id, label: Model.leagueLabel(id) })
      }
    } else if (activeSport === "nba" || activeSport === "nhl") {
      opts.push({ value: "Eastern Conference", label: "Eastern Conference" })
      opts.push({ value: "Western Conference", label: "Western Conference" })
    } else if (activeSport === "f1") {
      opts.push({ value: "Drivers", label: "Drivers Championship" })
      opts.push({ value: "Constructors", label: "Constructors Championship" })
    } else if (activeSport === "nfl") {
      opts.push({ value: "American Football Conference", label: "AFC" })
      opts.push({ value: "National Football Conference", label: "NFC" })
    } else if (activeSport === "mlb") {
      opts.push({ value: "American League", label: "American League" })
      opts.push({ value: "National League", label: "National League" })
    }
    return opts
  }

  property var standingsRows: []

  // The lighter accent swatch in the table legend only makes sense when the
  // current table actually carries play-in/podium seeds
  readonly property bool standingsHasPlayin: {
    for (var i = 0; i < standingsRows.length; i++)
      if (standingsRows[i] && standingsRows[i].zone === "playin") return true
    return false
  }

  function computeStandingsRows() {
    var id = String(standingsLeagueId || "")
    if (activeSport === "football") {
      for (var i = 0; i < lastPages.length; i++) {
        var page = lastPages[i]
        if (page && page.league && String(page.league.id) === id)
          return Model.arrayFrom(page.standings)
      }
      return []
    }
    if (activeSport === "f1") {
      var f1Key = (id === "Constructors" || id.indexOf("Construct") !== -1) ? "Constructors" : "Drivers"
      if (multiSportStandings && multiSportStandings[f1Key] && multiSportStandings[f1Key].length > 0) {
        return Model.arrayFrom(multiSportStandings[f1Key])
      }
      for (var f in multiSportStandings) {
        if (multiSportStandings[f] && multiSportStandings[f].length > 0)
          return Model.arrayFrom(multiSportStandings[f])
      }
      return []
    }
    if (multiSportStandings && multiSportStandings[id]) {
      return Model.arrayFrom(multiSportStandings[id])
    }
    for (var k in multiSportStandings) {
      if (multiSportStandings[k] && multiSportStandings[k].length > 0)
        return Model.arrayFrom(multiSportStandings[k])
    }
    return []
  }

  // Driver standings summary for F1 spotlight
  readonly property var favoriteDriverStanding: {
    if (activeSport !== "f1" || selectedTeamIds.length === 0) return null
    var drivers = (multiSportStandings && multiSportStandings["Drivers"]) || []
    var ids = Model.arrayFrom(selectedTeamIds)
    for (var i = 0; i < drivers.length; i++) {
      var d = drivers[i] || {}
      for (var j = 0; j < ids.length; j++) {
        var fav = String(ids[j] || "").toLowerCase()
        if (String(d.id || "").toLowerCase() === fav
            || String(d.shortName || "").toLowerCase() === fav
            || String(d.name || "").toLowerCase() === fav
            || String(d.teamId || "").toLowerCase() === fav) return d
      }
    }
    return null
  }

  // ---- Fetch round bookkeeping -------------------------------------------
  property int requestSerial: 0
  property var roundQueue: []
  property int nextDispatch: 0
  property var roundResults: ({})
  property var retryCounts: ({})
  property var pendingRetryIds: []
  property int espnRetryCount: 0
  property int espnRetrySerial: 0
  property string espnSportPath: ""
  property string espnSportCode: ""
  property string espnDefaultName: ""
  // Per-day scoreboard fetches still pending / payloads collected this round
  property var espnDayQueue: []
  property var espnDayPayloads: []
  property int espnDayFailures: 0
  property string espnCurrentDay: ""
  property var espnScoreCache: ({})
  property var espnStandingsCache: ({})
  property int f1RetryCount: 0
  property int f1RetrySerial: 0

  // Football fast polling refreshes only leagues containing a live followed
  // match. Team pages are fetched sequentially so every selected favorite is
  // represented without creating an unbounded process fan-out.
  property bool scopedFootballRound: false
  property var teamFetchQueue: []
  property int teamFetchIndex: 0
  property var teamRetryCounts: ({})
  property int teamRetrySerial: 0
  property string teamRetryId: ""
  property bool teamFetchActive: false
  property bool teamFetchIsRound: false
  property bool teamFetchFailed: false

  // ---- Focus navigation ---------------------------------------------------
  property int focusSection: 0

  readonly property var sortedLeagueOptions: {
    var raw = Model.leagues()
    var selected = Model.arrayFrom(selectedLeagueIds)
    var selectedSet = {}
    for (var s = 0; s < selected.length; s++) {
      selectedSet[String(selected[s])] = true
    }

    var selectedList = []
    var unselectedList = []

    for (var i = 0; i < raw.length; i++) {
      var item = raw[i]
      var val = String(item.value)
      if (selectedSet[val]) {
        selectedList.push({
          value: item.value,
          label: item.label,
          description: (item.description ? item.description + " · " : "") + "Selected",
          region: item.region
        })
      } else {
        unselectedList.push(item)
      }
    }

    return selectedList.concat(unselectedList)
  }

  // teamMatches is maintained by refreshDerivedLists() (stable identity). The
  // visibility gate in MatchSpotlight already requires favorites-or-F1, so a
  // bare `allMatches` fallback here would silently surface any league match.
  readonly property var featuredMatch: teamMatches.length > 0 ? Model.featuredMatchForTeam(teamMatches) : null
  readonly property string selectedTeamName: selectedTeamIds.length > 0 ? root.teamNameFor(selectedTeamIds[0]) : ""
  readonly property string selectedLeagueNames: selectedLeagueNameList()

  // Bar badge + summary — driven ONLY by followed teams. An unrelated league
  // game must never claim the bar slot (or trigger fast polling); with no
  // favorites selected the bar shows just the sport icon.
  readonly property bool favoriteTeamLive: {
    for (var i = 0; i < teamMatches.length; i++)
      if (teamMatches[i] && teamMatches[i].status === "live") return true
    return false
  }
  readonly property string favoriteLiveState: {
    if (root.antiSpoiler || !favoriteTeamLive) return ""
    for (var i = 0; i < teamMatches.length; i++) {
      var m = teamMatches[i]
      if (m && m.status === "live") {
        return Model.matchLiveStateForTeams(m, selectedTeamIds)
      }
    }
    return ""
  }
  readonly property string favoriteSummaryText: {
    if (selectedTeamIds.length === 0) return ""
    if (favoriteTeamLive) {
      for (var i = 0; i < teamMatches.length; i++) {
        var m = teamMatches[i]
        if (!m || m.status !== "live") continue
        var h = (m.home.shortName || m.home.name).slice(0, 3).toUpperCase()
        var a = (m.away.shortName || m.away.name).slice(0, 3).toUpperCase()
        // Anti-spoiler masks the bar ticker exactly like goal notifications:
        // the bar is as bystander-visible as a toast, so an opted-out user
        // gets the clock without the scoreline
        var score = root.antiSpoiler ? "••••" : (m.scoreText || "0–0")
        return h + " " + score + " " + a + " " + Model.interpolateLiveTime(m, root.nowMs, root.lastUpdated.getTime())
      }
    }
    if (teamMatches.length === 0) return ""
    var first = teamMatches[0]
    var status = Model.matchStatusText(first)
    var tLabel = first.home && Model.isFollowedTeam(first.home.id, selectedTeamIds) ? (first.home.shortName || first.home.name) : (first.away ? (first.away.shortName || first.away.name) : (selectedTeamName || (first.home ? first.home.name : "")))
    return tLabel + " · " + status + (root.antiSpoiler && first.status !== "upcoming" ? " · result hidden" : (first.scoreText && first.status !== "upcoming" ? " " + first.scoreText : ""))
  }

  readonly property var refreshIntervalOptions: Model.refreshIntervalOptions()

  function switchSport(sportValue) {
    var next = String(sportValue || "").toLowerCase()
    var valid = false
    var sportsList = Model.sports()
    for (var i = 0; i < sportsList.length; i++) {
      if (sportsList[i].value === next) { valid = true; break }
    }
    // Ignore unknown values (e.g. bad IPC input) — they would otherwise leave
    // the round dispatcher with no worker and the spinner stuck forever
    if (!valid || activeSport === next) return
    cancelPendingNotifications()
    activeSport = next
    savedState.sport = activeSport
    restoreSportSelections()
    fixtureFilterId = activeSport === "f1" ? "all" : (selectedTeamIds.length > 0 ? "team" : "all")
    scheduleSubSection = "all"
    persistState()
    allMatches = []
    teamMatchesRaw = []
    multiSportStandings = {}
    f1RaceWinners = {}
    f1WinnersFetchedAt = 0
    f1DriversFetchedAt = 0
    f1ConstructorsFetchedAt = 0
    f1CalendarRaw = ""
    lastPages = []
    matchDetails = {}
    matchBroadcasts = {}
    matchLeaders = {}
    matchEvents = {}
    matchForm = {}
    matchStats = {}
    f1Podium = []
    f1Pole = null
    leagueNews = []
    lastSeenMatches = {}
    ensureStandingsSelection()
    forceRefresh()
  }

  function restoreSportSelections() {
    if (activeSport === "football") {
      var fb = savedState.football || {}
      selectedLeagueIds = Model.normalizeLeagueIds(fb.leagueIds)
      selectedTeamIds = Model.normalizeTeamIds(fb.teamIds || (fb.teamId ? [fb.teamId] : []))
      standingsLeagueId = String(fb.standingsLeagueId || selectedLeagueIds[0])
      if (fb.tab === "settings") root.tabIndex = 3
      else if (fb.tab === "standings") root.tabIndex = 2
      else if (fb.tab === "live") root.tabIndex = 1
      else root.tabIndex = 0
    } else if (activeSport === "f1") {
      var f1 = savedState.f1 || {}
      selectedTeamIds = Model.normalizeTeamIds(f1.teamIds || (f1.teamId ? [f1.teamId] : []))
      standingsLeagueId = String(f1.standingsGroup || "Drivers")
      if (f1.tab === "settings") root.tabIndex = 3
      else if (f1.tab === "standings") root.tabIndex = 2
      else if (f1.tab === "live") root.tabIndex = 1
      else root.tabIndex = 0
    } else {
      var sp = savedState[activeSport] || {}
      selectedTeamIds = Model.normalizeTeamIds(sp.teamIds || (sp.teamId ? [sp.teamId] : []))
      standingsLeagueId = String(sp.standingsGroup || (standingsOptions.length > 0 ? standingsOptions[0].value : ""))
      if (sp.tab === "settings") root.tabIndex = 3
      else if (sp.tab === "standings") root.tabIndex = 2
      else if (sp.tab === "live") root.tabIndex = 1
      else root.tabIndex = 0
    }
    // Re-derive the fixtures filter: a dropdown interaction breaks the
    // property's initial binding, so a later state reload (external edit,
    // re-open) would otherwise carry the previous sport's filter and render
    // an empty Fixtures list despite fresh data
    fixtureFilterId = activeSport === "f1" ? "all" : (selectedTeamIds.length > 0 ? "team" : "all")
  }

  function toggleSpoiler() {
    antiSpoiler = !antiSpoiler
    savedState.antiSpoiler = antiSpoiler
    persistState()
  }

  function revealMatch(matchId) {
    revealedMatchIds = Model.dictSet(revealedMatchIds, String(matchId), true)
  }

  // Score rows use a toggle callback so pointer activation can reveal a
  // concealed score and hide it again without duplicating state logic in QML.
  function toggleRevealScore(matchId) {
    var key = String(matchId)
    if (revealedMatchIds[key] === true)
      revealedMatchIds = Model.dictDelete(revealedMatchIds, key)
    else
      revealedMatchIds = Model.dictSet(revealedMatchIds, key, true)
  }

  // Which F1 weekend cards have their sessions timetable unfolded
  property var f1ExpandedIds: ({})

  function toggleF1Expand(matchId) {
    var key = String(matchId)
    var next = f1ExpandedIds[key] ? Model.dictDelete(f1ExpandedIds, key) : Model.dictSet(f1ExpandedIds, key, true)
    f1ExpandedIds = next
  }

  // ---- Navigation ---------------------------------------------------------
  // Focus sections are derived from what is actually visible: a collapsed
  // setup editor or a non-football sport must not own keyboard stops. Rows
  // (fixtures/live cards) trail the chrome sections and open with Enter.
  readonly property var focusSections: {
    if (root.showingSettings) return ["settings"]
    var s = ["tabs", "sports", "refresh", "settings"]
    if (root.selectedTeamIds.length > 0 || (root.activeSport === "football" && root.selectedLeagueIds.length > 0)) s.push("setup")
    if (root.activeSport === "football" && root.setupEditorVisible) s.push("leagues")
    if (root.setupEditorVisible) s.push("teams")
    if (root.setupEditorVisible && root.selectedTeamIds.length > 0) s.push("clear")
    if (root.tabIndex === 0 && fixturesTab && fixturesTab.spotlightVisible) {
      s.push("spotlight")
      s.push("spotlightDetails")
    }
    if (root.tabIndex === 0 && fixturesTab && fixturesTab.recentMatchesCount > 3 && (root.scheduleSubSection === "all" || root.scheduleSubSection === "recent")) s.push("recentExpand")
    if (root.tabIndex === 0 && fixturesTab && fixturesTab.totalMatchesCount + fixturesTab.newsArticlesCount > 0) s.push("sections")
    if (root.tabIndex === 0 && fixturesTab && fixturesTab.upcomingMatchesCount > 6 && root.scheduleSubSection === "all") s.push("expand")
    if (root.tabIndex === 2 && root.standingsOptions.length > 1) s.push("standings")
    return s
  }

  readonly property int rowSectionCount: root.showingSettings
    ? 0
    : (root.tabIndex === 0 ? flatFixtureRows.length : (root.tabIndex === 1 ? liveList.length : 0))

  // Fixtures flattened in visual order so row focus indices map to matches
  readonly property var flatFixtureRows: {
    var out = []
    var groups = fixturesTab ? fixturesTab.visibleMatchGroups : []
    for (var g = 0; g < groups.length; g++) {
      var ms = groups[g].matches || []
      for (var i = 0; i < ms.length; i++) out.push(ms[i])
    }
    return out
  }

  function sectionIndex(name) {
    return root.focusSections.indexOf(name)
  }

  function focusableControlCount() {
    return root.focusSections.length + root.rowSectionCount
  }

  // Keep the panel's keyboard cursor in view while the fixed header stays put.
  function ensureFocusedControlVisible() {
    function findCursor(item) {
      if (!item || item.visible === false) return null
      if (item.rowFocused === true || item.hasCursor === true || item.keyboardFocused === true) return item
      var children = item.children || []
      for (var i = 0; i < children.length; i++) {
        var found = findCursor(children[i])
        if (found) return found
      }
      return null
    }
    var item = findCursor(panelBody)
    if (!item || scroll.height <= 0) return
    var top = item.mapToItem(scroll.contentItem, 0, 0).y
    var bottom = top + item.height
    if (top < scroll.contentY) scroll.contentY = top
    else if (bottom > scroll.contentY + scroll.height) scroll.contentY = bottom - scroll.height
    scroll.contentY = Math.max(0, Math.min(scroll.contentY, Math.max(0, scroll.contentHeight - scroll.height)))
  }

  onFocusSectionChanged: Qt.callLater(ensureFocusedControlVisible)

  function moveFocus(delta) {
    var count = focusableControlCount()
    if (count <= 0) return
    focusSection = (focusSection + delta + count) % count
  }

  function moveWithin(dx) {
    if (anyPopupOpen()) {
      moveFocus(dx)
      return
    }
    if (focusSection === sectionIndex("sections") && fixturesTab) {
      fixturesTab.moveSubSection(dx)
      return
    }
    if (focusSection === sectionIndex("sports")) {
      var sportsList = Model.sports()
      var current = 0
      for (var i = 0; i < sportsList.length; i++) {
        if (sportsList[i].value === activeSport) { current = i; break }
      }
      switchSport(sportsList[(current + dx + sportsList.length) % sportsList.length].value)
      return
    }
    if (focusSection === sectionIndex("tabs")) {
      var next = (tabIndex + dx + tabOptions.length) % tabOptions.length
      tabIndex = next
      return
    }
    moveFocus(dx)
  }

  function anyPopupOpen() {
    return (panelHeader && panelHeader.anyPopupOpen)
      || (fixturesTab && fixturesTab.anyPopupOpen)
      || (standingsTab && standingsTab.anyPopupOpen)
      || (settingsTab && settingsTab.anyPopupOpen)
  }

  function activateFocus() {
    var base = root.focusSections.length
    if (focusSection >= base) {
      // Row section: Enter activates the focused fixture/live card
      var r = focusSection - base
      var m = null
      if (root.tabIndex === 0) m = flatFixtureRows[r] || null
      else if (root.tabIndex === 1) m = liveList[r] || null
      root.activateRow(m)
      return
    }
    var name = root.focusSections[focusSection]
    if (name === "sports" && panelHeader) {
      panelHeader.toggleSport()
    } else if (name === "tabs") root.tabIndex = (root.tabIndex + 1) % root.tabOptions.length
    else if (name === "refresh") root.refresh()
    else if (name === "settings") root.toggleSettingsTab()
    else if (name === "setup") root.setupExpanded = !root.setupExpanded
    else if (name === "spotlight") root.activateSpotlight()
    else if (name === "spotlightDetails" && fixturesTab) fixturesTab.toggleSpotlightDetails()
    else if (name === "recentExpand" && fixturesTab) fixturesTab.toggleRecent()
    else if (name === "leagues" && fixturesTab) fixturesTab.toggleLeagues()
    else if (name === "teams" && fixturesTab) fixturesTab.toggleTeams()
    else if (name === "clear") root.clearSelectedTeam()
    else if (name === "standings" && standingsTab) standingsTab.toggleStandings()
    else if (name === "sections" && fixturesTab) fixturesTab.moveSubSection(1)
    else if (name === "expand" && fixturesTab) fixturesTab.upcomingExpanded = !fixturesTab.upcomingExpanded
  }

  function activateSpotlight() {
    var m = root.featuredMatch || Model.featuredMatchForTeam(root.allMatches)
    if (!m) return
    var hidden = root.antiSpoiler
      && (m.status === "finished" || m.status === "live")
      && !(root.revealedMatchIds[String(m.id)] === true)
    if (hidden) root.revealMatch(m.id)
    else root.openMatch(m)
  }

  // Keyboard activation must mirror the row's click behavior: F1 weekend
  // cards unfold their sessions instead of opening a browser
  function activateRow(m) {
    if (!m) return
    if (m.sport === "f1") {
      if (m.sessions && m.sessions.length > 0) root.toggleF1Expand(m.id)
      return
    }
    // Enter must mirror the pointer path: anti-spoiler results are revealed
    // first instead of unexpectedly launching an external browser.
    var scoreHidden = root.antiSpoiler
      && (m.status === "finished" || m.status === "live")
      && !(root.revealedMatchIds[String(m.id)] === true)
    if (scoreHidden) root.revealMatch(m.id)
    else root.openMatch(m)
  }

  // ---- Lifecycle -----------------------------------------------------------
  onOpenedChanged: {
    if (root.opened) {
      setCenterHoverRevealSuppressed(true)
      if (!root.routedExplicitly && root.liveCount > 0 && root.tabIndex === 0) root.tabIndex = 1
      root.routedExplicitly = false
      reconcileMonitoring()
      if (!root.loading && detailQueue.length > 0) Qt.callLater(root.nextDetail)
    } else {
      setCenterHoverRevealSuppressed(false)
      openedFromHotkey = false
      reconcileMonitoring()
    }
  }

  function open() { root.openFromHotkey() }

  function openFromHotkey() {
    openedFromHotkey = true
    root.controller.show()
    if (!root.stateLoaded && !root.routedExplicitly) loadStateSecure()
    Qt.callLater(function() {
      if (root.opened) scheduleNextPoll()
    })
  }

  function close() {
    setCenterHoverRevealSuppressed(false)
    openedFromHotkey = false
    showingSettings = false
    root.controller.hide()
    scheduleNextPoll()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }

  function closeForPopoutSwitch() {
    root.popoutSwitchClosing = true
    root.close()
    Qt.callLater(function() { root.popoutSwitchClosing = false })
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function setCenterHoverRevealSuppressed(value) {
    if (root.bar && typeof root.bar.setCenterHoverRevealSuppressed === "function")
      root.bar.setCenterHoverRevealSuppressed(value)
    else if (root.bar && "centerHoverRevealSuppressed" in root.bar)
      root.bar.centerHoverRevealSuppressed = value
  }

  function needsAutoRefresh() {
    if (allMatches.length === 0) return true
    if (lastUpdated.getTime() <= 0) return true
    return (new Date()).getTime() - lastUpdated.getTime() > 60000
  }

  // ---- State persistence ----------------------------------------------------
  function selectedLeagueNameList() {
    return PanelState.selectedLeagueNameList(
      root.activeSport, root.activeSportMeta.label, root.selectedLeagueIds, Model.leagueLabel, Model.arrayFrom)
  }

  function stateFilePath() {
    return PanelState.stateFilePath(root.secureHome || root.userHome)
  }

  function loadStateSecure() {
    if (stateReadProc.running) return
    stateReadProc.handled = false
    stateReadProc.command = secureCommand(["state-read"])
    stateReadProc.running = true
  }

  function applyState(raw) {
    var loaded = PanelState.loadedState(raw, root.ignoredStateSignature, Model.parseState)
    if (loaded.ownWrite) {
      root.ignoredStateSignature = ""
      return
    }
    savedState = loaded.state
    var nextSettings = PanelState.settings(savedState, {
      backgroundUpdates: setting("backgroundUpdates", true),
      showBarTicker: setting("showBarTicker", true)
    })
    activeSport = nextSettings.activeSport
    antiSpoiler = nextSettings.antiSpoiler
    enableNotifications = nextSettings.enableNotifications
    showNewsWire = nextSettings.showNewsWire
    backgroundUpdates = nextSettings.backgroundUpdates
    showBarTicker = nextSettings.showBarTicker
    showSpotlight = nextSettings.showSpotlight
    restoreSportSelections()
    stateLoaded = true

    if (fixturesTab && fixturesTab.leaguePicker) fixturesTab.leaguePicker.values = selectedLeagueIds
    ensureStandingsSelection()
    if (!loaded.ownWrite && monitoringAllowed()) {
      espnRetryCount = 0
      f1RetryCount = 0
      root.startRound()
    } else {
      root.reconcileMonitoring()
    }
  }

  function persistState() {
    if (!stateLoaded) return
    savedState = PanelState.persistedState(activeSport, savedState, {
      tabName: PanelState.tabName(tabIndex),
      selectedLeagueIds: selectedLeagueIds,
      selectedTeamIds: selectedTeamIds,
      selectedTeamName: selectedTeamName,
      standingsLeagueId: standingsLeagueId,
      antiSpoiler: antiSpoiler,
      enableNotifications: enableNotifications,
      backgroundUpdates: backgroundUpdates,
      showBarTicker: showBarTicker,
      showSpotlight: showSpotlight,
      showNewsWire: showNewsWire
    }, Model.buildPersistedState)
    ignoredStateSignature = JSON.stringify(savedState)
    persistenceError = ""
    pendingStatePayload = PanelState.serialize(savedState)
    if (!stateWriteProc.running) startStateWrite()
  }

  function startStateWrite() {
    if (!pendingStatePayload) return
    var payload = pendingStatePayload
    pendingStatePayload = ""
    stateWriteProc.command = secureCommand(["state-write", payload])
    stateWriteProc.running = true
  }

  function toggleNotifications() {
    if (!notificationToolAvailable) {
      // The probe ran once at startup; if the user installed libnotify-bin
      // later, re-probe before giving up. A second failed probe leaves the
      // button disabled and surfaces a one-time warning to the logs.
      if (notificationProbe.running) return
      notificationWarningShown = false
      notificationProbe.running = true
      return
    }
    setNotificationPreference(!enableNotifications)
    if (enableNotifications) {
      sendDesktopNotification("OmaSports", "Goal and kickoff notifications enabled!", "", "normal")
    }
  }

  function cancelPendingNotifications() {
    notificationQueue = []
    notificationPacingTimer.stop()
    if (notifierProc.running) notifierProc.hardStop()
  }

  function setNotificationPreference(enabled) {
    enableNotifications = Boolean(enabled)
    notificationBaselinePending = true
    if (!enableNotifications) cancelPendingNotifications()
    savedState.notifications = enableNotifications
    persistState()
    scheduleNextPoll()
  }

  function sendDesktopNotification(title, body, iconPath, urgency) {
    if (!root.enableNotifications || !root.notificationToolAvailable) {
      if (root.enableNotifications && !root.notificationToolAvailable && !root.notificationWarningShown) {
        root.notificationWarningShown = true
        console.warn("omasports: notify-send is unavailable; desktop notifications are disabled")
      }
      return
    }
    var next = Model.arrayFrom(notificationQueue)
    if (next.length >= 5) next.splice(0, next.length - 4)
    next.push({ title: String(title || ""), body: String(body || ""), iconPath: String(iconPath || ""), urgency: String(urgency || "") })
    notificationQueue = next
    dispatchNextNotification()
  }

  function dispatchNextNotification() {
    if (!enableNotifications) { cancelPendingNotifications(); return }
    if (notifierProc.running || notificationPacingTimer.running || notificationQueue.length === 0 || !notificationToolAvailable) return
    var next = Model.arrayFrom(notificationQueue)
    var item = next.shift()
    notificationQueue = next
    var args = ["-a", "OmaSports"]
    if (item.iconPath && item.iconPath.trim()) {
      var p = item.iconPath
      if (p.indexOf("file://") === 0) p = p.slice(7)
      // A path that does not live under the configured cache directory must
      // not be handed to notify-send as `-i`. Otherwise a crafted team id
      // that survives crestCacheKey() could point notify-send at an
      // arbitrary file under the user's home (defense in depth alongside
      // crestCacheKey's bytes whitelist).
      var cacheRoot = logoCacheDir()
      if (p.indexOf(cacheRoot) === 0) args.push("-i", p)
    }
    if (item.urgency) args.push("-u", item.urgency)
    // "--" ends option parsing: provider-derived strings must never be
    // mistaken for flags even when they start with a dash.
    args.push("--", item.title, Model.escapeNotificationMarkup(item.body))
    notifierProc.command = secureToolCommand("notify-send", args)
    notifierProc.running = true
  }

  function logoCacheDir() {
    return (root.secureHome || root.userHome) + "/.cache/omarchy-omasports/logos/"
  }

  function crestIconPath(sport, team) {
    var key = Model.crestCacheKey(sport, team && team.id ? team.id : "", team && team.abbr ? team.abbr : "")
    if (key === "" || !root.knownLogoKeys[key]) return ""
    return logoCacheDir() + key + ".png"
  }

  function checkScoreNotifications() {
    if (notificationBaselinePending) {
      lastSeenMatches = ({})
      notificationBaselinePending = false
    }
    var result = Model.diffMatchNotifications(allMatches, lastSeenMatches, {
      enabled: root.enableNotifications,
      activeSport: root.activeSport,
      favoriteIds: root.selectedTeamIds,
      antiSpoiler: root.antiSpoiler,
      nowMs: root.mockModeOverride ? root.nowMs : Date.now()
    })
    var events = Model.arrayFrom(result.notifications)
    for (var i = 0; i < events.length; i++) {
      var event = events[i]
      sendDesktopNotification(
        event.title,
        event.body,
        crestIconPath(event.sport || root.activeSport, event.iconTeam),
        event.urgency || "normal"
      )
    }
    lastSeenMatches = result.nextSeen
  }

  function normalizeFixtureFilter() {
    if (activeSport === "f1" || selectedTeamIds.length === 0) {
      fixtureFilterId = "all"
      return
    }
    if (fixtureFilterId.indexOf("fav_") === 0
        && !Model.isFollowedTeam(fixtureFilterId.slice(4), selectedTeamIds)) {
      fixtureFilterId = "team"
    }
  }

  function setSelectedLeagues(values) {
    var next = Model.normalizeLeagueIds(values)
    errorMessage = ""
    selectedLeagueIds = next
    if (fixturesTab && fixturesTab.leaguePicker) fixturesTab.leaguePicker.values = next
    ensureStandingsSelection()
    persistState()
    if (monitoringAllowed()) root.forceRefresh()
  }

  function toggleSelectedTeam(value) {
    var id = String(value || "").trim()
    if (!id) return
    var arr = Model.arrayFrom(selectedTeamIds)
    var idx = arr.indexOf(id)
    if (idx !== -1) arr.splice(idx, 1)
    else arr.push(id)
    errorMessage = ""
    selectedTeamIds = arr
    teamMatchesRaw = []
    normalizeFixtureFilter()
    persistState()
    if (activeSport === "football" && arr.length > 0) root.fetchFootballTeamPage()
    else if (activeSport === "football") stopTeamPageFetch()
  }

  function removeSelectedTeam(value) {
    var id = String(value || "").trim()
    var arr = Model.arrayFrom(selectedTeamIds)
    var idx = arr.indexOf(id)
    if (idx !== -1) {
      arr.splice(idx, 1)
      errorMessage = ""
      selectedTeamIds = arr
      teamMatchesRaw = []
      normalizeFixtureFilter()
      persistState()
      if (activeSport === "football" && arr.length > 0) root.fetchFootballTeamPage()
      else if (activeSport === "football") stopTeamPageFetch()
    }
  }

  function setSelectedTeam(value) {
    root.toggleSelectedTeam(value)
  }

  function clearSelectedTeam() {
    errorMessage = ""
    selectedTeamIds = []
    teamMatchesRaw = []
    normalizeFixtureFilter()
    if (activeSport === "football") {
      if (root.loading) root.forceRefresh()
      else {
        requestSerial++
        stopNetworkWorkers()
      }
    }
    persistState()
  }

  function setRefreshMinutes(value) {
    var minutes = Model.clampRefreshMinutes(value)
    savedState.refreshMinutes = minutes
    persistState()
    scheduleNextPoll()
  }

  function setStandingsLeague(value) {
    standingsLeagueId = String(value || "")
    persistState()
    // First time a cached F1 table is requested, go get it
    if (activeSport === "f1") {
      f1EnsureStandings(standingsLeagueId === "Constructors" ? "Constructors" : "Drivers")
    }
  }

  function ensureStandingsSelection() {
    if (standingsOptions.length === 0) {
      standingsLeagueId = ""
      return
    }
    for (var i = 0; i < standingsOptions.length; i++) {
      if (standingsOptions[i].value === standingsLeagueId) return
    }
    standingsLeagueId = standingsOptions[0].value
  }

  function refreshIntervalLabel() {
    var minutes = Model.clampRefreshMinutes(savedState.refreshMinutes)
    for (var i = 0; i < refreshIntervalOptions.length; i++)
      if (parseInt(refreshIntervalOptions[i].value, 10) === minutes) return refreshIntervalOptions[i].label
    return minutes + " min"
  }

  // ---- Multi-Sport Fetch Dispatch ------------------------------------------
  function refresh() {
    if (!stateLoaded) {
      loadStateSecure()
      return
    }
    // A round is already in flight — restarting workers mid-flight would
    // double-fetch and risk stale responses overwriting fresh data
    if (root.loading) return
    forceRefresh()
  }

  // Unconditional round start: sport switches and state reloads must cancel
  // whatever generation is in flight even if refresh() would normally defer
  function forceRefresh() {
    if (!stateLoaded) {
      loadStateSecure()
      return
    }
    espnRetryCount = 0
    f1RetryCount = 0
    startRound()
  }

  function startRound() {
    if (!monitoringAllowed()) {
      reconcileMonitoring()
      return
    }
    requestSerial++
    loading = true
    errorMessage = ""
    failedLeagues = []
    stopNetworkWorkers()

    if (root.mockMode) {
      finishMockRound()
      return
    }

    if (activeSport === "football") {
      startFootballRound()
    } else if (activeSport === "nba") {
      startEspnRound("basketball/nba", "nba", "NBA")
    } else if (activeSport === "nfl") {
      startEspnRound("football/nfl", "nfl", "NFL")
    } else if (activeSport === "mlb") {
      startEspnRound("baseball/mlb", "mlb", "MLB")
    } else if (activeSport === "nhl") {
      startEspnRound("hockey/nhl", "nhl", "NHL")
    } else if (activeSport === "f1") {
      startF1Round()
    }
  }

  // Kill every in-flight request so a stale generation can never land after
  // a new round starts (switching sports, IPC refresh spam, state reloads).
  // handled=true suppresses late stream/exit callbacks; the serial
  // gates inside the resolve functions are the second line of defense.
  function stopNetworkWorkers() {
    retryDelay.stop()
    teamRetryDelay.stop()
    espnRetryDelay.stop()
    f1RetryDelay.stop()
    teamFetchActive = false
    teamFetchQueue = []
    teamRetryId = ""
    detailQueue = []
    // Background helpers must also be killed on sport switch / IPC refresh:
    // a stale curl writing PNGs after the round has been replaced pollutes the
    // disk cache, and an in-flight notify-send from the previous sport queues a
    // bogus goal alert for a match the user no longer follows.
    espnDayQueue = []
    var procs = [workerScoreboard, workerStandings, workerF1Calendar, workerF1Drivers,
                 workerF1Constructors, workerF1Winners, workerF1Podium, workerF1Pole,
                 workerNews, workerTeam,
                 detailProcA, detailProcB, detailProcC,
                 workerA, workerB, workerC, workerD,
                 logoCacheProc, notifierProc]
    for (var i = 0; i < procs.length; i++) {
      var w = procs[i]
      if ("handled" in w) w.handled = true
      if (w.running) w.hardStop()
    }
  }

  // ---- Mock Round (OMASPORTS_MOCK=1) -----------------------------------------
  function finishMockRound() {
    var mock = Model.mockRound(activeSport, root.mockModeOverride ? root.nowMs : Date.now())
    allMatches = mock.matches
    if (mock.standings && Object.keys(mock.standings).length > 0) multiSportStandings = mock.standings
    if (activeSport === "football") {
      // Football standings are page-backed (unlike the ESPN/F1 maps). Keep
      // the mock table under the selected league id so visual tests work even
      // when the user's persisted league differs from the default.
      var mockLeagueId = String(standingsLeagueId || (selectedLeagueIds.length > 0 ? selectedLeagueIds[0] : "47"))
      lastPages = [{
        league: { id: mockLeagueId, name: Model.leagueLabel(mockLeagueId) },
        standings: Model.arrayFrom(mock.standings && mock.standings["Premier League"])
      }]
    }

    leagueNews = [
      {
        headline: "Championship Race Tightens Ahead of Decisive Weekend Slate",
        description: "Tactical battles, lineup rotations, and key returns set up crucial matchups across the league.",
        published: new Date(Date.now() - 3600000 * 2).toISOString(),
        url: "https://www.espn.com"
      },
      {
        headline: "Transfer Buzz & Contract Talks Surface Before Trade Deadline",
        description: "Front offices evaluate mid-season moves and salary cap flexibility for playoff pushes.",
        published: new Date(Date.now() - 3600000 * 6).toISOString(),
        url: "https://www.espn.com"
      }
    ]

    var bcasts = {}
    var lds = {}
    var evs = {}
    var fms = {}
    var sts = {}
    for (var mi = 0; mi < allMatches.length; mi++) {
      var mm = allMatches[mi]
      if (!mm) continue
      var mid = String(mm.id)
      bcasts[mid] = (mi % 2 === 0) ? "NBC" : "ESPN"
      if (activeSport === "nba") lds[mid] = [
        { category: "PTS", player: "Home leader", displayValue: "34 PTS" },
        { category: "REB", player: "Away leader", displayValue: "12 REB" },
        { category: "AST", player: "Home leader", displayValue: "8 AST" }
      ]
      if (activeSport === "football" && String(mm.home.id) === "9825" && mm.status !== "upcoming") evs[mid] = {
        goals: [
          { minute: "23'", player: "B. Saka", isHome: true },
          { minute: "68'", player: "K. Havertz", isHome: true }
        ],
        redCards: []
      }
      if (activeSport === "football" && mm.status !== "upcoming") {
        fms[mid] = { home: ["W", "W", "D", "W", "W"], away: ["W", "L", "W", "D", "L"] }
        sts[mid] = { possession: [62, 38], xG: ["2.14", "0.52"], shotsOnTarget: [7, 2] }
      }
    }
    matchBroadcasts = bcasts
    matchLeaders = lds
    matchEvents = evs
    matchForm = fms
    matchStats = sts

    if (activeSport === "f1") {
      f1Podium = [
        { pos: 1, driverName: "Max Verstappen", code: "VER", constructorName: "Red Bull Racing", time: "1:28:45.123", points: "25" },
        { pos: 2, driverName: "Lando Norris", code: "NOR", constructorName: "McLaren", time: "+2.418s", points: "18" },
        { pos: 3, driverName: "Charles Leclerc", code: "LEC", constructorName: "Ferrari", time: "+8.910s", points: "15" }
      ]
      f1Pole = { driverName: "Lando Norris", code: "NOR", constructorName: "McLaren", lapTime: "1:26.741" }
    }

    lastUpdated = new Date()
    loadedFromCache = false
    ensureStandingsSelection()
    checkScoreNotifications()
    loading = false
    scheduleNextPoll()
  }

  // ---- Football Round (FotMob) ---------------------------------------------
  function startFootballRound() {
    if (!monitoringAllowed()) return
    var workers = [workerA, workerB, workerC, workerD]
    for (var i = 0; i < workers.length; i++) {
      if (workers[i].running) workers[i].hardStop()
      workers[i].handled = false
    }
    retryDelay.stop()
    teamRetryDelay.stop()
    pendingRetryIds = []
    nextDispatch = 0
    roundResults = {}
    retryCounts = {}
    scopedFootballRound = root.fastPolling && selectedTeamIds.length > 0
    fetchLeagueNews()

    if (scopedFootballRound) {
      // A live followed match identifies the only league pages that need to
      // be refreshed at 40-second cadence. Team pages below still cover live
      // fixtures in competitions outside the selected league list.
      var liveLeagueIds = []
      for (var l = 0; l < teamMatches.length; l++) {
        var liveMatch = teamMatches[l]
        var liveLeagueId = String(liveMatch && liveMatch.status === "live" ? liveMatch.leagueId || "" : "")
        if (liveLeagueId && liveLeagueIds.indexOf(liveLeagueId) === -1) liveLeagueIds.push(liveLeagueId)
      }
      roundQueue = liveLeagueIds.slice(0, 12)
    } else {
      roundQueue = Model.arrayFrom(selectedLeagueIds).slice(0, 12)
    }

    // An empty queue is valid for a scoped round when the live fixture is
    // outside the selected leagues; the followed-team page still runs.
    if (roundQueue.length === 0 && !scopedFootballRound && selectedTeamIds.length === 0) {
      loading = false
      errorMessage = "Select at least one league or favorite team to load matches."
      scheduleNextPoll()
      return
    }

    beginTeamPageFetch(selectedTeamIds, true)
    Qt.callLater(pumpFootball)
  }

  function stopTeamPageFetch() {
    teamRetryDelay.stop()
    teamFetchActive = false
    teamFetchQueue = []
    teamRetryId = ""
    workerTeam.handled = true
    if (workerTeam.running) workerTeam.hardStop()
  }

  function beginTeamPageFetch(ids, isRound) {
    if (!monitoringAllowed()) return
    if (workerTeam.running) workerTeam.hardStop()
    workerTeam.handled = true
    teamRetryDelay.stop()
    teamFetchQueue = Model.normalizeTeamIds(ids)
    teamFetchIndex = 0
    teamRetryCounts = {}
    teamRetryId = ""
    teamRetrySerial = root.requestSerial
    teamFetchIsRound = isRound === true
    teamFetchFailed = false
    teamFetchActive = teamFetchQueue.length > 0
    if (teamFetchActive) Qt.callLater(fetchNextFootballTeamPage)
    else if (teamFetchIsRound) Qt.callLater(root.pumpFootball)
  }

  // Kept as the public entry point used when a favorite changes. It now
  // refreshes every selected football team rather than only the first one.
  function fetchFootballTeamPage() {
    if (!monitoringAllowed()) return
    if (selectedTeamIds.length === 0) return
    // A selection change while a full round is in flight must invalidate the
    // old league/team generation together; otherwise its late callback can
    // repopulate the schedule with the previous favorite.
    if (root.loading) {
      root.forceRefresh()
      return
    }
    errorMessage = ""
    requestSerial++
    stopNetworkWorkers()
    beginTeamPageFetch(selectedTeamIds, false)
  }

  function fetchNextFootballTeamPage() {
    if (!monitoringAllowed()) return
    if (!teamFetchActive || workerTeam.running) return
    if (teamFetchIndex >= teamFetchQueue.length) {
      teamFetchActive = false
      teamRetryId = ""
      if (teamFetchIsRound) {
        Qt.callLater(root.pumpFootball)
      } else {
        if (teamFetchFailed) errorMessage = "Favorite team schedule could not be loaded."
        else if (errorMessage === "Favorite team schedule could not be loaded.") errorMessage = ""
        startDetailFetch()
        downloadMissingLogos()
        checkScoreNotifications()
        scheduleNextPoll()
      }
      return
    }

    var id = String(teamFetchQueue[teamFetchIndex] || "")
    if (!id) {
      teamFetchIndex++
      Qt.callLater(fetchNextFootballTeamPage)
      return
    }
    workerTeam.handled = false
    workerTeam.teamId = id
    workerTeam.serial = root.requestSerial
    workerTeam.maxOutputBytes = 4 * 1024 * 1024
    workerTeam.command = secureFetchCommand(
      "https://www.fotmob.com/teams/" + encodeURIComponent(id),
      workerTeam.maxOutputBytes,
      12,
      "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131 Safari/537.36",
      false
    )
    workerTeam.running = true
  }

  function retryOrAdvanceTeamPage(id) {
    var tries = teamRetryCounts[id] || 0
    if (tries < Model.MAX_ROUND_RETRIES) {
      teamRetryCounts[id] = tries + 1
      teamRetryId = id
      teamRetrySerial = root.requestSerial
      teamRetryDelay.restart()
      return
    }
    teamFetchFailed = true
    teamFetchIndex++
    Qt.callLater(fetchNextFootballTeamPage)
  }

  function resolveTeamWorker(raw) {
    if (workerTeam.serial !== root.requestSerial || !teamFetchActive || workerTeam.handled) return
    workerTeam.handled = true
    var id = String(workerTeam.teamId || "")
    var payload = String(raw || "")
    var props = payload.length > 0 ? Model.extractPageProps(payload) : null
    var valid = !!(props && Model.isTeamPagePayload(props, id))
    var parsed = []
    if (valid) {
      try { parsed = Model.parseTeamPage(props, id) } catch (e) { valid = false }
    }
    if (!valid) {
      retryOrAdvanceTeamPage(id)
      return
    }

    if (parsed.length > 0) {
      teamMatchesRaw = Model.mergeMatchUpdates(teamMatchesRaw, parsed)
      allMatches = Model.mergeMatchUpdates(allMatches, parsed)
      lastUpdated = new Date()
    }
    teamRetryCounts[id] = 0
    teamFetchIndex++
    Qt.callLater(fetchNextFootballTeamPage)
  }

  function startFootballWorker(w, leagueId) {
    if (!monitoringAllowed()) return
    w.handled = false
    w.leagueId = String(leagueId)
    w.serial = root.requestSerial
    w.maxOutputBytes = 4 * 1024 * 1024
    w.command = secureFetchCommand(
      "https://www.fotmob.com/leagues/" + encodeURIComponent(w.leagueId),
      w.maxOutputBytes,
      12,
      "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131 Safari/537.36",
      false
    )
    w.running = true
  }

  function pumpFootball() {
    if (!monitoringAllowed()) return
    if (!root.loading || activeSport !== "football") return
    var workers = [workerA, workerB, workerC, workerD]
    var anyBusy = teamFetchActive || workerTeam.running
    for (var i = 0; i < workers.length; i++) {
      var w = workers[i]
      if (w.running) {
        anyBusy = true
        continue
      }
      if (nextDispatch < roundQueue.length) {
        anyBusy = true
        startFootballWorker(w, String(roundQueue[nextDispatch]))
        nextDispatch++
      }
    }
    if (!anyBusy && nextDispatch >= roundQueue.length && pendingRetryIds.length === 0) finishFootballLoading()
  }

  function resolveFootballWorker(w, raw) {
    if (w.handled || w.serial !== root.requestSerial) return
    w.handled = true
    var id = w.leagueId
    var page = null
    if (raw && String(raw).length > 0) {
      try { page = Model.parseLeaguePage(raw, id) } catch (e) { page = null }
    }
    // A page that parses but yields no matches AND no standings is almost
    // always a bot-wall or schema drift — treat it like a failure so the
    // retry path runs instead of silently showing an empty league.
    if (page && (page.matches.length > 0 || page.standings.length > 0)) {
      roundResults[id] = page
    } else {
      var tries = retryCounts[id] || 0
      if (tries < Model.MAX_ROUND_RETRIES) {
        retryCounts[id] = tries + 1
        pendingRetryIds.push(id)
        retryDelay.restart()
      } else {
        failedLeagues.push(Model.leagueLabel(id))
      }
    }
    Qt.callLater(root.pumpFootball)
  }

  function finishFootballLoading() {
    loading = false
    var pages = []
    var pageIds = scopedFootballRound ? Model.arrayFrom(roundQueue) : Model.arrayFrom(selectedLeagueIds)
    var included = {}
    for (var i = 0; i < pageIds.length; i++) {
      var key = String(pageIds[i])
      included[key] = true
      if (roundResults[key]) pages.push(roundResults[key])
    }
    // A provider may resolve a league under a canonical id different from the
    // requested id; do not silently discard that page.
    for (var resultId in roundResults) {
      if (!included[resultId]) pages.push(roundResults[resultId])
    }

    var pageSnapshot
    if (scopedFootballRound) {
      pageSnapshot = Model.mergeLeaguePages(lastPages, pages)
    } else {
      // A failed league request must not erase its last good page, while a
      // deliberately deselected league must disappear on the next full round.
      pageSnapshot = Model.mergeLeaguePages([], pages)
      var selectedPages = {}
      var successfulPages = {}
      for (var p = 0; p < pages.length; p++) {
        if (pages[p] && pages[p].league) successfulPages[String(pages[p].league.id)] = true
      }
      var selectedIds = Model.arrayFrom(selectedLeagueIds)
      for (var s = 0; s < selectedIds.length; s++) selectedPages[String(selectedIds[s])] = true
      for (var old = 0; old < lastPages.length; old++) {
        var oldPage = lastPages[old]
        var oldId = String(oldPage && oldPage.league ? oldPage.league.id : "")
        if (selectedPages[oldId] && !successfulPages[oldId])
          pageSnapshot = Model.mergeLeaguePages(pageSnapshot, [oldPage])
      }
    }
    if (pageSnapshot.length > 0 || teamMatchesRaw.length > 0) {
      var mergedMatches = Model.mergePages(pageSnapshot)
      if (allMatches.length > 0) mergedMatches = Model.mergeMatchUpdates(allMatches, mergedMatches)
      if (teamMatchesRaw.length > 0) mergedMatches = Model.mergeMatchUpdates(mergedMatches, teamMatchesRaw)
      mergedMatches = Model.reconcileMatchDetails(mergedMatches, matchDetails)
      if (mergedMatches.length > 0 || pageSnapshot.length > 0) allMatches = mergedMatches
      lastUpdated = new Date()
      loadedFromCache = false
      if (pageSnapshot.length > 0) lastPages = pageSnapshot
    }
    ensureStandingsSelection()
    startDetailFetch()
    downloadMissingLogos()
    checkScoreNotifications()
    scheduleNextPoll()

    if (pages.length === 0 && !hasData && teamMatchesRaw.length === 0) {
      errorMessage = "Unable to load matches. Check your connection."
    } else if (failedLeagues.length > 0) {
      errorMessage = "Some leagues could not be loaded: " + failedLeagues.join(", ")
    } else if (teamFetchFailed) {
      errorMessage = "Favorite team schedule could not be loaded."
    }
  }

  // ---- ESPN Scoreboard & Standings (NBA, NFL, MLB, NHL) ---------------------
  function startEspnRound(espnPath, sportCode, defaultName) {
    if (!monitoringAllowed()) return
    espnSportPath = String(espnPath)
    espnSportCode = String(sportCode)
    espnDefaultName = String(defaultName)
    // Multi-day window so Fixtures shows recent results and upcoming games,
    // not just today's slate. ESPN rejects date ranges, so the days are
    // fetched one after another on the same worker and merged at the end.
    var days = Model.espnDateList(1, 3)
    var today = Model.espnDateList(0, 0)[0]
    var now = Date.now()
    var queue = []
    var payloads = []
    var cache = {}
    // Bound retained data to the rolling window across the four ESPN sports.
    var allowedSports = ["nba", "nfl", "mlb", "nhl"]
    var cacheKeys = Object.keys(espnScoreCache)
    for (var c = 0; c < cacheKeys.length; c++) {
      var parts = cacheKeys[c].split(":")
      if (allowedSports.indexOf(parts[0]) !== -1 && days.indexOf(parts[1]) !== -1) cache[cacheKeys[c]] = espnScoreCache[cacheKeys[c]]
    }
    for (var i = 0; i < days.length; i++) {
      var key = sportCode + ":" + days[i]
      var entry = espnScoreCache[key]
      if (entry) cache[key] = entry
      var ttl = days[i] === today || (entry && entry.live) ? 15000 : 300000
      if (entry && (espnRetryCount > 0 || now - entry.at < ttl)) payloads.push(entry.payload)
      else queue.push(days[i])
    }
    // Today's live slate should not wait behind historical requests.
    queue.sort(function(a, b) { return a === today ? -1 : (b === today ? 1 : a.localeCompare(b)) })
    espnScoreCache = cache
    espnDayQueue = queue
    espnDayPayloads = payloads
    espnDayFailures = 0
    workerScoreboard.gotData = false
    workerScoreboard.sportCode = sportCode
    workerScoreboard.defaultName = defaultName
    workerScoreboard.maxOutputBytes = 3 * 1024 * 1024
    if (espnDayQueue.length > 0) fetchNextEspnDay(root.requestSerial)
    else finishEspnScoreboard(sportCode, defaultName)

    workerStandings.handled = false
    workerStandings.gotData = false
    workerStandings.serial = root.requestSerial
    workerStandings.sportCode = sportCode
    workerStandings.maxOutputBytes = 2 * 1024 * 1024
    var standingsEntry = espnStandingsCache[sportCode]
    if (standingsEntry && (espnRetryCount > 0 || now - standingsEntry.at < 300000)) {
      multiSportStandings = standingsEntry.rows
      workerStandings.gotData = true
      workerStandings.handled = true
    } else {
      workerStandings.command = secureFetchCommand("https://site.api.espn.com/apis/v2/sports/" + espnPath + "/standings", workerStandings.maxOutputBytes, 10, "", true)
      workerStandings.running = true
    }
    fetchLeagueNews()
  }

  function fetchNextEspnDay(serial) {
    if (!monitoringAllowed()) return
    if (serial !== root.requestSerial || espnDayQueue.length === 0 || workerScoreboard.running) return
    var queue = espnDayQueue.slice()
    var day = queue.shift()
    espnCurrentDay = day
    espnDayQueue = queue
    workerScoreboard.handled = false
    workerScoreboard.serial = serial
    workerScoreboard.command = secureFetchCommand("https://site.api.espn.com/apis/site/v2/sports/" + espnSportPath + "/scoreboard?dates=" + day, workerScoreboard.maxOutputBytes, 10, "", true)
    workerScoreboard.running = true
  }

  function resolveEspnScoreboard(raw, sportCode, defaultName) {
    if (workerScoreboard.serial !== root.requestSerial || workerScoreboard.handled) return
    var payload = String(raw || "")
    // A syntactically valid response counts as success even when the day
    // legitimately holds zero games (off-season, pre-season): gating on
    // non-empty output made every quiet day retry 3x and end in a bogus
    // "check connection" error despite healthy responses.
    var dayJson = null
    if (payload.trim()) {
      try { dayJson = JSON.parse(payload) } catch (e) { dayJson = null }
    }
    if (Model.isEspnScoreboardPayload(dayJson)) {
      espnDayPayloads = espnDayPayloads.concat([dayJson])
      // Resolve the live flag once here, not on every refresh's TTL check.
      var hasLive = Model.parseEspnScoreboard(payload, sportCode, defaultName).some(function(m) { return m.status === "live" })
      espnScoreCache = Model.dictSet(espnScoreCache, sportCode + ":" + espnCurrentDay, { at: Date.now(), live: hasLive, payload: dayJson })
    } else {
      espnDayFailures++
      espnScoreCache = Model.dictDelete(espnScoreCache, sportCode + ":" + espnCurrentDay)
    }
    if (espnDayQueue.length > 0) {
      // NetworkProcess marks itself handled right after this callback returns;
      // start the next day on a later turn so that doesn't swallow it
      var serial = workerScoreboard.serial
      Qt.callLater(function() { root.fetchNextEspnDay(serial) })
      return
    }
    finishEspnScoreboard(sportCode, defaultName)
  }

  function finishEspnScoreboard(sportCode, defaultName) {
    if (espnDayPayloads.length > 0) {
      // Show whatever days arrived, but only a complete window counts as
      // success; a missing day (possibly today's) still triggers the retry
      var json = Model.mergeEspnScoreboardPayloads(espnDayPayloads)
      allMatches = Model.parseEspnScoreboard(JSON.stringify(json), sportCode, defaultName)
      var events = Model.arrayFrom(json.events)
      var broadcasts = Object.assign({}, matchBroadcasts)
      var leaders = Object.assign({}, matchLeaders)
      for (var evI = 0; evI < events.length; evI++) {
        var evObj = events[evI]
        if (!evObj) continue
        var evComp = (evObj.competitions && evObj.competitions[0]) || {}
        var evId = String(evObj.id || "")
        if (evId) {
          var bCast = Model.parseEspnBroadcast(evComp)
          if (bCast) broadcasts[evId] = bCast
          var lds = Model.parseEspnGameLeaders(evComp)
          if (lds && lds.length > 0) leaders[evId] = lds
        }
      }
      matchBroadcasts = broadcasts
      matchLeaders = leaders
      lastUpdated = new Date()
      loadedFromCache = false
      workerScoreboard.gotData = espnDayFailures === 0
    }
    var completionSerial = root.requestSerial
    Qt.callLater(function() {
      if (completionSerial === root.requestSerial) root.checkEspnDone()
    })
  }

  function resolveEspnStandings(raw, sportCode) {
    if (workerStandings.serial !== root.requestSerial || workerStandings.handled) return
    var payload = String(raw || "")
    if (payload.trim()) {
      var json2 = null
      try { json2 = JSON.parse(payload) } catch (e) { json2 = null }
      if (Model.isEspnStandingsPayload(json2)) {
        var st = Model.parseEspnStandings(payload, sportCode)
        multiSportStandings = st
        espnStandingsCache = Model.dictSet(espnStandingsCache, sportCode, { at: Date.now(), rows: st })
        workerStandings.gotData = true
      }
    }
    var completionSerial = root.requestSerial
    Qt.callLater(function() {
      if (completionSerial === root.requestSerial) root.checkEspnDone()
    })
  }

  function checkEspnDone() {
    if (!root.loading || espnRetryDelay.running) return
    // Between two day requests the worker is briefly idle; the queue says
    // the scoreboard sequence is still in flight
    if (workerScoreboard.running || espnDayQueue.length > 0 || workerStandings.running) return
    // Either endpoint missing data is retryable on its own; a partial outage
    // (scores ok, standings dead or vice versa) must not pass silently
    var sbOk = workerScoreboard.gotData
    var stOk = workerStandings.gotData
    if ((!sbOk || !stOk) && espnRetryCount < Model.MAX_ROUND_RETRIES) {
      espnRetryCount++
      espnRetrySerial = requestSerial
      espnRetryDelay.restart()
      return
    }
    loading = false
    ensureStandingsSelection()
    downloadMissingLogos()
    checkScoreNotifications()
    if (sbOk && stOk) errorMessage = ""
    if (!sbOk && !stOk) {
      errorMessage = "Unable to load " + activeSportMeta.label + " data. Check connection."
    } else if (!stOk) {
      errorMessage = "Standings could not be loaded."
    } else if (!sbOk) {
      errorMessage = "Scores could not be loaded."
    }
    scheduleNextPoll()
  }

  // ---- Formula 1 Round (Jolpica / Ergast) ----------------------------------
  function startF1Round() {
    if (!monitoringAllowed()) return
    workerF1Calendar.handled = false
    workerF1Calendar.gotData = false
    workerF1Calendar.serial = root.requestSerial
    workerF1Calendar.maxOutputBytes = 2 * 1024 * 1024
    workerF1Calendar.command = secureFetchCommand("https://api.jolpi.ca/ergast/f1/current.json", workerF1Calendar.maxOutputBytes, 10, "", false)
    workerF1Calendar.running = true

    // Jolpica documents strict rate limits — standings are cached while the
    // result enrichment refreshes on its own five-minute cadence instead of
    // adding a result request to every 20-second calendar poll.
    f1EnsureStandings("Drivers")
    f1EnsureStandings("Constructors")
    f1EnsureWinners()
    f1EnsurePodium()
    f1EnsurePole()
    fetchLeagueNews()
  }

  function f1EnsurePodium() {
    if (!monitoringAllowed()) return
    if (f1Podium && f1Podium.length >= 3) {
      workerF1Podium.handled = true
      workerF1Podium.gotData = true
      return
    }
    if (workerF1Podium.running) return
    workerF1Podium.handled = false
    workerF1Podium.gotData = false
    workerF1Podium.serial = root.requestSerial
    workerF1Podium.maxOutputBytes = 1024 * 1024
    workerF1Podium.command = secureFetchCommand("https://api.jolpi.ca/ergast/f1/current/last/results.json", workerF1Podium.maxOutputBytes, 10, "", false)
    workerF1Podium.running = true
  }

  function resolveF1Podium(raw) {
    if (workerF1Podium.serial !== root.requestSerial || workerF1Podium.handled) return
    var pod = Model.parseF1Podium(String(raw || ""))
    if (pod && pod.length > 0) {
      f1Podium = pod
      workerF1Podium.gotData = true
    }
  }

  function f1EnsurePole() {
    if (!monitoringAllowed()) return
    if (f1Pole) {
      workerF1Pole.handled = true
      workerF1Pole.gotData = true
      return
    }
    if (workerF1Pole.running) return
    workerF1Pole.handled = false
    workerF1Pole.gotData = false
    workerF1Pole.serial = root.requestSerial
    workerF1Pole.maxOutputBytes = 1024 * 1024
    workerF1Pole.command = secureFetchCommand("https://api.jolpi.ca/ergast/f1/current/last/qualifying.json", workerF1Pole.maxOutputBytes, 10, "", false)
    workerF1Pole.running = true
  }

  function resolveF1Pole(raw) {
    if (workerF1Pole.serial !== root.requestSerial || workerF1Pole.handled) return
    var pole = Model.parseF1Pole(String(raw || ""))
    if (pole) {
      f1Pole = pole
      workerF1Pole.gotData = true
    }
  }

  function fetchLeagueNews() {
    if (!monitoringAllowed()) return
    if (!root.showNewsWire || root.antiSpoiler) return
    if (workerNews.running) return
    var url = ""
    if (activeSport === "football") url = "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/news"
    else if (activeSport === "f1") url = "https://site.api.espn.com/apis/site/v2/sports/racing/f1/news"
    else if (activeSport === "nba") url = "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/news"
    else if (activeSport === "nfl") url = "https://site.api.espn.com/apis/site/v2/sports/football/nfl/news"
    else if (activeSport === "mlb") url = "https://site.api.espn.com/apis/site/v2/sports/baseball/mlb/news"
    else if (activeSport === "nhl") url = "https://site.api.espn.com/apis/site/v2/sports/hockey/nhl/news"
    if (!url) return

    workerNews.handled = false
    workerNews.gotData = false
    workerNews.serial = root.requestSerial
    workerNews.maxOutputBytes = 2 * 1024 * 1024
    workerNews.command = secureFetchCommand(url, workerNews.maxOutputBytes, 10, "", false)
    workerNews.running = true
  }

  function resolveNews(raw) {
    if (workerNews.serial !== root.requestSerial || workerNews.handled) return
    var news = Model.parseEspnNews(String(raw || ""))
    if (news && news.length > 0) {
      leagueNews = news
      workerNews.gotData = true
    }
  }

  function f1EnsureStandings(group) {
    if (!monitoringAllowed()) return
    var w = group === "Constructors" ? workerF1Constructors : workerF1Drivers
    var fetchedAt = group === "Constructors" ? f1ConstructorsFetchedAt : f1DriversFetchedAt
    var age = Date.now() - Number(fetchedAt || 0)
    if (fetchedAt > 0 && age < Model.F1_RESULTS_REFRESH_MS) {
      w.handled = true
      w.gotData = true
      return
    }
    if (w.running) return
    w.handled = false
    w.gotData = false
    w.serial = root.requestSerial
    var path = group === "Constructors" ? "constructorStandings" : "driverStandings"
    w.maxOutputBytes = 2 * 1024 * 1024
    w.command = secureFetchCommand("https://api.jolpi.ca/ergast/f1/current/" + path + ".json", w.maxOutputBytes, 10, "", false)
    w.running = true
  }

  function f1EnsureWinners() {
    if (!monitoringAllowed()) return
    var age = Date.now() - Number(f1WinnersFetchedAt || 0)
    if (f1WinnersFetchedAt > 0 && age < Model.F1_RESULTS_REFRESH_MS) {
      workerF1Winners.handled = true
      workerF1Winners.gotData = true
      return
    }
    if (workerF1Winners.running) return
    workerF1Winners.handled = false
    workerF1Winners.gotData = false
    workerF1Winners.serial = root.requestSerial
    // The round-specific endpoint only returns round 1. Fetch the complete
    // current-season result set so every completed race can be decorated.
    workerF1Winners.maxOutputBytes = 2 * 1024 * 1024
    workerF1Winners.command = secureFetchCommand("https://api.jolpi.ca/ergast/f1/current/results.json?limit=100", workerF1Winners.maxOutputBytes, 10, "", false)
    workerF1Winners.running = true
  }

  function resolveF1Winners(raw) {
    if (workerF1Winners.serial !== root.requestSerial || workerF1Winners.handled) return
    var payload = String(raw || "")
    if (Model.isF1CalendarPayload(payload)) {
      // Record a valid empty result set too; otherwise an off-season response
      // would be fetched on every poll despite being a successful response.
      f1WinnersFetchedAt = Date.now()
      var winners = Model.parseF1SeasonWinners(payload)
      if (winners && typeof winners === "object") {
        // Replace, rather than merge, so a new season or a provider correction
        // cannot retain winners from the previous result set.
        f1RaceWinners = winners
        if (f1CalendarRaw) {
          allMatches = Model.parseF1Calendar(f1CalendarRaw, undefined, f1RaceWinners)
        }
      }
      workerF1Winners.gotData = true
    }
    Qt.callLater(root.checkF1Done)
  }

  function resolveF1Calendar(raw) {
    if (workerF1Calendar.serial !== root.requestSerial || workerF1Calendar.handled) return
    var payload = String(raw || "")
    // Valid JSON is success even if the table holds no rounds yet — same
    // off-season contract as the ESPN resolvers above
    var json = null
    try { json = JSON.parse(payload) } catch (e) { json = null }
    if (Model.isF1CalendarPayload(json)) {
      f1CalendarRaw = payload
      var matches = Model.parseF1Calendar(payload, undefined, f1RaceWinners)
      allMatches = matches
      lastUpdated = new Date()
      workerF1Calendar.gotData = true
    }
    Qt.callLater(root.checkF1Done)
  }

  function resolveF1Drivers(raw) {
    if (workerF1Drivers.serial !== root.requestSerial || workerF1Drivers.handled) return
    var drivers = Model.parseF1DriverStandings(String(raw || ""))
    if (drivers && drivers.length > 0) {
      var cur = {}
      for (var k in multiSportStandings) cur[k] = multiSportStandings[k]
      cur["Drivers"] = drivers
      multiSportStandings = cur
      f1DriversFetchedAt = Date.now()
      workerF1Drivers.gotData = true
    }
    Qt.callLater(root.checkF1Done)
  }

  function resolveF1Constructors(raw) {
    if (workerF1Constructors.serial !== root.requestSerial || workerF1Constructors.handled) return
    var con = Model.parseF1ConstructorStandings(String(raw || ""))
    if (con && con.length > 0) {
      var cur2 = {}
      for (var k2 in multiSportStandings) cur2[k2] = multiSportStandings[k2]
      cur2["Constructors"] = con
      multiSportStandings = cur2
      f1ConstructorsFetchedAt = Date.now()
      workerF1Constructors.gotData = true
    }
    Qt.callLater(root.checkF1Done)
  }

  function checkF1Done() {
    if (workerF1Calendar.running || workerF1Drivers.running || workerF1Constructors.running || workerF1Winners.running) return
    // The calendar is the critical payload; standings tables degrade gracefully
    var calOk = workerF1Calendar.gotData
    if (!calOk && f1RetryCount < Model.MAX_ROUND_RETRIES) {
      f1RetryCount++
      f1RetrySerial = requestSerial
      f1RetryDelay.restart()
      return
    }
    loading = false
    ensureStandingsSelection()
    downloadMissingLogos()
    checkScoreNotifications()
    scheduleNextPoll()
    if (!calOk) {
      errorMessage = "Unable to load F1 race calendar. Check connection."
    } else if (!workerF1Drivers.gotData && !workerF1Constructors.gotData) {
      errorMessage = "F1 standings could not be loaded."
    }
  }

  // One-time directory listing so downloadMissingLogos can skip crests that
  // are already on disk — without this every round re-downloaded up to 64
  // unchanged PNGs, which is how scrapers get IP-banned
  function scanLogoCache() {
    logoScanProc.handled = false
    logoScanProc.command = secureCommand(["cache-scan"])
    logoScanProc.running = true
  }

  // Crests outlive seasons; teams stop being relevant long before their PNG
  // does. Evict anything untouched for 90 days at startup.
  function evictStaleLogos() {
    logoEvictProc.command = secureCommand(["cache-evict", "90"])
    logoEvictProc.running = true
  }

  SecureProcess {
    id: logoEvictProc
    onExited: function(exitCode) {
      if (root.tearingDown) return
      if (exitCode !== 0) {
        console.warn("omasports: logo eviction exited with code", exitCode)
      }
      root.scanLogoCache()
    }
  }

  NetworkProcess {
    id: logoScanProc
    maxOutputBytes: 256 * 1024
    onOutput: function(payload) {
      var map = {}
      var lines = String(payload || "").split("\n")
      for (var i = 0; i < lines.length; i++) {
        var key = lines[i].trim()
        if (key) map[key] = true
      }
      root.knownLogoKeys = map
      root.logoScanDone = true
      Qt.callLater(root.downloadMissingLogos)
    }
    onFailed: {
      root.knownLogoKeys = ({})
      root.logoScanDone = true
    }
  }

  function downloadMissingLogos() {
    if (!monitoringAllowed()) return
    if (!root.logoScanDone || logoCacheProc.running) return
    var items = []
    var seen = {}

    // Collect all matches home/away (keys must match Model.crestCacheKey so
    // TeamCrest.qml finds the files the downloader saves)
    var ms = Model.arrayFrom(allMatches)
    for (var i = 0; i < ms.length; i++) {
      var m = ms[i]
      if (!m) continue
      var sp = String(m.sport || root.activeSport || "football").toLowerCase()
      if (m.home && m.home.id) {
        var u1 = m.home.logo || (sp === "football" ? ("https://images.fotmob.com/image_resources/logo/teamlogo/" + m.home.id + ".png") : "")
        var k1 = Model.crestCacheKey(sp, m.home.id, m.home.abbr || "")
        if (k1 !== "" && !seen[k1] && Model.isTrustedCrestUrl(u1, sp)) {
          seen[k1] = true
          items.push({ url: u1, key: k1 })
        }
      }
      if (m.away && m.away.id) {
        var u2 = m.away.logo || (sp === "football" ? ("https://images.fotmob.com/image_resources/logo/teamlogo/" + m.away.id + ".png") : "")
        var k2 = Model.crestCacheKey(sp, m.away.id, m.away.abbr || "")
        if (k2 !== "" && !seen[k2] && Model.isTrustedCrestUrl(u2, sp)) {
          seen[k2] = true
          items.push({ url: u2, key: k2 })
        }
      }
    }

    // Collect all standings logos
    var st = Model.arrayFrom(standingsRows)
    for (var j = 0; j < st.length; j++) {
      var row = st[j]
      if (row && row.id) {
        var sp2 = String(root.activeSport || "football").toLowerCase()
        var u3 = row.logo || (sp2 === "football" ? ("https://images.fotmob.com/image_resources/logo/teamlogo/" + row.id + ".png") : "")
        var k3 = Model.crestCacheKey(sp2, row.id, row.abbr || "")
        if (k3 !== "" && !seen[k3] && Model.isTrustedCrestUrl(u3, sp2)) {
          seen[k3] = true
          items.push({ url: u3, key: k3 })
        }
      }
    }

    if (items.length === 0) return

    // The helper caps every response, validates PNG structure/CRC, pins a
    // SHA-256 identity in metadata, and only then atomically publishes it.
    var cmd = secureCommand(["crest-batch"])
    var count = 0
    var pending = []
    for (var c = 0; c < items.length && count < 64; c++) {
      var it = items[c]
      // Skip crests already cached on disk (or fetched earlier this session)
      if (!it.url) continue
      if (root.knownLogoKeys[it.key]) continue
      cmd.push(it.key, it.url)
      pending.push(it.key)
      count++
    }
    if (count > 0) {
      root.pendingLogoKeys = pending
      logoCacheProc.handled = false
      logoCacheProc.command = cmd
      logoCacheProc.running = true
    }
  }

  // ---- Football Detail Enrichment ------------------------------------------
  function startDetailFetch() {
    if (!monitoringAllowed() || activeSport !== "football") return
    detailQueue = PanelDetails.wantedDetails(
      true, root.activeSport, root.allMatches, root.matchDetails,
      root.teamMatchesRaw, root.teamMatches, root.mockModeOverride ? root.nowMs : Date.now(), Model)
    Qt.callLater(nextDetail)
  }

  function nextDetail() {
    if (!monitoringAllowed()) return
    var procs = [detailProcA, detailProcB, detailProcC]
    for (var p = 0; p < procs.length; p++) {
      var proc = procs[p]
      if (proc.running || detailQueue.length === 0) continue

      var id = String(detailQueue[0])
      var match = null
      for (var m = 0; m < allMatches.length; m++) {
        if (String(allMatches[m].id) === id) {
          match = allMatches[m]
          break
        }
      }
      var url = Model.matchDetailUrl(match)
      if (url === "") {
        detailQueue.shift()
        continue
      }

      detailQueue.shift()
      proc.detailId = id
      proc.serial = requestSerial
      proc.handled = false
      proc.maxOutputBytes = 4 * 1024 * 1024
      proc.command = secureFetchCommand(
        url,
        proc.maxOutputBytes,
        8,
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131 Safari/537.36",
        false
      )
      proc.running = true
    }
  }

  function consumeDetail(proc, raw) {
    // A result from an older round is worthless — drop it and stop the queue
    if (proc.serial !== root.requestSerial) {
      detailQueue = []
      return
    }
    var id = String(proc.detailId || "")
    if (id !== "" && String(raw || "").trim()) {
      try {
        var enriched = PanelDetails.enrich(
          raw, id, root.matchDetails, root.matchEvents, root.matchForm, root.matchStats, Model)
        if (enriched) {
          root.matchDetails = enriched.details
          if (enriched.events) root.matchEvents = enriched.events
          if (enriched.form) root.matchForm = enriched.form
          if (enriched.stats) root.matchStats = enriched.stats

          // Mutate arrays in place and re-assign ONCE so a busy Saturday's
          // batch of detail responses does not tear down every fixture row.
          var reconciled = PanelDetails.reconcile(
            enriched.parsed, id, root.allMatches, root.teamMatchesRaw, Model)
          if (reconciled.allTouched) {
            root.allMatches = reconciled.allMatches
            root.checkScoreNotifications()
          }
          if (reconciled.teamTouched) root.teamMatchesRaw = reconciled.teamMatchesRaw
        }
      } catch (e) { console.warn("omasports: detail parse failed for", id, e) }
    }
    Qt.callLater(nextDetail)
  }

  // ---- Match actions -------------------------------------------------------
  function kickoffTime(match) {
    var value = Date.parse(match && match.time ? match.time : "")
    if (isNaN(value)) return ""
    return Qt.formatDateTime(new Date(value), "HH:mm")
  }

  function tableFont() {
    return Qt.font({
      family: Style.font.family,
      pixelSize: Style.font.caption,
      letterSpacing: 0.8,
      bold: true
    })
  }

  function tableHeaderColor() {
    return theme.mutedColor(root.fgColor, 0.6)
  }

  function matchSubline(match) {
    if (!match) return ""
    if (match.sport === "f1") {
      return (match.circuitName || "Circuit") + (match.locality ? " · " + match.locality : "") + (match.country ? ", " + match.country : "")
    }
    var parts = []
    var d = matchDetails[String(match.id)]
    if (d && d.stadium) parts.push("📍 " + d.stadium + (d.city ? ", " + d.city : ""))
    else if (match.venue) parts.push("📍 " + match.venue)
    if (d && d.referee) parts.push("Ref. " + d.referee)
    if (d && d.attendance) parts.push("👥 " + Number(d.attendance).toLocaleString())
    return parts.join("  ·  ")
  }

  function openMatch(match) {
    if (!match) return
    var url = Model.matchExternalUrl(match)
    if (!url) return
    matchOpener.command = secureToolCommand("xdg-open", [url])
    matchOpener.running = true
  }

  // Alpha-derived muted foreground: Qt.darker() inverts text hierarchy on
  // light themes (darkening an already-dark fg makes secondary text heavier)
  // Data older than two refresh cycles should look stale at a glance
  readonly property bool dataStale: {
    if (!root.hasData || root.loading) return false
    return (root.nowMs - root.lastUpdated.getTime()) > 2 * root.slowRefreshMs
  }

  function relativeAge() {
    return Policy.relativeAge(root.nowMs, root.lastUpdated.getTime())
  }

  function statusLine() {
    return Policy.statusLine({
      loading: root.loading,
      hasData: root.hasData,
      fetchedOnce: root.fetchedOnce,
      persistenceError: root.persistenceError,
      errorMessage: root.errorMessage,
      activeSportLabel: root.activeSportMeta.label,
      fastPolling: root.fastPolling,
      loadedFromCache: root.loadedFromCache,
      nowMs: root.nowMs,
      lastUpdatedMs: root.lastUpdated.getTime()
    })
  }

  readonly property string statusText: {
    var _ = root.nowMs
    return root.statusLine()
  }

  property bool diagnosticCopied: false

  function diagnosticProvider() {
    if (root.activeSport === "football") return "FotMob"
    if (root.activeSport === "f1") return "Jolpica"
    return "ESPN"
  }

  function qtRuntimeVersion() {
    var version = String(Qt.application.version || "")
    return /^\d+\.\d+/.test(version) ? version : "6.x"
  }

  function diagnosticInfo() {
    return Diagnostics.build({
      pluginVersion: root.pluginVersion,
      sport: root.activeSport,
      provider: root.diagnosticProvider(),
      opened: root.opened,
      mock: root.mockMode,
      qtVersion: root.qtRuntimeVersion(),
      platform: Qt.platform.os,
      loading: root.loading,
      hasData: root.hasData,
      fetchedOnce: root.fetchedOnce,
      loadedFromCache: root.loadedFromCache,
      persistenceError: root.persistenceError,
      errorMessage: root.errorMessage,
      lastUpdatedMs: root.lastUpdated.getTime(),
      failedSources: root.failedLeagues.length,
      knownCrests: Object.keys(root.knownLogoKeys || {}).length,
      pendingCrests: root.pendingLogoKeys.length,
      backgroundUpdates: root.backgroundUpdates,
      showBarTicker: root.showBarTicker,
      showSpotlight: root.showSpotlight,
      showNewsWire: root.showNewsWire,
      antiSpoiler: root.antiSpoiler,
      enableNotifications: root.enableNotifications
    })
  }

  function copyDiagnosticInfo() {
    var text = root.diagnosticInfo()
    if (!text) return false
    // Fixed interpreter/tool paths and shellQuote keep diagnostic text data,
    // never command syntax. No user or provider content is interpolated raw.
    Quickshell.execDetached([
      "/usr/bin/bash", "-c",
      "printf %s " + Util.shellQuote(text) + " | /usr/bin/wl-copy"
    ])
    root.diagnosticCopied = true
    diagnosticCopyTimer.restart()
    return true
  }

  Component.onCompleted: {
    ServiceBridge.registerController(root)
    publishHudSnapshot()
    evictStaleLogos()
    notificationProbe.running = true
    loadStateSecure()
  }

  // Symmetric cleanup on teardown so a panel destroyed mid-session (plugin
  // disable, shell reload) does not leak curl workers, retries, or pending
  // notify-send commands queued from a sport the user no longer follows.
  // Without this, in-flight workers keep writing to the on-disk crest cache
  // and dispatching desktop notifications after the panel is gone.
  Component.onDestruction: {
    ServiceBridge.unregisterController(root)
    root.tearingDown = true
    stopNetworkWorkers()
    for (var localWorker of [logoScanProc, logoEvictProc, notificationProbe, matchOpener])
      if (localWorker.running) localWorker.hardStop()
    if (stateReadProc.running) stateReadProc.hardStop()
    if (stateWriteProc.running) stateWriteProc.hardStop()
    refreshTimer.stop()
    clockTicker.stop()
    notificationQueue = []
  }

  NetworkProcess {
    id: stateReadProc
    maxOutputBytes: 320 * 1024
    onOutput: function(payload) {
      try {
        var envelope = JSON.parse(String(payload || "{}"))
        if (envelope.home) root.secureHome = String(envelope.home)
        if (envelope.backedUp) console.warn("omasports: corrupt state backed up securely")
        root.applyState(String(envelope.data || ""))
      } catch (e) {
        root.persistenceError = "Could not read OmaSports settings — defaults applied."
        root.applyState("")
      }
    }
    onFailed: {
      root.persistenceError = "Could not read OmaSports settings — defaults applied."
      root.applyState("")
    }
  }

  SecureProcess {
    id: stateWriteProc
    onExited: function(code) {
      if (code !== 0) {
        root.ignoredStateSignature = ""
        root.persistenceError = "Could not save OmaSports settings."
        console.warn("omasports: state save failed", code)
      } else {
        root.persistenceError = ""
      }
      if (root.pendingStatePayload) Qt.callLater(root.startStateWrite)
    }
  }

  SecureProcess { id: matchOpener; allowSessionEnvironment: true }
  NetworkProcess {
    id: logoCacheProc
    maxOutputBytes: 64 * 1024
    // At most eight waves of eight concurrent requests, each capped at 15 s.
    timeoutMs: 125000
    onOutput: function(payload) {
      try {
        var result = JSON.parse(String(payload || "{}"))
        var map = {}
        for (var k in root.knownLogoKeys) map[k] = root.knownLogoKeys[k]
        var ok = Model.arrayFrom(result.ok)
        for (var i = 0; i < ok.length; i++) map[String(ok[i])] = true
        root.knownLogoKeys = map
      } catch (e) {
        root.scanLogoCache()
      }
      root.pendingLogoKeys = []
    }
    onFailed: {
      root.pendingLogoKeys = []
      root.scanLogoCache()
    }
  }
  Timer {
    id: notificationPacingTimer
    interval: 500
    repeat: false
    onTriggered: root.dispatchNextNotification()
  }
  Timer {
    id: diagnosticCopyTimer
    interval: 2200
    repeat: false
    onTriggered: root.diagnosticCopied = false
  }
  SecureProcess {
    id: notifierProc
    allowSessionEnvironment: true
    onExited: {
      if (root.enableNotifications && root.notificationQueue.length > 0) notificationPacingTimer.restart()
    }
  }
  SecureProcess {
    id: notificationProbe
    allowSessionEnvironment: true
    command: root.secureToolCommand("notify-send", ["--version"])
    onExited: function(exitCode) {
      root.notificationToolAvailable = exitCode === 0
      if (exitCode !== 0) root.notificationWarningShown = false
    }
  }

  // ---- Multi-sport Workers -------------------------------------------------
  NetworkProcess {
    id: workerScoreboard
    property bool gotData: false
    property string sportCode: ""
    property string defaultName: ""

    onOutput: function(payload) { root.resolveEspnScoreboard(payload, workerScoreboard.sportCode, workerScoreboard.defaultName) }
    onFailed: root.resolveEspnScoreboard("", workerScoreboard.sportCode, workerScoreboard.defaultName)
  }

  NetworkProcess {
    id: workerStandings
    property bool gotData: false
    property string sportCode: ""

    onOutput: function(payload) { root.resolveEspnStandings(payload, workerStandings.sportCode) }
    onFailed: root.resolveEspnStandings("", workerStandings.sportCode)
  }

  NetworkProcess {
    id: workerF1Calendar
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Calendar(payload) }
    onFailed: root.resolveF1Calendar("")
  }

  NetworkProcess {
    id: workerF1Drivers
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Drivers(payload) }
    onFailed: root.resolveF1Drivers("")
  }

  NetworkProcess {
    id: workerF1Constructors
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Constructors(payload) }
    onFailed: root.resolveF1Constructors("")
  }

  NetworkProcess {
    id: workerF1Winners
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Winners(payload) }
    onFailed: root.resolveF1Winners("")
  }

  NetworkProcess {
    id: workerF1Podium
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Podium(payload) }
    onFailed: root.resolveF1Podium("")
  }

  NetworkProcess {
    id: workerF1Pole
    property bool gotData: false

    onOutput: function(payload) { root.resolveF1Pole(payload) }
    onFailed: root.resolveF1Pole("")
  }

  NetworkProcess {
    id: workerNews
    property bool gotData: false

    onOutput: function(payload) { root.resolveNews(payload) }
    onFailed: root.resolveNews("")
  }

  // Football Workers
  NetworkProcess {
    id: workerTeam
    property string teamId: ""

    onOutput: function(payload) { root.resolveTeamWorker(payload) }
    onFailed: root.resolveTeamWorker("")
  }

  NetworkProcess {
    id: workerA
    property string leagueId: ""
    onOutput: function(payload) { root.resolveFootballWorker(workerA, payload) }
    onFailed: root.resolveFootballWorker(workerA, "")
  }

  NetworkProcess {
    id: workerB
    property string leagueId: ""
    onOutput: function(payload) { root.resolveFootballWorker(workerB, payload) }
    onFailed: root.resolveFootballWorker(workerB, "")
  }

  NetworkProcess {
    id: workerC
    property string leagueId: ""
    onOutput: function(payload) { root.resolveFootballWorker(workerC, payload) }
    onFailed: root.resolveFootballWorker(workerC, "")
  }

  NetworkProcess {
    id: workerD
    property string leagueId: ""
    onOutput: function(payload) { root.resolveFootballWorker(workerD, payload) }
    onFailed: root.resolveFootballWorker(workerD, "")
  }

  RetryTimer {
    id: retryDelay
    interval: Model.RETRY_DELAY_FOTMOB_F1_MS
    predicate: function() {
      return monitoringAllowed() && root.loading && pendingRetryIds.length > 0
    }
    callback: function() {
      roundQueue = roundQueue.concat(pendingRetryIds)
      pendingRetryIds = []
      root.pumpFootball()
    }
  }

  RetryTimer {
    id: teamRetryDelay
    interval: Model.RETRY_DELAY_FOTMOB_F1_MS
    predicate: function() {
      return monitoringAllowed() && root.teamFetchActive
        && root.teamRetrySerial === root.requestSerial
        && root.teamRetryId !== ""
    }
    callback: function() {
      root.teamRetryId = ""
      root.fetchNextFootballTeamPage()
    }
  }

  // Retry dead rounds for ESPN sports (same contract as the football retry)
  RetryTimer {
    id: espnRetryDelay
    interval: Model.RETRY_DELAY_ESPN_MS
    predicate: function() {
      return monitoringAllowed() && root.loading
        && root.activeSport === root.espnSportCode
        && root.requestSerial === root.espnRetrySerial
    }
    callback: function() {
      root.startEspnRound(root.espnSportPath, root.espnSportCode, root.espnDefaultName)
    }
  }

  RetryTimer {
    id: f1RetryDelay
    interval: Model.RETRY_DELAY_FOTMOB_F1_MS
    predicate: function() {
      return monitoringAllowed() && root.loading
        && root.activeSport === "f1"
        && root.requestSerial === root.f1RetrySerial
    }
    callback: function() {
      root.startF1Round()
    }
  }

  // Detail enrichment runs on three parallel workers draining one shared queue
  // (~2 min worst-case serial chain before → ~40s now)
  NetworkProcess {
    id: detailProcA
    property string detailId: ""
    onOutput: function(payload) { root.consumeDetail(detailProcA, payload) }
    onFailed: root.consumeDetail(detailProcA, "")
  }

  NetworkProcess {
    id: detailProcB
    property string detailId: ""
    onOutput: function(payload) { root.consumeDetail(detailProcB, payload) }
    onFailed: root.consumeDetail(detailProcB, "")
  }

  NetworkProcess {
    id: detailProcC
    property string detailId: ""
    onOutput: function(payload) { root.consumeDetail(detailProcC, payload) }
    onFailed: root.consumeDetail(detailProcC, "")
  }

  // Adaptive polling: while a followed match is live we use the provider-safe
  // cadence (15s ESPN, 20s FotMob/F1) so the clock and score track reality;
  // otherwise we fall back to the user interval.
  // Clamp to [5,60] like every other writer: a malformed state file (or a v1
  // save with refreshMinutes outside the dropdown range) must not produce a
  // multi-hour poll interval with no UI affordance to reset it.
  readonly property int slowRefreshMs: Model.clampRefreshMinutes(root.savedState.refreshMinutes) * 60 * 1000
  property bool fastPolling: false

  function hasLiveFollowedMatch() {
    // Same contract as favoriteTeamLive: only followed-team games justify
    // the provider-safe adaptive polling cadence
    return Policy.hasLiveFollowedMatch(teamMatches)
  }

  function shouldFastPoll() {
    // Followed team live, or an open/background-monitored panel with live events
    return Policy.shouldFastPoll(monitoringAllowed(), root.liveCount, root.hasLiveFollowedMatch())
  }

  function livePollIntervalMs() {
    return Policy.livePollIntervalMs(root.activeSport)
  }

  function scheduleNextPoll() {
    var wantRunning = monitoringAllowed()
    fastPolling = wantRunning && root.shouldFastPoll()
    if (!wantRunning) {
      refreshTimer.stop()
      return
    }
    root.setRefreshTimerInterval(Policy.nextPollDelay(
      wantRunning, root.opened, root.slowRefreshMs, root.fastPolling, root.activeSport))
  }

  Timer {
    id: refreshTimer
    interval: 60000
    repeat: true
    running: false
    onTriggered: {
      if (!root.loading) root.refresh()
      else scheduleNextPoll()
    }
  }

  // Mutating `interval` on a running Timer can fire once at the old cadence
  // before Qt honors the new value. stop()/start() is the documented way to
  // apply a fresh interval cleanly (used by scheduleNextPoll above).
  function setRefreshTimerInterval(ms) {
    var wantRunning = monitoringAllowed()
    var intervalChanged = refreshTimer.interval !== ms
    if (intervalChanged) {
      refreshTimer.stop()
      refreshTimer.interval = ms
    }
    if (wantRunning && (!refreshTimer.running || intervalChanged)) {
      refreshTimer.start()
    }
  }

  // Cap shell IPC that would otherwise spawn a curl storm (`omarchy-shell
  // miguel.omasports refresh` in a tight loop). Open/close/route stay
  // ungated — they have no network side effects.
  property var lastIpcAt: 0
  function ipcThrottle() {
    var now = Date.now()
    if (!Policy.ipcAllowed(root.lastIpcAt, now, 250)) return false
    root.lastIpcAt = now
    return true
  }

  IpcHandler {
    target: root.ipcTarget

    function open(): void { root.openFromHotkey() }
    function close(): void { root.close() }
    function show(): void { root.openFromHotkey() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { if (root.ipcThrottle()) root.refresh() }
    function toggleSpoiler(): void { if (root.ipcThrottle()) root.toggleSpoiler() }
    function toggleHud(): void { if (root.ipcThrottle()) root.toggleHud() }
    function getHudVisible(): bool { return root.hudVisible }
    function toggleBackgroundUpdates(): void { if (root.ipcThrottle()) root.toggleBackgroundUpdates() }
    function toggleBarTicker(): void { if (root.ipcThrottle()) root.toggleBarTicker() }
    function toggleSpotlight(): void { if (root.ipcThrottle()) root.toggleSpotlight() }
    function toggleNewsWire(): void { if (root.ipcThrottle()) root.toggleNewsWire() }
    function setNotifications(enabled: bool): void {
      root.setNotificationPreference(enabled)
    }
    function setMockMode(enabled: bool): void { root.setMockModeForTesting(enabled) }
    function sport(name: string): void { if (root.ipcThrottle()) root.switchSport(name) }
    function setSuppressFocus(suppress: bool): void { root.suppressFocus = suppress }
    function setTargetScreen(screenName: string): void { root.targetScreenName = screenName }
    function getActiveSport(): string { return root.activeSport }
    function getMockMode(): bool { return root.mockMode }
    function getPanelGeometry(): string {
      return JSON.stringify({ x: panel.cardOrigin.x, y: panel.cardOrigin.y, width: panel.contentWidth, height: panel.contentHeight })
    }
    function getUiRevision(): string { return "native-ui-20261008-v4" }
    function getSpotlightDetails(): bool { return fixturesTab.spotlightExpanded }
    function setSpotlightDetails(expanded: bool): void { fixturesTab.spotlightExpanded = expanded }
    function getRecentExpanded(): bool { return fixturesTab.recentExpanded }
    function setRecentExpanded(expanded: bool): void { fixturesTab.recentExpanded = expanded }
    function getRoute(): string {
      if (root.showingSettings) return "settings"
      if (root.tabIndex === 1) return "live"
      if (root.tabIndex === 2) return "standings"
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
    function getOpened(): bool { return root.opened }
    function getDiagnostics(): string { return root.diagnosticInfo() }
    function copyDiagnostics(): void { root.copyDiagnosticInfo() }
    function testNotification(): void {
      root.sendDesktopNotification("OmaSports", "Goal and kickoff notifications are active!", "", "normal")
    }
    function getScheduleSection(): string { return root.scheduleSubSection }
    function scheduleSection(sub: string): void {
      var s = String(sub || "all").toLowerCase()
      if (s === "recent" || s === "results") root.scheduleSubSection = "recent"
      else if (s === "upcoming") root.scheduleSubSection = "upcoming"
      else if (s === "news") root.scheduleSubSection = "news"
      else root.scheduleSubSection = "all"
      root.tabIndex = 0
      root.showingSettings = false
      root.routedExplicitly = true
      if (!root.opened) root.openFromHotkey()
    }
    function route(tabName: string): void {
      var t = String(tabName || "").toLowerCase()
      if (t === "settings" || t === "preferences") {
        root.showingSettings = true
      } else {
        root.showingSettings = false
        if (t === "fixtures" || t === "team") {
          root.tabIndex = 0
          root.scheduleSubSection = "all"
        } else if (t === "results" || t === "recent") {
          root.tabIndex = 0
          root.scheduleSubSection = "recent"
        } else if (t === "news") {
          root.tabIndex = 0
          root.scheduleSubSection = "news"
        } else if (t === "upcoming") {
          root.tabIndex = 0
          root.scheduleSubSection = "upcoming"
        } else if (t === "live") {
          root.tabIndex = 1
        } else if (t === "standings" || t === "table") {
          root.tabIndex = 2
        }
      }
      root.routedExplicitly = true
      if (!root.opened) root.openFromHotkey()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    screen: root.targetScreen ? root.targetScreen : (panel.anchorWindow ? panel.anchorWindow.screen : null)
    centerOnBar: root.shouldCenterOnBar || Boolean(root.targetScreenName)
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(530))
    contentHeight: panel.fittedContentHeight(Math.min(panelHeader.implicitHeight + Style.space(10) + sportsColumn.implicitHeight + Style.space(16), root.maxPanelContentHeight))
    WlrLayershell.keyboardFocus: (root.opened && !root.suppressFocus)
      ? (panel.focusPrimed ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive)
      : WlrKeyboardFocus.None

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.anyPopupOpen()
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.moveFocus(dy)
        else root.moveWithin(dx)
      }
      onActivateRequested: root.activateFocus()
      onCloseRequested: {
        if (fixturesTab.searchOpen) fixturesTab.closeSearch()
        else if (root.showingSettings) root.showingSettings = false
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) {
        if (text === "r" || text === "R") root.refresh()
        else if (text === "s" || text === "S") root.toggleSpoiler()
        else if (text === "h" || text === "H") root.toggleHud()
        else if (text === "/" && !root.showingSettings && root.tabIndex === 0) fixturesTab.openSearch()
        else if (!root.showingSettings && text === "1") root.tabIndex = 0
        else if (!root.showingSettings && text === "2") root.tabIndex = 1
        else if (!root.showingSettings && text === "3") {
          root.tabIndex = 2
          root.ensureStandingsSelection()
          if (root.standingsRows.length === 0 && !root.loading) root.refresh()
        }
      }

      PanelHeader {
        id: panelHeader
        controller: root
        x: Style.space(16)
        width: parent.width - Style.space(32)
      }

      Flickable {
        id: scroll
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: panelHeader.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: sportsColumn.implicitHeight + Style.space(16)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar {
          policy: ScrollBar.AsNeeded
          width: Style.space(4)
          contentItem: Rectangle {
            implicitWidth: Style.space(3)
            implicitHeight: Style.space(20)
            radius: width / 2
            color: Util.alpha(root.fgColor, 0.35)
          }
        }

        Column {
          id: sportsColumn
          x: Style.space(16)
          width: scroll.width - Style.space(32)
          spacing: Style.space(12)
          bottomPadding: Style.space(16)

          Column {
            id: panelBody
            width: parent.width
            spacing: Style.space(10)

            opacity: 1.0

            FixturesTab {
              id: fixturesTab
              controller: root
              visible: !root.showingSettings && root.tabIndex === 0
            }

            LiveTab {
              id: liveTab
              controller: root
              visible: !root.showingSettings && root.tabIndex === 1
            }

            StandingsTab {
              id: standingsTab
              controller: root
              visible: !root.showingSettings && root.tabIndex === 2
            }

            SettingsTab {
              id: settingsTab
              controller: root
              visible: root.showingSettings
            }
          }
        }
      }
    }
  }
}
