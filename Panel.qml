import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "stores/ServiceStore.js" as Store
import "stores/Formatters.js" as Fmt
import "views"
import "components"

// Broadcast Command Center Panel.
// Uses KeyboardPanel with lazy content: Component, responsive 580px / <500px layout,
// singleton Service binding, Vim keyboard router, and a pinned 24px footer.
Panel {
  id: root
  moduleName: "miguel.omasports"
  ipcTarget: "miguel.omasports"
  manageIpc: false

  readonly property string pluginVersion: "2.0.0"

  property var anchorItem: null
  property var hostWidget: null
  property var externalService: null
  property bool suppressFocus: false
  property var activeView: null

  readonly property var service: externalService || Store.service() || fallbackServiceLoader.item
  readonly property var barIdentity: hostWidget || root

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  // Standalone fallback (no shell service, e.g. a bare test host). Latched, and only after
  // the shell had time to inject its singleton: a second Service means a second worker.
  property bool needsFallback: false
  Timer { interval: 3000; running: !root.service; onTriggered: root.needsFallback = true }
  Loader {
    id: fallbackServiceLoader
    active: root.needsFallback
    source: Qt.resolvedUrl("Service.qml")
  }

  readonly property string panelPositionSetting: setting("panelPosition", "auto")
  readonly property bool shouldCenterOnBar: {
    if (panelPositionSetting === "center") return true
    if (panelPositionSetting === "icon" || panelPositionSetting === "anchor") return false
    if (!panel || panel.screenW <= 0 || !root.anchorItem) return true
    return Math.abs((panel.anchorScreenPos.x + panel.anchorW / 2) - panel.screenW / 2) < (panel.screenW * 0.15)
  }

  readonly property var targetScreen: {
    var name = root.service ? String(root.service.targetScreenName || "") : ""
    if (!name) return null
    var screens = Quickshell.screens || []
    for (var i = 0; i < screens.length; i++) {
      if (screens[i].name === name) return screens[i]
    }
    return null
  }

  function openFromHotkey() {
    if (service && service.hasFollowedTeams && !service.showingSettings && service.activeSport === "football" && service.matchdayMode === false && service.allMatches.length === 0) {
      service.switchSport("matchday")
    }
    root.open()
  }

  // Test/session compatibility helpers
  function setMockModeForTesting(enabled) { if (service) service.setMockMode(enabled === true) }
  function startRound() { if (service) service.startRound() }
  function refresh() { if (service) service.refresh() }
  function getPanelGeometry() {
    return JSON.stringify({ x: panel.cardOrigin.x, y: panel.cardOrigin.y, width: panel.contentWidth, height: panel.contentHeight })
  }

  onOpenedChanged: {
    if (service) {
      if (root.opened) service.registerPanel(root)
      if (root.suppressFocus) service.suppressFocus = true
    }
  }

  onServiceChanged: {
    if (service) {
      service.registerPanel(root)
      if (root.suppressFocus) service.suppressFocus = true
    }
  }

  Component.onCompleted: {
    Store.registerPanel(root)
    if (service) {
      service.registerPanel(root)
      if (root.suppressFocus) service.suppressFocus = true
    }
  }
  Component.onDestruction: {
    if (service) service.unregisterPanel(root)
    Store.unregisterPanel(root)
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    screen: root.targetScreen ? root.targetScreen : (panel.anchorWindow ? panel.anchorWindow.screen : null)
    centerOnBar: root.shouldCenterOnBar || Boolean(root.service && root.service.targetScreenName)
    contentWidth: panel.fittedContentWidth(Style.space(580))
    contentHeight: panel.cappedContentHeight(
      panel.availableCardHeight > 0
        ? Math.min(Style.space(610), Math.max(Style.space(380), Math.round(panel.availableCardHeight * 0.70)))
        : Style.space(560)
    )
    WlrLayershell.keyboardFocus: (root.opened && !root.suppressFocus && !(root.service && root.service.suppressFocus))
      ? (panel.focusPrimed ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive)
      : WlrKeyboardFocus.None

    content: Component {
      PanelKeyCatcher {
        id: keyCatcher
        // While a view's text field has focus, every key belongs to it.
        blocked: !!(viewLoader.item && viewLoader.item.editing === true)
        anchors.fill: parent
        readonly property bool twoColumn: width >= Style.space(500)

        Component.onCompleted: panel.focusTarget = keyCatcher

        onMoveRequested: function(dx, dy) {
          if (dy !== 0 && viewLoader.item && typeof viewLoader.item.moveCursor === "function") {
            viewLoader.item.moveCursor(dy)
          } else if (dx !== 0 && root.service && !root.service.showingSettings) {
            if (root.service.matchdayMode) return
            var tabs = root.service.hasNews ? 4 : 3
            root.service.tabIndex = (root.service.tabIndex + dx + tabs) % tabs
          }
        }
        onActivateRequested: {
          if (viewLoader.item && typeof viewLoader.item.activateCursor === "function") viewLoader.item.activateCursor()
        }
        onCloseRequested: {
          if (root.service && root.service.paletteVisible) root.service.paletteVisible = false
          else if (root.service && root.service.showingSettings) root.service.showingSettings = false
          else root.close()
        }
        onTabRequested: function(direction) { root.switchPanel(direction) }
        onTextKey: function(text) {
          if (!root.service) return
          if (text === "r" || text === "R") root.service.refresh()
          else if (text === "s" || text === "S") root.service.togglePreference("antiSpoiler")
          else if (text === "H") root.service.toggleHud()
          else if (text === "/") root.service.togglePalette()
          else if (text === "[") root.service.cycleSport(-1)
          else if (text === "]") root.service.cycleSport(1)
          else if (text === "0") root.service.switchSport("matchday")
          else if (text >= "1" && text <= "6") root.service.switchSport(Fmt.SPORT_ORDER[parseInt(text, 10) - 1])
        }

        ColumnLayout {
          anchors.fill: parent
          spacing: 0

          // Fixed 2-row Broadcast Header (68px)
          PanelHeader {
            id: header
            Layout.fillWidth: true
            service: root.service
            twoColumn: keyCatcher.twoColumn
          }

          // Lazy Active View Body (Matchday | Schedule | Live | Standings | News | Settings)
          Loader {
            id: viewLoader
            Layout.fillWidth: true
            Layout.fillHeight: true
            source: {
              if (!root.service) return ""
              if (root.service.showingSettings) return Qt.resolvedUrl("views/SettingsView.qml")
              if (root.service.matchdayMode) return Qt.resolvedUrl("views/MatchdayView.qml")
              if (root.service.tabIndex === 1) return Qt.resolvedUrl("views/LiveView.qml")
              if (root.service.tabIndex === 2) return Qt.resolvedUrl("views/StandingsView.qml")
              return Qt.resolvedUrl("views/FixturesView.qml")
            }
            onItemChanged: root.activeView = item
            onLoaded: {
              if (!item) return
              if ("service" in item) item.service = Qt.binding(function() { return root.service })
              if ("twoColumn" in item) item.twoColumn = Qt.binding(function() { return keyCatcher.twoColumn })
              if ("newsOnly" in item) item.newsOnly = Qt.binding(function() { return !!(root.service && root.service.tabIndex === 3) })
            }
          }

          // Pinned 24px Broadcast & Vim Keyboard Footer (outside ListView!)
          Rectangle { Layout.fillWidth: true; height: 1; color: theme.hairlineColor }
          Item {
            Layout.fillWidth: true
            implicitHeight: Style.space(24)

            RowLayout {
              anchors.fill: parent
              spacing: Style.space(8)

              Row {
                id: syncStatus
                spacing: Style.space(5)
                readonly property bool problem: !!(root.service && (root.service.errorMessage || root.service.persistenceError))
                readonly property color tone: problem ? theme.warningColor : ((root.service && root.service.liveCount > 0) ? theme.liveColor : theme.mutedText)
                Rectangle {
                  width: Style.space(6); height: Style.space(6); radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                  color: syncStatus.tone
                }
                PlainText {
                  text: root.service ? root.service.footerText : "SYNC"
                  color: syncStatus.tone
                  font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              PlainText {
                Layout.fillWidth: true; horizontalAlignment: Text.AlignRight
                text: keyCatcher.twoColumn && !syncStatus.problem
                  ? "j/k · enter · [/] sport · / search · s spoiler · H hud · r refresh · esc"
                  : "j/k · [/] sport · / search · s · H · r · esc"
                color: theme.subtleText
                font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1)
                elide: Text.ElideRight
              }
            }
          }
        }
      }
    }
  }
}
