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

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var allMatches: root.service ? root.service.allMatches : []
  readonly property var heroMatch: (root.service && root.service.showSpotlight) ? root.service.featuredMatch : null

  readonly property var filteredMatches: {
    var base = Fmt.dedupeMatches(root.allMatches, root.heroMatch ? root.heroMatch.id : "")
    var sec = root.service ? root.service.scheduleSubSection : "all"
    // The F1 calendar reads as a season; everything else starts at what matters now.
    if (sec === "recent" || !root.service || root.service.activeSport !== "f1") base = Fmt.byRelevance(base)
    if (sec === "upcoming") return base.filter(function(m) { return m.status === "upcoming" || m.status === "live" })
    if (sec === "recent") return base.filter(function(m) { return m.status === "finished" })
    return base
  }

  readonly property real scrollY: newsOnly ? newsList.contentY - newsList.originY : scheduleList.scrollY

  // The keyboard drives whichever list is on screen.
  function moveCursor(delta) {
    if (!root.newsOnly) { scheduleList.moveCursor(delta); return }
    if (newsList.count === 0) return
    newsList.currentIndex = Math.max(0, Math.min(newsList.count - 1, newsList.currentIndex + delta))
    newsList.positionViewAtIndex(newsList.currentIndex, ListView.Contain)
  }

  function activateCursor() {
    if (!root.newsOnly) scheduleList.activateCursor()
    else if (newsList.currentIndex >= 0) openNews(newsList.model[newsList.currentIndex])
  }

  function openNews(item) {
    if (root.service && item && item.url) root.service.openExternalUrl(item.url)
  }

  // ---- MODE A: SCHEDULE (Virtualized + Deduplicated Hero) -----------------
  MatchList {
    id: scheduleList
    visible: !root.newsOnly
    anchors.fill: parent
    service: root.service
    twoColumn: root.twoColumn
    heroMatch: root.newsOnly ? null : root.heroMatch
    heroExpanded: !!(root.service && root.service.spotlightExpanded)
    matches: root.newsOnly ? [] : root.filteredMatches
    listHeader: root.allMatches.length > 1 ? sectionFilter : null
    emptyIcon: root.service ? root.service.activeSport : "football"
    emptyText: {
      if (root.filteredMatches.length > 0 || (root.heroMatch && root.allMatches.length <= 1)) return ""
      return root.allMatches.length > 0 ? "No matches in this section" : "No fixtures scheduled in this window"
    }
  }

  Component {
    id: sectionFilter
    RowLayout {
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

    currentIndex: -1
    onCountChanged: currentIndex = -1 // a ListView selects its first row when the model arrives

    delegate: Rectangle {
      required property var modelData
      required property int index
      width: newsList.width
      implicitHeight: nCol.implicitHeight + Style.space(14)
      radius: theme.subtleRadius(6)
      color: (nMa.containsMouse || index === newsList.currentIndex) ? theme.elevatedColor : theme.surfaceColor
      border.width: 1; border.color: index === newsList.currentIndex ? Commons.Color.accent : theme.hairlineColor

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
        onClicked: root.openNews(modelData)
      }
    }

    PlainText {
      visible: newsList.count === 0
      anchors.centerIn: parent
      width: parent.width - Style.space(32); horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
      text: root.service && !root.service.showNewsWire
        ? "The news wire is turned off in Settings"
        : Fmt.listStateText(root.service, "No headlines available for this league")
      color: theme.mutedText
      font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
    }
  }
}
