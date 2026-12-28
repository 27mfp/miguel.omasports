import QtQuick
import qs.Commons
import "../stores/Formatters.js" as Fmt
import "../components"
import ".."

// Live Matches view: hero stage for the primary live game + every other one in progress.
MatchList {
  id: root

  readonly property var liveList: root.service ? root.service.activeSportLiveMatches : []

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  heroMatch: liveList.length > 0 ? liveList[0] : null
  heroExpanded: true
  matches: Fmt.dedupeMatches(liveList, heroMatch ? heroMatch.id : "")
  emptyIcon: root.service ? root.service.activeSport : "football"
  emptyText: liveList.length > 0 ? "" : "No games live right now"
  listHeader: matches.length > 0 ? sectionLabel : null

  Component {
    id: sectionLabel
    PlainText {
      text: "OTHER LIVE GAMES (" + root.matches.length + ")"
      color: theme.subtleText
      font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
    }
  }
}
