#!/usr/bin/env node
// OmaSports v2.0 Controller, Deduplication, Spoiler Window, and Service Store Regressions.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"
import { test } from "node:test"

function loadJsLib(relPath) {
  const raw = readFileSync(new URL(`../${relPath}`, import.meta.url), "utf8").replace(/^\.pragma library\s*/m, "")
  const ctx = vm.createContext({})
  vm.runInContext(raw, ctx)
  return ctx
}

const Fmt = loadJsLib("stores/Formatters.js")
const Store = loadJsLib("stores/ServiceStore.js")
const Atlas = loadJsLib("assets/SportsAtlas.js")
const Flags = loadJsLib("assets/FlagPaths.js")

test("Palette search matches whole words of the query and lists what is live or nearest first", () => {
  assert.equal(Fmt.searchMatch("porto", "FC Porto vs Alverca Liga Portugal football"), true)
  assert.equal(Fmt.searchMatch("porto", "Estoril vs Famalicão Liga Portugal football"), false, "scattered letters are not a match")
  assert.equal(Fmt.searchMatch("maritimo braga", "Marítimo vs Braga"), true)
  assert.equal(Fmt.searchMatch("  ", "anything"), true)
  const now = Date.parse("2026-12-28T12:00:00Z")
  const item = (id, time, status = "upcoming") => ({ id, match: { time, status } })
  const sorted = Fmt.nearestFirst([
    item("bad", ""), item("august", "2026-08-07T19:00:00Z", "finished"),
    item("tonight", "2026-12-28T20:00:00Z"), item("live", "2026-12-28T09:00:00Z", "live"), item("also-bad", "")
  ], now)
  assert.equal(sorted.map(entry => entry.id).join(), "live,tonight,august,bad,also-bad")
})

test("Hero deduplication suppresses spotlight match from the list directly below", () => {
  const matches = [{ id: "m1" }, { id: "m2" }, { id: "m3" }]
  const deduped = Fmt.dedupeMatches(matches, "m1")
  assert.deepEqual(Array.from(deduped, (m) => m.id), ["m2", "m3"])
  assert.equal(Fmt.dedupeMatches(matches, "").length, 3)
})

test("Smart time-window spoiler shield hides recent/live matches and honors manual reveal", () => {
  const now = Date.parse("2026-12-07T10:00:00Z")
  const recentMatch = { id: "nba-1", status: "finished", time: "2026-12-07T04:00:00Z" } // 6h ago
  const oldMatch = { id: "nba-2", status: "finished", time: "2026-12-06T12:00:00Z" }    // 22h ago
  const upcoming = { id: "nba-3", status: "upcoming", time: "2026-12-07T20:00:00Z" }

  assert.equal(Fmt.isScoreHidden(recentMatch, false, 8, {}, now), true)
  assert.equal(Fmt.isScoreHidden(oldMatch, false, 8, {}, now), false)
  assert.equal(Fmt.isScoreHidden(upcoming, true, 8, {}, now), false)
  assert.equal(Fmt.isScoreHidden(recentMatch, false, 8, { "nba-1": true }, now), false)
  assert.equal(Fmt.isScoreHidden(oldMatch, true, 0, {}, now), true)
})

test("Cross-sport bar ticker and vertical-bar stacked pill format football, MLB, and F1", () => {
  const fb = { id: "1", sport: "football", home: { abbr: "ARS" }, away: { abbr: "CRY" }, homeScore: 1, awayScore: 0, liveTime: "25'" }
  assert.equal(Fmt.formatBarTicker(fb, "football", false, null), "ARS 1-0 CRY · 25'")
  assert.equal(Fmt.formatBarTicker(fb, "football", true, null), "ARS vs CRY · 25'")
  assert.deepEqual({ ...Fmt.formatVerticalPill(fb, "football", false, null) }, { top: "ARS 1", bottom: "CRY 0" })

  const mlb = {
    id: "2", sport: "mlb", home: { abbr: "BOS" }, away: { abbr: "NYY" },
    homeScore: 4, awayScore: 3, liveTime: "▲7th",
    situation: { onFirst: true, onSecond: false, onThird: true }
  }
  assert.equal(Fmt.formatBarTicker(mlb, "mlb", false, null), "BOS 4-3 ▲7th ●○●")

  const f1 = { id: "3", sport: "f1", home: { shortName: "Italian GP" } }
  const f1Live = { lap: 42, runningOrder: [{ code: "VER" }] }
  assert.equal(Fmt.formatBarTicker(f1, "f1", false, f1Live), "VER P1 L42")
  assert.deepEqual({ ...Fmt.formatVerticalPill(f1, "f1", false, f1Live) }, { top: "VER", bottom: "L42" })
})

test("Unified Matchday feed aggregates and sorts live -> upcoming -> finished across 6 sports", () => {
  const now = Date.parse("2026-12-07T15:00:00Z")
  const state = {
    football: { teamIds: ["9825"] },
    mlb: { teamIds: ["2"] },
    f1: { teamIds: ["verstappen"] }
  }
  const snaps = {
    football: { matches: [
      { id: "fb-fin", sport: "football", status: "finished", time: "2026-12-07T10:00:00Z", home: { id: "9825" }, away: { id: "1" } },
      { id: "fb-unfollowed", sport: "football", status: "live", time: "2026-12-07T14:30:00Z", home: { id: "999" }, away: { id: "888" } }
    ] },
    mlb: { matches: [
      { id: "mlb-live", sport: "mlb", status: "live", time: "2026-12-07T14:00:00Z", home: { id: "2" }, away: { id: "10" } }
    ] },
    f1: { matches: [
      { id: "f1-up", sport: "f1", status: "upcoming", time: "2026-12-07T18:00:00Z", home: { id: "gp" }, away: { id: "c" } }
    ] }
  }
  const all = Fmt.buildMatchdayFeed(snaps, state, "all", now)
  assert.deepEqual(Array.from(all, (m) => m.id), ["mlb-live", "f1-up", "fb-fin"])
  const liveOnly = Fmt.buildMatchdayFeed(snaps, state, "live", now)
  assert.deepEqual(Array.from(liveOnly, (m) => m.id), ["mlb-live"])
})

test("ServiceStore singleton registry notifies subscribers cleanly", () => {
  let seen = null
  const fn = (svc) => { seen = svc }
  Store.subscribe(fn)
  const fake = { id: "singleton" }
  Store.registerService(fake)
  assert.equal(Store.service(), fake)
  assert.equal(seen, fake)
  Store.unregisterService(fake)
  assert.equal(Store.service(), null)
  Store.unsubscribe(fn)
})

test("SportsAtlas covers 24+ F1 circuits, all constructor liveries, and deterministic Heraldic Shield palettes", () => {
  assert.ok(Object.keys(Atlas.F1_CIRCUITS).length >= 24)
  assert.equal(Atlas.circuitForRace("Italian Grand Prix", "Monza", "", "").turns, 11)
  assert.equal(Atlas.circuitForRace("Monaco Grand Prix", "", "", "").turns, 19)
  assert.equal(Atlas.constructorColor("ferrari"), "#E8002D")
  assert.equal(Atlas.constructorColor("McLaren"), "#FF8000")
  assert.equal(Atlas.teamPalette("9825", "ARS", "Arsenal", "football")[0], "#EF0107")
  assert.equal(Atlas.teamPalette("2", "BOS", "Boston Red Sox", "mlb")[0], "#BD3039")
  assert.equal(Atlas.teamPalette("1", "BOS", "Boston Bruins", "nhl")[0], "#181818")
  assert.equal(Atlas.teamPalette("2", "BOS", "Boston Celtics", "nba")[0], "#007A33")
  assert.equal(Atlas.teamPalette("3", "CHI", "Chicago Bears", "nfl")[0], "#0B162A")
  assert.equal(Atlas.teamPalette("unknown-999", "UNK", "Unknown Club", "football").length, 2)
  assert.equal(Flags.isoFromFlag("🇵🇹"), "pt")
  assert.ok(Flags.flagDef("it") !== null)
})

test("Match lists start at what matters now and say which day a row belongs to", () => {
  const list = [
    { id: "old", status: "finished", time: "2026-07-11T18:00:00Z" },
    { id: "new", status: "finished", time: "2026-12-27T18:00:00Z" },
    { id: "later", status: "upcoming", time: "2026-12-30T18:00:00Z" },
    { id: "next", status: "upcoming", time: "2026-12-28T18:00:00Z" },
    { id: "live", status: "live", time: "2026-12-28T12:00:00Z" }
  ]
  assert.deepEqual([...Fmt.byRelevance(list)].map(m => m.id), ["live", "next", "later", "new", "old"])
  assert.equal(list[0].id, "old", "input order is untouched")
  const noon = new Date(2026, 11, 28, 12).getTime()
  assert.equal(Fmt.rowDay(new Date(2026, 11, 28, 23).toISOString(), noon), "")
  assert.equal(Fmt.rowDay(new Date(2026, 11, 29, 1).toISOString(), noon), "29 Dec")
  assert.equal(Fmt.rowDay("garbage", noon), "")
})

test("Match state text never shows a US clock nor a hidden winner", () => {
  assert.equal(Fmt.matchStateText({ status: "upcoming", statusReason: "12/28 - 7:00 PM EST" }, "Tue 29 Dec", false), "Tue 29 Dec")
  assert.equal(Fmt.matchStateText({ status: "finished", statusReason: "Winner: Max Verstappen" }, "Sun 6 Dec", true), "Final · Sun 6 Dec")
  assert.equal(Fmt.matchStateText({ status: "finished", statusReason: "AET" }, "Sun 6 Dec", false), "AET · Sun 6 Dec")
  assert.equal(Fmt.matchStateText({ status: "live", liveTime: "67'" }, "x", false), "67'")
})

test("Empty lists tell loading, failure and nothing scheduled apart", () => {
  assert.equal(Fmt.listStateText({ loading: true }, "None"), "Loading…")
  assert.equal(Fmt.listStateText({ errorMessage: "Offline" }, "None"), "Offline")
  assert.equal(Fmt.listStateText({ fetchedOnce: true }, "None"), "None")
  assert.equal(Fmt.listStateText({}, "None"), "Loading…")
})

test("Line scores name overtime and shootouts and keep missing periods blank", () => {
  assert.equal(Fmt.periodLabel("nba", 0, ""), "Q1")
  assert.equal(Fmt.periodLabel("nba", 5, ""), "2OT")
  assert.equal(Fmt.periodLabel("nhl", 3, ""), "OT")
  assert.equal(Fmt.periodLabel("nhl", 4, "Final/SO"), "SO")
  const m = { linescores: { home: [0, 3], away: [1] } }
  assert.equal(Fmt.lineScore(m, "home", 0), "0")
  assert.equal(Fmt.lineScore(m, "away", 1), "–")
})

test("F1 live rows match followed ids from either source and stay with their race", () => {
  const max = { driverName: "Max Verstappen", constructorId: "red_bull" }
  const lawson = { driverName: "Liam Lawson" }
  assert.ok(Fmt.f1RowFollowed(max, ["max_verstappen"]))
  assert.ok(Fmt.f1RowFollowed(max, ["red_bull"]))
  assert.ok(!Fmt.f1RowFollowed(max, ["rb", "norris"]))
  assert.ok(Fmt.f1RowFollowed({ ...lawson, constructorId: "rb" }, ["rb"]))
  assert.ok(Fmt.f1RowFollowed({ ...lawson, constructorName: "Racing Bulls" }, ["rb"]))
  assert.ok(Fmt.f1RowFollowed({ driverName: "Nico Hülkenberg" }, ["hulkenberg"]))
  const live = { eventName: "Etihad Airways Abu Dhabi Grand Prix" }
  assert.equal(Fmt.f1LiveForRace(live, { status: "finished", raceName: "Abu Dhabi Grand Prix" }), live)
  assert.equal(Fmt.f1LiveForRace(live, { status: "finished", raceName: "Monaco Grand Prix" }), null)
})

test("An unmapped circuit has no drawing instead of somebody else's", () => {
  assert.equal(Atlas.circuitForRace("Spanish Grand Prix", "Madring", "Madrid", "Spain"), null)
  const spa = Atlas.circuitForRace("Belgian Grand Prix", "Spa-Francorchamps", "", "Belgium")
  assert.notEqual(Atlas.circuitForRace("Barcelona Grand Prix", "Circuit de Barcelona-Catalunya", "Montmeló", "Spain"), spa)
})
