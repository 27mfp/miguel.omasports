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

// Dismantled Broadcast Command Center Panel (~165 lines; down from 3,222 lines!).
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

  readonly property var service: externalService || Store.service() || fallbackServiceLoader.item
  readonly property var barIdentity: hostWidget || root

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  // Standalone fallback: if launched outside full Omarchy shell (e.g. headless test host),
  // lazily boot one Service instance so IPC and data work seamlessly.
  Loader {
    id: fallbackServiceLoader
    active: !root.externalService && !Store.service()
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
      service.matchdayMode = true
    }
    root.open()
  }

  // Test/session compatibility helpers
  function setMockModeForTesting(enabled) { if (service) { service.mockModeOverride = (enabled === true); if (enabled) service.finishMockRound() } }
  function startRound() { if (service) service.startRound() }
  function refresh() { if (service) service.refresh() }
  function getPanelGeometry() {
    return JSON.stringify({ x: panel.cardOrigin.x, y: panel.cardOrigin.y, width: panel.contentWidth, height: panel.contentHeight })
  }

  onOpenedChanged: {
    if (service) {
      if (root.suppressFocus) service.suppressFocus = true
      service.reconcileMonitoring()
    }
  }

  onServiceChanged: {
    if (service) {
      service.activePanel = root
      if (root.suppressFocus) service.suppressFocus = true
    }
  }

  Component.onCompleted: {
    Store.registerPanel(root)
    if (service) {
      service.activePanel = root
      if (root.suppressFocus) service.suppressFocus = true
    }
  }
  Component.onDestruction: {
    if (service && service.activePanel === root) service.activePanel = null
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
        anchors.fill: parent
        readonly property bool twoColumn: width >= Style.space(500)

        Component.onCompleted: panel.focusTarget = keyCatcher

        onMoveRequested: function(dx, dy) {
          if (dy !== 0 && viewLoader.item && typeof viewLoader.item.moveCursor === "function") {
            viewLoader.item.moveCursor(dy)
          } else if (dx !== 0 && root.service && !root.service.showingSettings) {
            if (root.service.matchdayMode) return
            root.service.tabIndex = (root.service.tabIndex + dx + 4) % 4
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
          else if (text === "s" || text === "S") root.service.toggleSpoiler()
          else if (text === "h" || text === "H") root.service.toggleHud()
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
                spacing: Style.space(5)
                Rectangle {
                  width: Style.space(6); height: Style.space(6); radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                  color: (root.service && root.service.liveCount > 0) ? theme.liveColor : theme.positiveColor
                }
                PlainText {
                  text: {
                    if (!root.service) return "SYNC"
                    if (root.service.statusBannerText) return root.service.statusBannerText
                    var mode = root.service.liveCount > 0 ? "LIVE" : (root.service.loadedFromCache ? "CACHED" : "SYNCED")
                    return mode + " · " + Fmt.relativeAgeText(root.service.lastUpdated)
                  }
                  color: (root.service && root.service.liveCount > 0) ? theme.liveColor : theme.mutedText
                  font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              Item { Layout.fillWidth: true }

              PlainText {
                text: keyCatcher.twoColumn
                  ? "j/k · enter · [/] sport · / search · s spoiler · h hud · r refresh · esc"
                  : "j/k · [/] sport · / search · s · h · r · esc"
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
