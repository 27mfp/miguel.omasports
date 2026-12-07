import QtQuick
import qs.Commons
import qs.Commons as Commons

// Local 1-second pulse/clock pill that runs ONLY while visible and live.
// Eliminates global 1s nowMs re-evaluation across the entire panel tree.
Rectangle {
  id: root

  property string clockText: "LIVE"
  property bool isLive: true
  property color pillColor: Commons.Color.urgent
  property bool compact: false
  property bool reduceMotion: false

  readonly property real dotSize: Style.space(5)
  readonly property bool pulseActive: visible && isLive && !reduceMotion && !(Style && Style.reduceMotion)

  implicitWidth: row.implicitWidth + Style.space(compact ? 10 : 12)
  implicitHeight: Math.max(Style.space(compact ? 17 : 19), row.implicitHeight + Style.space(4))
  radius: Math.min(height / 2, Math.max(4, Style.cornerRadius))
  color: Util.alpha(root.pillColor, 0.16)
  border.width: 1
  border.color: Util.alpha(root.pillColor, 0.45)

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(4)

    Rectangle {
      id: dot
      visible: root.isLive
      width: root.dotSize
      height: root.dotSize
      radius: width / 2
      color: root.pillColor
      anchors.verticalCenter: parent.verticalCenter

      SequentialAnimation on opacity {
        running: root.pulseActive
        loops: Animation.Infinite
        NumberAnimation { to: 0.28; duration: 650; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
      }
    }

    Text {
      text: root.clockText || "LIVE"
      color: root.pillColor
      font.family: Style.font.family
      font.pixelSize: root.compact ? Style.font.caption : Style.font.bodySmall
      font.bold: true
      font.features: ({ "tnum": 1 })
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
    }
  }
}
