import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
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
  readonly property var teamOptions: Model.teamOptionsForSport(activeSport)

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
        text: root.activeSport === "f1" ? "FOLLOWED DRIVERS" : "FOLLOWED TEAMS (" + Fmt.sportLabel(root.activeSport) + ")"
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
      }

      Flow {
        Layout.fillWidth: true
        spacing: Style.space(5)
        Repeater {
          model: root.teamOptions.slice(0, 14)
          delegate: Rectangle {
            required property var modelData
            readonly property bool followed: !!(root.service && root.service.selectedTeamIds && root.service.selectedTeamIds.indexOf(String(modelData.id)) !== -1)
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
                text: modelData.name || modelData.shortName || modelData.id
                color: followed ? Commons.Color.accent : Commons.Color.foreground
                font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: followed
                anchors.verticalCenter: parent.verticalCenter
              }
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.toggleFollowTeam(root.activeSport, modelData.id) }
          }
        }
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
            readonly property bool sel: !!(root.service && root.service.selectedLeagueIds && root.service.selectedLeagueIds.indexOf(String(modelData.id)) !== -1)
            implicitHeight: Style.space(24); implicitWidth: lgLbl.implicitWidth + Style.space(14)
            radius: theme.subtleRadius(5)
            color: sel ? Util.alpha(Commons.Color.accent, 0.18) : theme.surfaceColor
            border.width: 1; border.color: sel ? Commons.Color.accent : theme.hairlineColor
            PlainText { id: lgLbl; anchors.centerIn: parent; text: modelData.name; color: sel ? Commons.Color.accent : Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: sel }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.toggleFollowLeague(modelData.id) }
          }
        }
      }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 3. SMART TIME-WINDOW SPOILER SHIELD ------------------------------
    ColumnLayout {
      Layout.fillWidth: true; spacing: Style.space(6)
      RowLayout {
        Layout.fillWidth: true
        PlainText {
          text: "SMART SPOILER WINDOW (HIDE RECENT RESULTS)"
          color: theme.mutedText; Layout.fillWidth: true
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
        }
      }
      RowLayout {
        Layout.fillWidth: true; spacing: Style.space(5)
        Repeater {
          model: [
            { h: 0, label: "Manual" },
            { h: 4, label: "4h" },
            { h: 8, label: "8h" },
            { h: 12, label: "12h" },
            { h: 24, label: "24h" }
          ]
          delegate: Rectangle {
            required property var modelData
            readonly property bool sel: root.service && Number(root.service.spoilerWindowHours) === modelData.h
            implicitHeight: Style.space(24); implicitWidth: wLbl.implicitWidth + Style.space(14)
            radius: 4
            color: sel ? Util.alpha(theme.warningColor, 0.22) : theme.surfaceColor
            border.width: 1; border.color: sel ? theme.warningColor : theme.hairlineColor
            PlainText { id: wLbl; anchors.centerIn: parent; text: modelData.label; color: sel ? theme.warningColor : Commons.Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: sel; font.features: theme.tnumFeatures }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) { root.service.spoilerWindowHours = modelData.h; root.service.persistState() } }
          }
        }
        Item { Layout.fillWidth: true }
      }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 4. BROADCAST & MOTION PREFERENCES --------------------------------
    ColumnLayout {
      Layout.fillWidth: true; spacing: Style.space(4)
      Repeater {
        model: [
          { key: "antiSpoiler", label: "Anti-Spoiler Shield", desc: "Conceal live & final scores until revealed" },
          { key: "showBarTicker", label: "Live Bar Ticker", desc: "Rotate followed live scores directly on the Omarchy bar" },
          { key: "backgroundUpdates", label: "Background Polling", desc: "Keep live alerts and Matchday HUD active when closed" },
          { key: "enableNotifications", label: "Goal & Score Alerts", desc: "Desktop notifications (scrubbed when anti-spoiler is on)" },
          { key: "reduceMotion", label: "Reduce Motion", desc: "Disable live dot pulses and transition animations" },
          { key: "openf1TokenEnabled", label: "BYO OpenF1 Live Token", desc: "Optional user token (post-session tire stints are free)" }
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
            onClicked: {
              if (!root.service) return
              root.service[modelData.key] = !checked
              if (modelData.key === "backgroundUpdates") root.service.reconcileMonitoring()
              root.service.persistState()
            }
          }
        }
      }
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

    // ---- 5. DIAGNOSTICS & VERSION -----------------------------------------
    RowLayout {
      Layout.fillWidth: true; spacing: Style.space(8)
      PlainText {
        text: "OmaSports v" + (root.service ? root.service.pluginVersion : "2.0.0") + " · SQLite WAL + Stdlib Worker"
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
