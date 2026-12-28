import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../SportsModel.js" as Model
import "../assets/SportsAtlas.js" as Atlas
import "../stores/Formatters.js" as Fmt
import ".."

// Broadcast Standings Table:
// - Proportional GridLayout/RowLayout columns (100% immune to 1.5x/2x scale clipping!)
// - Left-rail qualification/relegation zone stripes
// - F1 3px constructor livery vertical bars + leader points-gap delta
// - Inline 5-dot Football form strip (W/D/L)
// - Tabular numerals everywhere
ColumnLayout {
  id: root

  property var service: null
  property bool twoColumn: true

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property string sport: root.service ? root.service.activeSport : "football"
  readonly property bool isF1: sport === "f1"
  readonly property bool isFootball: sport === "football"
  readonly property var standingsMap: root.service ? (root.service.standingsMap || ({})) : ({})
  readonly property var groupNames: Object.keys(standingsMap)
  readonly property string activeGroup: {
    if (root.service && root.service.standingsGroup && standingsMap[root.service.standingsGroup]) {
      return root.service.standingsGroup
    }
    return groupNames.length > 0 ? groupNames[0] : ""
  }
  readonly property var rows: activeGroup && standingsMap[activeGroup] ? standingsMap[activeGroup] : []
  readonly property real leaderPts: rows.length > 0 ? points(rows[0]) : 0

  readonly property bool showForm: isFootball && twoColumn && rows.some(function(r) { return !!(r.form && r.form.length > 0) })

  // F1 half points are real ("12.5 PTS").
  function points(row) { return parseFloat(row.pts) || 0 }

  function moveCursor(delta) {
    stList.contentY = Math.max(0, Math.min(Math.max(0, stList.contentHeight - stList.height), stList.contentY + delta * Style.space(60)))
  }

  spacing: Style.space(6)

  // Group / Conference / Drivers-Constructors selector strip
  Flow {
    visible: root.groupNames.length > 1
    Layout.fillWidth: true
    Layout.topMargin: Style.space(8)
    spacing: Style.space(4)

    Repeater {
      model: root.groupNames
      delegate: Rectangle {
        required property string modelData
        readonly property bool active: root.activeGroup === modelData
        implicitHeight: Style.space(22)
        implicitWidth: Math.min(Style.space(180), grpLbl.implicitWidth + Style.space(14))
        radius: 4
        color: active ? Util.alpha(Commons.Color.accent, 0.18) : theme.surfaceColor
        border.width: active ? 1 : 0; border.color: Util.alpha(Commons.Color.accent, 0.5)

        PlainText {
          id: grpLbl; anchors.centerIn: parent; width: parent.width - Style.space(8)
          horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
          text: modelData
          color: active ? Commons.Color.accent : theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: active
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.setStandingsGroup(modelData) }
      }
    }
  }

  // Proportional Table Header (GridLayout — never clips at 1.5x or 2x!)
  GridLayout {
    visible: root.rows.length > 0
    Layout.fillWidth: true
    Layout.topMargin: root.groupNames.length > 1 ? Style.space(2) : Style.space(8)
    Layout.leftMargin: Style.space(6)
    Layout.rightMargin: Style.space(6)
    columns: root.isF1 ? 5 : (root.isFootball ? 7 : 6)
    columnSpacing: Style.space(6)

    PlainText { text: "#"; color: theme.subtleText; Layout.preferredWidth: Style.space(20); font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { text: root.isF1 ? (root.activeGroup === "Constructors" ? "TEAM" : "DRIVER") : "TEAM"; color: theme.subtleText; Layout.fillWidth: true; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }

    // Football extra columns: P, W-D-L, GD, FORM, PTS
    PlainText { visible: root.isFootball; text: "P"; color: theme.subtleText; Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: root.isFootball; text: "W-D-L"; color: theme.subtleText; Layout.preferredWidth: Style.space(46); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: root.isFootball; text: "GD"; color: theme.subtleText; Layout.preferredWidth: Style.space(28); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: root.showForm; text: "FORM"; color: theme.subtleText; Layout.preferredWidth: Style.space(48); horizontalAlignment: Text.AlignHCenter; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }

    // F1 columns: TEAM/WINS, GAP, PTS
    PlainText { visible: root.isF1; text: "WINS"; color: theme.subtleText; Layout.preferredWidth: Style.space(32); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: root.isF1; text: "GAP"; color: theme.subtleText; Layout.preferredWidth: Style.space(34); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }

    // ESPN columns: W, L, PCT, DIFF
    PlainText { visible: !root.isF1 && !root.isFootball; text: "W"; color: theme.subtleText; Layout.preferredWidth: Style.space(24); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: !root.isF1 && !root.isFootball; text: "L"; color: theme.subtleText; Layout.preferredWidth: Style.space(24); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
    PlainText { visible: !root.isF1 && !root.isFootball; text: "PCT"; color: theme.subtleText; Layout.preferredWidth: Style.space(36); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }

    PlainText { text: root.isF1 || root.isFootball || root.sport === "nhl" ? "PTS" : "GB"; color: Commons.Color.accent; Layout.preferredWidth: Style.space(42); horizontalAlignment: Text.AlignRight; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
  }

  Rectangle { visible: root.rows.length > 0; Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.hairlineColor }

  // Virtualized Standings ListView
  ListView {
    id: stList
    Layout.fillWidth: true
    Layout.fillHeight: true
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    model: root.rows

    PlainText {
      visible: root.rows.length === 0
      anchors.centerIn: parent
      width: parent.width - Style.space(32); horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
      text: Fmt.listStateText(root.service, "No standings published for this competition")
      color: theme.mutedText
      font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
    }

    delegate: Item {
      id: stRow
      required property var modelData
      required property int index

      readonly property bool isFav: !!(root.service && Model.isStandingsRowFavorite(modelData, root.service.selectedTeamIds, ""))
      readonly property real pointsNum: root.points(modelData)
      readonly property real gapPts: Math.max(0, root.leaderPts - pointsNum)
      readonly property color railColor: {
        if (root.isF1) return theme.colorFromHex(Atlas.constructorColor(modelData.teamId || modelData.teamName || modelData.id), Commons.Color.accent)
        if (modelData.zone === "europe") return theme.zoneColor
        if (modelData.zone === "playin") return theme.warningColor
        if (modelData.zone === "relegation") return theme.negativeColor
        return "transparent"
      }

      width: stList.width
      height: Style.space(30)

      Rectangle {
        anchors.fill: parent
        color: isFav ? Util.alpha(Commons.Color.accent, 0.12) : (index % 2 === 1 ? theme.mutedColor(Commons.Color.foreground, 0.025) : "transparent")
      }

      // 3px Left-rail zone stripe OR F1 constructor livery bar
      Rectangle {
        x: 0; y: Style.space(4); width: 3; height: parent.height - Style.space(8); radius: 1.5
        color: railColor
      }

      GridLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(6)
        anchors.rightMargin: Style.space(6)
        columns: root.isF1 ? 5 : (root.isFootball ? 7 : 6)
        columnSpacing: Style.space(6)

        // Position
        PlainText {
          text: String(modelData.pos || (index + 1))
          color: (index === 0) ? Commons.Color.accent : theme.mutedText
          Layout.preferredWidth: Style.space(20)
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: index < 3 || isFav; font.features: theme.tnumFeatures
        }

        // Team / Driver Identity (Crest or Flag + Name)
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(6)
          FlagBadge {
            visible: root.isF1 && !!(modelData.flag)
            flag: modelData.flag || ""
            flagWidth: Style.space(18)
          }
          TeamCrest {
            visible: !root.isF1
            crestSize: Style.space(18)
            sport: root.sport
            teamId: String(modelData.id || "")
            teamName: String(modelData.name || "")
            abbr: String(modelData.abbr || "")
            knownLogoKeys: root.service ? root.service.knownLogoKeys : ({})
          }
          PlainText {
            text: String(modelData.shortName || modelData.name || "") + (root.isF1 && modelData.teamName && root.activeGroup === "Drivers" && root.twoColumn ? (" · " + modelData.teamName) : "")
            color: isFav ? Commons.Color.accent : Commons.Color.foreground
            Layout.fillWidth: true; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: isFav || index === 0
          }
        }

        // Football cells
        PlainText {
          visible: root.isFootball; text: String(modelData.played || 0); color: theme.mutedText
          Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        PlainText {
          visible: root.isFootball; text: (modelData.wins || 0) + "-" + (modelData.draws || 0) + "-" + (modelData.losses || 0); color: theme.subtleText
          Layout.preferredWidth: Style.space(46); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        PlainText {
          visible: root.isFootball
          text: (Number(modelData.gd) > 0 ? "+" : "") + String(modelData.gd || 0)
          color: Number(modelData.gd) > 0 ? theme.positiveColor : (Number(modelData.gd) < 0 ? theme.negativeColor : theme.mutedText)
          Layout.preferredWidth: Style.space(28); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        // Inline 5-dot Form Strip
        RowLayout {
          visible: root.showForm
          Layout.preferredWidth: Style.space(48)
          Layout.minimumWidth: Style.space(48)
          Layout.maximumWidth: Style.space(48)
          Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
          spacing: Style.space(3)
          Repeater {
            model: (stRow.modelData && stRow.modelData.form && stRow.modelData.form.length > 0) ? stRow.modelData.form : []
            delegate: Rectangle {
              required property var modelData
              Layout.preferredWidth: Style.space(6)
              Layout.preferredHeight: Style.space(6)
              radius: Style.space(3)
              color: String(modelData) === "W" ? theme.positiveColor : (String(modelData) === "D" ? theme.warningColor : theme.negativeColor)
            }
          }
        }

        // F1 cells
        PlainText {
          visible: root.isF1; text: String(modelData.wins || 0); color: theme.mutedText
          Layout.preferredWidth: Style.space(32); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        PlainText {
          visible: root.isF1; text: index === 0 ? "LDR" : ("-" + gapPts); color: index === 0 ? theme.podiumColor : theme.subtleText
          Layout.preferredWidth: Style.space(34); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }

        // ESPN cells
        PlainText {
          visible: !root.isF1 && !root.isFootball; text: String(modelData.wins || 0); color: Commons.Color.foreground
          Layout.preferredWidth: Style.space(24); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        PlainText {
          visible: !root.isF1 && !root.isFootball; text: String(modelData.losses || 0); color: theme.mutedText
          Layout.preferredWidth: Style.space(24); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }
        PlainText {
          visible: !root.isF1 && !root.isFootball; text: String(modelData.pct || ".000"); color: theme.subtleText
          Layout.preferredWidth: Style.space(36); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
        }

        // Points / Games Behind column
        PlainText {
          text: root.isF1
            ? String(pointsNum)
            : (root.isFootball || root.sport === "nhl" ? String(modelData.pts || "0") : String(modelData.gb || "–"))
          color: Commons.Color.foreground
          Layout.preferredWidth: Style.space(42); horizontalAlignment: Text.AlignRight
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: true; font.features: theme.tnumFeatures
        }
      }

      Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.hairlineColor; opacity: 0.6 }
    }
  }
}
