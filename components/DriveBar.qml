import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import ".."

// NFL 100-Yard Broadcast Drive Strip (Shape.CurveRenderer):
// - End zones, 10-yd hash marks, ball marker at yardLine, amber 1st-down marker
// - Subtle Red Zone wash when isRedZone === true
// - Down & distance pill, home/away timeout pips, lastPlay & win probability
Item {
  id: root

  property var match: null
  property bool scoreHidden: false

  Theme { id: theme }

  readonly property var sit: (root.match && root.match.situation) ? root.match.situation : null
  readonly property int yardLine: sit ? Math.max(1, Math.min(99, Number(sit.yardLine))) : 50
  readonly property int distance: sit ? Math.max(1, Math.min(40, Number(sit.distance || 10))) : 10
  // yardLine counts from the home goal line: home drives right, away drives left.
  readonly property bool awayBall: !!(sit && root.match && root.match.away && sit.possessionTeamId && String(sit.possessionTeamId) === String(root.match.away.id))
  readonly property bool hasDown: !!(sit && Number(sit.down) > 0)
  readonly property bool isRedZone: !!(sit && sit.isRedZone)
  readonly property int homeTimeouts: sit ? Math.max(0, Math.min(3, Number(sit.homeTimeouts !== undefined ? sit.homeTimeouts : 3))) : 3
  readonly property int awayTimeouts: sit ? Math.max(0, Math.min(3, Number(sit.awayTimeouts !== undefined ? sit.awayTimeouts : 3))) : 3
  readonly property real homeWinProb: sit && sit.homeWinProb !== null && Number(sit.homeWinProb) >= 0 ? Number(sit.homeWinProb) : -1

  implicitHeight: col.implicitHeight
  height: implicitHeight

  ColumnLayout {
    id: col
    anchors.left: parent.left
    anchors.right: parent.right
    spacing: Style.space(7)

    // Down & Distance + Red Zone badge + Timeouts
    RowLayout {
      Layout.fillWidth: true; spacing: Style.space(8)

      Rectangle {
        visible: !!(root.sit && root.sit.downDistanceText)
        implicitHeight: Style.space(20)
        implicitWidth: ddLbl.implicitWidth + Style.space(12)
        radius: theme.subtleRadius(5)
        color: root.isRedZone ? Util.alpha(theme.negativeColor, 0.18) : Util.alpha(Commons.Color.accent, 0.16)
        border.width: 1
        border.color: root.isRedZone ? Util.alpha(theme.negativeColor, 0.6) : Util.alpha(Commons.Color.accent, 0.45)

        PlainText {
          id: ddLbl
          anchors.centerIn: parent
          text: (root.sit && root.sit.downDistanceText ? root.sit.downDistanceText : "") + (root.sit && root.sit.possessionText ? " · " + root.sit.possessionText : "")
          color: root.isRedZone ? theme.negativeColor : Commons.Color.accent
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
        }
      }

      Rectangle {
        visible: root.isRedZone
        implicitHeight: Style.space(20)
        implicitWidth: rzLbl.implicitWidth + Style.space(10)
        radius: theme.subtleRadius(5)
        color: theme.negativeColor
        PlainText {
          id: rzLbl
          anchors.centerIn: parent
          text: "RED ZONE"
          color: theme.onUrgent(theme.negativeColor)
          font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true
        }
      }

      Item { Layout.fillWidth: true }

      // Timeouts indicators (Home / Away)
      Row {
        spacing: Style.space(8)
        Row {
          spacing: Style.space(2)
          PlainText { text: "TO"; color: theme.subtleText; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1) }
          Repeater {
            model: 3
            delegate: Rectangle {
              required property int index
              width: Style.space(7); height: Style.space(4); radius: 1; anchors.verticalCenter: parent.verticalCenter
              color: index < root.homeTimeouts ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.16)
            }
          }
        }
        Row {
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)
          Repeater {
            model: 3
            delegate: Rectangle {
              required property int index
              width: Style.space(7); height: Style.space(4); radius: 1; anchors.verticalCenter: parent.verticalCenter
              color: index < root.awayTimeouts ? theme.positiveColor : theme.mutedColor(Commons.Color.foreground, 0.16)
            }
          }
        }
      }
    }

    // 100-Yard Field Strip (Shape.CurveRenderer)
    Rectangle {
      id: field
      Layout.fillWidth: true
      implicitHeight: Style.space(40)
      radius: theme.subtleRadius(6)
      color: theme.surfaceColor
      border.width: 1
      border.color: root.isRedZone ? Util.alpha(theme.negativeColor, 0.55) : theme.hairlineColor
      clip: true

      readonly property real ezW: Math.round(width * 0.08)
      readonly property real playW: Math.max(10, width - ezW * 2)

      // Left End Zone
      Rectangle {
        x: 0; y: 0; width: field.ezW; height: parent.height
        color: Util.alpha(Commons.Color.accent, 0.14)
        PlainText {
          anchors.centerIn: parent; rotation: -90
          text: root.match && root.match.home ? (root.match.home.abbr || "H") : "H"
          color: Commons.Color.accent; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true
        }
      }
      // Red Zone wash over the 20 yards being attacked, then the right end zone
      Rectangle {
        visible: root.isRedZone
        x: field.ezW + (root.awayBall ? 0 : field.playW * 0.80); y: 0
        width: field.playW * 0.20; height: parent.height
        color: Util.alpha(theme.negativeColor, 0.14)
      }
      Rectangle {
        x: parent.width - field.ezW; y: 0; width: field.ezW; height: parent.height
        color: Util.alpha(theme.positiveColor, 0.14)
        PlainText {
          anchors.centerIn: parent; rotation: 90
          text: root.match && root.match.away ? (root.match.away.abbr || "A") : "A"
          color: theme.positiveColor; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true
        }
      }

      // 10-yard lines
      Repeater {
        model: 9
        delegate: Rectangle {
          required property int index
          x: Math.round(field.ezW + field.playW * ((index + 1) / 10.0))
          y: 0; width: 1; height: parent.height
          color: theme.mutedColor(Commons.Color.foreground, index === 4 ? 0.28 : 0.12)
        }
      }

      // Yard labels (20, 50, 20)
      PlainText { x: Math.round(field.ezW + field.playW * 0.20 - width / 2); anchors.bottom: parent.bottom; anchors.bottomMargin: 2; text: "20"; color: theme.subtleText; font.family: Style.font.family; font.pixelSize: 8; font.features: theme.tnumFeatures }
      PlainText { x: Math.round(field.ezW + field.playW * 0.50 - width / 2); anchors.bottom: parent.bottom; anchors.bottomMargin: 2; text: "50"; color: theme.subtleText; font.family: Style.font.family; font.pixelSize: 8; font.features: theme.tnumFeatures }
      PlainText { x: Math.round(field.ezW + field.playW * 0.80 - width / 2); anchors.bottom: parent.bottom; anchors.bottomMargin: 2; text: "20"; color: theme.subtleText; font.family: Style.font.family; font.pixelSize: 8; font.features: theme.tnumFeatures }

      // 1st-down amber line
      Rectangle {
        visible: root.hasDown
        readonly property real firstDownYds: Math.max(0, Math.min(100, root.yardLine + (root.awayBall ? -root.distance : root.distance)))
        x: Math.round(field.ezW + field.playW * (firstDownYds / 100.0))
        y: 0; width: 2; height: parent.height
        color: theme.warningColor
      }

      // Line of scrimmage + ball marker
      Rectangle {
        id: scrimmage
        x: Math.round(field.ezW + field.playW * (root.yardLine / 100.0))
        y: 0; width: 2; height: parent.height
        color: Commons.Color.accent
      }
      Rectangle {
        width: Style.space(10); height: Style.space(6); radius: height / 2
        x: scrimmage.x - width / 2
        y: Math.round(parent.height * 0.42 - height / 2)
        color: root.isRedZone ? theme.negativeColor : Commons.Color.accent
        border.width: 1; border.color: Commons.Color.background
      }
    }

    // Last play + Win-Prob row
    RowLayout {
      visible: !root.scoreHidden && (!!(root.sit && root.sit.lastPlayText) || root.homeWinProb >= 0)
      Layout.fillWidth: true; spacing: Style.space(8)
      PlainText {
        visible: !!(root.sit && root.sit.lastPlayText)
        Layout.fillWidth: true; elide: Text.ElideRight
        text: root.sit ? root.sit.lastPlayText : ""
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.caption
      }
      PlainText {
        visible: root.homeWinProb >= 0
        text: "WP " + (root.match && root.match.home && root.match.home.abbr ? root.match.home.abbr + " " : "") + Math.round(root.homeWinProb) + "%"
        color: Commons.Color.accent
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
      }
    }
  }
}
