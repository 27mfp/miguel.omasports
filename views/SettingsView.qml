import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../SportsModel.js" as Model
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Clean, zero-bloat Settings View (no invisible Rectangle spacer bloat!).
// Includes: Follow Teams/Drivers & Leagues, Smart Time-Window Spoiler Shield,
// Display & Motion controls, OpenF1 optional BYO token, and Sanitized Diagnostics.
Flickable {
  id: root

  property var service: null
  property bool twoColumn: true

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  clip: true
  contentWidth: width
  contentHeight: settingsCol.implicitHeight + Style.space(16)
  boundsBehavior: Flickable.StopAtBounds

  readonly property string activeSport: root.service ? root.service.activeSport : "football"
  readonly property bool editing: teamSearch.activeFocus // the panel leaves every key to the field
  readonly property var teamOptions: Model.teamOptionsForSport(activeSport, root.service ? root.service.allMatches : [])
  readonly property var followedIds: root.service ? root.service.selectedTeamIds : []
  readonly property int maxChips: 24
  // Followed entries stay on top, whatever the search says, so they can always be removed.
  readonly property var teamChips: {
    var needle = teamSearch.text.trim().toLowerCase()
    var known = {}
    var followed = []
    var rest = []
    for (var i = 0; i < teamOptions.length; i++) {
      var option = teamOptions[i]
      known[String(option.value)] = true
      if (followedIds.indexOf(String(option.value)) !== -1) followed.push(option)
      else if (!needle || (option.label + " " + option.description).toLowerCase().indexOf(needle) !== -1) rest.push(option)
    }
    for (var j = 0; j < followedIds.length; j++) {
      if (!known[followedIds[j]]) followed.push({ value: followedIds[j], label: "Team " + followedIds[j], description: "" })
    }
    return { shown: followed.concat(rest.slice(0, maxChips)), hidden: Math.max(0, rest.length - maxChips), matches: rest.length }
  }

  onActiveSportChanged: teamSearch.text = ""

  function moveCursor(delta) {
    contentY = Math.max(0, Math.min(Math.max(0, contentHeight - height), contentY + delta * Style.space(60)))
  }

  // One labelled strip of mutually exclusive chips.
  component ChoiceRow: ColumnLayout {
    id: choice
    property string title: ""
    property var options: []   // [{ value, label }]
    property var current
    property color tone: Commons.Color.accent
    signal picked(var value)
    Layout.fillWidth: true; spacing: Style.space(6)
    PlainText {
      text: choice.title; color: theme.mutedText
      font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
    }
    Flow {
      Layout.fillWidth: true; spacing: Style.space(5)
      Repeater {
        model: choice.options
        delegate: Rectangle {
          required property var modelData
          readonly property bool sel: choice.current === modelData.value
          implicitHeight: Style.space(24); implicitWidth: choiceLbl.implicitWidth + Style.space(14)
          radius: 4
          color: sel ? Util.alpha(choice.tone, 0.22) : theme.surfaceColor
          border.width: 1; border.color: sel ? choice.tone : theme.hairlineColor
          PlainText { id: choiceLbl; anchors.centerIn: parent; text: modelData.label; color: sel ? choice.tone : Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: sel; font.features: theme.tnumFeatures }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: choice.picked(modelData.value) }
        }
      }
    }
  }

  ColumnLayout {
    id: settingsCol
    width: root.width
    spacing: Style.space(12)

    // Header strip
    RowLayout {
      Layout.fillWidth: true; Layout.topMargin: Style.space(8)
      PlainText {
        text: "SETTINGS · " + Fmt.sportLabel(root.activeSport).toUpperCase()
        color: Commons.Color.accent
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
        Layout.fillWidth: true
      }
      Rectangle {
        implicitHeight: Style.space(22); implicitWidth: doneLbl.implicitWidth + Style.space(14)
        radius: 4; color: theme.elevatedColor
        PlainText { id: doneLbl; anchors.centerIn: parent; text: "Done"; color: Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.showingSettings = false }
      }
    }

    // ---- 1. FOLLOWED TEAMS / DRIVERS --------------------------------------
    ColumnLayout {
      Layout.fillWidth: true; spacing: Style.space(6)
      PlainText {
        text: root.activeSport === "f1" ? "FOLLOWED DRIVERS & TEAMS" : "FOLLOWED TEAMS (" + Fmt.sportLabel(root.activeSport) + ")"
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
      }

      TextField {
        id: teamSearch
        Layout.fillWidth: true
        placeholderText: root.activeSport === "f1" ? "Search drivers and teams" : "Search teams"
        font.pixelSize: Style.font.bodySmall
        Keys.onEscapePressed: { text = ""; focus = false }
        Keys.onReturnPressed: focus = false
      }

      Flow {
        Layout.fillWidth: true
        spacing: Style.space(5)
        Repeater {
          model: root.teamChips.shown
          delegate: Rectangle {
            required property var modelData
            readonly property bool followed: root.followedIds.indexOf(String(modelData.value)) !== -1
            implicitHeight: Style.space(24)
            implicitWidth: chipRow.implicitWidth + Style.space(12)
            radius: theme.subtleRadius(5)
            color: followed ? Util.alpha(Commons.Color.accent, 0.20) : theme.surfaceColor
            border.width: 1
            border.color: followed ? Commons.Color.accent : theme.hairlineColor

            Row {
              id: chipRow; anchors.centerIn: parent; spacing: Style.space(4)
              VectorIcon { name: followed ? "starFilled" : "star"; iconSize: Style.space(10); color: followed ? Commons.Color.accent : theme.subtleText; anchors.verticalCenter: parent.verticalCenter }
              PlainText {
                text: modelData.label
                color: followed ? Commons.Color.accent : Commons.Color.foreground
                font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: followed
                anchors.verticalCenter: parent.verticalCenter
              }
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.toggleFollowTeam(root.activeSport, modelData.value) }
          }
        }
      }
      PlainText {
        visible: text !== ""
        text: root.teamChips.hidden > 0
          ? root.teamChips.hidden + " more — search to narrow the list"
          : (root.teamChips.matches === 0 && teamSearch.text.trim() !== "" ? "No team matches this search" : "")
        color: theme.subtleText
        font.family: Style.font.family; font.pixelSize: Style.font.caption
      }
    }

    // ---- 2. FOOTBALL LEAGUES (only when Football active) ------------------
    ColumnLayout {
      visible: root.activeSport === "football"
      Layout.fillWidth: true; spacing: Style.space(6)
      PlainText {
        text: "FOOTBALL LEAGUES"
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
      }
      Flow {
        Layout.fillWidth: true; spacing: Style.space(5)
        Repeater {
          model: Model.supportedLeagues
          delegate: Rectangle {
            required property var modelData
            readonly property bool sel: !!(root.service && root.service.selectedLeagueIds && root.service.selectedLeagueIds.indexOf(String(modelData.value)) !== -1)
            implicitHeight: Style.space(24); implicitWidth: lgLbl.implicitWidth + Style.space(14)
            radius: theme.subtleRadius(5)
            color: sel ? Util.alpha(Commons.Color.accent, 0.18) : theme.surfaceColor
            border.width: 1; border.color: sel ? Commons.Color.accent : theme.hairlineColor
            PlainText { id: lgLbl; anchors.centerIn: parent; text: modelData.label; color: sel ? Commons.Color.accent : Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: sel }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.toggleFollowLeague(modelData.value) }
          }
        }
      }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 3. SMART TIME-WINDOW SPOILER SHIELD ------------------------------
    ChoiceRow {
      title: "SMART SPOILER WINDOW (HIDE RECENT RESULTS)"
      tone: theme.warningColor
      options: [{ value: 0, label: "Manual" }, { value: 4, label: "4h" }, { value: 8, label: "8h" }, { value: 12, label: "12h" }, { value: 24, label: "24h" }]
      current: root.service ? Number(root.service.spoilerWindowHours) : 0
      onPicked: function(value) { if (root.service) root.service.setPreference("spoilerWindowHours", value) }
    }

    ChoiceRow {
      title: "REFRESH WHEN NOTHING IS LIVE"
      options: Model.refreshIntervalOptions()
      current: root.service ? String(root.service.savedState.refreshMinutes) : ""
      onPicked: function(value) { if (root.service) root.service.setRefreshMinutes(value) }
    }

    ChoiceRow {
      title: "MATCHDAY HUD POSITION"
      options: Model.HUD_POSITIONS.map(function(name) { return { value: name, label: name.charAt(0).toUpperCase() + name.slice(1).replace("-", " ") } })
      current: root.service ? root.service.hudPosition : ""
      onPicked: function(value) { if (root.service) root.service.setPreference("hudPosition", value) }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 4. BROADCAST & MOTION PREFERENCES --------------------------------
    ColumnLayout {
      Layout.fillWidth: true; spacing: Style.space(4)
      Repeater {
        model: [
          { key: "antiSpoiler", label: "Anti-Spoiler Shield", desc: "Conceal live & final scores until revealed" },
          { key: "showBarTicker", label: "Live Bar Ticker", desc: "Followed live scores directly on the Omarchy bar" },
          { key: "backgroundUpdates", label: "Background Polling", desc: "Keep live alerts and Matchday HUD active when closed" },
          { key: "autoShowHudOnLive", label: "Matchday HUD On Kickoff", desc: "Show the HUD when a followed team goes live" },
          { key: "showSpotlight", label: "Hero Stage", desc: "Feature the main match above the schedule" },
          { key: "showNewsWire", label: "News Wire", desc: "Load headlines for the News tab" },
          { key: "enableNotifications", label: "Goal & Score Alerts", desc: "Desktop notifications (scrubbed when anti-spoiler is on)" },
          { key: "reduceMotion", label: "Reduce Motion", desc: "Disable live dot pulses and transition animations" },
          { key: "openf1TokenEnabled", label: "BYO OpenF1 Live Token", desc: "Uses openf1Token from sports-favorites.json (stints are free)" }
        ]
        delegate: Rectangle {
          required property var modelData
          readonly property bool checked: !!(root.service && root.service[modelData.key] === true)
          Layout.fillWidth: true
          implicitHeight: Style.space(36)
          radius: 5
          color: tMa.containsMouse ? theme.surfaceColor : "transparent"

          RowLayout {
            anchors.fill: parent; anchors.leftMargin: Style.space(4); anchors.rightMargin: Style.space(4); spacing: Style.space(8)
            ColumnLayout {
              Layout.fillWidth: true; spacing: 1
              PlainText { text: modelData.label; color: Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: true }
              PlainText { text: modelData.desc; color: theme.subtleText; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); elide: Text.ElideRight; Layout.fillWidth: true }
            }
            Rectangle {
              Layout.preferredWidth: Style.space(34); Layout.preferredHeight: Style.space(18); radius: height / 2
              color: checked ? Commons.Color.accent : theme.mutedColor(Commons.Color.foreground, 0.20)
              Rectangle {
                width: Style.space(14); height: Style.space(14); radius: width / 2
                y: Style.space(2)
                x: checked ? (parent.width - width - Style.space(2)) : Style.space(2)
                color: Commons.Color.background
                Behavior on x { NumberAnimation { duration: theme.animDuration(120) } }
              }
            }
          }
          MouseArea {
            id: tMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: if (root.service) root.service.togglePreference(modelData.key)
          }
        }
      }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 5. DIAGNOSTICS & VERSION -----------------------------------------
    RowLayout {
      Layout.fillWidth: true; spacing: Style.space(8)
      PlainText {
        text: "OmaSports v" + (root.service ? root.service.pluginVersion : "2.1.0") + " · SQLite WAL + Stdlib Worker"
        color: theme.subtleText; Layout.fillWidth: true
        font.family: Style.font.family; font.pixelSize: Style.font.caption
      }
      Rectangle {
        implicitHeight: Style.space(24); implicitWidth: diagLbl.implicitWidth + Style.space(14)
        radius: 4; color: theme.surfaceColor; border.width: 1; border.color: theme.hairlineColor
        PlainText { id: diagLbl; anchors.centerIn: parent; text: "Copy diagnostic info"; color: Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.copyDiagnosticInfo() }
      }
    }
  }
}
