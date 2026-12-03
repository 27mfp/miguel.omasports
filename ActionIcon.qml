import QtQuick
import qs.Commons
import qs.Commons as Commons

// Vector action icons drawn on a shared 16-unit Canvas grid so every glyph
// matches Omarchy's native bar icon weight across all fonts and DPI scales.
Canvas {
  id: root

  property string name: ""
  property color color: Commons.Color.foreground
  property real iconSize: Style.font.icon
  property real strokeScale: 1.4
  property bool spinning: false

  implicitWidth: Math.round(iconSize)
  implicitHeight: Math.round(iconSize)
  width: implicitWidth
  height: implicitHeight
  renderStrategy: Canvas.Threaded
  antialiasing: true

  onNameChanged: requestPaint()
  onColorChanged: requestPaint()
  onIconSizeChanged: requestPaint()
  onStrokeScaleChanged: requestPaint()

  RotationAnimation on rotation {
    running: root.spinning && root.visible
    from: 0
    to: 360
    duration: 900
    loops: Animation.Infinite
  }

  onSpinningChanged: {
    if (!spinning) rotation = 0
  }

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    var w = width
    var h = height
    if (w <= 0 || h <= 0) return

    var s = Math.min(w, h) / 16.0
    ctx.save()
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2)
    ctx.scale(s, s)
    ctx.strokeStyle = root.color
    ctx.fillStyle = root.color
    ctx.lineWidth = root.strokeScale
    ctx.lineCap = "round"
    ctx.lineJoin = "round"

    if (root.name === "refresh") {
      ctx.beginPath()
      ctx.arc(8, 8, 5.2, -Math.PI * 0.72, Math.PI * 0.85, false)
      ctx.stroke()
      ctx.beginPath()
      ctx.moveTo(11.6, 2.6)
      ctx.lineTo(12.2, 5.6)
      ctx.lineTo(9.1, 5.4)
      ctx.stroke()
    } else if (root.name === "settings") {
      ctx.beginPath()
      ctx.arc(8, 8, 2.3, 0, Math.PI * 2)
      ctx.stroke()
      for (var i = 0; i < 6; i++) {
        var a = (i * Math.PI) / 3
        ctx.beginPath()
        ctx.moveTo(8 + Math.cos(a) * 4.4, 8 + Math.sin(a) * 4.4)
        ctx.lineTo(8 + Math.cos(a) * 6.2, 8 + Math.sin(a) * 6.2)
        ctx.stroke()
      }
      ctx.beginPath()
      ctx.arc(8, 8, 4.4, 0, Math.PI * 2)
      ctx.stroke()
    } else if (root.name === "check") {
      ctx.beginPath()
      ctx.moveTo(3.2, 8.4)
      ctx.lineTo(6.6, 11.8)
      ctx.lineTo(13.0, 4.4)
      ctx.stroke()
    } else if (root.name === "search") {
      ctx.beginPath()
      ctx.arc(7.1, 7.1, 4.3, 0, Math.PI * 2)
      ctx.stroke()
      ctx.beginPath()
      ctx.moveTo(10.4, 10.4)
      ctx.lineTo(13.6, 13.6)
      ctx.stroke()
    } else if (root.name === "close") {
      ctx.beginPath()
      ctx.moveTo(4.0, 4.0)
      ctx.lineTo(12.0, 12.0)
      ctx.moveTo(12.0, 4.0)
      ctx.lineTo(4.0, 12.0)
      ctx.stroke()
    } else if (root.name === "hud") {
      // Picture-in-picture frame for Matchday HUD toggle
      ctx.beginPath()
      ctx.roundedRect(2.0, 3.0, 12.0, 10.0, 1.8, 1.8)
      ctx.stroke()
      ctx.fillRect(7.5, 7.4, 4.8, 3.8)
    } else if (root.name === "eye") {
      ctx.beginPath()
      ctx.moveTo(2.0, 8.0)
      ctx.quadraticCurveTo(8.0, 3.0, 14.0, 8.0)
      ctx.quadraticCurveTo(8.0, 13.0, 2.0, 8.0)
      ctx.stroke()
      ctx.beginPath()
      ctx.arc(8.0, 8.0, 1.8, 0, Math.PI * 2)
      ctx.fill()
    } else if (root.name === "eye-off") {
      ctx.beginPath()
      ctx.moveTo(2.0, 8.0)
      ctx.quadraticCurveTo(8.0, 3.2, 14.0, 8.0)
      ctx.moveTo(3.0, 13.0)
      ctx.lineTo(13.0, 3.0)
      ctx.stroke()
    }

    ctx.restore()
  }
}
