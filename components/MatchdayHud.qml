import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "../SportsModel.js" as Model
import "../stores/Formatters.js" as Fmt
import ".."

// Floating Matchday HUD (lazy-loaded by Service.qml — zero idle cost!).
// Uses WlrLayer.Overlay + WlrKeyboardFocus.None and dynamic bar clearance
// (`shell.bar.barSizeFor(screen.name) + Style.space(8)`).
PanelWindow {
  id: root

  property var service: null
  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var match: root.service ? root.service.hudActiveMatch : null
  readonly property int totalCount: root.service && root.service.hudMatches ? root.service.hudMatches.length : 0
  readonly property string hudPos: root.service ? (root.service.hudPosition || "top-right") : "top-right"
  readonly property bool scoreHidden: !!(root.service && match && root.service.isMatchScoreHidden(match))
  readonly property var f1Live: match && match.sport === "f1" ? Fmt.f1LiveForRace(root.service.f1Live, match) : null
  readonly property bool flashing: !!(root.service && match && root.service.scoreFlashMatchId === String(match.id) && !scoreHidden)

  readonly property real barClearance: {
    var shellObj = root.service && root.service.shell
    var barObj = shellObj && shellObj.bar
    var bs = (barObj && typeof barObj.barSizeFor === "function" && root.screen)
      ? barObj.barSizeFor(root.screen.name)
      : (barObj && barObj.barSize ? barObj.barSize : Style.bar.sizeHorizontal)
    return bs + Style.space(8)
  }

  visible: !!(root.service && root.service.hudVisible && root.match)
  screen: (root.service && root.service.activePanel && root.service.activePanel.targetScreen) ? root.service.activePanel.targetScreen : null
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "omasports-matchday-hud"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  anchors {
    top: hudPos === "top-right" || hudPos === "top-center"
    bottom: hudPos === "bottom-right"
    right: hudPos === "top-right" || hudPos === "bottom-right"
  }

  margins {
    top: (hudPos === "top-right" || hudPos === "top-center") ? barClearance : 0
    bottom: hudPos === "bottom-right" ? Style.space(12) : 0
    right: (hudPos === "top-right" || hudPos === "bottom-right") ? Style.space(12) : 0
  }

  implicitWidth: hudCard.implicitWidth
  implicitHeight: hudCard.implicitHeight

  Rectangle {
    id: hudCard
    implicitWidth: Math.max(Style.space(228), hudLayout.implicitWidth + Style.space(20))
    implicitHeight: hudLayout.implicitHeight + Style.space(14)
    radius: theme.subtleRadius(10)
    color: root.flashing ? Util.alpha(Commons.Color.accent, 0.24) : Util.alpha(Commons.Color.background, 0.94)
    border.width: 1.5
    border.color: root.flashing ? Commons.Color.accent : theme.mutedColor(Commons.Color.accent, 0.55)

    Behavior on color { ColorAnimation { duration: theme.animDuration(220) } }

    MouseArea {
      anchors.fill: parent
      z: -1
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (root.service && root.service.activePanel) root.service.activePanel.open()
      }
    }

    ColumnLayout {
      id: hudLayout
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      anchors.topMargin: Style.space(7)
      anchors.bottomMargin: Style.space(6)
      spacing: Style.space(5)

      // Top metadata strip: sport icon + clock/flash + carousel + close
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(6)

        VectorIcon {
          name: root.match ? (root.match.sport || "football") : "football"
          iconSize: Style.space(12)
          color: Commons.Color.accent
        }

        PlainText {
          text: root.flashing
            ? root.service.scoreFlashLabel
            : (root.match ? (root.match.leagueName || Fmt.sportLabel(root.match.sport)) : "")
          color: root.flashing ? Commons.Color.accent : theme.mutedText
          font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: root.flashing
          Layout.fillWidth: true; elide: Text.ElideRight
        }

        // Prev / Next carousel when 2+ live followed matches exist
        Row {
          visible: root.totalCount > 1
          spacing: Style.space(3)
          Rectangle {
            width: Style.space(16); height: Style.space(16); radius: 4; color: theme.surfaceColor
            VectorIcon { anchors.centerIn: parent; name: "chevronLeft"; iconSize: Style.space(10); color: Commons.Color.foreground }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.prevHudMatch() }
          }
          Rectangle {
            width: Style.space(16); height: Style.space(16); radius: 4; color: theme.surfaceColor
            VectorIcon { anchors.centerIn: parent; name: "chevronRight"; iconSize: Style.space(10); color: Commons.Color.foreground }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.nextHudMatch() }
          }
        }

        Rectangle {
          Layout.preferredWidth: Style.space(16); Layout.preferredHeight: Style.space(16); radius: 4; color: "transparent"
          VectorIcon { anchors.centerIn: parent; name: "close"; iconSize: Style.space(10); color: theme.mutedText }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.setHudVisible(false) }
        }
      }

      // Main Score Row: 18px crests + abbreviations + tabular score + clock pill
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(6)

        TeamCrest {
          visible: !!(root.match && root.match.sport !== "f1")
          crestSize: Style.space(18)
          sport: root.match ? (root.match.sport || "football") : "football"
          teamId: root.match && root.match.home ? (root.match.home.id || "") : ""
          teamName: root.match && root.match.home ? (root.match.home.name || "") : ""
          abbr: root.match && root.match.home ? (root.match.home.abbr || "") : ""
          knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
        }

        PlainText {
          text: root.match && root.match.sport === "f1"
            ? (root.match.home ? root.match.home.shortName : "F1 GP")
            : Fmt.teamCode(root.match ? root.match.home : null)
          color: Commons.Color.foreground
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: true
        }

        PlainText {
          text: root.scoreHidden
            ? "•–•"
            : (root.match && root.match.sport === "f1"
                ? (root.f1Live && root.f1Live.runningOrder && root.f1Live.runningOrder.length > 0
                    ? ("P1 " + root.f1Live.runningOrder[0].code)
                    : (root.match.scoreText || (root.match.status === "live" ? "LIVE" : Model.formatKickoff(root.match.time))))
                : (root.match && root.match.scoreText ? root.match.scoreText : "vs"))
          color: Commons.Color.accent
          font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true; font.features: theme.tnumFeatures
        }

        PlainText {
          visible: !!(root.match && root.match.sport !== "f1")
          text: Fmt.teamCode(root.match ? root.match.away : null)
          color: Commons.Color.foreground
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: true
        }

        TeamCrest {
          visible: !!(root.match && root.match.sport !== "f1")
          crestSize: Style.space(18)
          sport: root.match ? (root.match.sport || "football") : "football"
          teamId: root.match && root.match.away ? (root.match.away.id || "") : ""
          teamName: root.match && root.match.away ? (root.match.away.name || "") : ""
          abbr: root.match && root.match.away ? (root.match.away.abbr || "") : ""
          knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
        }

        Item { Layout.fillWidth: true }

        LiveClockPill {
          visible: !!(root.match && root.match.status === "live")
          clockText: root.match ? (root.match.liveTime || "LIVE") : "LIVE"
          compact: true
          reduceMotion: theme.reduceMotion
        }
      }

      // 2px match progress line at bottom edge
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 2
        radius: 1
        color: theme.mutedColor(Commons.Color.foreground, 0.14)
        Rectangle {
          width: Math.round(parent.width * Fmt.matchProgressRatio(root.match))
          height: parent.height
          radius: 1
          color: root.match && root.match.status === "live" ? theme.liveColor : Commons.Color.accent
        }
      }
    }
  }
}
