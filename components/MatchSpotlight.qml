import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../SportsModel.js" as Model
import "../stores/Formatters.js" as Fmt
import ".."

// Broadcast Hero Stage (Deduplicated — suppressed from the match list directly below!).
// Lazily renders the sport-native GPU visualization for the featured match:
//   - Football -> PitchStage (90' ribbon + VAR + Momentum & xG Shotmap + Lineup)
//   - MLB      -> DiamondWidget (82x82 bases + B-S-O + Linescore + Win-Prob)
//   - NFL      -> DriveBar (100-yd field + Red Zone wash + Timeouts + Win-Prob)
//   - F1       -> CircuitMap (Vector track + live P1-P22 tower + Sessions + Stints)
//   - NBA/NHL  -> Quarter/Period Linescores + Top Game Leaders
Rectangle {
  id: root

  property var service: null
  property var match: null
  property bool expanded: false
  property bool twoColumn: true

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property string sport: root.match ? String(root.match.sport || "football") : "football"
  readonly property bool isLive: !!(root.match && root.match.status === "live")
  readonly property bool isFinished: !!(root.match && root.match.status === "finished")
  readonly property bool scoreHidden: !!(root.service && root.match && root.service.isMatchScoreHidden(root.match))
  readonly property string matchId: root.match ? String(root.match.id || "") : ""
  readonly property string broadcast: {
    if (!root.match) return ""
    if (root.match.broadcast) return String(root.match.broadcast)
    return (root.service && root.service.matchBroadcasts && root.service.matchBroadcasts[matchId]) || ""
  }

  visible: !!root.match
  implicitHeight: stageCol.implicitHeight + Style.space(18)
  radius: theme.subtleRadius(8)
  color: theme.surfaceColor
  border.width: 1
  border.color: root.isLive ? Util.alpha(theme.liveColor, 0.45) : theme.hairlineColor

  ColumnLayout {
    id: stageCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Style.space(10)
    spacing: Style.space(8)

    // Top metadata line: sport icon · league · broadcast pill · quick actions
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(6)

      VectorIcon { name: root.sport; iconSize: Style.space(12); color: Commons.Color.accent }

      PlainText {
        text: root.match ? ((root.match.leagueName || Fmt.sportLabel(root.sport)) + (root.match.round ? " · " + root.match.round : "")) : ""
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
        Layout.fillWidth: true; elide: Text.ElideRight
      }

      // Broadcast badge
      Rectangle {
        visible: root.broadcast !== ""
        implicitHeight: Style.space(18); implicitWidth: bcRow.implicitWidth + Style.space(10)
        radius: 4; color: theme.elevatedColor
        Row {
          id: bcRow; anchors.centerIn: parent; spacing: Style.space(4)
          VectorIcon { name: "broadcast"; iconSize: Style.space(10); color: Commons.Color.accent; anchors.verticalCenter: parent.verticalCenter }
          PlainText { text: root.broadcast; color: Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true; anchors.verticalCenter: parent.verticalCenter }
        }
      }

      // Pin to HUD
      Rectangle {
        Layout.preferredWidth: Style.space(20); Layout.preferredHeight: Style.space(20); radius: 4; color: theme.elevatedColor
        VectorIcon { anchors.centerIn: parent; name: "hud"; iconSize: Style.space(11); color: theme.mutedText }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.pinMatchToHud(root.match.id) }
      }

      // Export .ics
      Rectangle {
        Layout.preferredWidth: Style.space(20); Layout.preferredHeight: Style.space(20); radius: 4; color: theme.elevatedColor
        VectorIcon { anchors.centerIn: parent; name: "calendar"; iconSize: Style.space(11); color: theme.mutedText }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.exportMatchIcs(root.match) }
      }

      // Open external link
      Rectangle {
        Layout.preferredWidth: Style.space(20); Layout.preferredHeight: Style.space(20); radius: 4; color: theme.elevatedColor
        VectorIcon { anchors.centerIn: parent; name: "external"; iconSize: Style.space(11); color: theme.mutedText }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.openMatchExternal(root.match) }
      }
    }

    // Main Scoreboard Row (for non-F1 sports; F1 uses CircuitMap directly below)
    RowLayout {
      visible: root.sport !== "f1"
      Layout.fillWidth: true
      spacing: Style.space(10)

      // Home side
      RowLayout {
        Layout.fillWidth: true; Layout.preferredWidth: 2; spacing: Style.space(8)
        TeamCrest {
          crestSize: Style.space(32)
          sport: root.sport
          teamId: root.match && root.match.home ? (root.match.home.id || "") : ""
          teamName: root.match && root.match.home ? (root.match.home.name || "") : ""
          abbr: root.match && root.match.home ? (root.match.home.abbr || "") : ""
          knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
        }
        ColumnLayout {
          Layout.fillWidth: true; spacing: 1
          PlainText {
            text: root.match && root.match.home ? (root.match.home.shortName || root.match.home.name) : ""
            color: Commons.Color.foreground; Layout.fillWidth: true; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true
          }
          PlainText {
            visible: !!(root.match && root.match.home && root.match.home.record)
            text: root.match && root.match.home ? (root.match.home.record || "") : ""
            color: theme.subtleText
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
        }
      }

      // Center Score / Clock column
      ColumnLayout {
        Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
        spacing: Style.space(3)

        Rectangle {
          Layout.alignment: Qt.AlignHCenter
          implicitHeight: scoreTxt.implicitHeight + Style.space(6)
          implicitWidth: scoreTxt.implicitWidth + Style.space(16)
          radius: theme.subtleRadius(6)
          color: root.scoreHidden ? theme.elevatedColor : "transparent"

          PlainText {
            id: scoreTxt
            anchors.centerIn: parent
            text: root.scoreHidden
              ? "Reveal"
              : (root.match && root.match.scoreText ? root.match.scoreText : Model.formatKickoff(root.match ? root.match.time : ""))
            color: root.scoreHidden ? Commons.Color.accent : Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: root.scoreHidden ? Style.font.caption : (root.match && root.match.scoreText ? Style.font.display : Style.font.subtitle)
            font.bold: true
            font.features: theme.tnumFeatures
          }
          MouseArea {
            anchors.fill: parent
            enabled: root.scoreHidden || (root.service && root.service.antiSpoiler)
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (root.service && root.match) root.service.toggleRevealScore(root.match.id)
          }
        }

        LiveClockPill {
          visible: root.isLive
          Layout.alignment: Qt.AlignHCenter
          clockText: root.match ? (root.match.liveTime || "LIVE") : "LIVE"
          reduceMotion: theme.reduceMotion
        }

        PlainText {
          visible: !root.isLive
          Layout.alignment: Qt.AlignHCenter
          text: root.match ? (root.match.statusReason || Model.formatMatchDate(root.match.time)) : ""
          color: theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
      }

      // Away side
      RowLayout {
        Layout.fillWidth: true; Layout.preferredWidth: 2; spacing: Style.space(8)
        ColumnLayout {
          Layout.fillWidth: true; spacing: 1
          PlainText {
            text: root.match && root.match.away ? (root.match.away.shortName || root.match.away.name) : ""
            color: Commons.Color.foreground; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true
          }
          PlainText {
            visible: !!(root.match && root.match.away && root.match.away.record)
            text: root.match && root.match.away ? (root.match.away.record || "") : ""
            color: theme.subtleText; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
        }
        TeamCrest {
          crestSize: Style.space(32)
          sport: root.sport
          teamId: root.match && root.match.away ? (root.match.away.id || "") : ""
          teamName: root.match && root.match.away ? (root.match.away.name || "") : ""
          abbr: root.match && root.match.away ? (root.match.away.abbr || "") : ""
          knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
        }
      }
    }

    // ---- Sport-Native GPU Stage (Lazy-loaded ONLY for matching sport!) ----
    Loader {
      visible: root.sport === "football" && (root.isLive || root.isFinished || root.expanded)
      active: visible
      Layout.fillWidth: true
      sourceComponent: Component {
        PitchStage {
          match: root.match
          details: root.service ? root.service.matchDetails[root.matchId] : null
          events: root.service ? root.service.matchEvents[root.matchId] : null
          stats: root.service ? root.service.matchStats[root.matchId] : null
          momentum: (root.service && root.service.matchMomentum[root.matchId]) || []
          shotmap: (root.service && root.service.matchShotmap[root.matchId]) || []
          lineup: root.service ? root.service.matchLineup[root.matchId] : null
          scoreHidden: root.scoreHidden
          activeSubTab: root.service ? root.service.activePitchSubTab : "overview"
          onActiveSubTabChanged: if (root.service) root.service.activePitchSubTab = activeSubTab
        }
      }
    }

    Loader {
      visible: root.sport === "mlb" && (root.isLive || root.isFinished)
      active: visible
      Layout.fillWidth: true
      sourceComponent: Component {
        DiamondWidget {
          match: root.match
          scoreHidden: root.scoreHidden
        }
      }
    }

    Loader {
      visible: root.sport === "nfl" && (root.isLive || root.isFinished)
      active: visible
      Layout.fillWidth: true
      sourceComponent: Component {
        DriveBar {
          match: root.match
          scoreHidden: root.scoreHidden
        }
      }
    }

    Loader {
      visible: root.sport === "f1"
      active: visible
      Layout.fillWidth: true
      sourceComponent: Component {
        CircuitMap {
          race: root.match
          f1Live: root.service ? root.service.f1Live : null
          f1Stints: root.service ? root.service.f1Stints : []
          favoriteIds: root.service ? root.service.selectedTeamIds : []
          scoreHidden: root.scoreHidden
          activeSubTab: root.service ? root.service.activeF1SubTab : "tower"
          onActiveSubTabChanged: if (root.service) root.service.activeF1SubTab = activeSubTab
        }
      }
    }

    // NBA / NHL Quarter/Period Linescores + Top Leaders
    ColumnLayout {
      visible: (root.sport === "nba" || root.sport === "nhl") && !root.scoreHidden && (root.isLive || root.isFinished)
      Layout.fillWidth: true
      spacing: Style.space(5)

      RowLayout {
        visible: !!(root.match && root.match.linescores && root.match.linescores.home && root.match.linescores.home.length > 0)
        Layout.fillWidth: true; spacing: Style.space(6)
        PlainText {
          text: root.sport === "nba" ? "QUARTERS" : "PERIODS"
          color: theme.subtleText; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true
        }
        Repeater {
          model: (root.match && root.match.linescores && root.match.linescores.home) ? root.match.linescores.home.length : 0
          delegate: Rectangle {
            required property int index
            implicitHeight: Style.space(20); implicitWidth: qTxt.implicitWidth + Style.space(10)
            radius: 4; color: theme.elevatedColor
            PlainText {
              id: qTxt; anchors.centerIn: parent
              text: (root.sport === "nba" ? "Q" : "P") + (index + 1) + " " + root.match.linescores.home[index] + "-" + root.match.linescores.away[index]
              color: Commons.Color.foreground
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
            }
          }
        }
        Item { Layout.fillWidth: true }
      }

      RowLayout {
        visible: !!(root.service && root.service.matchLeaders[root.matchId] && root.service.matchLeaders[root.matchId].length > 0)
        Layout.fillWidth: true; spacing: Style.space(8)
        Repeater {
          model: (root.service && root.service.matchLeaders[root.matchId]) ? root.service.matchLeaders[root.matchId].slice(0, 3) : []
          delegate: PlainText {
            required property var modelData
            text: modelData.category + " " + modelData.player + " (" + modelData.displayValue + ")"
            color: theme.mutedText
            Layout.fillWidth: true; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
        }
      }
    }
  }
}
