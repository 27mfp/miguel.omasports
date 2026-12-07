import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../SportsModel.js" as Model
import "../stores/Formatters.js" as Fmt
import ".."

// Flat hairline-separated broadcast match row (NO nested card boxes!).
// 3px left status rail + Heraldic Shield/cached PNG TeamCrest + tabular score/clock
// + local LiveClockPill + lazy expandable inline details.
Item {
  id: root

  property var service: null
  property var match: null
  property bool focused: false
  property bool expanded: false
  property bool showSportBadge: false

  signal toggleExpand()

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property string sport: root.match ? String(root.match.sport || "football") : "football"
  readonly property bool isLive: !!(root.match && root.match.status === "live")
  readonly property bool isFinished: !!(root.match && root.match.status === "finished")
  readonly property bool isFollowed: !!(root.service && root.match && Fmt.isFollowedInState(root.match, root.service.savedState))
  readonly property bool scoreHidden: !!(root.service && root.match && root.service.isMatchScoreHidden(root.match))
  readonly property string matchId: root.match ? String(root.match.id || "") : ""

  implicitHeight: rowCol.implicitHeight
  height: implicitHeight

  Rectangle {
    anchors.fill: parent
    color: root.focused
      ? Util.alpha(Commons.Color.accent, 0.10)
      : (rowMouse.containsMouse ? theme.surfaceColor : "transparent")
    radius: theme.subtleRadius(5)
  }

  // 3px left status / followed accent rail
  Rectangle {
    x: 0; y: Style.space(5)
    width: 3
    height: Math.max(Style.space(20), mainRow.implicitHeight - Style.space(4))
    radius: 1.5
    color: root.isLive
      ? theme.liveColor
      : (root.isFollowed ? Commons.Color.accent : "transparent")
  }

  ColumnLayout {
    id: rowCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.leftMargin: Style.space(8)
    anchors.rightMargin: Style.space(6)
    spacing: 0

    RowLayout {
      id: mainRow
      Layout.fillWidth: true
      Layout.topMargin: Style.space(6)
      Layout.bottomMargin: Style.space(6)
      spacing: Style.space(8)

      // Time / Live status column (fixed tabular width)
      ColumnLayout {
        Layout.preferredWidth: Style.space(58)
        Layout.maximumWidth: Style.space(58)
        Layout.alignment: Qt.AlignVCenter
        spacing: Style.space(2)

        LiveClockPill {
          visible: root.isLive
          clockText: root.match ? (root.match.liveTime || "LIVE") : "LIVE"
          compact: true
          reduceMotion: theme.reduceMotion
        }

        PlainText {
          visible: !root.isLive
          Layout.fillWidth: true
          text: root.isFinished
            ? (root.sport === "f1" ? (root.match && root.match.round ? root.match.round.replace("Round ", "R") : "FT") : (root.match && root.match.statusReason ? root.match.statusReason : "FT"))
            : Model.formatKickoff(root.match ? root.match.time : "")
          color: root.isFinished ? theme.subtleText : Commons.Color.foreground
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: !root.isFinished; font.features: theme.tnumFeatures
          elide: Text.ElideRight
          maximumLineCount: 1
        }

        Row {
          visible: root.showSportBadge
          spacing: Style.space(3)
          VectorIcon { name: root.sport; iconSize: Style.space(10); color: theme.subtleText; anchors.verticalCenter: parent.verticalCenter }
          PlainText { text: Fmt.sportLabel(root.sport); color: theme.subtleText; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
        }
      }

      // Teams / F1 GP stacked 2-line column
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(3)

        // Home team (or F1 Race Name)
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(6)
          FlagBadge {
            visible: root.sport === "f1"
            flag: root.match ? (root.match.countryFlag || "") : ""
            flagWidth: Style.space(18)
          }
          TeamCrest {
            visible: root.sport !== "f1"
            crestSize: Style.space(18)
            sport: root.sport
            teamId: root.match && root.match.home ? (root.match.home.id || "") : ""
            teamName: root.match && root.match.home ? (root.match.home.name || "") : ""
            abbr: root.match && root.match.home ? (root.match.home.abbr || "") : ""
            knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
          }
          PlainText {
            text: root.match && root.match.home ? (root.match.home.shortName || root.match.home.name) : ""
            color: Commons.Color.foreground
            Layout.fillWidth: true; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
            font.bold: root.isFollowed || (!root.scoreHidden && root.isFinished && root.match && root.match.homeScore > root.match.awayScore)
          }
          // Miniature 16x16 rotated 3-base MLB diamond strictly matching DiamondWidget (top=2nd, right=1st, left=3rd)
          Item {
            visible: root.sport === "mlb" && root.isLive && !!(root.match && root.match.situation)
            Layout.preferredWidth: Style.space(18)
            Layout.preferredHeight: Style.space(16)
            Layout.alignment: Qt.AlignVCenter
            readonly property var sit: (root.match && root.match.situation) ? root.match.situation : null
            // 2nd Base (top)
            Rectangle {
              width: Style.space(5); height: Style.space(5); rotation: 45; radius: 1
              x: Math.round(parent.width * 0.50 - width / 2); y: Math.round(parent.height * 0.22 - height / 2)
              color: (parent.sit && parent.sit.onSecond) ? Commons.Color.accent : "transparent"
              border.width: 1; border.color: (parent.sit && parent.sit.onSecond) ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
            }
            // 1st Base (right)
            Rectangle {
              width: Style.space(5); height: Style.space(5); rotation: 45; radius: 1
              x: Math.round(parent.width * 0.78 - width / 2); y: Math.round(parent.height * 0.62 - height / 2)
              color: (parent.sit && parent.sit.onFirst) ? Commons.Color.accent : "transparent"
              border.width: 1; border.color: (parent.sit && parent.sit.onFirst) ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
            }
            // 3rd Base (left)
            Rectangle {
              width: Style.space(5); height: Style.space(5); rotation: 45; radius: 1
              x: Math.round(parent.width * 0.22 - width / 2); y: Math.round(parent.height * 0.62 - height / 2)
              color: (parent.sit && parent.sit.onThird) ? Commons.Color.accent : "transparent"
              border.width: 1; border.color: (parent.sit && parent.sit.onThird) ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
            }
          }
          PlainText {
            visible: root.sport !== "f1" && (root.isLive || root.isFinished)
            text: root.scoreHidden ? "•" : String(root.match ? root.match.homeScore : "")
            color: root.scoreHidden ? theme.subtleText : Commons.Color.foreground
            Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight
            font.family: Style.font.family; font.pixelSize: Style.font.body; font.bold: true; font.features: theme.tnumFeatures
          }
        }

        // Away team (or F1 Circuit + Winner)
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(6)
          TeamCrest {
            visible: root.sport !== "f1"
            crestSize: Style.space(18)
            sport: root.sport
            teamId: root.match && root.match.away ? (root.match.away.id || "") : ""
            teamName: root.match && root.match.away ? (root.match.away.name || "") : ""
            abbr: root.match && root.match.away ? (root.match.away.abbr || "") : ""
            knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
          }
          PlainText {
            text: root.sport === "f1"
              ? (root.match ? ((root.match.circuitName || "") + (root.match.winner && !root.scoreHidden ? " · P1 " + root.match.winner.code : "")) : "")
              : (root.match && root.match.away ? (root.match.away.shortName || root.match.away.name) : "")
            color: root.sport === "f1" ? theme.mutedText : Commons.Color.foreground
            Layout.fillWidth: true; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: root.sport === "f1" ? Style.font.caption : Style.font.bodySmall
            font.bold: root.sport !== "f1" && !root.scoreHidden && root.isFinished && root.match && root.match.awayScore > root.match.homeScore
          }
          PlainText {
            visible: root.sport !== "f1" && (root.isLive || root.isFinished)
            text: root.scoreHidden ? "•" : String(root.match ? root.match.awayScore : "")
            color: root.scoreHidden ? theme.subtleText : Commons.Color.foreground
            Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight
            font.family: Style.font.family; font.pixelSize: Style.font.body; font.bold: true; font.features: theme.tnumFeatures
          }
        }
      }

      // Reveal score pill OR subtle chevron
      Rectangle {
        visible: root.scoreHidden
        implicitHeight: Style.space(20); implicitWidth: revTxt.implicitWidth + Style.space(10)
        radius: 4; color: theme.elevatedColor
        PlainText { id: revTxt; anchors.centerIn: parent; text: "Show"; color: Commons.Color.accent; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.toggleRevealScore(root.match.id) }
      }

      VectorIcon {
        visible: !root.scoreHidden
        name: root.expanded ? "chevronDown" : "chevronRight"
        iconSize: Style.space(11)
        color: theme.subtleText
      }
    }

    // Lazy expandable detail strip (only loaded when user clicks/presses Enter!)
    Loader {
      visible: root.expanded
      active: root.expanded
      Layout.fillWidth: true
      Layout.bottomMargin: Style.space(8)
      sourceComponent: Component {
        ColumnLayout {
          spacing: Style.space(6)
          Loader {
            visible: root.sport === "football"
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
              }
            }
          }
          RowLayout {
            Layout.fillWidth: true; spacing: Style.space(8)
            PlainText {
              text: root.match ? ((root.match.leagueName || "") + (root.match.venue ? " · " + root.match.venue : "")) : ""
              color: theme.subtleText; Layout.fillWidth: true; elide: Text.ElideRight
              font.family: Style.font.family; font.pixelSize: Style.font.caption
            }
            Rectangle {
              implicitHeight: Style.space(20); implicitWidth: icsL.implicitWidth + Style.space(10)
              radius: 4; color: theme.elevatedColor
              PlainText { id: icsL; anchors.centerIn: parent; text: ".ics"; color: Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1) }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.exportMatchIcs(root.match) }
            }
            Rectangle {
              implicitHeight: Style.space(20); implicitWidth: openL.implicitWidth + Style.space(10)
              radius: 4; color: theme.elevatedColor
              PlainText { id: openL; anchors.centerIn: parent; text: "Open"; color: Commons.Color.accent; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service && root.match) root.service.openMatchExternal(root.match) }
            }
          }
        }
      }
    }

    // Single subtle hairline divider
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 1
      color: theme.hairlineColor
    }
  }

  MouseArea {
    id: rowMouse
    anchors.fill: parent
    z: -1
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: {
      root.toggleExpand()
      if (!root.expanded && root.service && root.match && root.sport === "football" && root.match.pageUrl) {
        root.service.fetchMatchDetail(root.match.id, root.match.pageUrl, false)
      }
    }
  }
}
