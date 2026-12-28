import QtQuick
import qs.Commons
import qs.Commons as Commons
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Unified Matchday view across all followed teams & drivers from all 6 sports.
MatchList {
  id: root

  readonly property var feedMatches: root.service ? root.service.matchdayMatches : []
  readonly property bool follows: !!(root.service && root.service.hasFollowedTeams)

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  heroMatch: (root.service && root.service.showSpotlight && feedMatches.length > 0) ? feedMatches[0] : null
  heroExpanded: !!(root.service && root.service.spotlightExpanded)
  matches: Fmt.dedupeMatches(feedMatches, heroMatch ? heroMatch.id : "")
  showSportBadge: true
  emptyIcon: "matchday"
  emptyText: feedMatches.length > 0 ? "" : (follows ? "No matches match this filter" : "Follow teams or drivers to build your Matchday")

  listHeader: matches.length > 0 ? sectionLabel : null
  emptyContent: follows ? null : followButton

  Component {
    id: sectionLabel
    PlainText {
      text: "FOLLOWED ACROSS ALL SPORTS (" + root.matches.length + ")"
      color: theme.subtleText
      font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
    }
  }

  Component {
    id: followButton
    Rectangle {
      implicitHeight: Style.space(26); implicitWidth: addTxt.implicitWidth + Style.space(18)
      radius: theme.subtleRadius(6); color: Util.alpha(Commons.Color.accent, 0.18); border.width: 1; border.color: Commons.Color.accent
      PlainText { id: addTxt; anchors.centerIn: parent; text: "+ Follow Teams"; color: Commons.Color.accent; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (root.service) root.service.showingSettings = true }
    }
  }
}
