.pragma library

// OmaSports v2.0 Vector Atlas (<35 KB).
// Contains:
//   1) Crisp monochrome 24x24 SVG paths for all 6 sports + UI chrome icons
//   2) 24+ Formula 1 circuit outlines normalized to 200x110 viewBox
//   3) F1 constructor livery hex colors & tire compound colors
//   4) Club/franchise primary & secondary colors for Heraldic Shield fallback

var ICONS = {
  // Sport icons (24x24 viewBox, stroke-based monochrome)
  matchday: {
    fill: "M12 2.5 L14.8 8.3 L21.2 9.2 L16.5 13.7 L17.6 20.1 L12 17.0 L6.4 20.1 L7.5 13.7 L2.8 9.2 L9.2 8.3 Z",
    stroke: ""
  },
  football: {
    fill: "M12 8.2 L15.2 10.5 L14 14.3 L10 14.3 L8.8 10.5 Z",
    stroke: "M12 2.5 A9.5 9.5 0 1 0 12 21.5 A9.5 9.5 0 1 0 12 2.5 M12 2.5 L12 8.2 M15.2 10.5 L20.8 8.7 M14 14.3 L17.6 19.6 M10 14.3 L6.4 19.6 M8.8 10.5 L3.2 8.7"
  },
  f1: {
    fill: "",
    stroke: "M3 16 L7.5 8 L19.5 8 L18.2 10.6 L9.4 10.6 L8.1 13 L16 13 L14.7 15.6 L6.8 15.6 L5.6 18 M19 16 L21.5 8"
  },
  nba: {
    fill: "",
    stroke: "M12 2.5 A9.5 9.5 0 1 0 12 21.5 A9.5 9.5 0 1 0 12 2.5 M2.5 12 L21.5 12 M12 2.5 L12 21.5 M5.2 5.4 Q11.5 12 5.2 18.6 M18.8 5.4 Q12.5 12 18.8 18.6"
  },
  nfl: {
    fill: "",
    stroke: "M4.5 19.5 Q3.5 9.5 11.5 4.5 Q19.5 3.5 19.5 11.5 Q14.5 19.5 4.5 19.5 M9 15 L15 9 M10 11.5 L12.5 14 M11.5 10 L14 12.5"
  },
  mlb: {
    fill: "",
    stroke: "M12 2.5 A9.5 9.5 0 1 0 12 21.5 A9.5 9.5 0 1 0 12 2.5 M6.5 4.8 Q10.5 12 6.5 19.2 M17.5 4.8 Q13.5 12 17.5 19.2"
  },
  nhl: {
    fill: "",
    stroke: "M4 5 L15 18 L20 18 M20 5 L9 18 L4 18 M10 19.5 L14 19.5"
  },

  // UI chrome icons (24x24 viewBox)
  eye: {
    fill: "M12 9.5 A2.5 2.5 0 1 0 12 14.5 A2.5 2.5 0 1 0 12 9.5",
    stroke: "M2.5 12 Q12 4.5 21.5 12 Q12 19.5 2.5 12"
  },
  eyeOff: {
    fill: "",
    stroke: "M3 3 L21 21 M6.5 8.5 Q12 5 21.5 12 Q18.5 15 15.5 16.5 M2.5 12 Q5.5 16.5 11 17.5"
  },
  hud: {
    fill: "M13 13 L19 13 L19 17 L13 17 Z",
    stroke: "M3 5 L21 5 L21 19 L3 19 Z"
  },
  refresh: {
    fill: "",
    stroke: "M19.5 12 A7.5 7.5 0 1 1 17.3 6.7 M19.5 4 L19.5 8.5 L15 8.5"
  },
  settings: {
    fill: "",
    stroke: "M12 8.5 A3.5 3.5 0 1 0 12 15.5 A3.5 3.5 0 1 0 12 8.5 M12 2.5 L12 5 M12 19 L12 21.5 M2.5 12 L5 12 M19 12 L21.5 12 M5.3 5.3 L7.1 7.1 M16.9 16.9 L18.7 18.7 M18.7 5.3 L16.9 7.1 M7.1 16.9 L5.3 18.7"
  },
  search: {
    fill: "",
    stroke: "M10.5 4 A6.5 6.5 0 1 0 10.5 17 A6.5 6.5 0 1 0 10.5 4 M15.5 15.5 L20.5 20.5"
  },
  star: {
    fill: "",
    stroke: "M12 3 L14.7 8.5 L20.8 9.4 L16.4 13.6 L17.4 19.7 L12 16.8 L6.6 19.7 L7.6 13.6 L3.2 9.4 L9.3 8.5 Z"
  },
  starFilled: {
    fill: "M12 3 L14.7 8.5 L20.8 9.4 L16.4 13.6 L17.4 19.7 L12 16.8 L6.6 19.7 L7.6 13.6 L3.2 9.4 L9.3 8.5 Z",
    stroke: ""
  },
  calendar: {
    fill: "",
    stroke: "M4 6 L20 6 L20 20 L4 20 Z M4 10.5 L20 10.5 M8 3.5 L8 7.5 M16 3.5 L16 7.5"
  },
  external: {
    fill: "",
    stroke: "M14 4 L20 4 L20 10 M20 4 L11 13 M17 14 L17 19 L5 19 L5 7 L10 7"
  },
  chevronDown: {
    fill: "",
    stroke: "M6 9 L12 15 L18 9"
  },
  chevronRight: {
    fill: "",
    stroke: "M9 6 L15 12 L9 18"
  },
  chevronLeft: {
    fill: "",
    stroke: "M15 6 L9 12 L15 18"
  },
  close: {
    fill: "",
    stroke: "M6 6 L18 18 M18 6 L6 18"
  },
  plus: {
    fill: "",
    stroke: "M12 5 L12 19 M5 12 L19 12"
  },
  trophy: {
    fill: "",
    stroke: "M7 4 L17 4 L16 11 Q12 15 8 11 Z M7 6 L4 6 Q4 10 7.5 10 M17 6 L20 6 Q20 10 16.5 10 M12 13 L12 18 M8.5 19.5 L15.5 19.5"
  },
  broadcast: {
    fill: "M12 11 A1.5 1.5 0 1 0 12 14 A1.5 1.5 0 1 0 12 11",
    stroke: "M8.5 9 A5 5 0 0 0 8.5 16 M15.5 9 A5 5 0 0 1 15.5 16 M5.5 6.5 A8.5 8.5 0 0 0 5.5 18.5 M18.5 6.5 A8.5 8.5 0 0 1 18.5 18.5"
  }
}

// 24+ Formula 1 circuit vector outlines (viewBox 200x110).
// Each circuit provides closed PathSvg + start/finish & sector coordinates.
var F1_CIRCUITS = {
  monza: {
    name: "Autodromo Nazionale Monza", turns: 11, lengthKm: "5.793",
    path: "M24 88 L156 88 Q174 88 176 72 L176 34 Q176 18 156 20 L122 24 L112 36 L98 28 L66 30 Q44 32 42 50 L46 66 L26 70 Q16 74 24 88 Z",
    sf: [98, 88], s1: [176, 46], s2: [66, 30]
  },
  monaco: {
    name: "Circuit de Monaco", turns: 19, lengthKm: "3.337",
    path: "M34 86 L68 78 L98 72 L116 64 L132 70 L166 56 Q180 46 172 34 L154 24 L136 32 L120 26 L104 38 L88 30 L74 44 L54 46 L42 62 L24 72 Q20 84 34 86 Z",
    sf: [48, 82], s1: [154, 24], s2: [116, 64]
  },
  silverstone: {
    name: "Silverstone Circuit", turns: 18, lengthKm: "5.891",
    path: "M46 84 L96 92 L134 74 L164 82 L178 58 L152 44 L162 24 L126 18 L108 34 L86 24 L62 36 L44 26 L26 48 L48 64 Z",
    sf: [74, 88], s1: [158, 34], s2: [126, 78]
  },
  spa: {
    name: "Spa-Francorchamps", turns: 19, lengthKm: "7.004",
    path: "M24 76 L58 92 L92 78 L112 88 L168 62 Q182 48 168 32 L134 20 L108 34 L84 26 L68 44 L44 38 L24 54 Z",
    sf: [42, 84], s1: [134, 20], s2: [148, 72]
  },
  suzuka: {
    name: "Suzuka Circuit", turns: 18, lengthKm: "5.807",
    path: "M22 68 Q18 46 40 38 L78 46 L104 60 L132 34 Q158 18 176 34 Q184 52 164 62 L132 54 L104 68 L74 84 Q42 94 22 68 Z",
    sf: [146, 58], s1: [62, 42], s2: [74, 84]
  },
  interlagos: {
    name: "Autódromo José Carlos Pace", turns: 15, lengthKm: "4.309",
    path: "M34 84 L132 90 Q168 88 174 62 Q178 34 148 24 L94 22 L76 42 L106 54 L82 68 L54 58 L32 66 Z",
    sf: [82, 87], s1: [172, 46], s2: [94, 54]
  },
  spielberg: {
    name: "Red Bull Ring", turns: 10, lengthKm: "4.318",
    path: "M28 84 L126 88 L170 52 L148 22 L92 26 L68 48 L96 62 L62 72 L30 68 Z",
    sf: [78, 86], s1: [158, 34], s2: [84, 64]
  },
  austin: {
    name: "Circuit of the Americas", turns: 20, lengthKm: "5.513",
    path: "M28 88 L86 88 L168 28 Q178 22 170 38 L138 64 L154 78 L124 84 L108 66 L88 74 L68 54 L50 66 L34 52 Z",
    sf: [58, 88], s1: [128, 56], s2: [138, 76]
  },
  yas_marina: {
    name: "Yas Marina Circuit", turns: 16, lengthKm: "5.281",
    path: "M26 76 L92 88 L168 82 L176 52 L144 48 L148 24 L112 20 L84 36 L44 32 L24 54 Z",
    sf: [58, 82], s1: [130, 22], s2: [168, 72]
  },
  bahrain: {
    name: "Bahrain International Circuit", turns: 15, lengthKm: "5.412",
    path: "M32 90 L152 90 L172 68 L134 54 L158 34 L128 20 L86 28 L98 52 L66 56 L58 32 L30 42 Z",
    sf: [92, 90], s1: [148, 30], s2: [84, 54]
  },
  jeddah: {
    name: "Jeddah Corniche Circuit", turns: 27, lengthKm: "6.174",
    path: "M22 80 Q22 66 38 66 L74 60 L108 54 L144 44 L172 28 Q184 26 178 40 L152 60 L118 68 L84 78 L46 88 Q24 90 22 80 Z",
    sf: [60, 84], s1: [142, 44], s2: [132, 64]
  },
  melbourne: {
    name: "Albert Park Circuit", turns: 14, lengthKm: "5.278",
    path: "M28 74 L74 88 L146 84 Q176 76 172 48 L148 26 L98 22 L70 36 L44 28 L24 50 Z",
    sf: [110, 86], s1: [164, 38], s2: [70, 36]
  },
  shanghai: {
    name: "Shanghai International Circuit", turns: 16, lengthKm: "5.451",
    path: "M26 86 L158 86 Q178 82 174 62 L144 46 L160 26 Q142 14 122 28 L94 46 L68 24 Q42 22 44 44 L66 58 L32 68 Z",
    sf: [96, 86], s1: [56, 36], s2: [144, 46]
  },
  miami: {
    name: "Miami International Autodrome", turns: 19, lengthKm: "5.412",
    path: "M24 72 L78 86 L154 84 L176 62 L152 44 L124 52 L98 34 L132 22 L76 20 L48 36 L26 52 Z",
    sf: [114, 85], s1: [84, 24], s2: [152, 44]
  },
  imola: {
    name: "Autodromo Enzo e Dino Ferrari", turns: 19, lengthKm: "4.909",
    path: "M24 72 L72 86 L128 80 L168 62 Q180 44 162 28 L122 24 L92 38 L58 32 L32 48 Z",
    sf: [96, 83], s1: [164, 38], s2: [76, 35]
  },
  barcelona: {
    name: "Circuit de Barcelona-Catalunya", turns: 14, lengthKm: "4.657",
    path: "M26 86 L156 86 Q176 80 172 56 L142 32 L106 24 L84 44 L56 32 L32 48 L48 68 Z",
    sf: [92, 86], s1: [156, 44], s2: [72, 38]
  },
  montreal: {
    name: "Circuit Gilles Villeneuve", turns: 14, lengthKm: "4.361",
    path: "M22 72 L68 82 L134 78 L174 58 Q182 44 166 36 L126 30 L82 40 L42 38 Q22 48 22 72 Z",
    sf: [54, 78], s1: [130, 32], s2: [148, 70]
  },
  hungaroring: {
    name: "Hungaroring", turns: 14, lengthKm: "4.381",
    path: "M30 88 L134 88 L168 64 L148 36 L118 46 L104 22 L66 24 L54 48 L82 60 L48 70 Z",
    sf: [82, 88], s1: [154, 46], s2: [76, 42]
  },
  zandvoort: {
    name: "Circuit Zandvoort", turns: 14, lengthKm: "4.259",
    path: "M34 88 L138 88 Q170 84 174 58 Q174 28 144 22 L104 34 L82 22 Q50 22 46 46 L68 62 L38 70 Z",
    sf: [88, 88], s1: [162, 34], s2: [66, 44]
  },
  baku: {
    name: "Baku City Circuit", turns: 20, lengthKm: "6.003",
    path: "M22 86 L154 86 L176 64 L176 34 L146 24 L118 32 L118 52 L84 52 L74 30 L42 30 L34 62 Z",
    sf: [88, 86], s1: [176, 46], s2: [84, 52]
  },
  singapore: {
    name: "Marina Bay Street Circuit", turns: 19, lengthKm: "4.940",
    path: "M26 78 L88 88 L156 84 L174 56 L148 36 L126 46 L102 24 L64 26 L44 46 L26 56 Z",
    sf: [122, 86], s1: [148, 36], s2: [64, 26]
  },
  mexico: {
    name: "Autódromo Hermanos Rodríguez", turns: 17, lengthKm: "4.304",
    path: "M26 88 L156 88 L174 66 L154 44 L126 52 L112 28 L76 24 L52 44 L66 64 L32 70 Z",
    sf: [94, 88], s1: [154, 44], s2: [76, 24]
  },
  las_vegas: {
    name: "Las Vegas Strip Circuit", turns: 17, lengthKm: "6.201",
    path: "M24 82 L152 84 L178 58 L166 28 L128 24 L114 44 L76 42 L58 26 L28 38 L38 64 Z",
    sf: [92, 83], s1: [166, 28], s2: [76, 42]
  },
  lusail: {
    name: "Lusail International Circuit", turns: 16, lengthKm: "5.419",
    path: "M28 88 L154 88 Q174 82 170 58 L142 36 L152 22 L106 20 L84 42 L56 32 L34 52 L54 68 Z",
    sf: [92, 88], s1: [152, 34], s2: [84, 42]
  },
  portimao: {
    name: "Autódromo Internacional do Algarve", turns: 15, lengthKm: "4.653",
    path: "M28 84 L138 88 Q172 80 174 54 L148 26 L108 30 L88 52 L64 34 L34 46 L48 68 Z",
    sf: [84, 86], s1: [162, 38], s2: [88, 52]
  }
}

function circuitForRace(raceName, circuitName, locality, country) {
  var hay = String((raceName || "") + " " + (circuitName || "") + " " + (locality || "") + " " + (country || "")).toLowerCase()
  if (hay.indexOf("monza") !== -1 || hay.indexOf("italian") !== -1) return F1_CIRCUITS.monza
  if (hay.indexOf("monaco") !== -1 || hay.indexOf("monte") !== -1) return F1_CIRCUITS.monaco
  if (hay.indexOf("silverstone") !== -1 || hay.indexOf("british") !== -1) return F1_CIRCUITS.silverstone
  if (hay.indexOf("spa") !== -1 || hay.indexOf("belgian") !== -1) return F1_CIRCUITS.spa
  if (hay.indexOf("suzuka") !== -1 || hay.indexOf("japan") !== -1) return F1_CIRCUITS.suzuka
  if (hay.indexOf("interlagos") !== -1 || hay.indexOf("paulo") !== -1 || hay.indexOf("brazil") !== -1) return F1_CIRCUITS.interlagos
  if (hay.indexOf("spielberg") !== -1 || hay.indexOf("austria") !== -1 || hay.indexOf("red bull ring") !== -1) return F1_CIRCUITS.spielberg
  if (hay.indexOf("austin") !== -1 || hay.indexOf("americas") !== -1 || hay.indexOf("united states") !== -1) return F1_CIRCUITS.austin
  if (hay.indexOf("yas") !== -1 || hay.indexOf("abu dhabi") !== -1) return F1_CIRCUITS.yas_marina
  if (hay.indexOf("bahrain") !== -1 || hay.indexOf("sakhir") !== -1) return F1_CIRCUITS.bahrain
  if (hay.indexOf("jeddah") !== -1 || hay.indexOf("saudi") !== -1) return F1_CIRCUITS.jeddah
  if (hay.indexOf("melbourne") !== -1 || hay.indexOf("albert") !== -1 || hay.indexOf("australia") !== -1) return F1_CIRCUITS.melbourne
  if (hay.indexOf("shanghai") !== -1 || hay.indexOf("china") !== -1 || hay.indexOf("chinese") !== -1) return F1_CIRCUITS.shanghai
  if (hay.indexOf("miami") !== -1) return F1_CIRCUITS.miami
  if (hay.indexOf("imola") !== -1 || hay.indexOf("emilia") !== -1) return F1_CIRCUITS.imola
  if (hay.indexOf("barcelona") !== -1 || hay.indexOf("catalunya") !== -1 || hay.indexOf("spanish") !== -1 || hay.indexOf("madrid") !== -1) return F1_CIRCUITS.barcelona
  if (hay.indexOf("montreal") !== -1 || hay.indexOf("villeneuve") !== -1 || hay.indexOf("canad") !== -1) return F1_CIRCUITS.montreal
  if (hay.indexOf("hungar") !== -1) return F1_CIRCUITS.hungaroring
  if (hay.indexOf("zandvoort") !== -1 || hay.indexOf("dutch") !== -1 || hay.indexOf("netherlands") !== -1) return F1_CIRCUITS.zandvoort
  if (hay.indexOf("baku") !== -1 || hay.indexOf("azerbaijan") !== -1) return F1_CIRCUITS.baku
  if (hay.indexOf("singapore") !== -1 || hay.indexOf("marina bay") !== -1) return F1_CIRCUITS.singapore
  if (hay.indexOf("mexico") !== -1 || hay.indexOf("rodr") !== -1) return F1_CIRCUITS.mexico
  if (hay.indexOf("vegas") !== -1) return F1_CIRCUITS.las_vegas
  if (hay.indexOf("qatar") !== -1 || hay.indexOf("lusail") !== -1) return F1_CIRCUITS.lusail
  if (hay.indexOf("portim") !== -1 || hay.indexOf("portug") !== -1 || hay.indexOf("lisbo") !== -1) return F1_CIRCUITS.portimao
  return F1_CIRCUITS.monza
}

// F1 Constructor official livery accent colors (3px vertical bars in standings & tower).
var F1_CONSTRUCTORS = {
  mclaren: "#FF8000",
  ferrari: "#E8002D",
  red_bull: "#3671C6",
  mercedes: "#27F4D2",
  aston_martin: "#229971",
  alpine: "#FF87BC",
  williams: "#64C4FF",
  rb: "#6692FF",
  racing_bulls: "#6692FF",
  sauber: "#52E252",
  kick_sauber: "#52E252",
  audi: "#C8102E",
  haas: "#B6BABD",
  cadillac: "#D4AF37"
}

function constructorColor(teamIdOrName) {
  var s = String(teamIdOrName || "").toLowerCase()
  if (s.indexOf("mclaren") !== -1) return F1_CONSTRUCTORS.mclaren
  if (s.indexOf("ferrari") !== -1) return F1_CONSTRUCTORS.ferrari
  if (s.indexOf("red_bull") !== -1 || s.indexOf("red bull") !== -1) return F1_CONSTRUCTORS.red_bull
  if (s.indexOf("mercedes") !== -1) return F1_CONSTRUCTORS.mercedes
  if (s.indexOf("aston") !== -1) return F1_CONSTRUCTORS.aston_martin
  if (s.indexOf("alpine") !== -1) return F1_CONSTRUCTORS.alpine
  if (s.indexOf("williams") !== -1) return F1_CONSTRUCTORS.williams
  if (s.indexOf("racing") !== -1 || s === "rb" || s.indexOf("vcab") !== -1 || s.indexOf("alphatauri") !== -1) return F1_CONSTRUCTORS.rb
  if (s.indexOf("sauber") !== -1 || s.indexOf("kick") !== -1) return F1_CONSTRUCTORS.sauber
  if (s.indexOf("audi") !== -1) return F1_CONSTRUCTORS.audi
  if (s.indexOf("haas") !== -1) return F1_CONSTRUCTORS.haas
  if (s.indexOf("cadillac") !== -1) return F1_CONSTRUCTORS.cadillac
  return "#7C8AA6"
}

// Tire compound colors for OpenF1 post-session stint bars.
var TIRE_COLORS = {
  S: "#E82C2A",
  M: "#F5C400",
  H: "#E6E9EF",
  I: "#39B54A",
  W: "#2F80ED"
}

function tireColor(compound) {
  var c = String(compound || "M").toUpperCase().slice(0, 1)
  return TIRE_COLORS[c] || "#94A3B8"
}

// Primary + secondary team colors for Heraldic Shield cold-cache rendering
// (zero trademarked club logos committed in repository!).
var TEAM_COLORS = {
  // Football
  "9825": ["#EF0107", "#063672"], // Arsenal
  "9826": ["#1B458F", "#C4122E"], // Crystal Palace
  "9772": ["#E81C23", "#FFFFFF"], // Benfica
  "9773": ["#00428C", "#FFFFFF"], // FC Porto
  "9768": ["#008057", "#FFFFFF"], // Sporting CP
  "9771": ["#D71920", "#FFFFFF"], // SC Braga
  "9767": ["#1E40AF", "#FFFFFF"], // Famalicao
  "9769": ["#FACC15", "#1D4ED8"], // Estoril
  "9775": ["#1F2937", "#E5E7EB"], // Vitoria SC
  "8650": ["#C8102E", "#00B2A9"], // Liverpool
  "8456": ["#6CABDD", "#1C2C5B"], // Man City
  "10260": ["#DA291C", "#FBE122"], // Man Utd
  "8455": ["#034694", "#DBA111"], // Chelsea
  "8633": ["#FEBE10", "#00529F"], // Real Madrid
  "8634": ["#A50044", "#004D98"], // Barcelona
  "9823": ["#DC052D", "#0066B2"], // Bayern
  "9847": ["#004170", "#DA291C"], // PSG
  // Sport-qualified overrides (prevents BOS Celtics/Red Sox/Bruins & CHI Bears/Bulls collisions!)
  "mlb:BOS": ["#BD3039", "#0C2340"],
  "nhl:BOS": ["#181818", "#FFB81C"],
  "nba:BOS": ["#007A33", "#BA9653"],
  "nfl:CHI": ["#0B162A", "#C83803"],
  "nba:CHI": ["#CE1141", "#111111"],
  "nhl:DET": ["#CE1126", "#FFFFFF"],
  "nba:LAL": ["#552583", "#FDB927"],
  "mlb:NYY": ["#132448", "#8B95A5"],
  "mlb:BAL": ["#DF4601", "#1A1A1A"],
  "nfl:ATL": ["#A71930", "#111111"],
  "nfl:BUF": ["#00338D", "#C60C30"],
  // NBA / NFL / MLB / NHL generic fallbacks by abbreviation
  "LAL": ["#552583", "#FDB927"],
  "BOS": ["#007A33", "#BA9653"],
  "GSW": ["#1D428A", "#FFC72C"],
  "CHI": ["#0B162A", "#C83803"],
  "BUF": ["#00338D", "#C60C30"],
  "ATL": ["#A71930", "#111111"],
  "NYY": ["#132448", "#8B95A5"],
  "BAL": ["#DF4601", "#1A1A1A"],
  "LAD": ["#005A9C", "#EF3E42"],
  "NYM": ["#002D72", "#FF5910"],
  "DET": ["#CE1126", "#FFFFFF"],
  "DAL": ["#006847", "#8F8F8C"],
  "ANA": ["#F47A38", "#B9975B"],
  "KC": ["#E31837", "#FFB81C"],
  "PHI": ["#004C54", "#A5ACAF"],
  "SF": ["#AA0000", "#B3995D"]
}

function teamPalette(teamId, abbr, teamName, sport) {
  var sp = String(sport || "").toLowerCase()
  var idKey = String(teamId || "")
  var abKey = String(abbr || "").toUpperCase()
  if (sp && abKey && TEAM_COLORS[sp + ":" + abKey]) return TEAM_COLORS[sp + ":" + abKey]
  if (sp && idKey && TEAM_COLORS[sp + ":" + idKey]) return TEAM_COLORS[sp + ":" + idKey]
  if (idKey && TEAM_COLORS[idKey]) return TEAM_COLORS[idKey]
  if (abKey && TEAM_COLORS[abKey]) return TEAM_COLORS[abKey]
  // Deterministic attractive pair from team name hash
  var seed = String(teamName || abbr || teamId || "OMA")
  var hash = 0
  for (var i = 0; i < seed.length; i++) {
    hash = ((hash << 5) - hash + seed.charCodeAt(i)) | 0
  }
  var palette = [
    ["#C81E3A", "#1E293B"],
    ["#1D4ED8", "#93C5FD"],
    ["#047857", "#A7F3D0"],
    ["#B45309", "#FDE68A"],
    ["#6D28D9", "#DDD6FE"],
    ["#0F766E", "#99F6E4"],
    ["#BE123C", "#FECDD3"],
    ["#1E3A8A", "#FACC15"]
  ]
  return palette[Math.abs(hash) % palette.length]
}
