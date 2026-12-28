import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import ".."

// MLB Broadcast Diamond & Win-Probability Stage (Shape.CurveRenderer):
// - 82x82 baseball diamond with 1st/2nd/3rd bases lit in accent when occupied
// - B-S-O pip rows (Balls, Strikes, Outs) + inning indicator
// - Pitcher vs Batter strip + last play summary
// - Win-Probability tug-of-war bar (from ESPN lastPlay.probability)
Item {
  id: root

  property var match: null
  property bool scoreHidden: false

  Theme { id: theme }

  readonly property var sit: (root.match && root.match.situation) ? root.match.situation : null
  readonly property bool onFirst: !!(sit && sit.onFirst)
  readonly property bool onSecond: !!(sit && sit.onSecond)
  readonly property bool onThird: !!(sit && sit.onThird)
  readonly property int balls: sit ? Math.min(4, Math.max(0, Number(sit.balls || 0))) : 0
  readonly property int strikes: sit ? Math.min(3, Math.max(0, Number(sit.strikes || 0))) : 0
  readonly property int outs: sit ? Math.min(3, Math.max(0, Number(sit.outs || 0))) : 0
  readonly property real homeWinProb: sit && sit.homeWinProb !== null && Number(sit.homeWinProb) >= 0 ? Number(sit.homeWinProb) : -1
  readonly property real awayWinProb: sit && sit.awayWinProb !== null && Number(sit.awayWinProb) >= 0 ? Number(sit.awayWinProb) : (homeWinProb >= 0 ? (100 - homeWinProb) : -1)

  // Away bats first, so its line can be one inning longer than the home one.
  readonly property int innings: {
    var lines = root.match && root.match.linescores
    return lines ? Math.max((lines.home || []).length, (lines.away || []).length) : 0
  }

  implicitHeight: col.implicitHeight
  height: implicitHeight

  ColumnLayout {
    id: col
    anchors.left: parent.left
    anchors.right: parent.right
    spacing: Style.space(8)

    RowLayout {
      visible: !!root.sit && !root.scoreHidden // bases and count only exist while the game is on
      Layout.fillWidth: true
      spacing: Style.space(12)

      // 82x82 Vector Baseball Diamond (Shape.CurveRenderer)
      Item {
        id: diamondBox
        Layout.preferredWidth: Style.space(82)
        Layout.preferredHeight: Style.space(82)

        Shape {
          anchors.fill: parent
          preferredRendererType: Shape.CurveRenderer

          // Basepath diamond outline
          ShapePath {
            strokeColor: theme.mutedColor(Commons.Color.foreground, 0.25)
            strokeWidth: 1.5
            fillColor: "transparent"
            PathMove { x: diamondBox.width * 0.50; y: diamondBox.height * 0.16 }
            PathLine { x: diamondBox.width * 0.84; y: diamondBox.height * 0.50 }
            PathLine { x: diamondBox.width * 0.50; y: diamondBox.height * 0.84 }
            PathLine { x: diamondBox.width * 0.16; y: diamondBox.height * 0.50 }
            PathLine { x: diamondBox.width * 0.50; y: diamondBox.height * 0.16 }
          }
        }

        // 2nd Base (top)
        Rectangle {
          width: Style.space(14); height: Style.space(14); rotation: 45; radius: 2
          x: Math.round(diamondBox.width * 0.50 - width / 2)
          y: Math.round(diamondBox.height * 0.16 - height / 2)
          color: root.onSecond ? Commons.Color.accent : theme.surfaceColor
          border.width: 1.5
          border.color: root.onSecond ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
        }
        // 1st Base (right)
        Rectangle {
          width: Style.space(14); height: Style.space(14); rotation: 45; radius: 2
          x: Math.round(diamondBox.width * 0.84 - width / 2)
          y: Math.round(diamondBox.height * 0.50 - height / 2)
          color: root.onFirst ? Commons.Color.accent : theme.surfaceColor
          border.width: 1.5
          border.color: root.onFirst ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
        }
        // 3rd Base (left)
        Rectangle {
          width: Style.space(14); height: Style.space(14); rotation: 45; radius: 2
          x: Math.round(diamondBox.width * 0.16 - width / 2)
          y: Math.round(diamondBox.height * 0.50 - height / 2)
          color: root.onThird ? Commons.Color.accent : theme.surfaceColor
          border.width: 1.5
          border.color: root.onThird ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.45)
        }
        // Home Plate (bottom)
        Rectangle {
          width: Style.space(9); height: Style.space(9); rotation: 45; radius: 1
          x: Math.round(diamondBox.width * 0.50 - width / 2)
          y: Math.round(diamondBox.height * 0.84 - height / 2)
          color: theme.mutedColor(Commons.Color.foreground, 0.42)
        }

        // Center Inning Label
        PlainText {
          anchors.centerIn: parent
          text: (root.match && root.match.liveTime) ? root.match.liveTime : "LIVE"
          color: Commons.Color.foreground
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
        }
      }

      // B-S-O Pips + Pitcher / Batter Matchup
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(5)

        // B / S / O pip grid
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(12)

          // Balls
          Row {
            spacing: Style.space(3)
            PlainText { text: "B"; color: theme.mutedText; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; width: Style.space(10) }
            Repeater {
              model: 4
              delegate: Rectangle {
                required property int index
                width: Style.space(7); height: Style.space(7); radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                color: index < root.balls ? theme.positiveColor : theme.mutedColor(Commons.Color.foreground, 0.16)
              }
            }
          }
          // Strikes
          Row {
            spacing: Style.space(3)
            PlainText { text: "S"; color: theme.mutedText; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; width: Style.space(10) }
            Repeater {
              model: 3
              delegate: Rectangle {
                required property int index
                width: Style.space(7); height: Style.space(7); radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                color: index < root.strikes ? theme.warningColor : theme.mutedColor(Commons.Color.foreground, 0.16)
              }
            }
          }
          // Outs
          Row {
            spacing: Style.space(3)
            PlainText { text: "O"; color: theme.mutedText; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; width: Style.space(10) }
            Repeater {
              model: 3
              delegate: Rectangle {
                required property int index
                width: Style.space(7); height: Style.space(7); radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                color: index < root.outs ? theme.negativeColor : theme.mutedColor(Commons.Color.foreground, 0.16)
              }
            }
          }
        }

        // Pitcher / Batter lines
        ColumnLayout {
          visible: !!(root.sit && (root.sit.pitcher || root.sit.batter))
          Layout.fillWidth: true; spacing: Style.space(2)
          PlainText {
            visible: !!(root.sit && root.sit.pitcher)
            Layout.fillWidth: true; elide: Text.ElideRight
            text: "P: " + (root.sit ? root.sit.pitcher : "") + (root.sit && root.sit.pitcherSummary ? "  " + root.sit.pitcherSummary : "")
            color: Commons.Color.foreground
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
          PlainText {
            visible: !!(root.sit && root.sit.batter)
            Layout.fillWidth: true; elide: Text.ElideRight
            text: "AB: " + (root.sit ? root.sit.batter : "") + (root.sit && root.sit.batterSummary ? "  " + root.sit.batterSummary : "")
            color: theme.mutedText
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
        }

        // Last play callout
        PlainText {
          visible: !!(root.sit && root.sit.lastPlayText) && !root.scoreHidden
          Layout.fillWidth: true; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.WordWrap
          text: root.sit ? root.sit.lastPlayText : ""
          color: theme.subtleText
          font.family: Style.font.family; font.pixelSize: Style.font.caption
        }
      }
    }

    // Inning Linescore Strip (compact tabular grid)
    Rectangle {
      visible: !root.scoreHidden && root.innings > 0
      Layout.fillWidth: true
      implicitHeight: lineGrid.implicitHeight + Style.space(8)
      radius: theme.subtleRadius(5)
      color: theme.surfaceColor

      ColumnLayout {
        id: lineGrid
        anchors.fill: parent; anchors.margins: Style.space(4); spacing: Style.space(2)
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(4)
          PlainText { text: "INN"; color: theme.subtleText; Layout.preferredWidth: Style.space(34); font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true }
          Repeater {
            model: root.innings
            delegate: PlainText {
              required property int index
              text: String(index + 1); color: theme.subtleText; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.features: theme.tnumFeatures
            }
          }
          PlainText { text: "R"; color: Commons.Color.accent; Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true }
        }
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(4)
          PlainText { text: (root.match && root.match.away ? (root.match.away.abbr || root.match.away.shortName) : "AWY"); color: Commons.Color.foreground; Layout.preferredWidth: Style.space(34); font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
          Repeater {
            model: root.innings
            delegate: PlainText {
              required property int index
              text: Fmt.lineScore(root.match, "away", index); color: theme.mutedText; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
            }
          }
          PlainText { text: String(root.match ? root.match.awayScore : 0); color: Commons.Color.foreground; Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures }
        }
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(4)
          PlainText { text: (root.match && root.match.home ? (root.match.home.abbr || root.match.home.shortName) : "HOM"); color: Commons.Color.foreground; Layout.preferredWidth: Style.space(34); font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
          Repeater {
            model: root.innings
            delegate: PlainText {
              required property int index
              text: Fmt.lineScore(root.match, "home", index); color: theme.mutedText; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
            }
          }
          PlainText { text: String(root.match ? root.match.homeScore : 0); color: Commons.Color.foreground; Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures }
        }
      }
    }

    // Win-Probability Tug-of-War Bar
    ColumnLayout {
      visible: !root.scoreHidden && root.homeWinProb >= 0
      Layout.fillWidth: true; spacing: Style.space(3)
      RowLayout {
        Layout.fillWidth: true
        PlainText {
          text: (root.match && root.match.home ? (root.match.home.abbr || root.match.home.shortName) : "HOME") + " " + Math.round(root.homeWinProb) + "%"
          color: Commons.Color.accent
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
        }
        PlainText {
          text: "WIN PROBABILITY"; color: theme.subtleText; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
          font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1)
        }
        PlainText {
          text: Math.round(root.awayWinProb) + "% " + (root.match && root.match.away ? (root.match.away.abbr || root.match.away.shortName) : "AWAY")
          color: theme.positiveColor
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
        }
      }
      Rectangle {
        Layout.fillWidth: true; Layout.preferredHeight: Style.space(5); radius: height / 2
        color: Util.alpha(theme.positiveColor, 0.55)
        Rectangle {
          width: Math.max(2, Math.round(parent.width * (Math.max(2, Math.min(98, root.homeWinProb)) / 100.0)))
          height: parent.height; radius: height / 2
          color: Commons.Color.accent
        }
      }
    }
  }
}
