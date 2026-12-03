import QtQuick
import "ServiceBridge.js" as Bridge

// Omarchy service entry point for OmaSports. Exposes live match state and
// Matchday HUD controls to the shell and overlay surfaces without duplicating
// the underlying network workers.
Item {
  id: root

  property string omarchyPath: ""
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  property bool favoriteLive: false
  property string favoriteSummary: ""
  property string favoriteLiveState: ""
  property string activeSportIcon: "⚽"
  property bool antiSpoiler: false
  property bool hudVisible: false

  function syncSnapshot(snap) {
    if (!snap) return
    favoriteLive = Boolean(snap.favoriteLive)
    favoriteSummary = String(snap.favoriteSummary || "")
    favoriteLiveState = String(snap.favoriteLiveState || "")
    activeSportIcon = String(snap.activeSportIcon || "⚽")
    antiSpoiler = Boolean(snap.antiSpoiler)
    hudVisible = Boolean(snap.hudVisible)
  }

  function toggleHud() { Bridge.toggleHud() }
  function setHudVisible(visible) { Bridge.setHudVisible(visible) }
  function refresh() { Bridge.refresh() }

  Component.onCompleted: Bridge.subscribe(root.syncSnapshot)
  Component.onDestruction: Bridge.unsubscribe(root.syncSnapshot)
}
