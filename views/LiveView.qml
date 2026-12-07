import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Live Matches view: Deduplicated Hero Stage for the primary live game +
// virtualized ListView of all other in-progress matches.
Item {
  id: root

  property var service: null
  property bool twoColumn: true
  property int cursorIndex: -1
  property string expandedMatchId: ""

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var liveList: root.service ? root.service.activeSportLiveMatches : []
  readonly property var heroMatch: liveList.length > 0 ? liveList[0] : null
  readonly property var otherLive: Fmt.dedupeMatches(liveList, heroMatch ? heroMatch.id : "")

  function moveCursor(delta) {
    if (otherLive.length === 0) return
    cursorIndex = Math.max(0, Math.min(otherLive.length - 1, cursorIndex + delta))
    liveListView.positionViewAtIndex(cursorIndex, ListView.Contain)
  }

  function activateCursor() {
    if (cursorIndex < 0 || cursorIndex >= otherLive.length) return
    var id = String(otherLive[cursorIndex].id || "")
    expandedMatchId = (expandedMatchId === id) ? "" : id
  }

  ListView {
    id: liveListView
    anchors.fill: parent
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    model: root.otherLive

    header: Item {
      width: liveListView.width
      implicitHeight: liveHeroCol.implicitHeight
      height: implicitHeight
      onHeightChanged: Qt.callLater(function() { liveListView.positionViewAtBeginning() })

      ColumnLayout {
        id: liveHeroCol
        anchors.left: parent.left; anchors.right: parent.right
        spacing: Style.space(8)

        MatchSpotlight {
          visible: !!root.heroMatch
          Layout.fillWidth: true
          Layout.topMargin: Style.space(8)
          service: root.service
          match: root.heroMatch
          expanded: true
          twoColumn: root.twoColumn
        }

        PlainText {
          visible: root.otherLive.length > 0
          text: "OTHER LIVE GAMES (" + root.otherLive.length + ")"
          color: theme.subtleText
          font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
        }
      }
    }

    delegate: MatchRow {
      required property var modelData
      required property int index
      width: liveListView.width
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
      visible: root.liveList.length === 0
      anchors.centerIn: parent
      width: parent.width - Style.space(24); height: Style.space(72)
      ColumnLayout {
        anchors.centerIn: parent; spacing: Style.space(4)
        VectorIcon { Layout.alignment: Qt.AlignHCenter; name: root.service ? root.service.activeSport : "football"; iconSize: Style.space(22); color: theme.subtleText }
        PlainText {
          Layout.alignment: Qt.AlignHCenter
          text: "No games live right now"
          color: theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
