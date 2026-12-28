import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "stores/ServiceStore.js" as Store
import "components"

// Stateless per-monitor Omarchy status bar widget for OmaSports v2.0.
// Binds to the singleton Service.qml (via shell.serviceFor or ServiceStore) so
// multi-monitor bars NEVER duplicate Python workers or network requests.
BarWidget {
  id: root
  moduleName: "miguel.omasports"
  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  // Resolve singleton Service (Omarchy 4.5 shell.serviceFor -> ServiceStore fallback)
  property var _storeService: Store.service()
  readonly property var service: {
    var shellObj = root.bar && root.bar.shell
    if (shellObj && typeof shellObj.serviceFor === "function") {
      var svc = shellObj.serviceFor("miguel.omasports")
      if (svc) return svc
    }
    return _storeService
  }

  // The bar entry owns these settings; the Service persists what the panel changes.
  function pushSettings() { if (service && service.applyWidgetSettings) service.applyWidgetSettings(root.settings) }

  Connections {
    target: root.service
    ignoreUnknownSignals: true
    function onPreferenceChanged(key, value) {
      var current = root.settings || {}
      if (current[key] === undefined || current[key] === value) return
      var entry = {}
      for (var name in current) entry[name] = current[name]
      entry[key] = value
      root.settings = entry
      var shellObj = root.bar && root.bar.shell
      if (shellObj && typeof shellObj.updateEntryInline === "function") shellObj.updateEntryInline(root.moduleName, entry)
    }
  }

  // Shape contract for Omarchy shell.summon/hide/toggle routing
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  readonly property bool favoriteLive: !!(service && service.favoriteLive)
  readonly property string favoriteLiveState: service ? String(service.favoriteLiveState || "") : ""
  readonly property string favoriteSummary: service ? String(service.favoriteSummary || "") : ""
  readonly property var verticalPill: service ? service.verticalPill : ({ top: "", bottom: "" })
  readonly property string sportKey: service ? String(service.barSportKey || "football") : "football"

  readonly property bool showBarTicker: service ? service.showBarTicker === true : (setting("showBarTicker", true) === true)
  readonly property bool hasHorizontalTicker: !root.vertical && showBarTicker && favoriteLive && favoriteSummary !== ""
  readonly property bool hasVerticalPill: root.vertical && showBarTicker && favoriteLive && verticalPill && verticalPill.top !== ""

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
    if ("externalService" in target) target.externalService = root.service
  }

  function open() {
    panelLoader.active = true
    var item = panelLoader.item
    if (!item) return
    if (item.openFromHotkey) item.openFromHotkey()
    else if (item.open) item.open()
  }

  function close() { if (panelLoader.item && panelLoader.item.close) panelLoader.item.close() }
  function toggle() { panelLoader.active = true; if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle() }
  function refresh() { if (service && service.refresh) service.refresh() }
  function closeForPopoutSwitch() { if (panelLoader.item && panelLoader.item.closeForPopoutSwitch) panelLoader.item.closeForPopoutSwitch() }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: { injectPanel(); pushSettings() }
  onServiceChanged: { injectPanel(); pushSettings() }

  // Unsubscribed on destruction: bars are rebuilt whenever a monitor comes or goes.
  property var _storeListener: null
  Component.onCompleted: {
    _storeListener = function(s) { root._storeService = s }
    Store.subscribe(_storeListener)
  }
  Component.onDestruction: if (_storeListener) Store.unsubscribe(_storeListener)

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: root.injectPanel()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    labelVisible: false
    // The icon is drawn below, so the shell cannot infer it from the empty text.
    hasVisualContent: true
    active: root.opened
    fixedWidth: root.hasHorizontalTicker ? (hTickerRow.implicitWidth + Style.space(14)) : (root.vertical ? -1 : Style.bar.iconSlot)
    fixedHeight: root.hasVerticalPill ? (vPillCol.implicitHeight + Style.space(8)) : (root.vertical ? Style.bar.iconSlot : -1)
    horizontalMargin: root.hasHorizontalTicker ? 6 : 4
    verticalPadding: 4
    useActiveColor: (root.hasHorizontalTicker || root.hasVerticalPill) && root.favoriteLive
    tooltipText: root.opened
      ? "Hide OmaSports"
      : (root.favoriteLive ? ("OmaSports — " + root.favoriteSummary) : "Open OmaSports")

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.refresh()
      else if (buttonCode === Qt.LeftButton) root.toggle()
      else if (buttonCode === Qt.RightButton) root.open()
    }

    // Horizontal bar layout: monochrome vector sport icon + optional cross-sport live ticker
    Row {
      id: hTickerRow
      visible: !root.hasVerticalPill
      anchors.centerIn: parent
      spacing: Style.space(5)

      VectorIcon {
        name: root.sportKey
        iconSize: Style.space(13)
        color: (root.opened || root.hasHorizontalTicker) ? Commons.Color.accent : (root.bar ? root.bar.barForeground : Commons.Color.foreground)
        anchors.verticalCenter: parent.verticalCenter
      }

      PlainText {
        visible: root.hasHorizontalTicker
        text: root.favoriteSummary
        color: root.bar ? root.bar.barForeground : Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        font.features: theme.tnumFeatures
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    // Vertical bar layout: stacked 2-line score pill (e.g. ARS 1 / CRY 0)
    Column {
      id: vPillCol
      visible: root.hasVerticalPill
      anchors.centerIn: parent
      spacing: 1

      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.verticalPill ? root.verticalPill.top : ""
        color: Commons.Color.accent
        font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
      }
      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.verticalPill ? root.verticalPill.bottom : ""
        color: root.bar ? root.bar.barForeground : Commons.Color.foreground
        font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
      }
    }
  }

  // Subtle live dot on icon-only state (strictly respects reduceMotion!)
  Rectangle {
    id: liveDot
    visible: !root.hasHorizontalTicker && !root.hasVerticalPill && root.favoriteLive
    anchors.bottom: parent.bottom
    anchors.right: parent.right
    anchors.margins: Math.max(1, Math.round(Style.space(1)))
    width: Style.space(6)
    height: width
    radius: width / 2
    color: root.favoriteLiveState === "leading" ? theme.positiveColor
      : (root.favoriteLiveState === "trailing" ? theme.negativeColor
          : (root.favoriteLiveState === "tied" ? theme.warningColor : theme.liveColor))
    border.width: 1
    border.color: theme.mutedColor(Commons.Color.background, 0.55)

    SequentialAnimation on opacity {
      running: liveDot.visible && !theme.reduceMotion
      loops: Animation.Infinite
      NumberAnimation { to: 0.3; duration: 650; easing.type: Easing.InOutSine }
      NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
    }
  }
}
