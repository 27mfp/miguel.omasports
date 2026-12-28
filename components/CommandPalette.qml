import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "../SportsModel.js" as Model
import "../stores/Formatters.js" as Fmt
import ".."

// Command Palette across all 6 sports, teams, and live matches.
// Triggered via `/` in Panel or `omarchy-shell miguel.omasports palette`.
PanelWindow {
  id: root

  property var service: null
  property string query: ""
  property int selectedIndex: 0
  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  visible: !!(root.service && root.service.paletteVisible)
  screen: (root.service && root.service.activePanel && root.service.activePanel.targetScreen) ? root.service.activePanel.targetScreen : null
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "omasports-command-palette"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

  anchors { top: true; bottom: true; left: true; right: true }

  readonly property var results: {
    if (!root.service) return []
    var q = root.query
    var out = []
    // Sport jump commands
    var sports = ["matchday"].concat(Fmt.SPORT_ORDER)
    for (var si = 0; si < sports.length; si++) {
      var sid = sports[si]
      var lbl = "Switch to " + Fmt.sportLabel(sid)
      if (Fmt.searchMatch(q, lbl + " " + sid)) {
        out.push({ kind: "sport", id: sid, title: lbl, subtitle: sid === "matchday" ? "Unified followed feed" : "League schedule & standings", sport: sid })
      }
    }
    // Followed and known teams, once there is something to search for
    var snapsForTeams = root.service.sportSnapshots || {}
    for (var ti = 0; q.trim() !== "" && ti < Fmt.SPORT_ORDER.length; ti++) {
      var ts = Fmt.SPORT_ORDER[ti]
      var teams = Model.teamOptionsForSport(ts, snapsForTeams[ts] ? snapsForTeams[ts].matches : [])
      for (var tj = 0, shown = 0; tj < teams.length && shown < 3; tj++) {
        if (!Fmt.searchMatch(q, teams[tj].label)) continue
        shown++
        var follows = ((root.service.savedState[ts] || {}).teamIds || []).indexOf(String(teams[tj].value)) !== -1
        out.push({ kind: "team", id: String(teams[tj].value), title: (follows ? "Unfollow " : "Follow ") + teams[tj].label, subtitle: Fmt.sportLabel(ts) + (teams[tj].description ? " · " + teams[tj].description : ""), sport: ts })
      }
    }
    // Live & scheduled matches across all 6 sports
    var snaps = root.service.sportSnapshots || {}
    var found = []
    for (var i = 0; i < Fmt.SPORT_ORDER.length; i++) {
      var sp = Fmt.SPORT_ORDER[i]
      var ms = (snaps[sp] && snaps[sp].matches) ? snaps[sp].matches : []
      for (var j = 0; j < ms.length; j++) {
        var m = ms[j]
        if (!m) continue
        var title = sp === "f1" ? (m.raceName || "Grand Prix") : ((m.home ? m.home.name : "") + " vs " + (m.away ? m.away.name : ""))
        if (Fmt.searchMatch(q, title + " " + (m.leagueName || "") + " " + sp)) {
          found.push({
            kind: "match",
            id: String(m.id),
            title: title,
            subtitle: Fmt.sportLabel(sp) + " · " + Fmt.matchStateText(m, Model.formatMatchDate(m.time), root.service.isMatchScoreHidden(m)),
            sport: sp,
            match: m
          })
        }
      }
    }
    return out.concat(Fmt.nearestFirst(found, Date.now())).slice(0, 12)
  }

  onVisibleChanged: {
    searchInput.text = ""
    if (visible) searchInput.forceActiveFocus()
  }

  function executeItem(item, action) {
    if (!item || !root.service) return
    if (item.kind === "sport") {
      root.service.switchSport(item.id)
      if (root.service.activePanel) root.service.activePanel.open()
    } else if (item.kind === "team") {
      root.service.toggleFollowTeam(item.sport, item.id)
    } else if (item.kind === "match" && item.match) {
      if (action === "hud") root.service.pinMatchToHud(item.match.id)
      else if (action === "ics") root.service.exportMatchIcs(item.match)
      else if (action === "broadcast") root.service.openMatchExternal(item.match)
      else {
        root.service.switchSport(item.sport)
        if (root.service.activePanel) root.service.activePanel.open()
      }
    }
    root.service.paletteVisible = false
  }

  MouseArea {
    anchors.fill: parent
    onClicked: if (root.service) root.service.paletteVisible = false
  }

  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    y: Math.round(parent.height * 0.16)
    width: Math.min(Style.space(480), parent.width - Style.space(32))
    height: Math.min(Style.space(380), palCol.implicitHeight + Style.space(20))
    radius: theme.subtleRadius(10)
    color: Commons.Color.background
    border.width: 1.5
    border.color: Commons.Color.accent

    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: palCol
      anchors.fill: parent
      anchors.margins: Style.space(10)
      spacing: Style.space(8)

      RowLayout {
        Layout.fillWidth: true; spacing: Style.space(8)
        VectorIcon { name: "search"; iconSize: Style.space(14); color: Commons.Color.accent }
        TextInput {
          id: searchInput
          Layout.fillWidth: true
          color: Commons.Color.foreground
          font.family: Style.font.family; font.pixelSize: Style.font.body
          focus: root.visible
          onTextChanged: { root.query = text; root.selectedIndex = 0 }
          Keys.onEscapePressed: if (root.service) root.service.paletteVisible = false
          Keys.onDownPressed: root.selectedIndex = Math.min(root.results.length - 1, root.selectedIndex + 1)
          Keys.onUpPressed: root.selectedIndex = Math.max(0, root.selectedIndex - 1)
          Keys.onPressed: function(event) {
            if (!(event.modifiers & Qt.ControlModifier) || (event.key !== Qt.Key_H && event.key !== Qt.Key_E)) return
            event.accepted = true
            var item = root.results[root.selectedIndex]
            if (item && item.kind === "match") root.executeItem(item, event.key === Qt.Key_H ? "hud" : "ics")
          }
          Keys.onReturnPressed: if (root.results.length > 0) root.executeItem(root.results[Math.min(root.selectedIndex, root.results.length - 1)], "open")

          PlainText {
            visible: searchInput.text === ""
            text: "Jump to sport, team, live match… (Enter open · Ctrl+H HUD · Ctrl+E .ics)"
            color: theme.subtleText
            font.family: Style.font.family; font.pixelSize: Style.font.caption
          }
        }
      }

      Rectangle { Layout.fillWidth: true; height: 1; color: theme.hairlineColor }

      ListView {
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(Style.space(290), count * Style.space(34))
        clip: true
        model: root.results
        currentIndex: root.selectedIndex
        highlightFollowsCurrentItem: true
        delegate: Rectangle {
          required property var modelData
          required property int index
          width: ListView.view.width
          height: Style.space(34)
          radius: 5
          color: index === root.selectedIndex ? Util.alpha(Commons.Color.accent, 0.16) : "transparent"

          RowLayout {
            anchors.fill: parent; anchors.leftMargin: Style.space(8); anchors.rightMargin: Style.space(8); spacing: Style.space(8)
            VectorIcon { name: modelData.sport || "matchday"; iconSize: Style.space(13); color: index === root.selectedIndex ? Commons.Color.accent : theme.mutedText }
            ColumnLayout {
              Layout.fillWidth: true; spacing: 1
              PlainText {
                text: modelData.title; color: Commons.Color.foreground; Layout.fillWidth: true; elide: Text.ElideRight
                font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: index === root.selectedIndex
              }
              PlainText {
                text: modelData.subtitle; color: theme.subtleText; Layout.fillWidth: true; elide: Text.ElideRight
                font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1)
              }
            }
            // Quick actions for match items
            Row {
              visible: modelData.kind === "match"
              spacing: Style.space(4)
              Rectangle {
                width: Style.space(20); height: Style.space(20); radius: 4; color: theme.surfaceColor
                VectorIcon { anchors.centerIn: parent; name: "hud"; iconSize: Style.space(11); color: theme.mutedText }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.executeItem(modelData, "hud") }
              }
              Rectangle {
                width: Style.space(20); height: Style.space(20); radius: 4; color: theme.surfaceColor
                VectorIcon { anchors.centerIn: parent; name: "calendar"; iconSize: Style.space(11); color: theme.mutedText }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.executeItem(modelData, "ics") }
              }
              Rectangle {
                width: Style.space(20); height: Style.space(20); radius: 4; color: theme.surfaceColor
                VectorIcon { anchors.centerIn: parent; name: "external"; iconSize: Style.space(11); color: theme.mutedText }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.executeItem(modelData, "broadcast") }
              }
            }
          }

          MouseArea {
            anchors.fill: parent; z: -1
            hoverEnabled: true
            onEntered: root.selectedIndex = index
            onClicked: root.executeItem(modelData, "open")
          }
        }
      }
    }
  }
}
