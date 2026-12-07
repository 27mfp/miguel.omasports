.pragma library

// Compact geometric 4:3 country flag definitions rendered via QtQuick.Shapes
// (Shape.CurveRenderer) with zero emoji font dependency and zero SVG bloat.
// Coordinate space: 24 x 18 (exact 4:3 aspect).

var FLAGS = {
  // Horizontal tricolors / bicolors
  nl: { bg: "#FFFFFF", bands: [{ y: 0, h: 6, c: "#AE1C28" }, { y: 12, h: 6, c: "#21468B" }] },
  de: { bg: "#DD0000", bands: [{ y: 0, h: 6, c: "#111111" }, { y: 12, h: 6, c: "#FFCE00" }] },
  at: { bg: "#FFFFFF", bands: [{ y: 0, h: 6, c: "#ED2939" }, { y: 12, h: 6, c: "#ED2939" }] },
  hu: { bg: "#FFFFFF", bands: [{ y: 0, h: 6, c: "#CE2939" }, { y: 12, h: 6, c: "#477050" }] },
  es: { bg: "#F1BF00", bands: [{ y: 0, h: 4.5, c: "#AA151B" }, { y: 13.5, h: 4.5, c: "#AA151B" }] },
  mc: { bg: "#FFFFFF", bands: [{ y: 0, h: 9, c: "#CE1126" }] },
  pl: { bg: "#DC143C", bands: [{ y: 0, h: 9, c: "#FFFFFF" }] },
  ar: { bg: "#FFFFFF", bands: [{ y: 0, h: 6, c: "#74ACDF" }, { y: 12, h: 6, c: "#74ACDF" }], circle: { cx: 12, cy: 9, r: 2.1, c: "#F6B40E" } },
  az: { bg: "#ED2939", bands: [{ y: 0, h: 6, c: "#00B5E2" }, { y: 12, h: 6, c: "#509E2F" }] },
  th: { bg: "#2D2A4A", bands: [{ y: 0, h: 3, c: "#A51931" }, { y: 3, h: 3, c: "#FFFFFF" }, { y: 12, h: 3, c: "#FFFFFF" }, { y: 15, h: 3, c: "#A51931" }] },
  sg: { bg: "#FFFFFF", bands: [{ y: 0, h: 9, c: "#EF3340" }], circle: { cx: 6.5, cy: 4.5, r: 2.4, c: "#FFFFFF" } },

  // Vertical tricolors / bicolors
  fr: { bg: "#FFFFFF", vbands: [{ x: 0, w: 8, c: "#002395" }, { x: 16, w: 8, c: "#ED2939" }] },
  it: { bg: "#FFFFFF", vbands: [{ x: 0, w: 8, c: "#009246" }, { x: 16, w: 8, c: "#CE2B37" }] },
  be: { bg: "#FDDA24", vbands: [{ x: 0, w: 8, c: "#111111" }, { x: 16, w: 8, c: "#EF3340" }] },
  ie: { bg: "#FFFFFF", vbands: [{ x: 0, w: 8, c: "#169B62" }, { x: 16, w: 8, c: "#FF883E" }] },
  mx: { bg: "#FFFFFF", vbands: [{ x: 0, w: 8, c: "#006847" }, { x: 16, w: 8, c: "#CE1126" }], circle: { cx: 12, cy: 9, r: 2.0, c: "#8B5A2B" } },
  pt: { bg: "#DA291C", vbands: [{ x: 0, w: 9.5, c: "#046A38" }], circle: { cx: 9.5, cy: 9, r: 3.1, c: "#FFE900" } },
  ca: { bg: "#FFFFFF", vbands: [{ x: 0, w: 6, c: "#D80621" }, { x: 18, w: 6, c: "#D80621" }], circle: { cx: 12, cy: 9, r: 2.8, c: "#D80621" } },

  // Nordic & crosses
  fi: { bg: "#FFFFFF", cross: { x: 7, y: 7, w: 4, h: 4, c: "#003580" } },
  se: { bg: "#006AA7", cross: { x: 7, y: 7, w: 3.5, h: 3.5, c: "#FECC00" } },
  dk: { bg: "#C60C30", cross: { x: 7, y: 7, w: 3.2, h: 3.2, c: "#FFFFFF" } },
  no: { bg: "#BA0C2F", cross: { x: 7, y: 7, w: 3.2, h: 3.2, c: "#00205B" } },
  ch: { bg: "#DA291C", plus: { c: "#FFFFFF" } },
  gb: { bg: "#012169", union: true },

  // Circles, cantons & distinctive layouts
  jp: { bg: "#FFFFFF", circle: { cx: 12, cy: 9, r: 4.8, c: "#BC002D" } },
  br: { bg: "#009C3B", diamond: { c: "#FFDF00" }, circle: { cx: 12, cy: 9, r: 3.3, c: "#002776" } },
  us: {
    bg: "#FFFFFF",
    bands: [
      { y: 0, h: 2.6, c: "#B22234" },
      { y: 5.2, h: 2.6, c: "#B22234" },
      { y: 10.4, h: 2.6, c: "#B22234" },
      { y: 15.4, h: 2.6, c: "#B22234" }
    ],
    canton: { w: 10.5, h: 9.8, c: "#3C3B6E" }
  },
  au: {
    bg: "#00008B",
    unionCanton: true,
    stars: [
      { cx: 5.5, cy: 13.5, r: 1.5, c: "#FFFFFF" },
      { cx: 18.0, cy: 4.5, r: 1.0, c: "#FFFFFF" },
      { cx: 15.2, cy: 8.2, r: 1.0, c: "#FFFFFF" },
      { cx: 20.6, cy: 7.4, r: 1.0, c: "#FFFFFF" },
      { cx: 18.0, cy: 13.8, r: 1.1, c: "#FFFFFF" }
    ]
  },
  nz: {
    bg: "#00247D",
    unionCanton: true,
    stars: [
      { cx: 18.0, cy: 4.4, r: 1.1, c: "#CC142B", rim: "#FFFFFF" },
      { cx: 15.4, cy: 8.2, r: 1.1, c: "#CC142B", rim: "#FFFFFF" },
      { cx: 20.5, cy: 7.5, r: 1.0, c: "#CC142B", rim: "#FFFFFF" },
      { cx: 18.0, cy: 13.6, r: 1.2, c: "#CC142B", rim: "#FFFFFF" }
    ]
  },
  cn: { bg: "#DE2910", circle: { cx: 5.5, cy: 5.2, r: 2.4, c: "#FFDE00" } },
  sa: { bg: "#006C35", bands: [{ y: 11.5, h: 1.8, c: "#FFFFFF" }] },
  bh: { bg: "#CE1126", vbands: [{ x: 0, w: 7, c: "#FFFFFF" }] },
  qa: { bg: "#8A1538", vbands: [{ x: 0, w: 7.5, c: "#FFFFFF" }] },
  ae: { bg: "#FFFFFF", bands: [{ y: 0, h: 6, c: "#00732F" }, { y: 12, h: 6, c: "#111111" }], vbands: [{ x: 0, w: 6.5, c: "#FF0000" }] },
  tr: { bg: "#E30A17", circle: { cx: 10, cy: 9, r: 3.6, c: "#FFFFFF" } },
  gr: {
    bg: "#FFFFFF",
    bands: [
      { y: 0, h: 2.5, c: "#0D5EAF" },
      { y: 5, h: 2.5, c: "#0D5EAF" },
      { y: 10, h: 2.5, c: "#0D5EAF" },
      { y: 15.5, h: 2.5, c: "#0D5EAF" }
    ],
    canton: { w: 9.5, h: 9.5, c: "#0D5EAF" }
  }
}

function isoFromFlag(raw) {
  var s = String(raw || "").trim()
  if (!s) return ""
  if (/^[A-Za-z]{2}(?:-[A-Za-z]{3})?$/.test(s)) return s.toLowerCase().slice(0, 2)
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

function flagDef(raw) {
  var iso = isoFromFlag(raw)
  return iso && FLAGS[iso] ? FLAGS[iso] : null
}
