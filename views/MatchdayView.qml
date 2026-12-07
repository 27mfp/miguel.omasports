import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Unified ★ Matchday view across all followed teams & drivers from all 6 sports.
// Uses deduplicated Hero Stage + virtualized ListView (NO Repeater over match lists!).
Item {
  id: root

  property var service: null
  property bool twoColumn: true
  property int cursorIndex: -1
  property string expandedMatchId: ""

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var feedMatches: root.service ? root.service.matchdayMatches : []
  readonly property var heroMatch: (root.service && root.service.showSpotlight && feedMatches.length > 0) ? feedMatches[0] : null
  readonly property var listMatches: Fmt.dedupeMatches(feedMatches, heroMatch ? heroMatch.id : "")

  function moveCursor(delta) {
    if (listMatches.length === 0) return
    cursorIndex = Math.max(0, Math.min(listMatches.length - 1, cursorIndex + delta))
    matchList.positionViewAtIndex(cursorIndex, ListView.Contain)
  }

  function activateCursor() {
    if (cursorIndex < 0 || cursorIndex >= listMatches.length) return
    var id = String(listMatches[cursorIndex].id || "")
    expandedMatchId = (expandedMatchId === id) ? "" : id
  }

  ListView {
    id: matchList
    anchors.fill: parent
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    model: root.listMatches

    header: Item {
      width: matchList.width
      implicitHeight: heroHolder.implicitHeight
      height: implicitHeight
      onHeightChanged: Qt.callLater(function() { matchList.positionViewAtBeginning() })

      ColumnLayout {
        id: heroHolder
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

        // Section label for remaining followed games
        PlainText {
          visible: root.listMatches.length > 0
          Layout.topMargin: Style.space(2)
          text: "FOLLOWED ACROSS ALL SPORTS (" + root.listMatches.length + ")"
          color: theme.subtleText
          font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
        }
      }
    }

    delegate: MatchRow {
      required property var modelData
      required property int index
      width: matchList.width
      service: root.service
      match: modelData
      showSportBadge: true
      focused: index === root.cursorIndex
      expanded: root.expandedMatchId === String(modelData && modelData.id || "")
      onToggleExpand: {
        var id = String(modelData && modelData.id || "")
        root.expandedMatchId = (root.expandedMatchId === id) ? "" : id
      }
    }

    // Empty state when user follows no teams yet
    Item {
      visible: root.feedMatches.length === 0
      anchors.centerIn: parent
      width: parent.width - Style.space(32)
      height: emptyCol.implicitHeight

      ColumnLayout {
        id: emptyCol; anchors.centerIn: parent; spacing: Style.space(6)
        VectorIcon { Layout.alignment: Qt.AlignHCenter; name: "matchday"; iconSize: Style.space(24); color: theme.subtleText }
        PlainText {
          Layout.alignment: Qt.AlignHCenter
          text: root.service && root.service.hasFollowedTeams ? "No matches match this filter" : "Follow teams or drivers to build your Matchday"
          color: theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.bodySmall
        }
        Rectangle {
          Layout.alignment: Qt.AlignHCenter
          implicitHeight: Style.space(26); implicitWidth: addTxt.implicitWidth + Style.space(18)
          radius: theme.subtleRadius(6); color: Util.alpha(Commons.Color.accent, 0.18); border.width: 1; border.color: Commons.Color.accent
          PlainText { id: addTxt; anchors.centerIn: parent; text: "+ Follow Teams"; color: Commons.Color.accent; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.showingSettings = true }
        }
      }
    }
  }

  // Subtle bottom fade when more followed games lie below the viewport
  Rectangle {
    visible: matchList.contentHeight > matchList.height + 2 && (matchList.contentY + matchList.height < matchList.contentHeight - 2)
    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
    height: Style.space(20)
    gradient: Gradient {
      GradientStop { position: 0.0; color: "transparent" }
      GradientStop { position: 1.0; color: Commons.Color.background }
    }
  }
}
