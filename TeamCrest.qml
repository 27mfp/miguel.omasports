import QtQuick
import QtQuick.Shapes
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "SportsModel.js" as Model
import "assets/SportsAtlas.js" as Atlas

// Displays validated local disk-cached team crests (zero direct network Image requests).
// On cold cache or offline/preview mode, renders a crisp GPU Shape.CurveRenderer
// Heraldic Shield tinted with team primary+secondary colors and a contrast-checked monogram.
Item {
  id: root

  property string source: "" // Provider metadata; never passed directly to Image.
  property var knownLogoKeys: ({})
  property string teamId: ""
  property string teamName: ""
  property string abbr: ""
  property string sport: "football"
  property color accent: Commons.Color.accent
  property color foreground: Commons.Color.foreground
  property real crestSize: Style.space(22)
  property bool dimmed: false

  Theme { id: theme }

  implicitWidth: Math.round(root.crestSize)
  implicitHeight: Math.round(root.crestSize)
  width: implicitWidth
  height: implicitHeight
  opacity: dimmed ? 0.5 : 1.0

  Behavior on opacity { NumberAnimation { duration: theme.animDuration(140); easing.type: Easing.OutCubic } }

  readonly property string userHome: {
    var h = ""
    try {
      if (typeof Quickshell !== "undefined" && Quickshell && typeof Quickshell.env === "function") {
        h = Quickshell.env("HOME") || ""
      }
    } catch (e) {}
    return h || Model.safeHome()
  }

  readonly property string cacheKey: Model.crestCacheKey(sport, teamId, abbr)
  readonly property string localCachePath: cacheKey !== "" && root.knownLogoKeys && root.knownLogoKeys[cacheKey] === true
    ? "file://" + userHome + "/.cache/omarchy-omasports/logos/" + cacheKey + ".png"
    : ""

  readonly property string monogramText: Model.monogramText(root.abbr, root.teamName)
  readonly property var clubPalette: Atlas.teamPalette(root.teamId, root.abbr, root.teamName, root.sport)
  readonly property color primaryColor: theme.colorFromHex(clubPalette[0], root.accent)
  readonly property color secondaryColor: theme.colorFromHex(clubPalette[1], Commons.Color.foreground)
  readonly property color shieldTextColor: theme.onAccent(primaryColor)

  // Heraldic Shield fallback rendered on GPU via Shape.CurveRenderer.
  Item {
    id: heraldicShield
    anchors.fill: parent
    visible: localImg.status !== Image.Ready

    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer

      // Shield outer body filled with team primary color
      ShapePath {
        strokeColor: theme.mutedColor(root.secondaryColor, 0.85)
        strokeWidth: Math.max(1, root.crestSize * 0.06)
        fillColor: root.primaryColor
        joinStyle: ShapePath.RoundJoin
        PathMove { x: root.width * 0.50; y: root.height * 0.06 }
        PathLine { x: root.width * 0.89; y: root.height * 0.20 }
        PathLine { x: root.width * 0.86; y: root.height * 0.58 }
        PathQuad { x: root.width * 0.50; y: root.height * 0.95; controlX: root.width * 0.78; controlY: root.height * 0.84 }
        PathQuad { x: root.width * 0.14; y: root.height * 0.58; controlX: root.width * 0.22; controlY: root.height * 0.84 }
        PathLine { x: root.width * 0.11; y: root.height * 0.20 }
        PathLine { x: root.width * 0.50; y: root.height * 0.06 }
      }

      // Subtle diagonal sash accent in team secondary color
      ShapePath {
        strokeColor: "transparent"
        strokeWidth: 0
        fillColor: theme.mutedColor(root.secondaryColor, 0.26)
        PathMove { x: root.width * 0.50; y: root.height * 0.08 }
        PathLine { x: root.width * 0.86; y: root.height * 0.21 }
        PathLine { x: root.width * 0.84; y: root.height * 0.56 }
        PathQuad { x: root.width * 0.50; y: root.height * 0.92; controlX: root.width * 0.76; controlY: root.height * 0.82 }
        PathLine { x: root.width * 0.50; y: root.height * 0.08 }
      }
    }

    PlainText {
      anchors.centerIn: parent
      anchors.verticalCenterOffset: -Math.round(root.crestSize * 0.03)
      width: Math.max(0, parent.width - Math.max(4, Math.round(root.crestSize * 0.24)))
      text: root.monogramText
      color: root.shieldTextColor
      font.family: Style.font.family
      font.pixelSize: Math.max(7, Math.round(root.crestSize * (root.monogramText.length > 2 ? 0.30 : 0.38)))
      font.bold: true
      fontSizeMode: Text.Fit
      minimumPixelSize: 6
      horizontalAlignment: Text.AlignHCenter
      maximumLineCount: 1
      elide: Text.ElideNone
    }
  }

  // Validated local disk-cached PNG crest with smooth cross-fade.
  Image {
    id: localImg
    anchors.fill: parent
    source: root.localCachePath
    fillMode: Image.PreserveAspectFit
    asynchronous: true
    cache: true
    smooth: true
    mipmap: true
    sourceSize: Qt.size(Math.max(16, Math.round(root.crestSize * 2)), Math.max(16, Math.round(root.crestSize * 2)))
    visible: localImg.status === Image.Ready
    opacity: localImg.status === Image.Ready ? 1.0 : 0.0
    Behavior on opacity { NumberAnimation { duration: theme.animDuration(140); easing.type: Easing.OutCubic } }
  }
}
