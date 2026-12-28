import QtQuick
import Quickshell
import "sports" as Sports
import "sports/components" as Components
import "sports/views" as Views

ShellRoot {
  id: root
  property var race: ({
    id: "race", sport: "f1", status: "finished", time: "2026-11-01T14:00:00Z",
    raceName: "Test Grand Prix", circuitName: "Test Circuit", locality: "Test City",
    home: { id: "race", name: "Test Grand Prix", shortName: "Test GP" },
    away: { id: "", name: "", shortName: "" },
    winner: { code: "SEC", familyName: "Secret", driverName: "Secret Driver", constructorName: "Secret Team" },
    sessions: [{ shortName: "Race", name: "Race", time: "2026-11-01T14:00:00Z" }]
  })
  property bool revealed: false

  function check(ok, message) {
    if (!ok) throw new Error("COMPAT_FAIL: " + message)
  }
  function visit(item, fn) {
    fn(item)
    const children = item.children || []
    for (let i = 0; i < children.length; i++) visit(children[i], fn)
  }
  function visibleText(item) {
    if (item.visible === false) return ""
    let result = typeof item.text === "string" ? item.text + " " : ""
    const children = item.children || []
    for (let i = 0; i < children.length; i++) result += visibleText(children[i])
    return result
  }

  Item {
    width: 600
    height: 1200
    Views.FixturesView {
      id: news
      width: 600; height: 300
      newsOnly: true
      service: stub
    }
    Sports.TeamCrest {
      id: crest
      source: "https://images.fotmob.com/image_resources/logo/teamlogo/9825.png"
      teamId: "9825"
      teamName: "Arsenal"
    }
    Sports.BarWidget { id: barWidget }
    Components.MatchRow { id: row; width: 600; service: stub; match: root.race }
    Components.MatchSpotlight { id: spotlight; width: 600; service: stub; match: root.race; expanded: true }
  }

  // The slice of Service.qml these components read; no worker, no network.
  QtObject {
    id: stub
    property bool reveal: false
    property bool antiSpoiler: true
    property bool showNewsWire: true
    property bool showSpotlight: true
    property bool reduceMotion: true
    property string activeSport: "f1"
    property string scheduleSubSection: "all"
    property string activeF1SubTab: "map"
    property string activePitchSubTab: "stats"
    property var allMatches: []
    property var featuredMatch: null
    property var leagueNews: [{ headline: '<img src="https://example.invalid/tracker">', description: "<b>Literal</b>", published: "2026-11-06T12:00:00Z" }]
    property var knownLogoKeys: ({})
    property var matchBroadcasts: ({})
    property var matchLeaders: ({})
    property var matchBundles: ({})
    property var savedState: ({})
    property var f1Live: null
    property var f1Stints: ({})
    function isMatchScoreHidden(match) { return !reveal }
    function toggleRevealScore(id) { reveal = !reveal }
    function watchDetail(id, watching) {}
  }

  Timer {
    interval: 250
    running: true
    onTriggered: {
      try {
        let literalFound = false
        root.visit(news, function(item) {
          if (typeof item.text === "string" && item.text.indexOf("<img") !== -1) {
            literalFound = true
            root.check(item.textFormat === Text.PlainText, "headline interpreted as rich text")
          }
        })
        root.check(literalFound, "headline delegate did not load")
        // The shell hides a WidgetButton with no text unless it is told otherwise.
        let barButtons = 0
        root.visit(barWidget, function(item) {
          if (item.hasVisualContent === undefined) return
          barButtons++
          root.check(item.visible && item.opacity > 0, "bar icon is invisible")
        })
        root.check(barButtons === 1, "bar button did not load")
        root.visit(crest, function(item) {
          if (item.status !== undefined && item.source !== undefined)
            root.check(!/^https?:/.test(String(item.source)), "crest bypasses cache helper")
        })
        root.check(crest.localCachePath === "", "cold cache must use the monogram")
        crest.knownLogoKeys = ({"football-9825": true})
        root.check(crest.localCachePath.indexOf("football-9825.png") !== -1, "cache publication did not reach the crest")
        for (const item of [row, spotlight]) {
          const hidden = root.visibleText(item)
          root.check(hidden.indexOf("Secret") === -1 && hidden.indexOf("SEC") === -1, "hidden F1 result leaked: " + hidden)
        }
        stub.reveal = true
        Qt.callLater(function() {
          try {
            for (const item of [row, spotlight])
              root.check(/SEC|Secret/.test(root.visibleText(item)), "explicit reveal did not show the winner")
            root.revealed = true
            cacheCheck.start()
          } catch (error) { console.error(String(error)) }
          if (!root.revealed) Qt.quit()
        })
      } catch (error) {
        console.error(String(error))
        Qt.quit()
      }
    }
  }
  Timer {
    id: cacheCheck
    interval: 200
    onTriggered: {
      try {
        let ready = false
        root.visit(crest, function(item) {
          if (item.status !== undefined && item.source !== undefined && item.status === Image.Ready) ready = true
        })
        root.check(ready, "published local crest did not load")
        console.log("COMPAT_PASS")
      } catch (error) { console.error(String(error)) }
      Qt.quit()
    }
  }
}
