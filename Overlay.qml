import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "ServiceBridge.js" as Bridge

// Optional compact Matchday HUD overlay for the active favorite live match.
// Non-focus-stealing, theme-aware, and respects anti-spoiler mode.
PanelWindow {
  id: root

  property string omarchyPath: ""
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  property bool favoriteLive: false
  property string favoriteSummary: ""
  property string favoriteLiveState: ""
  property string activeSportIcon: "⚽"
  property bool antiSpoiler: false
  property bool hudVisible: false
  property string hudPosition: "top-right"
  property string homeName: ""
  property string awayName: ""
  property string scoreText: ""
  property string liveTime: ""
  property string leagueName: ""

  readonly property bool hasMatch: favoriteLive && (favoriteSummary !== "" || (homeName !== "" && awayName !== ""))
  readonly property color stateColor: favoriteLiveState === "leading"
    ? theme.positiveColor
    : (favoriteLiveState === "trailing"
       ? theme.negativeColor
       : (favoriteLiveState === "tied" ? theme.warningColor : Commons.Color.accent))

  Theme { id: theme }

  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name || "") : ""
    for (var i = 0; i < Quickshell.screens.length; i++) {
      if (Quickshell.screens[i].name === name) return Quickshell.screens[i]
    }
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  function syncSnapshot(snap) {
    if (!snap) return
    favoriteLive = Boolean(snap.favoriteLive)
    favoriteSummary = String(snap.favoriteSummary || "")
    favoriteLiveState = String(snap.favoriteLiveState || "")
    activeSportIcon = String(snap.activeSportIcon || "⚽")
    antiSpoiler = Boolean(snap.antiSpoiler)
    hudVisible = Boolean(snap.hudVisible)
    hudPosition = String(snap.hudPosition || "top-right")
    homeName = String(snap.homeName || "")
    awayName = String(snap.awayName || "")
    scoreText = String(snap.scoreText || "")
    liveTime = String(snap.liveTime || "")
    leagueName = String(snap.leagueName || "")
  }

  Component.onCompleted: Bridge.subscribe(root.syncSnapshot)
  Component.onDestruction: Bridge.unsubscribe(root.syncSnapshot)

  screen: focusedScreen()
  visible: hudVisible && hasMatch && !!screen
  anchors {
    top: hudPosition !== "bottom-right"
    bottom: hudPosition === "bottom-right"
    right: hudPosition !== "top-center"
    left: false
  }
  margins {
    top: hudPosition !== "bottom-right" ? Style.space(12) : 0
    bottom: hudPosition === "bottom-right" ? Style.space(16) : 0
    right: hudPosition !== "top-center" ? Style.space(16) : 0
  }
  implicitWidth: hudCard.implicitWidth
  implicitHeight: hudCard.implicitHeight
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  readonly property real maxHudWidth: screen ? Math.min(Style.space(380), Math.max(Style.space(200), screen.width - Style.space(32))) : Style.space(380)

  Rectangle {
    id: hudCard
    implicitWidth: Math.min(root.maxHudWidth, hudRow.implicitWidth + Style.space(22))
    implicitHeight: hudRow.implicitHeight + Style.space(14)
    radius: theme.subtleRadius(8)
    color: hudCardMouse.containsMouse
      ? Style.hoverFillFor(Commons.Color.popups.background, root.stateColor)
      : Commons.Color.popups.background
    border.width: 1
    border.color: Util.alpha(root.stateColor, hudCardMouse.containsMouse ? 0.85 : 0.55)

    Behavior on border.color { ColorAnimation { duration: theme.motionFastMs } }

    MouseArea {
      id: hudCardMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: Bridge.openPanel()
    }

    Row {
      id: hudRow
      anchors.centerIn: parent
      spacing: Style.space(8)

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(7)
        height: width
        radius: width / 2
        color: root.stateColor

        SequentialAnimation on opacity {
          running: root.visible
          loops: Animation.Infinite
          NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
          NumberAnimation { to: 1.0; duration: 700; easing.type: Easing.InOutSine }
        }
      }

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: root.activeSportIcon
        color: Commons.Color.accent
        font.pixelSize: Style.font.body
      }

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Math.max(Style.space(80), root.maxHudWidth - Style.space(120)))
        text: root.antiSpoiler
          ? ((root.homeName && root.awayName) ? (root.homeName + " vs " + root.awayName) : "Live match (hidden)")
          : (root.favoriteSummary || (root.homeName + " " + root.scoreText + " " + root.awayName))
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
        elide: Text.ElideRight
      }

      PlainText {
        visible: !root.antiSpoiler && root.liveTime !== "" && root.favoriteSummary.indexOf(root.liveTime) === -1
        anchors.verticalCenter: parent.verticalCenter
        text: root.liveTime
        color: root.stateColor
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Item {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(18)
        height: Style.space(18)

        ActionIcon {
          anchors.centerIn: parent
          name: "close"
          color: closeHudMouse.containsMouse ? Commons.Color.popups.text : theme.mutedColor(Commons.Color.popups.text, 0.55)
          iconSize: Style.font.caption
        }

        MouseArea {
          id: closeHudMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Bridge.setHudVisible(false)
        }
      }
    }
  }
}
