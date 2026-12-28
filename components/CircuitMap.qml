import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import "../assets/SportsAtlas.js" as Atlas
import "../stores/Formatters.js" as Fmt
import ".."

// Formula 1 Broadcast Command Stage (Shape.CurveRenderer):
// - Accurate vector circuit outline (from SportsAtlas.js) + start/finish & sector ticks
// - Weekend Session Timetable (FP1–RACE) with real pre|in|post status badges
// - Live ESPN P1–P22 Running Order Tower with 3px constructor livery stripes
// - Post-session OpenF1 Tire Strategy Stint Bars (S/M/H/I/W)
Item {
  id: root

  property var race: null
  property var service: null
  // Live data belongs to one Grand Prix, and this stage may show another one.
  readonly property var f1Live: Fmt.f1LiveForRace(root.service ? root.service.f1Live : null, root.race) // { isLive, lap, totalLaps, sessions:[], runningOrder:[] }
  readonly property var f1Stints: (root.f1Live && root.service.f1Stints) || []                          // [{ code, stints:[{ compound, lapStart, lapEnd }] }]
  readonly property var favoriteIds: (root.service && root.service.savedState.f1 && root.service.savedState.f1.teamIds) || []
  property bool scoreHidden: false
  property string activeSubTab: "tower" // "tower" | "sessions" | "stints"

  Theme { id: theme; userReduceMotion: !!(root.service && root.service.reduceMotion) }

  readonly property var circuit: Atlas.circuitForRace(
    root.race ? root.race.raceName : "",
    root.race ? root.race.circuitName : "",
    root.race ? root.race.locality : "",
    root.race ? root.race.country : ""
  )
  readonly property string winnerText: (root.race && root.race.winner && root.race.winner.code) ? "P1 " + root.race.winner.code : ""
  readonly property bool hasTower: !!(root.f1Live && root.f1Live.runningOrder && root.f1Live.runningOrder.length > 0)
  readonly property bool hasStints: root.f1Stints.length > 0
  readonly property var sessions: (root.f1Live && root.f1Live.sessions && root.f1Live.sessions.length > 0)
    ? root.f1Live.sessions
    : ((root.race && root.race.sessions) ? root.race.sessions : [])
  readonly property bool showSessions: root.activeSubTab === "sessions" || (!root.scoreHidden && !root.hasTower && root.activeSubTab === "tower")
  readonly property string statusText: {
    if (root.showSessions) return root.sessions.length > 0 ? "" : "No session times published for this race."
    if (root.scoreHidden) return "Hidden with the result."
    if (root.activeSubTab === "stints" && !root.hasStints) return "Tire stints load from OpenF1 after the checkered flag."
    return ""
  }

  implicitHeight: col.implicitHeight
  height: implicitHeight

  ColumnLayout {
    id: col
    anchors.left: parent.left
    anchors.right: parent.right
    spacing: Style.space(8)

    // Circuit Vector Silhouette + Telemetry Header
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(12)

      // Vector Circuit Outline (200x110 viewBox scaled cleanly)
      Rectangle {
        id: mapBox
        visible: !!root.circuit
        Layout.preferredWidth: Style.space(164)
        Layout.preferredHeight: Style.space(90)
        radius: theme.subtleRadius(6)
        color: theme.surfaceColor
        border.width: 1
        border.color: theme.hairlineColor

        readonly property real sx: (width - Style.space(12)) / 200.0
        readonly property real sy: (height - Style.space(12)) / 110.0
        readonly property real sc: Math.min(sx, sy)

        Item {
          anchors.centerIn: parent
          width: 200 * mapBox.sc
          height: 110 * mapBox.sc

          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            transform: Scale { xScale: mapBox.sc; yScale: mapBox.sc }

            // Outer glow track
            ShapePath {
              strokeColor: Util.alpha(Commons.Color.accent, 0.22)
              strokeWidth: 7.5
              fillColor: "transparent"
              capStyle: ShapePath.RoundCap
              joinStyle: ShapePath.RoundJoin
              PathSvg { path: root.circuit ? root.circuit.path : "" }
            }
            // Crisp racing line
            ShapePath {
              strokeColor: Commons.Color.accent
              strokeWidth: 2.6
              fillColor: "transparent"
              capStyle: ShapePath.RoundCap
              joinStyle: ShapePath.RoundJoin
              PathSvg { path: root.circuit ? root.circuit.path : "" }
            }
          }

          // Start/Finish marker (urgent dot)
          Rectangle {
            width: Style.space(6); height: Style.space(6); radius: width / 2
            x: Math.round((root.circuit ? root.circuit.sf[0] : 0) * mapBox.sc - width / 2)
            y: Math.round((root.circuit ? root.circuit.sf[1] : 0) * mapBox.sc - height / 2)
            color: theme.liveColor
            border.width: 1; border.color: Commons.Color.background
          }
          // Sector 1 & 2 subtle ticks
          Rectangle {
            width: Style.space(4); height: Style.space(4); radius: width / 2
            x: Math.round((root.circuit ? root.circuit.s1[0] : 0) * mapBox.sc - width / 2)
            y: Math.round((root.circuit ? root.circuit.s1[1] : 0) * mapBox.sc - height / 2)
            color: theme.warningColor
          }
          Rectangle {
            width: Style.space(4); height: Style.space(4); radius: width / 2
            x: Math.round((root.circuit ? root.circuit.s2[0] : 0) * mapBox.sc - width / 2)
            y: Math.round((root.circuit ? root.circuit.s2[1] : 0) * mapBox.sc - height / 2)
            color: theme.positiveColor
          }
        }
      }

      // Circuit & Live Lap Metadata
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(4)

        RowLayout {
          Layout.fillWidth: true; spacing: Style.space(6)
          FlagBadge {
            flag: root.race ? (root.race.countryFlag || "") : ""
            flagWidth: Style.space(20)
          }
          PlainText {
            text: root.race ? (root.race.raceName || "Grand Prix") : "Formula 1"
            color: Commons.Color.foreground
            font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true
            Layout.fillWidth: true; elide: Text.ElideRight
          }
        }

        PlainText {
          text: (root.race && root.race.circuitName ? root.race.circuitName : (root.circuit ? root.circuit.name : ""))
          color: theme.mutedText
          font.family: Style.font.family; font.pixelSize: Style.font.caption
          Layout.fillWidth: true; elide: Text.ElideRight
        }

        RowLayout {
          spacing: Style.space(8)
          PlainText {
            visible: !!root.circuit
            text: root.circuit ? root.circuit.lengthKm + " km · " + root.circuit.turns + " turns" : ""
            color: theme.subtleText
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.features: theme.tnumFeatures
          }
          Rectangle {
            visible: root.scoreHidden || root.winnerText !== ""
            implicitHeight: Style.space(18)
            implicitWidth: winLbl.implicitWidth + Style.space(10)
            radius: 4
            color: theme.elevatedColor
            PlainText {
              id: winLbl
              anchors.centerIn: parent
              text: root.scoreHidden ? "Reveal" : root.winnerText
              color: root.scoreHidden ? Commons.Color.accent : theme.podiumColor
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true
            }
            MouseArea {
              anchors.fill: parent
              enabled: root.scoreHidden || !!(root.service && root.service.antiSpoiler)
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: if (root.service && root.race) root.service.toggleRevealScore(root.race.id)
            }
          }
          Rectangle {
            visible: !root.scoreHidden && !!(root.f1Live && root.f1Live.isLive && root.f1Live.lap > 0)
            implicitHeight: Style.space(18)
            implicitWidth: lapLbl.implicitWidth + Style.space(10)
            radius: 4
            color: Util.alpha(theme.liveColor, 0.16)
            border.width: 1; border.color: Util.alpha(theme.liveColor, 0.5)
            PlainText {
              id: lapLbl
              anchors.centerIn: parent
              text: root.f1Live ? "LAP " + root.f1Live.lap + (root.f1Live.totalLaps > 0 ? "/" + root.f1Live.totalLaps : "") : ""
              color: theme.liveColor
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: true; font.features: theme.tnumFeatures
            }
          }
        }

        // Sub-view toggles: Tower | Sessions | Tire Stints
        RowLayout {
          spacing: Style.space(4)
          Repeater {
            model: [
              { id: "tower", label: "Running Order" },
              { id: "sessions", label: "Sessions" },
              { id: "stints", label: "Stints" }
            ]
            delegate: Rectangle {
              required property var modelData
              readonly property bool active: root.activeSubTab === modelData.id
              implicitHeight: Style.space(20)
              implicitWidth: tLbl.implicitWidth + Style.space(10)
              radius: 4
              color: active ? Util.alpha(Commons.Color.accent, 0.18) : "transparent"
              border.width: active ? 1 : 0; border.color: Util.alpha(Commons.Color.accent, 0.45)
              PlainText {
                id: tLbl; anchors.centerIn: parent; text: modelData.label
                color: active ? Commons.Color.accent : theme.mutedText
                font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.bold: active
              }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.activeSubTab = modelData.id }
            }
          }
        }
      }
    }

    // ---- VIEW 1: LIVE RUNNING ORDER TOWER (2-column compact P1-P10+) ------
    GridLayout {
      visible: !root.scoreHidden && root.activeSubTab === "tower" && root.hasTower
      Layout.fillWidth: true
      columns: width >= Style.space(420) ? 2 : 1
      columnSpacing: Style.space(10)
      rowSpacing: Style.space(3)

      Repeater {
        model: root.hasTower ? root.f1Live.runningOrder.slice(0, 10) : []
        delegate: Rectangle {
          required property var modelData
          readonly property bool isFav: Fmt.f1RowFollowed(modelData, root.favoriteIds)
          Layout.fillWidth: true
          implicitHeight: Style.space(22)
          radius: 4
          color: isFav ? Util.alpha(Commons.Color.accent, 0.14) : theme.surfaceColor

          RowLayout {
            anchors.fill: parent; anchors.leftMargin: Style.space(4); anchors.rightMargin: Style.space(6); spacing: Style.space(6)
            // 3px constructor livery stripe
            Rectangle {
              width: 3; Layout.fillHeight: true; Layout.topMargin: 3; Layout.bottomMargin: 3; radius: 1.5
              color: theme.colorFromHex(Atlas.constructorColor(modelData.constructorId || modelData.constructorName), Commons.Color.accent)
            }
            PlainText {
              text: "P" + modelData.pos
              color: Number(modelData.pos) <= 3 ? theme.podiumColor : theme.subtleText
              Layout.preferredWidth: Style.space(22)
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true; font.features: theme.tnumFeatures
            }
            PlainText {
              text: modelData.code || modelData.shortName
              color: Commons.Color.foreground
              Layout.preferredWidth: Style.space(32)
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
            }
            PlainText {
              text: modelData.shortName || modelData.driverName
              color: isFav ? Commons.Color.accent : theme.mutedText
              Layout.fillWidth: true; elide: Text.ElideRight
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: isFav
            }
            PlainText {
              text: modelData.gap || (Number(modelData.pos) === 1 ? "LDR" : "")
              color: theme.subtleText
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 1); font.features: theme.tnumFeatures
            }
          }
        }
      }
    }

    // ---- VIEW 2: WEEKEND SESSION TIMETABLE (FP1-RACE) ---------------------
    RowLayout {
      visible: root.showSessions
      Layout.fillWidth: true
      spacing: Style.space(4)

      Repeater {
        model: root.sessions
        delegate: Rectangle {
          required property var modelData
          readonly property string st: String(modelData.state || "")
          readonly property bool isNow: st === "in"
          readonly property bool isDone: st === "post"
          Layout.fillWidth: true
          implicitHeight: Style.space(34)
          radius: 4
          color: isNow ? Util.alpha(theme.liveColor, 0.16) : theme.surfaceColor
          border.width: isNow ? 1 : 0; border.color: Util.alpha(theme.liveColor, 0.55)

          ColumnLayout {
            anchors.centerIn: parent; spacing: 1
            PlainText {
              Layout.alignment: Qt.AlignHCenter
              text: modelData.shortName || modelData.name || "SES"
              color: isNow ? theme.liveColor : (isDone ? theme.subtleText : Commons.Color.foreground)
              font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
            }
            PlainText {
              Layout.alignment: Qt.AlignHCenter
              text: isNow ? "LIVE" : (isDone ? "DONE" : (modelData.detail || "UPCOMING"))
              color: isNow ? theme.liveColor : theme.subtleText
              font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2)
              elide: Text.ElideRight; maximumLineCount: 1
            }
          }
        }
      }
    }

    // ---- VIEW 3: OPENF1 POST-SESSION TIRE STRATEGY STINT BARS -------------
    ColumnLayout {
      visible: !root.scoreHidden && root.activeSubTab === "stints"
      Layout.fillWidth: true; spacing: Style.space(4)

      Repeater {
        model: root.hasStints ? root.f1Stints.slice(0, 6) : []
        delegate: RowLayout {
          required property var modelData
          Layout.fillWidth: true; spacing: Style.space(6)
          PlainText {
            text: modelData.code; color: Commons.Color.foreground
            Layout.preferredWidth: Style.space(32)
            font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
          }
          RowLayout {
            Layout.fillWidth: true; spacing: Style.space(3)
            Repeater {
              model: modelData.stints || []
              delegate: Rectangle {
                required property var modelData
                readonly property int laps: Math.max(1, (Number(modelData.lapEnd || 1) - Number(modelData.lapStart || 1)) + 1)
                // The hard tire is white: keep it visible on light themes.
                readonly property color cColor: (theme.lightBackground && String(modelData.compound || "").charAt(0).toUpperCase() === "H") ? theme.mutedText : theme.colorFromHex(Atlas.tireColor(modelData.compound), Commons.Color.accent)
                Layout.fillWidth: true
                Layout.preferredWidth: Math.max(1, laps)
                implicitHeight: Style.space(16)
                radius: 3
                color: Util.alpha(cColor, 0.24)
                border.width: 1; border.color: cColor
                PlainText {
                  anchors.centerIn: parent
                  text: String(modelData.compound || "M") + " " + laps + "L"
                  color: Commons.Color.foreground
                  font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true; font.features: theme.tnumFeatures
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
      text: root.statusText
      color: theme.subtleText
      font.family: Style.font.family; font.pixelSize: Style.font.caption
    }
  }
}
