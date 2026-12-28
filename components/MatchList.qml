import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import ".."

// The one match list behind Matchday, Schedule and Live: hero stage + virtualized rows,
// keyboard cursor, empty state and bottom fade.
Item {
  id: root

  property var service: null
  property bool twoColumn: true
  property var heroMatch: null
  property bool heroExpanded: false
  property var matches: []              // already deduplicated against heroMatch
  property bool showSportBadge: false
  property Component listHeader: null   // section line between the hero and the rows
  property Component emptyContent: null // extra content below the empty text
  property string emptyText: ""
  property string emptyIcon: ""

  readonly property real scrollY: list.contentY - list.originY
  property int cursorIndex: -1
  property string expandedMatchId: ""
  // The view sticks to the top until the user scrolls: a hero that grows once its details
  // arrive must neither hide itself nor drag a reader back up.
  property bool pinned: true

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  function moveCursor(delta) {
    if (matches.length === 0) return
    cursorIndex = Math.max(0, Math.min(matches.length - 1, cursorIndex + delta))
    pinned = cursorIndex === 0
    if (pinned) list.positionViewAtBeginning()
    else list.positionViewAtIndex(cursorIndex, ListView.Contain)
  }

  function activateCursor() {
    if (cursorIndex >= 0 && cursorIndex < matches.length) toggleExpanded(matches[cursorIndex])
  }

  function toggleExpanded(match) {
    var id = String(match && match.id || "")
    expandedMatchId = expandedMatchId === id ? "" : id
  }

  function keepAtTop() { if (pinned) Qt.callLater(list.positionViewAtBeginning) }

  // Another sport is another list: start it from the top with nothing selected.
  readonly property string listSport: !root.service ? "" : (root.service.matchdayMode ? "matchday" : root.service.activeSport)
  onListSportChanged: {
    cursorIndex = -1
    expandedMatchId = ""
    pinned = true
    keepAtTop()
  }

  onMatchesChanged: {
    if (cursorIndex >= matches.length) cursorIndex = matches.length - 1
    Qt.callLater(root.syncRows)
  }
  Component.onCompleted: syncRows()

  // One switch changes `matches` several times (hero first, then the list): apply the last one.
  // Row-by-row diffing keeps a refresh in place, but blocks the shell on seasons that share
  // little: another sport or filter starts from an empty list.
  property string rowsSport: ""
  function syncRows() {
    if (rowsSport !== listSport || Math.abs(rows.values.length - matches.length) > 20) rows.values = []
    rowsSport = listSport
    rows.values = matches
  }

  ScriptModel { id: rows; objectProp: "id" }

  ListView {
    id: list
    anchors.fill: parent
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    // Keyed by id so a refresh updates rows in place instead of rebuilding them.
    model: rows
    onMovementEnded: root.pinned = atYBeginning
    onCountChanged: root.keepAtTop()

    header: Item {
      width: list.width
      implicitHeight: headerCol.implicitHeight
      height: implicitHeight
      onHeightChanged: root.keepAtTop()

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
          expanded: root.heroExpanded
          twoColumn: root.twoColumn
        }
        Loader {
          visible: !!root.listHeader
          active: visible
          Layout.fillWidth: true
          sourceComponent: root.listHeader
        }
      }
    }

    delegate: MatchRow {
      required property var modelData
      required property int index
      width: ListView.view.width
      service: root.service
      match: modelData
      showSportBadge: root.showSportBadge
      focused: index === root.cursorIndex
      expanded: root.expandedMatchId !== "" && root.expandedMatchId === matchId
      onToggleExpand: root.toggleExpanded(modelData)
    }

    footer: Item {
      readonly property bool shown: root.matches.length === 0 && root.emptyText !== ""
      visible: shown
      width: list.width
      height: shown ? (root.heroMatch ? Style.space(60) : Math.max(Style.space(120), list.height - (list.headerItem ? list.headerItem.height : 0))) : 0
      ColumnLayout {
        anchors.centerIn: parent
        width: parent.width - Style.space(32)
        spacing: Style.space(6)
        VectorIcon { visible: root.emptyIcon !== "" && !root.heroMatch; Layout.alignment: Qt.AlignHCenter; name: root.emptyIcon || "football"; iconSize: Style.space(24); color: theme.subtleText }
        PlainText {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
          text: Fmt.listStateText(root.service, root.emptyText)
          color: theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
        }
        Loader { visible: !!root.emptyContent; active: visible; Layout.alignment: Qt.AlignHCenter; sourceComponent: root.emptyContent }
      }
    }
  }

  // Bottom fade while more rows lie below the viewport
  Rectangle {
    visible: list.contentHeight > list.height + 2 && !list.atYEnd
    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
    height: Style.space(20)
    gradient: Gradient {
      GradientStop { position: 0.0; color: "transparent" }
      GradientStop { position: 1.0; color: Commons.Color.background }
    }
  }
}
