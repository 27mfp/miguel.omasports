import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import ".."
import "../stores/Formatters.js" as Formatters

// Football Broadcast Pitch Stage (GPU Shape.CurveRenderer):
// - 90' timeline ribbon with goal & red-card ticks positioned at exact minutes
// - Amber VAR check banner when hasPendingVAR is active
// - Sub-toggle: Overview (possession/xG/SoT + scorers) | Momentum & Shotmap | Lineup
Item {
  id: root

  property var service: null
  property var match: null
  property bool scoreHidden: false
  property string activeSubTab: "overview" // "overview" | "momentum" | "lineup"
  property string statsPeriod: "all"       // "all" | "firstHalf" | "secondHalf"

  readonly property string matchId: root.match ? String(root.match.id || "") : ""
  readonly property string pageUrl: root.match ? String(root.match.pageUrl || "") : ""
  readonly property var bundle: (root.service && root.service.matchBundles[root.matchId]) || null
  readonly property var details: root.bundle ? root.bundle.details : null     // { stadium, halftimeScore, hasPendingVAR, ... }
  readonly property var events: root.bundle ? root.bundle.events : null       // { goals: [{minute, minuteNum, player, assist, isHome}], redCards: [...] }
  readonly property var stats: root.bundle ? root.bundle.stats : null         // { possession:[h,a], xG:[h,a], shotsOnTarget:[h,a], all, firstHalf, secondHalf }
  readonly property var momentum: (root.bundle && root.bundle.momentum) || [] // [{ minute, value }] (-100..+100)
  readonly property var shotmap: (root.bundle && root.bundle.shotmap) || []   // [{ x, y, xG, isGoal, isHome, minute, player }]
  readonly property var lineup: root.bundle ? root.bundle.lineup : null       // { home: { formation, players: [...] }, away: {...} }
  readonly property bool hasLineup: !!(root.lineup && (teamPlayers("home").length > 0 || teamPlayers("away").length > 0))
  readonly property bool hasEvents: !!(root.events && ((root.events.goals && root.events.goals.length > 0) || (root.events.redCards && root.events.redCards.length > 0)))

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  function teamPlayers(side) {
    var team = root.lineup ? root.lineup[side] : null
    return (team && team.players) ? team.players.slice(0, 11) : []
  }

  // The stage owns its detail subscription, so every host only passes service + match.
  // Nothing is requested while the score is hidden.
  property var _watched: null
  function syncWatch() {
    var want = root.service && !root.scoreHidden && root.matchId && root.pageUrl
    if (_watched && want && _watched.service === root.service && _watched.id === root.matchId) return
    var previous = _watched
    _watched = want ? { service: root.service, id: root.matchId } : null
    if (previous && previous.service) previous.service.watchDetail(previous.id, false)
    if (_watched) _watched.service.watchDetail(_watched.id, true)
  }
  onServiceChanged: syncWatch()
  onMatchIdChanged: syncWatch()
  onPageUrlChanged: syncWatch()
  onScoreHiddenChanged: syncWatch()
  Component.onCompleted: syncWatch()
  Component.onDestruction: if (_watched && _watched.service) _watched.service.watchDetail(_watched.id, false)

  // One line for every state in which the active tab has nothing to draw.
  readonly property string statusText: {
    if (root.scoreHidden) return "Match details are hidden with the score."
    var state = root.bundle ? String(root.bundle.state || "ready") : ""
    var upcoming = !!(root.match && root.match.status === "upcoming")
    if (state === "loading") return "Loading match details…"
    if (state === "unavailable") return "Match details are unavailable right now."
    if (!root.pageUrl && !root.bundle) return "No details published for this match."
    if (root.activeSubTab === "lineup") {
      if (root.hasLineup) return ""
      return upcoming ? "Lineups are published about an hour before kickoff." : "No lineup published for this match."
    }
    var empty = root.activeSubTab === "momentum"
      ? (root.momentum.length === 0 && root.shotmap.length === 0)
      : (root.statRows.length === 0 && !root.hasEvents)
    if (!empty) return ""
    return upcoming ? "Stats appear once the match starts." : "No stats published for this match."
  }

  readonly property var statRows: {
    var s = root.activeStats
    if (!s) return []
    var rows = []
    if (s.possession) rows.push({ label: "Possession", h: s.possession[0] + "%", a: s.possession[1] + "%", ratio: (Number(s.possession[0]) || 50) / 100.0 })
    if (s.xG) {
      var hx = parseFloat(s.xG[0]) || 0, ax = parseFloat(s.xG[1]) || 0
      rows.push({ label: "Expected Goals (xG)", h: String(s.xG[0]), a: String(s.xG[1]), ratio: (hx + ax) > 0 ? hx / (hx + ax) : 0.5 })
    }
    if (s.shotsOnTarget) {
      var hs = Number(s.shotsOnTarget[0]) || 0, as_ = Number(s.shotsOnTarget[1]) || 0
      rows.push({ label: "Shots on Target", h: String(hs), a: String(as_), ratio: (hs + as_) > 0 ? hs / (hs + as_) : 0.5 })
    }
    return rows
  }

  implicitHeight: col.implicitHeight
  height: implicitHeight

  readonly property bool hasPendingVAR: !!(root.details && root.details.hasPendingVAR)
  readonly property int currentMinute: {
    var lt = String(root.match && root.match.liveTime || "")
    if (lt.toUpperCase().indexOf("HT") !== -1) return 45
    var m = lt.match(/(\d+)/)
    if (m) return Math.min(95, Math.max(0, parseInt(m[1], 10)))
    return (root.match && root.match.status === "finished") ? 90 : 0
  }
  readonly property var activeStats: {
    if (!root.stats) return null
    if (root.statsPeriod === "firstHalf" && root.stats.firstHalf && Object.keys(root.stats.firstHalf).length > 0) return root.stats.firstHalf
    if (root.statsPeriod === "secondHalf" && root.stats.secondHalf && Object.keys(root.stats.secondHalf).length > 0) return root.stats.secondHalf
    return root.stats.all && Object.keys(root.stats.all).length > 0 ? root.stats.all : root.stats
  }

  ColumnLayout {
    id: col
    anchors.left: parent.left
    anchors.right: parent.right
    spacing: Style.space(8)

    // Amber VAR review alert banner
    Rectangle {
      visible: root.hasPendingVAR
      Layout.fillWidth: true
      implicitHeight: Style.space(24)
      radius: theme.subtleRadius(6)
      color: Util.alpha(theme.varAmberColor, 0.16)
      border.width: 1
      border.color: Util.alpha(theme.varAmberColor, 0.65)

      RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(6)
        Rectangle {
          Layout.preferredWidth: Style.space(6); Layout.preferredHeight: Style.space(6); radius: width / 2
          color: theme.varAmberColor
        }
        PlainText {
          text: "VAR CHECK IN PROGRESS"
          color: theme.varAmberColor
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
          Layout.fillWidth: true
        }
      }
    }

    // 0' - 45' - 90' Match Timeline Ribbon with exact minute ticks
    Item {
      visible: !root.scoreHidden && (root.currentMinute > 0 || root.hasEvents)
      Layout.fillWidth: true
      implicitHeight: Style.space(28)

      // Track background
      Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: Style.space(4)
        radius: height / 2
        color: theme.mutedColor(Commons.Color.foreground, 0.14)

        // Elapsed fill
        Rectangle {
          width: Math.max(0, Math.min(parent.width, parent.width * (Math.min(90, root.currentMinute) / 90.0)))
          height: parent.height
          radius: height / 2
          color: Commons.Color.accent
        }

        // Half-time tick
        Rectangle {
          x: Math.round(parent.width * 0.5)
          y: -Style.space(3)
          width: 1
          height: parent.height + Style.space(6)
          color: theme.mutedColor(Commons.Color.foreground, 0.35)
        }

        // Goal ticks (home above, away below)
        Repeater {
          model: (root.events && root.events.goals) ? root.events.goals : []
          delegate: Rectangle {
            required property var modelData
            readonly property real pct: Math.min(90, Math.max(1, Number(modelData.minuteNum || parseInt(modelData.minute, 10) || 45))) / 90.0
            x: Math.round(pct * track.width) - width / 2
            y: modelData.isHome ? -Style.space(8) : Style.space(6)
            width: Style.space(6)
            height: Style.space(6)
            radius: width / 2
            color: modelData.isHome ? Commons.Color.accent : theme.positiveColor
            border.width: 1
            border.color: Commons.Color.background
          }
        }

        // Red card ticks
        Repeater {
          model: (root.events && root.events.redCards) ? root.events.redCards : []
          delegate: Rectangle {
            required property var modelData
            readonly property real pct: Math.min(90, Math.max(1, Number(modelData.minuteNum || parseInt(modelData.minute, 10) || 45))) / 90.0
            x: Math.round(pct * track.width) - width / 2
            y: modelData.isHome ? -Style.space(8) : Style.space(6)
            width: Style.space(5)
            height: Style.space(7)
            radius: 1
            color: theme.negativeColor
          }
        }
      }

      PlainText {
        anchors.left: parent.left; anchors.bottom: parent.bottom
        text: "0'"; color: theme.subtleText
        font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.features: theme.tnumFeatures
      }
      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom
        text: "HT"; color: theme.subtleText
        font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1)
      }
      PlainText {
        anchors.right: parent.right; anchors.bottom: parent.bottom
        text: "90'"; color: theme.subtleText
        font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.features: theme.tnumFeatures
      }
    }

    // Sub-tab bar: Overview | Momentum & Shotmap | Lineup
    RowLayout {
      visible: !root.scoreHidden
      Layout.fillWidth: true
      spacing: Style.space(4)

      Repeater {
        model: [
          { id: "overview", label: "Overview" },
          { id: "momentum", label: "Momentum & xG" },
          { id: "lineup", label: "Lineup" }
        ]
        delegate: Rectangle {
          required property var modelData
          readonly property bool active: root.activeSubTab === modelData.id
          implicitHeight: Style.space(22)
          implicitWidth: subLbl.implicitWidth + Style.space(14)
          radius: theme.subtleRadius(5)
          color: active ? Util.alpha(Commons.Color.accent, 0.18) : "transparent"
          border.width: active ? 1 : 0
          border.color: Util.alpha(Commons.Color.accent, 0.45)

          PlainText {
            id: subLbl
            anchors.centerIn: parent
            text: modelData.label
            color: active ? Commons.Color.accent : theme.mutedText
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: active
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.activeSubTab = modelData.id
          }
        }
      }

      Item { Layout.fillWidth: true }

      // Period selector (All / 1H / 2H) on Overview when period stats exist
      Row {
        visible: root.activeSubTab === "overview" && !!root.stats && (!!root.stats.firstHalf || !!root.stats.secondHalf)
        spacing: Style.space(2)
        Repeater {
          model: [{ id: "all", label: "All" }, { id: "firstHalf", label: "1H" }, { id: "secondHalf", label: "2H" }]
          delegate: Rectangle {
            required property var modelData
            readonly property bool sel: root.statsPeriod === modelData.id
            implicitWidth: pLbl.implicitWidth + Style.space(8)
            implicitHeight: Style.space(18)
            radius: 3
            color: sel ? theme.elevatedColor : "transparent"
            PlainText {
              id: pLbl
              anchors.centerIn: parent
              text: modelData.label
              color: sel ? Commons.Color.foreground : theme.subtleText
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: sel
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.statsPeriod = modelData.id }
          }
        }
      }
    }

    // ---- SUB-TAB 1: OVERVIEW (Stats + Scorers) ----------------------------
    ColumnLayout {
      visible: !root.scoreHidden && root.activeSubTab === "overview"
      Layout.fillWidth: true
      spacing: Style.space(6)

      // Compact stat comparison bars (Possession, xG, Shots on Target)
      ColumnLayout {
        visible: root.statRows.length > 0
        Layout.fillWidth: true
        spacing: Style.space(5)

        Repeater {
          model: root.statRows
          delegate: ColumnLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(2)
            RowLayout {
              Layout.fillWidth: true
              PlainText {
                text: modelData.h; color: Commons.Color.foreground
                font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
              }
              PlainText {
                text: modelData.label; color: theme.mutedText; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                font.family: Style.font.family; font.pixelSize: Style.font.caption
              }
              PlainText {
                text: modelData.a; color: Commons.Color.foreground
                font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
              }
            }
            Rectangle {
              Layout.fillWidth: true; Layout.preferredHeight: Style.space(4); radius: 2
              color: theme.mutedColor(Commons.Color.foreground, 0.14)
              Rectangle {
                width: Math.max(2, Math.round(parent.width * Math.max(0.05, Math.min(0.95, modelData.ratio))))
                height: parent.height; radius: 2
                color: Commons.Color.accent
              }
            }
          }
        }
      }

      // Goal scorers & red cards two-column strip
      RowLayout {
        visible: root.hasEvents
        Layout.fillWidth: true
        spacing: Style.space(10)

        ColumnLayout {
          Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; spacing: Style.space(2)
          Repeater {
            model: (root.events && root.events.goals) ? root.events.goals.filter(function(g) { return g.isHome }) : []
            delegate: PlainText {
              required property var modelData
              Layout.fillWidth: true; elide: Text.ElideRight
              text: modelData.minute + " " + modelData.player + (modelData.assist ? " (" + modelData.assist + ")" : "")
              color: Commons.Color.foreground
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
            }
          }
          Repeater {
            model: (root.events && root.events.redCards) ? root.events.redCards.filter(function(c) { return c.isHome }) : []
            delegate: PlainText {
              required property var modelData
              Layout.fillWidth: true; elide: Text.ElideRight
              text: "RC " + modelData.minute + " " + modelData.player
              color: theme.negativeColor
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
            }
          }
        }

        ColumnLayout {
          Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; spacing: Style.space(2)
          Repeater {
            model: (root.events && root.events.goals) ? root.events.goals.filter(function(g) { return !g.isHome }) : []
            delegate: PlainText {
              required property var modelData
              Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
              text: modelData.player + " " + modelData.minute
              color: Commons.Color.foreground
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
            }
          }
          Repeater {
            model: (root.events && root.events.redCards) ? root.events.redCards.filter(function(c) { return !c.isHome }) : []
            delegate: PlainText {
              required property var modelData
              Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
              text: modelData.player + " " + modelData.minute + " RC"
              color: theme.negativeColor
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
            }
          }
        }
      }
    }

    // ---- SUB-TAB 2: MOMENTUM WAVE + xG HALF-PITCH SHOTMAP ----------------
    ColumnLayout {
      visible: !root.scoreHidden && root.activeSubTab === "momentum"
      Layout.fillWidth: true
      spacing: Style.space(6)

      // Mirrored Momentum Bar Wave (home positive up in accent, away negative down in muted/positive)
      Rectangle {
        visible: root.momentum.length > 0
        Layout.fillWidth: true
        implicitHeight: Style.space(40)
        radius: theme.subtleRadius(6)
        color: theme.surfaceColor
        border.width: 1
        border.color: theme.hairlineColor

        PlainText {
          anchors.left: parent.left; anchors.top: parent.top; anchors.margins: Style.space(4)
          text: "MOMENTUM"; color: theme.subtleText
          font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true
        }

        // Center zero axis
        Rectangle {
          anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: Style.space(6); anchors.rightMargin: Style.space(6)
          y: Math.round(parent.height / 2)
          height: 1
          color: theme.hairlineColor
        }

        // Momentum bars
        Item {
          id: momChart
          anchors.fill: parent
          anchors.leftMargin: Style.space(6)
          anchors.rightMargin: Style.space(6)
          anchors.topMargin: Style.space(12)
          anchors.bottomMargin: Style.space(6)

          Repeater {
            model: (root.momentum && root.momentum.length > 0) ? root.momentum : []
            delegate: Rectangle {
              required property var modelData
              required property int index
              readonly property int count: Math.max(1, root.momentum.length)
              readonly property real val: Number(modelData.value || 0)
              readonly property real midY: momChart.height / 2
              readonly property real barH: Math.max(2, Math.abs(val) / 100.0 * (midY - 1))
              x: Math.floor(index * (momChart.width / count))
              width: Math.max(2, Math.floor(momChart.width / count) - 1)
              y: val >= 0 ? (midY - barH) : midY
              height: barH
              radius: 1
              color: val >= 0 ? Commons.Color.accent : theme.positiveColor
            }
          }
        }
      }

      // Broadcast-Grade GPU Pitch xG Shotmap (Shape.CurveRenderer)
      Rectangle {
        id: shotmapCard
        visible: root.shotmap.length > 0
        Layout.fillWidth: true
        implicitHeight: shotmapCol.implicitHeight + Style.space(12)
        radius: theme.subtleRadius(6)
        color: theme.surfaceColor
        border.width: 1
        border.color: theme.hairlineColor

        property var hoveredShot: null
        readonly property string homeCode: Formatters.teamCode(root.match ? root.match.home : null, "football")
        readonly property string awayCode: Formatters.teamCode(root.match ? root.match.away : null, "football")
        readonly property var shotSummary: {
          var hs = 0, as_ = 0, hxg = 0.0, axg = 0.0
          var list = (root.shotmap && root.shotmap.length > 0) ? root.shotmap : []
          for (var i = 0; i < list.length; i++) {
            var it = list[i]
            var v = Number(it && it.xG || 0)
            if (it && it.isHome) { hs++; hxg += v } else { as_++; axg += v }
          }
          return { homeCount: hs, awayCount: as_, homeXg: hxg.toFixed(2), awayXg: axg.toFixed(2) }
        }

        ColumnLayout {
          id: shotmapCol
          anchors.fill: parent
          anchors.margins: Style.space(6)
          spacing: Style.space(5)

          // Clean external header: title + live hover readout or team xG attack directions
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            PlainText {
              text: "SHOTMAP · xG"
              color: theme.subtleText
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
              font.bold: true
            }

            Item { Layout.fillWidth: true }

            PlainText {
              visible: shotmapCard.hoveredShot !== null
              text: {
                var s = shotmapCard.hoveredShot
                if (!s) return ""
                var outcome = s.isGoal ? "Goal" : (s.onTarget ? "On target" : (s.eventType === "Blocked" ? "Blocked" : "Off target"))
                return (s.minute ? (s.minute + "' ") : "") + (s.player || (s.isHome ? shotmapCard.homeCode : shotmapCard.awayCode))
                  + " · " + Number(s.xG || 0).toFixed(2) + " xG · " + outcome
              }
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.bold: true
              font.features: theme.tnumFeatures
            }

            RowLayout {
              visible: shotmapCard.hoveredShot === null
              spacing: Style.space(8)

              Row {
                spacing: Style.space(4)
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: 6; height: 6; radius: 3
                  color: theme.positiveColor
                }
                PlainText {
                  text: "← " + shotmapCard.awayCode + " " + shotmapCard.shotSummary.awayXg + " (" + shotmapCard.shotSummary.awayCount + ")"
                  color: theme.mutedText
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.features: theme.tnumFeatures
                }
              }

              PlainText {
                text: "·"
                color: theme.subtleText
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }

              Row {
                spacing: Style.space(4)
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: 6; height: 6; radius: 3
                  color: Commons.Color.accent
                }
                PlainText {
                  text: shotmapCard.homeCode + " " + shotmapCard.shotSummary.homeXg + " (" + shotmapCard.shotSummary.homeCount + ") →"
                  color: Commons.Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: true
                  font.features: theme.tnumFeatures
                }
              }
            }
          }

          // Full FIFA-proportioned pitch surface with mowed stripes, full markings & xG shots
          Item {
            id: pitchContainer
            Layout.fillWidth: true
            implicitHeight: Style.space(114)
            clip: true

            // Pitch turf background + subtle alternating mowed grass stripes
            Rectangle {
              id: pitchRect
              anchors.fill: parent
              anchors.leftMargin: Style.space(5)
              anchors.rightMargin: Style.space(5)
              radius: theme.subtleRadius(3)
              color: Util.alpha(theme.positiveColor, !theme.lightBackground ? 0.055 : 0.075)
              clip: true

              Row {
                anchors.fill: parent
                Repeater {
                  model: 10
                  delegate: Rectangle {
                    required property int index
                    width: pitchRect.width / 10
                    height: pitchRect.height
                    color: (index % 2 === 0)
                      ? Util.alpha(theme.positiveColor, !theme.lightBackground ? 0.045 : 0.06)
                      : "transparent"
                  }
                }
              }
            }

            // Full FIFA vector pitch markings + goal trajectory lines
            Shape {
              id: pitchShape
              anchors.fill: parent
              preferredRendererType: Shape.CurveRenderer

              readonly property real gx: Style.space(5)
              readonly property real gw: Math.max(20, width - gx * 2)
              readonly property real gy: 1.5
              readonly property real gh: Math.max(20, height - 3)
              readonly property real midX: gx + gw / 2
              readonly property real midY: gy + gh / 2
              readonly property real boxW: gw * 0.158
              readonly property real boxY1: gy + gh * 0.203
              readonly property real boxY2: gy + gh * 0.797
              readonly property real sixW: gw * 0.053
              readonly property real sixY1: gy + gh * 0.365
              readonly property real sixY2: gy + gh * 0.635
              readonly property real goalY1: gy + gh * 0.438
              readonly property real goalY2: gy + gh * 0.562
              readonly property real goalD: Style.space(4)
              readonly property real penDist: gw * 0.105
              readonly property real cRad: gh * 0.155
              readonly property real arcSpanY: gh * 0.145
              readonly property real arcBulge: gw * 0.030
              readonly property color lineCol: theme.mutedColor(Commons.Color.foreground, !theme.lightBackground ? 0.26 : 0.30)

              // Main pitch lines (touchlines, halfway, 18-yd & 6-yd boxes, penalty arcs)
              ShapePath {
                strokeColor: pitchShape.lineCol
                strokeWidth: 1.15
                fillColor: "transparent"
                // Outer boundary
                PathMove { x: pitchShape.gx; y: pitchShape.gy }
                PathLine { x: pitchShape.gx + pitchShape.gw; y: pitchShape.gy }
                PathLine { x: pitchShape.gx + pitchShape.gw; y: pitchShape.gy + pitchShape.gh }
                PathLine { x: pitchShape.gx; y: pitchShape.gy + pitchShape.gh }
                PathLine { x: pitchShape.gx; y: pitchShape.gy }
                // Halfway line
                PathMove { x: pitchShape.midX; y: pitchShape.gy }
                PathLine { x: pitchShape.midX; y: pitchShape.gy + pitchShape.gh }
                // Left 18-yard penalty area
                PathMove { x: pitchShape.gx; y: pitchShape.boxY1 }
                PathLine { x: pitchShape.gx + pitchShape.boxW; y: pitchShape.boxY1 }
                PathLine { x: pitchShape.gx + pitchShape.boxW; y: pitchShape.boxY2 }
                PathLine { x: pitchShape.gx; y: pitchShape.boxY2 }
                // Left 6-yard goal area
                PathMove { x: pitchShape.gx; y: pitchShape.sixY1 }
                PathLine { x: pitchShape.gx + pitchShape.sixW; y: pitchShape.sixY1 }
                PathLine { x: pitchShape.gx + pitchShape.sixW; y: pitchShape.sixY2 }
                PathLine { x: pitchShape.gx; y: pitchShape.sixY2 }
                // Left penalty arc ("D")
                PathMove { x: pitchShape.gx + pitchShape.boxW; y: pitchShape.midY - pitchShape.arcSpanY }
                PathQuad {
                  x: pitchShape.gx + pitchShape.boxW; y: pitchShape.midY + pitchShape.arcSpanY
                  controlX: pitchShape.gx + pitchShape.boxW + pitchShape.arcBulge; controlY: pitchShape.midY
                }
                // Right 18-yard penalty area
                PathMove { x: pitchShape.gx + pitchShape.gw; y: pitchShape.boxY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw - pitchShape.boxW; y: pitchShape.boxY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw - pitchShape.boxW; y: pitchShape.boxY2 }
                PathLine { x: pitchShape.gx + pitchShape.gw; y: pitchShape.boxY2 }
                // Right 6-yard goal area
                PathMove { x: pitchShape.gx + pitchShape.gw; y: pitchShape.sixY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw - pitchShape.sixW; y: pitchShape.sixY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw - pitchShape.sixW; y: pitchShape.sixY2 }
                PathLine { x: pitchShape.gx + pitchShape.gw; y: pitchShape.sixY2 }
                // Right penalty arc ("D")
                PathMove { x: pitchShape.gx + pitchShape.gw - pitchShape.boxW; y: pitchShape.midY - pitchShape.arcSpanY }
                PathQuad {
                  x: pitchShape.gx + pitchShape.gw - pitchShape.boxW; y: pitchShape.midY + pitchShape.arcSpanY
                  controlX: pitchShape.gx + pitchShape.gw - pitchShape.boxW - pitchShape.arcBulge; controlY: pitchShape.midY
                }
              }

              // Center circle
              ShapePath {
                strokeColor: pitchShape.lineCol
                strokeWidth: 1.15
                fillColor: "transparent"
                PathAngleArc {
                  centerX: pitchShape.midX
                  centerY: pitchShape.midY
                  radiusX: pitchShape.cRad
                  radiusY: pitchShape.cRad
                  startAngle: 0
                  sweepAngle: 360
                }
              }

              // Protruding goal frames (left & right)
              ShapePath {
                strokeColor: theme.mutedColor(Commons.Color.foreground, 0.45)
                strokeWidth: 1.4
                fillColor: Util.alpha(Commons.Color.foreground, 0.08)
                // Left goal frame
                PathMove { x: pitchShape.gx; y: pitchShape.goalY1 }
                PathLine { x: pitchShape.gx - pitchShape.goalD; y: pitchShape.goalY1 }
                PathLine { x: pitchShape.gx - pitchShape.goalD; y: pitchShape.goalY2 }
                PathLine { x: pitchShape.gx; y: pitchShape.goalY2 }
                // Right goal frame
                PathMove { x: pitchShape.gx + pitchShape.gw; y: pitchShape.goalY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw + pitchShape.goalD; y: pitchShape.goalY1 }
                PathLine { x: pitchShape.gx + pitchShape.gw + pitchShape.goalD; y: pitchShape.goalY2 }
                PathLine { x: pitchShape.gx + pitchShape.gw; y: pitchShape.goalY2 }
              }
            }

            // Center spot + both penalty spots
            Rectangle {
              x: Math.round(pitchShape.midX - 1.5); y: Math.round(pitchShape.midY - 1.5)
              width: 3; height: 3; radius: 1.5; color: pitchShape.lineCol
            }
            Rectangle {
              x: Math.round(pitchShape.gx + pitchShape.penDist - 1.5); y: Math.round(pitchShape.midY - 1.5)
              width: 3; height: 3; radius: 1.5; color: pitchShape.lineCol
            }
            Rectangle {
              x: Math.round(pitchShape.gx + pitchShape.gw - pitchShape.penDist - 1.5); y: Math.round(pitchShape.midY - 1.5)
              width: 3; height: 3; radius: 1.5; color: pitchShape.lineCol
            }

            // Dashed trajectory lines from Goal shots straight to goal mouth
            Repeater {
              model: (root.shotmap && root.shotmap.length > 0) ? root.shotmap.filter(function(s) { return s && s.isGoal }) : []
              delegate: Shape {
                required property var modelData
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                readonly property real nx: Math.max(0.03, Math.min(0.97, Number(modelData.x || 52) / 105.0))
                readonly property real ny: Math.max(0.08, Math.min(0.92, Number(modelData.y || 34) / 68.0))
                readonly property real sx: (modelData.isHome ? nx : (1.0 - nx)) * pitchShape.gw + pitchShape.gx
                readonly property real sy: ny * pitchShape.gh + pitchShape.gy
                readonly property real tx: modelData.isHome ? (pitchShape.gx + pitchShape.gw) : pitchShape.gx
                readonly property real ty: pitchShape.midY

                ShapePath {
                  strokeColor: Util.alpha(modelData.isHome ? Commons.Color.accent : theme.positiveColor, 0.72)
                  strokeWidth: 1.3
                  strokeStyle: ShapePath.DashLine
                  dashPattern: [3, 2]
                  fillColor: "transparent"
                  PathMove { x: sx; y: sy }
                  PathLine { x: tx; y: ty }
                }
              }
            }

            // Shot markers: 3-tier outcome styling (Goal / On Target / Off-Blocked) + xG scaling + hover
            Repeater {
              model: (root.shotmap && root.shotmap.length > 0) ? root.shotmap : []
              delegate: Item {
                id: shotItem
                required property var modelData
                readonly property real nx: Math.max(0.03, Math.min(0.97, Number(modelData.x || 52) / 105.0))
                readonly property real ny: Math.max(0.08, Math.min(0.92, Number(modelData.y || 34) / 68.0))
                readonly property real px: (modelData.isHome ? nx : (1.0 - nx)) * pitchShape.gw + pitchShape.gx
                readonly property real py: ny * pitchShape.gh + pitchShape.gy
                readonly property bool isGoal: !!modelData.isGoal
                readonly property bool isOnTarget: isGoal || !!modelData.onTarget || modelData.eventType === "AttemptSaved"
                readonly property color baseColor: modelData.isHome ? Commons.Color.accent : theme.positiveColor
                readonly property real diam: Math.round(Style.space(5.5) + Math.sqrt(Math.max(0.02, Math.min(0.85, Number(modelData.xG || 0.06)))) * Style.space(12.5))
                readonly property bool isHovered: shotMouse.containsMouse

                z: isHovered ? 20 : (isGoal ? 12 : (isOnTarget ? 6 : 2))
                x: Math.round(px - (diam + 8) / 2)
                y: Math.round(py - (diam + 8) / 2)
                width: diam + 8
                height: diam + 8

                // Outer glow halo on Goal or hovered shot
                Rectangle {
                  visible: shotItem.isGoal || shotItem.isHovered
                  anchors.centerIn: parent
                  width: shotItem.diam + 7
                  height: shotItem.diam + 7
                  radius: width / 2
                  color: Util.alpha(shotItem.baseColor, shotItem.isHovered ? 0.34 : 0.24)
                  border.width: shotItem.isHovered ? 1 : 0
                  border.color: Commons.Color.foreground
                }

                // Core shot disc
                Rectangle {
                  anchors.centerIn: parent
                  width: shotItem.diam
                  height: shotItem.diam
                  radius: width / 2
                  color: shotItem.isGoal
                    ? shotItem.baseColor
                    : (shotItem.isOnTarget
                        ? Util.alpha(shotItem.baseColor, 0.52)
                        : Util.alpha(shotItem.baseColor, 0.14))
                  border.width: shotItem.isGoal ? 1.8 : (shotItem.isOnTarget ? 1.4 : 1.1)
                  border.color: shotItem.isGoal
                    ? Commons.Color.foreground
                    : Util.alpha(shotItem.baseColor, shotItem.isOnTarget ? 0.95 : 0.72)

                  // Crisp inner center pip on Goals
                  Rectangle {
                    visible: shotItem.isGoal
                    anchors.centerIn: parent
                    width: Math.max(3, Math.round(shotItem.diam * 0.28))
                    height: width
                    radius: width / 2
                    color: Commons.Color.foreground
                  }
                }

                // Crisp pill minute tag above (or below if near top touchline) goal markers
                Rectangle {
                  visible: shotItem.isGoal && !!modelData.minute
                  z: 18
                  anchors.horizontalCenter: parent.horizontalCenter
                  anchors.bottom: shotItem.ny >= 0.26 ? parent.top : undefined
                  anchors.top: shotItem.ny < 0.26 ? parent.bottom : undefined
                  anchors.bottomMargin: -2
                  anchors.topMargin: -2
                  width: goalMinLabel.implicitWidth + 6
                  height: goalMinLabel.implicitHeight + 2
                  radius: height / 2
                  color: Util.alpha(Commons.Color.background, 0.88)
                  border.width: 1
                  border.color: Util.alpha(shotItem.baseColor, 0.65)

                  PlainText {
                    id: goalMinLabel
                    anchors.centerIn: parent
                    text: modelData.minute + "'"
                    color: Commons.Color.foreground
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                    font.features: theme.tnumFeatures
                  }
                }

                MouseArea {
                  id: shotMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: shotmapCard.hoveredShot = modelData
                  onExited: if (shotmapCard.hoveredShot === modelData) shotmapCard.hoveredShot = null
                }
              }
            }
          }

          // Compact visual legend below pitch (zero overlap with markings)
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)

            Row {
              spacing: Style.space(4)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 8; height: 8; radius: 4
                color: Commons.Color.accent
                border.width: 1.4; border.color: Commons.Color.foreground
              }
              PlainText {
                text: "Goal"
                color: theme.subtleText
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
              }
            }

            Row {
              spacing: Style.space(4)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 7; height: 7; radius: 3.5
                color: Util.alpha(Commons.Color.accent, 0.52)
                border.width: 1.2; border.color: Commons.Color.accent
              }
              PlainText {
                text: "On target"
                color: theme.subtleText
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
              }
            }

            Row {
              spacing: Style.space(4)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 7; height: 7; radius: 3.5
                color: Util.alpha(Commons.Color.accent, 0.14)
                border.width: 1; border.color: Util.alpha(Commons.Color.accent, 0.72)
              }
              PlainText {
                text: "Off / Blk"
                color: theme.subtleText
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
              }
            }

            Item { Layout.fillWidth: true }

            PlainText {
              text: "size = xG · hover for details"
              color: theme.subtleText
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
            }
          }
        }
      }
    }

    // ---- SUB-TAB 3: STARTING XI -------------------------------------------
    Rectangle {
      visible: !root.scoreHidden && root.activeSubTab === "lineup" && root.hasLineup
      Layout.fillWidth: true
      implicitHeight: lineupRow.implicitHeight + Style.space(16)
      radius: theme.subtleRadius(6)
      color: theme.surfaceColor
      border.width: 1
      border.color: theme.hairlineColor

      Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Style.space(8); width: 1; height: parent.height - Style.space(16)
        color: theme.hairlineColor
      }

      RowLayout {
        id: lineupRow
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
        anchors.margins: Style.space(8)
        spacing: Style.space(20)

        Repeater {
          model: ["home", "away"]
          delegate: ColumnLayout {
            id: teamCol
            required property string modelData
            readonly property color tone: modelData === "home" ? Commons.Color.accent : theme.positiveColor
            readonly property var team: root.match ? root.match[modelData] : null
            readonly property string formation: (root.lineup && root.lineup[modelData] && root.lineup[modelData].formation) || ""
            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; spacing: Style.space(3)
            PlainText {
              Layout.fillWidth: true; elide: Text.ElideRight
              text: ((teamCol.team && (teamCol.team.shortName || teamCol.team.name)) || teamCol.modelData.toUpperCase()) + (teamCol.formation ? " · " + teamCol.formation : "")
              color: teamCol.tone
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
            }
            Repeater {
              model: root.teamPlayers(teamCol.modelData)
              delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true; spacing: Style.space(4)
                PlainText {
                  text: modelData.shirt || "•"; color: theme.subtleText; Layout.preferredWidth: Style.space(16)
                  font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
                }
                PlainText {
                  text: modelData.name + (modelData.goals > 0 ? " (G)" : ""); color: Commons.Color.foreground
                  Layout.fillWidth: true; elide: Text.ElideRight
                  font.family: Style.font.family; font.pixelSize: Style.font.caption
                }
                PlainText {
                  visible: !!modelData.rating
                  text: modelData.rating || ""; color: teamCol.tone
                  font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
                }
              }
            }
          }
        }
      }
    }

    PlainText {
      visible: text !== ""
      Layout.fillWidth: true; wrapMode: Text.WordWrap
      text: root.statusText || (root.bundle && root.bundle.stale ? "Showing the last details received." : "")
      color: theme.subtleText
      font.family: Style.font.family; font.pixelSize: Style.font.caption
    }
  }
}
