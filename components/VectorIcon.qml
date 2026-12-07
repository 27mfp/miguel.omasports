import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import "../assets/SportsAtlas.js" as Atlas

// Crisp monochrome vector icon rendered on the GPU via Shape.CurveRenderer.
// Scales cleanly across 1x / 1.25x / 1.5x / 2x with zero emoji font drift.
Item {
  id: root

  property string name: "football"
  property real iconSize: Style.space(14)
  property color color: Commons.Color.foreground
  property real strokeWidth: 1.9

  implicitWidth: Math.round(iconSize)
  implicitHeight: Math.round(iconSize)
  width: implicitWidth
  height: implicitHeight

  readonly property var def: Atlas.ICONS[root.name] || Atlas.ICONS.football
  readonly property real scaleFactor: Math.min(width, height) / 24.0

  Shape {
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer
    asynchronous: false

    transform: Scale {
      xScale: root.scaleFactor
      yScale: root.scaleFactor
    }

    ShapePath {
      strokeColor: "transparent"
      strokeWidth: 0
      fillColor: (root.def && root.def.fill) ? root.color : "transparent"
      PathSvg { path: (root.def && root.def.fill) ? root.def.fill : "" }
    }

    ShapePath {
      strokeColor: (root.def && root.def.stroke) ? root.color : "transparent"
      strokeWidth: root.strokeWidth
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: (root.def && root.def.stroke) ? root.def.stroke : "" }
    }
  }
}
