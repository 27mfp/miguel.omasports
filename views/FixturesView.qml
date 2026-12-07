import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Single-Sport Schedule view (and News view when tabIndex === 3).
// Strictly deduplicates the Hero Stage match from the virtualized ListView below!
Item {
  id: root

  property var service: null
  property bool twoColumn: true
  property bool newsOnly: false
  property int cursorIndex: -1
  property string expandedMatchId: ""

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var allMatches: root.service ? root.service.allMatches : []
  readonly property var heroMatch: (!root.newsOnly && root.service && root.service.showSpotlight) ? root.service.featuredMatch : null

  readonly property var filteredMatches: {
    var base = Fmt.dedupeMatches(root.allMatches, root.heroMatch ? root.heroMatch.id : "")
    var sec = root.service ? root.service.scheduleSubSection : "all"
    if (sec === "upcoming") return base.filter(function(m) { return m.status === "upcoming" || m.status === "live" })
    if (sec === "recent") return base.filter(function(m) { return m.status === "finished" })
    return base
  }

  function moveCursor(delta) {
    if (filteredMatches.length === 0) return
    cursorIndex = Math.max(0, Math.min(filteredMatches.length - 1, cursorIndex + delta))
    scheduleList.positionViewAtIndex(cursorIndex, ListView.Contain)
  }

  function activateCursor() {
    if (cursorIndex < 0 || cursorIndex >= filteredMatches.length) return
    var id = String(filteredMatches[cursorIndex].id || "")
    expandedMatchId = (expandedMatchId === id) ? "" : id
  }

  // ---- MODE A: SCHEDULE LISTVIEW (Virtualized + Deduplicated Hero) --------
  ListView {
    id: scheduleList
    visible: !root.newsOnly
    anchors.fill: parent
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    model: root.filteredMatches

    header: Item {
      width: scheduleList.width
      implicitHeight: headerCol.implicitHeight
      height: implicitHeight
      onHeightChanged: Qt.callLater(function() { scheduleList.positionViewAtBeginning() })

      ColumnLayout {
        id: headerCol
        anchors.left: parent.left; anchors.right: parent.right
        spacing: Style.space(8)

        MatchSpotlight {
          visible: !!root.heroMatch
          Layout.fillWidth: true
          Layout.topMargin: Style.space(8)
          service: root.service
          match: root.heroMatch
          expanded: !!(root.service && root.service.spotlightExpanded)
          twoColumn: root.twoColumn
        }

        // Inline subtle section filter row
        RowLayout {
          visible: root.allMatches.length > 1
          Layout.fillWidth: true
          Layout.topMargin: Style.space(2)
          spacing: Style.space(6)

          PlainText {
            text: (root.service && root.service.activeSport === "f1") ? "SEASON CALENDAR" : "MORE MATCHES"
            color: theme.subtleText
            font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true
            Layout.fillWidth: true
          }

          Repeater {
            model: [{ id: "all", label: "All" }, { id: "upcoming", label: "Upcoming" }, { id: "recent", label: "Results" }]
            delegate: Rectangle {
              required property var modelData
              readonly property bool sel: root.service && root.service.scheduleSubSection === modelData.id
              implicitHeight: Style.space(18); implicitWidth: sLbl.implicitWidth + Style.space(8); radius: 3
              color: sel ? theme.elevatedColor : "transparent"
              PlainText { id: sLbl; anchors.centerIn: parent; text: modelData.label; color: sel ? Commons.Color.accent : theme.subtleText; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: sel }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.scheduleSubSection = modelData.id }
            }
          }
        }
      }
    }

    delegate: MatchRow {
      required property var modelData
      required property int index
      width: scheduleList.width
      service: root.service
      match: modelData
      focused: index === root.cursorIndex
      expanded: root.expandedMatchId === String(modelData && modelData.id || "")
      onToggleExpand: {
        var id = String(modelData && modelData.id || "")
        root.expandedMatchId = (root.expandedMatchId === id) ? "" : id
      }
    }

    Item {
      visible: !root.heroMatch && root.filteredMatches.length === 0
      anchors.centerIn: parent
      width: parent.width - Style.space(24); height: Style.space(60)
      PlainText {
        anchors.centerIn: parent
        text: (root.service && root.service.loading) ? "Loading live broadcast slate…" : "No fixtures scheduled in this window"
        color: theme.mutedText
        font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
      }
    }
  }

  // Subtle bottom fade when more rows lie below the viewport (prevents sliced-row edge artifacts)
  Rectangle {
    visible: !root.newsOnly && scheduleList.contentHeight > scheduleList.height + 2 && (scheduleList.contentY + scheduleList.height < scheduleList.contentHeight - 2)
    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
    height: Style.space(22)
    gradient: Gradient {
      GradientStop { position: 0.0; color: "transparent" }
      GradientStop { position: 1.0; color: Commons.Color.background }
    }
  }

  // ---- MODE B: NEWS WIRE LISTVIEW (when tabIndex === 3) -------------------
  ListView {
    id: newsList
    visible: root.newsOnly
    anchors.fill: parent
    anchors.topMargin: Style.space(8)
    clip: true
    spacing: Style.space(8)
    boundsBehavior: Flickable.StopAtBounds
    model: (root.service && root.service.leagueNews) ? root.service.leagueNews : []

    delegate: Rectangle {
      required property var modelData
      width: newsList.width
      implicitHeight: nCol.implicitHeight + Style.space(14)
      radius: theme.subtleRadius(6)
      color: nMa.containsMouse ? theme.elevatedColor : theme.surfaceColor
      border.width: 1; border.color: theme.hairlineColor

      ColumnLayout {
        id: nCol
        anchors.fill: parent; anchors.margins: Style.space(8); spacing: Style.space(4)
        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(6)
          PlainText {
            text: modelData.headline || ""
            color: Commons.Color.foreground
            Layout.fillWidth: true; wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
            font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; font.bold: true
          }
          VectorIcon { name: "external"; iconSize: Style.space(11); color: Commons.Color.accent }
        }
        PlainText {
          visible: !!(modelData.description)
          text: modelData.description || ""
          color: theme.mutedText
          Layout.fillWidth: true; wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
          font.family: Style.font.family; font.pixelSize: Style.font.caption
        }
      }
      MouseArea {
        id: nMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
        onClicked: if (root.service && modelData.url) root.service.openExternalUrl(modelData.url)
      }
    }

    PlainText {
      visible: newsList.count === 0
      anchors.centerIn: parent
      text: "No headlines available for this league"
      color: theme.mutedText
      font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
    }
  }
}
