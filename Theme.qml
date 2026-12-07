import QtQuick
import qs.Commons
import qs.Commons as Commons

// Shared visual, typography, and motion tokens for OmaSports v2.0.
// Centralizes reduced-motion gating, tabular numerals, high-contrast semantic
// colors across dark & light themes, and clean hairline-driven hierarchy.
QtObject {
  id: root

  property bool userReduceMotion: false
  readonly property bool reduceMotion: (Style && Style.reduceMotion === true) || userReduceMotion

  // Semantic palette adaptive to both dark and light Omarchy themes.
  readonly property bool lightBackground:
    0.299 * Commons.Color.background.r +
    0.587 * Commons.Color.background.g +
    0.114 * Commons.Color.background.b > 0.6

  readonly property color positiveColor: Qt.hsla(0.39, lightBackground ? 0.68 : 0.72, lightBackground ? 0.30 : 0.48, 1.0)
  readonly property color negativeColor: Commons.Color.urgent
  readonly property color warningColor: Qt.hsla(0.10, lightBackground ? 0.85 : 0.90, lightBackground ? 0.34 : 0.54, 1.0)
  readonly property color zoneColor: Commons.Color.accent
  readonly property color podiumColor: Qt.hsla(0.12, lightBackground ? 0.82 : 0.85, lightBackground ? 0.34 : 0.50, 1.0)
  readonly property color liveColor: Commons.Color.urgent
  readonly property color varAmberColor: Qt.hsla(0.11, 0.92, lightBackground ? 0.38 : 0.56, 1.0)

  // Clean surface hierarchy (avoid nested-card border clutter).
  readonly property color hairlineColor: mutedColor(Commons.Color.foreground, lightBackground ? 0.14 : 0.12)
  readonly property color surfaceColor: mutedColor(Commons.Color.foreground, lightBackground ? 0.04 : 0.045)
  readonly property color elevatedColor: mutedColor(Commons.Color.foreground, lightBackground ? 0.07 : 0.075)
  readonly property color mutedText: mutedColor(Commons.Color.foreground, lightBackground ? 0.62 : 0.58)
  readonly property color subtleText: mutedColor(Commons.Color.foreground, lightBackground ? 0.48 : 0.44)

  // Motion tokens strictly gated by reduceMotion.
  readonly property int motionFastMs: reduceMotion ? 0 : 120
  readonly property int motionNormalMs: reduceMotion ? 0 : 180
  readonly property int motionSlowMs: reduceMotion ? 0 : 260

  function animDuration(ms) {
    return reduceMotion ? 0 : Math.max(0, Number(ms) || 0)
  }

  function mutedColor(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  function subtleRadius(cap) {
    return Math.min(cap, Math.max(4, Style.cornerRadius))
  }

  function captionFont() {
    return { family: Style.font.family, pixelSize: Style.font.caption }
  }

  function subtitleFont() {
    return { family: Style.font.family, pixelSize: Style.font.subtitle, bold: true }
  }

  function bodyFont() {
    return { family: Style.font.family, pixelSize: Style.font.body }
  }

  // Tabular numerals feature dict for scores, clocks, standings, and timers.
  readonly property var tnumFeatures: ({ "tnum": 1 })

  function onAccent(c) {
    var l = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
    return l > 0.58 ? Qt.rgba(0.05, 0.06, 0.08, 1) : Qt.rgba(0.98, 0.99, 1.0, 1)
  }

  function onUrgent(c) {
    return onAccent(c)
  }

  function colorFromHex(hex, fallback) {
    var s = String(hex || "").trim()
    if (/^#[0-9a-fA-F]{6}$/.test(s)) {
      return Qt.rgba(
        parseInt(s.slice(1, 3), 16) / 255,
        parseInt(s.slice(3, 5), 16) / 255,
        parseInt(s.slice(5, 7), 16) / 255,
        1.0
      )
    }
    return fallback || Commons.Color.accent
  }
}
