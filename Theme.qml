import QtQuick
import qs.Commons
import qs.Commons as Commons

// Shared visual helpers for the OmaSports plugin.
//
// Two helpers centralize patterns that were duplicated across the row
// components and Panel.qml:
//   - mutedColor(c, a) — Qt.rgba with explicit alpha (Qt.darker() inverts
//     text hierarchy on light themes)
//   - subtleRadius(cap) — clamp a per-component cap against the theme's
//     own Style.cornerRadius so a row never gets more rounded than the
//     host shell.
//
// Plain QtObject (no `pragma Singleton`) so the plugin keeps its
// flat-file layout. Sibling QML files instantiate `Theme { id: theme }`
// as a child of their single root Item — do not `import "Theme.qml"`
// (that is a directory import and fails at runtime).
QtObject {
  // Semantic states derive from the active Omarchy theme while keeping
  // legibility on both light and dark backgrounds.
  readonly property bool lightBackground: 0.299 * Commons.Color.background.r + 0.587 * Commons.Color.background.g + 0.114 * Commons.Color.background.b > 0.6
  readonly property color positiveColor: Qt.hsla(0.39, lightBackground ? 0.66 : 0.70, lightBackground ? 0.30 : 0.48, 1.0)
  readonly property color negativeColor: Commons.Color.urgent
  readonly property color warningColor: Qt.hsla(0.10, lightBackground ? 0.85 : 0.90, lightBackground ? 0.34 : 0.52, 1.0)
  readonly property color zoneColor: Commons.Color.accent
  readonly property color podiumColor: Qt.hsla(0.12, lightBackground ? 0.82 : 0.85, lightBackground ? 0.34 : 0.50, 1.0)

  // Shared motion tokens so transitions feel consistent across rows, tabs, and overlays.
  readonly property int motionFastMs: 120
  readonly property int motionNormalMs: 180
  readonly property int motionSlowMs: 260

  function mutedColor(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  function subtleRadius(cap) {
    return Math.min(cap, Style.cornerRadius)
  }

  // Font builders so callers never have to spell out the family+pixelSize
  // pair (which is easy to drift between MatchRow and StandingsRow). The
  // bold flag is opt-in so a "subtitle" stays distinguishable from a "body".
  function captionFont() {
    return { family: Style.font.family, pixelSize: Style.font.caption }
  }

  function subtitleFont() {
    return { family: Style.font.family, pixelSize: Style.font.subtitle, bold: true }
  }

  function bodyFont() {
    return { family: Style.font.family, pixelSize: Style.font.body }
  }

  // Pick black or white based on perceived luminance (sRGB weights). Used to
  // pick a legible foreground for any background color (accent fills,
  // urgent badges, zone chips) without re-implementing the formula in every
  // component.
  function onAccent(c) {
    var l = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
    return l > 0.6 ? Qt.rgba(0, 0, 0, 1) : Qt.rgba(1, 1, 1, 1)
  }

  // Convenience alias: urgent pills (live badges, error chips) need the
  // same contrast picker but read better at the call site as onUrgent.
  function onUrgent(c) {
    return onAccent(c)
  }
}
