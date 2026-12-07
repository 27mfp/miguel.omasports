.pragma library

// Singleton in-process store connecting Service.qml, BarWidget.qml (across all
// monitors), Panel.qml, MatchdayHud.qml, and CommandPalette.qml without
// duplicating Python workers or state.

var _service = null
var _panel = null
var _listeners = []

function registerService(svc) {
  _service = svc || null
  notify()
}

function unregisterService(svc) {
  if (_service === svc) {
    _service = null
    notify()
  }
}

function service() {
  return _service
}

function registerPanel(panel) {
  _panel = panel || null
}

function unregisterPanel(panel) {
  if (_panel === panel) _panel = null
}

function panel() {
  return _panel
}

function subscribe(fn) {
  if (typeof fn !== "function") return
  if (_listeners.indexOf(fn) === -1) _listeners.push(fn)
  try { fn(_service) } catch (e) {}
}

function unsubscribe(fn) {
  var idx = _listeners.indexOf(fn)
  if (idx !== -1) _listeners.splice(idx, 1)
}

function notify() {
  for (var i = 0; i < _listeners.length; i++) {
    try { _listeners[i](_service) } catch (e) {}
  }
}
