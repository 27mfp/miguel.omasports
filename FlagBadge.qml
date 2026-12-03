import QtQuick
import qs.Commons
import qs.Commons as Commons

// OS-independent crisp SVG flag badge using bundled MIT-licensed 4:3 SVGs from
// lipis/flag-icons (assets/flags/*.svg), with a themed ISO-2 pill fallback for
// any unlisted country. Zero network calls and zero emoji font dependency.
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

  readonly property string isoCode: {
    var s = String(root.flag || "").trim()
    if (!s) return ""
    if (/^[A-Za-z]{2}(?:-[A-Za-z]{3})?$/.test(s)) return s.toLowerCase()
    var chars = []
    for (var i = 0; i < s.length; i++) {
      var code = s.codePointAt(i)
      if (code > 0xffff) i++
      if (code >= 0x1f1e6 && code <= 0x1f1ff) {
        chars.push(String.fromCharCode(97 + (code - 0x1f1e6)))
        if (chars.length === 2) return chars[0] + chars[1]
      }
    }
    return ""
  }

  readonly property var bundledFlags: ({
    pt: true, gb: true, au: true, nl: true, mc: true, at: true, it: true,
    es: true, fr: true, de: true, br: true, us: true, jp: true, ca: true,
    mx: true, ar: true, fi: true, nz: true, be: true, hu: true, qa: true,
    ae: true, sa: true, bh: true, cn: true, sg: true, az: true, th: true,
    dk: true, ch: true, pl: true, se: true, no: true, tr: true, gr: true,
    ie: true, "gb-sct": true, "gb-eng": true, "gb-wls": true
  })

  readonly property bool hasBundledSvg: isoCode !== "" && bundledFlags[isoCode] === true
  readonly property url svgSource: hasBundledSvg
    ? Qt.resolvedUrl("assets/flags/" + isoCode + ".svg")
    : ""

  Rectangle {
    anchors.fill: parent
    radius: Math.max(2, Math.round(root.height * 0.16))
    color: flagImg.status === Image.Ready ? "transparent" : Util.alpha(root.accent, 0.16)
    border.width: 1
    border.color: flagImg.status === Image.Ready
      ? theme.mutedColor(root.foreground, 0.22)
      : Util.alpha(root.accent, 0.4)
    clip: true

    Image {
      id: flagImg
      anchors.fill: parent
      anchors.margins: 1
      source: root.svgSource
      fillMode: Image.PreserveAspectCrop
      smooth: true
      mipmap: true
      asynchronous: false
      cache: true
      sourceSize: Qt.size(Math.max(24, Math.round(root.width * 2)), Math.max(18, Math.round(root.height * 2)))
      visible: status === Image.Ready
    }

    PlainText {
      visible: flagImg.status !== Image.Ready
      anchors.centerIn: parent
      width: Math.max(0, parent.width - 2)
      text: root.isoCode !== "" ? root.isoCode.slice(0, 2).toUpperCase() : (root.flag || "GP")
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Math.max(7, Math.round(root.height * 0.62))
      font.bold: true
      fontSizeMode: Text.Fit
      minimumPixelSize: 6
      horizontalAlignment: Text.AlignHCenter
      maximumLineCount: 1
    }
  }
}
