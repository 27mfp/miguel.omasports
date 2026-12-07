import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import "assets/FlagPaths.js" as FlagPaths

// OS-independent 4:3 geometric vector flag badge rendered via Shape.CurveRenderer.
// Zero emoji font dependency, zero network calls, crisp at every HiDPI scale.
Item {
  id: root

  property string flag: ""
  property real flagWidth: Style.space(20)
  property real flagHeight: Math.round(flagWidth * 0.72)
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent

  Theme { id: theme }

  implicitWidth: Math.round(flagWidth)
  implicitHeight: Math.round(flagHeight)
  width: implicitWidth
  height: implicitHeight

  readonly property string isoCode: FlagPaths.isoFromFlag(root.flag)
  readonly property var def: FlagPaths.flagDef(root.flag)

  Rectangle {
    anchors.fill: parent
    radius: Math.max(2, Math.round(root.height * 0.16))
    color: root.def ? root.def.bg : Util.alpha(root.accent, 0.16)
    border.width: 1
    border.color: root.def
      ? theme.mutedColor(root.foreground, 0.22)
      : Util.alpha(root.accent, 0.4)
    clip: true

    // Horizontal bands
    Repeater {
      model: (root.def && root.def.bands) ? root.def.bands : []
      delegate: Rectangle {
        required property var modelData
        x: 0
        y: Math.round((modelData.y / 18.0) * parent.height)
        width: parent.width
        height: Math.max(1, Math.round((modelData.h / 18.0) * parent.height) + 1)
        color: modelData.c
      }
    }

    // Vertical bands
    Repeater {
      model: (root.def && root.def.vbands) ? root.def.vbands : []
      delegate: Rectangle {
        required property var modelData
        x: Math.round((modelData.x / 24.0) * parent.width)
        y: 0
        width: Math.max(1, Math.round((modelData.w / 24.0) * parent.width) + 1)
        height: parent.height
        color: modelData.c
      }
    }

    // Nordic cross
    Item {
      visible: !!(root.def && root.def.cross)
      anchors.fill: parent
      Rectangle {
        visible: !!(root.def && root.def.cross)
        x: root.def && root.def.cross ? Math.round((root.def.cross.x / 24.0) * parent.width) : 0
        y: 0
        width: root.def && root.def.cross ? Math.max(2, Math.round((root.def.cross.w / 24.0) * parent.width)) : 0
        height: parent.height
        color: root.def && root.def.cross ? root.def.cross.c : "transparent"
      }
      Rectangle {
        visible: !!(root.def && root.def.cross)
        x: 0
        y: root.def && root.def.cross ? Math.round((root.def.cross.y / 18.0) * parent.height) : 0
        width: parent.width
        height: root.def && root.def.cross ? Math.max(2, Math.round((root.def.cross.h / 18.0) * parent.height)) : 0
        color: root.def && root.def.cross ? root.def.cross.c : "transparent"
      }
    }

    // Swiss plus
    Item {
      visible: !!(root.def && root.def.plus)
      anchors.fill: parent
      Rectangle {
        anchors.centerIn: parent
        width: Math.round(parent.width * 0.44)
        height: Math.max(2, Math.round(parent.height * 0.18))
        color: root.def && root.def.plus ? root.def.plus.c : "transparent"
      }
      Rectangle {
        anchors.centerIn: parent
        width: Math.max(2, Math.round(parent.height * 0.18))
        height: Math.round(parent.height * 0.56)
        color: root.def && root.def.plus ? root.def.plus.c : "transparent"
      }
    }

    // Union Jack crisp geometric rendering
    Item {
      id: unionBox
      visible: !!(root.def && root.def.union)
      anchors.fill: parent
      Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          strokeColor: "#FFFFFF"
          strokeWidth: Math.max(2.2, unionBox.height * 0.22)
          fillColor: "transparent"
          PathMove { x: 0; y: 0 }
          PathLine { x: unionBox.width; y: unionBox.height }
          PathMove { x: unionBox.width; y: 0 }
          PathLine { x: 0; y: unionBox.height }
        }
      }
      Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 0; width: Math.max(4, Math.round(parent.width * 0.24)); height: parent.height; color: "#FFFFFF" }
      Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 0; width: parent.width; height: Math.max(4, Math.round(parent.height * 0.30)); color: "#FFFFFF" }
      Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 0; width: Math.max(2, Math.round(parent.width * 0.14)); height: parent.height; color: "#C8102E" }
      Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 0; width: parent.width; height: Math.max(2, Math.round(parent.height * 0.18)); color: "#C8102E" }
    }

    // Brazil diamond
    Shape {
      visible: !!(root.def && root.def.diamond)
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        strokeColor: "transparent"
        fillColor: root.def && root.def.diamond ? root.def.diamond.c : "transparent"
        PathMove { x: parent.width * 0.5; y: parent.height * 0.14 }
        PathLine { x: parent.width * 0.86; y: parent.height * 0.5 }
        PathLine { x: parent.width * 0.5; y: parent.height * 0.86 }
        PathLine { x: parent.width * 0.14; y: parent.height * 0.5 }
        PathLine { x: parent.width * 0.5; y: parent.height * 0.14 }
      }
    }

    // Mini Union Jack canton for AU / NZ flags (top-left 11x9)
    Item {
      id: unionCantonBox
      visible: !!(root.def && root.def.unionCanton)
      x: 0; y: 0
      width: Math.round((11.5 / 24.0) * parent.width)
      height: Math.round((9.5 / 18.0) * parent.height)
      clip: true
      Rectangle { anchors.fill: parent; color: "#012169" }
      Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          strokeColor: "#FFFFFF"
          strokeWidth: Math.max(1.5, unionCantonBox.height * 0.22)
          fillColor: "transparent"
          PathMove { x: 0; y: 0 }
          PathLine { x: unionCantonBox.width; y: unionCantonBox.height }
          PathMove { x: unionCantonBox.width; y: 0 }
          PathLine { x: 0; y: unionCantonBox.height }
        }
      }
      Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 0; width: Math.max(2, Math.round(parent.width * 0.26)); height: parent.height; color: "#FFFFFF" }
      Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 0; width: parent.width; height: Math.max(2, Math.round(parent.height * 0.30)); color: "#FFFFFF" }
      Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 0; width: Math.max(1, Math.round(parent.width * 0.14)); height: parent.height; color: "#C8102E" }
      Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 0; width: parent.width; height: Math.max(1, Math.round(parent.height * 0.18)); color: "#C8102E" }
    }

    // Southern Cross star dots (AU / NZ)
    Repeater {
      model: (root.def && root.def.stars) ? root.def.stars : []
      delegate: Rectangle {
        required property var modelData
        readonly property real rPx: Math.max(1.2, (modelData.r / 18.0) * parent.height)
        x: Math.round((modelData.cx / 24.0) * parent.width - rPx)
        y: Math.round((modelData.cy / 18.0) * parent.height - rPx)
        width: Math.max(2, Math.round(rPx * 2))
        height: width
        radius: width / 2
        color: modelData.c
        border.width: modelData.rim ? 1 : 0
        border.color: modelData.rim || "transparent"
      }
    }

    // Canton
    Rectangle {
      visible: !!(root.def && root.def.canton)
      x: 0; y: 0
      width: root.def && root.def.canton ? Math.round((root.def.canton.w / 24.0) * parent.width) : 0
      height: root.def && root.def.canton ? Math.round((root.def.canton.h / 18.0) * parent.height) : 0
      color: root.def && root.def.canton ? root.def.canton.c : "transparent"
    }

    // Circle / sun / emblem
    Rectangle {
      visible: !!(root.def && root.def.circle)
      readonly property real rPx: root.def && root.def.circle ? Math.max(2, Math.round((root.def.circle.r / 18.0) * parent.height)) : 0
      x: root.def && root.def.circle ? Math.round((root.def.circle.cx / 24.0) * parent.width - rPx) : 0
      y: root.def && root.def.circle ? Math.round((root.def.circle.cy / 18.0) * parent.height - rPx) : 0
      width: rPx * 2
      height: rPx * 2
      radius: rPx
      color: root.def && root.def.circle ? root.def.circle.c : "transparent"
    }

    // Fallback ISO-2 pill when unlisted
    PlainText {
      visible: !root.def
      anchors.centerIn: parent
      width: Math.max(0, parent.width - 2)
      text: root.isoCode !== "" ? root.isoCode.toUpperCase() : "GP"
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Math.max(7, Math.round(root.height * 0.58))
      font.bold: true
      fontSizeMode: Text.Fit
      minimumPixelSize: 6
      horizontalAlignment: Text.AlignHCenter
      maximumLineCount: 1
    }
  }
}
