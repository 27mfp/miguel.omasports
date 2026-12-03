.pragma library

// Shared in-process bridge between Panel.qml, Service.qml, and Overlay.qml.
// Keeps a single source of truth for live match state and Matchday HUD visibility
// without duplicating network workers across plugin surfaces.

var _controller = null
var _listeners = []
var _snapshot = {
  favoriteLive: false,
  favoriteSummary: "",
  favoriteLiveState: "",
  activeSportIcon: "⚽",
  antiSpoiler: false,
  hudVisible: false,
  hudPosition: "top-right",
  homeName: "",
  awayName: "",
  scoreText: "",
  liveTime: "",
  leagueName: ""
}

function registerController(ctrl) {
  _controller = ctrl || null
}

function unregisterController(ctrl) {
  if (_controller === ctrl) _controller = null
}

function controller() {
  return _controller
}

function snapshot() {
  return _snapshot
}

function subscribe(fn) {
  if (typeof fn !== "function") return
  if (_listeners.indexOf(fn) === -1) _listeners.push(fn)
  fn(_snapshot)
}

function unsubscribe(fn) {
  var idx = _listeners.indexOf(fn)
  if (idx !== -1) _listeners.splice(idx, 1)
}

function publish(next) {
  if (!next || typeof next !== "object") return
  _snapshot = {
    favoriteLive: Boolean(next.favoriteLive),
    favoriteSummary: String(next.favoriteSummary || ""),
    favoriteLiveState: String(next.favoriteLiveState || ""),
    activeSportIcon: String(next.activeSportIcon || "⚽"),
    antiSpoiler: Boolean(next.antiSpoiler),
    hudVisible: Boolean(next.hudVisible),
    hudPosition: String(next.hudPosition || "top-right"),
    homeName: String(next.homeName || ""),
    awayName: String(next.awayName || ""),
    scoreText: String(next.scoreText || ""),
    liveTime: String(next.liveTime || ""),
    leagueName: String(next.leagueName || "")
  }
  for (var i = 0; i < _listeners.length; i++) {
    try { _listeners[i](_snapshot) } catch (e) {}
  }
}

function toggleHud() {
  if (_controller && typeof _controller.toggleHud === "function") {
    _controller.toggleHud()
    return
  }
  _snapshot.hudVisible = !_snapshot.hudVisible
  publish(_snapshot)
}

function setHudVisible(visible) {
  if (_controller && typeof _controller.setHudVisible === "function") {
    _controller.setHudVisible(Boolean(visible))
    return
  }
  _snapshot.hudVisible = Boolean(visible)
  publish(_snapshot)
}

function refresh() {
  if (_controller && typeof _controller.refresh === "function") {
    _controller.refresh()
  }
}

function openPanel() {
  if (_controller && typeof _controller.openFromHud === "function") {
    _controller.openFromHud()
  } else if (_controller && typeof _controller.open === "function") {
    _controller.open()
  }
}
