#!/usr/bin/env node
// Static cross-file contract checks for OmaSports v2.0 modular QML & worker seams.
import { readFileSync, readdirSync } from "node:fs"
import assert from "node:assert/strict"

const read = (file) => readFileSync(new URL(`../${file}`, import.meta.url), "utf8")
const panel = read("Panel.qml")
const service = read("Service.qml")
const barWidget = read("BarWidget.qml")
const matchRow = read("components/MatchRow.qml")
const spotlight = read("components/MatchSpotlight.qml")
const hud = read("components/MatchdayHud.qml")
const fixturesView = read("views/FixturesView.qml")
const matchdayView = read("views/MatchdayView.qml")
const standingsView = read("views/StandingsView.qml")
const settingsView = read("views/SettingsView.qml")
const f1Provider = read("worker/providers/f1.py")
const fotmobProvider = read("worker/providers/fotmob.py")
const visual = read("tests/visual.mjs")
const interaction = read("tests/interaction.mjs")
const networkProcess = read("NetworkProcess.qml")
const secureProcess = read("SecureProcess.qml")
const policy = read("controllers/PanelPolicy.js")
const diagnostics = read("controllers/PanelDiagnostics.js")

// Dismantled Panel.qml stays concise and lazy
assert.ok(panel.split("\n").length <= 260, `Panel.qml grew too large (${panel.split("\n").length} lines)`)
assert.match(panel, /content:\s*Component\s*\{/, "Panel.qml must use KeyboardPanel lazy content: Component")
assert.match(panel, /fittedContentWidth\(Style\.space\(580\)\)/, "Panel.qml must use 580px broadcast width")
assert.match(panel, /twoColumn:\s*width\s*>=\s*Style\.space\(500\)/, "Panel.qml must expose <500px responsive breakpoint")

// True singleton Service + stateless BarWidget + lazy HUD/Palette
assert.match(service, /\/usr\/bin\/python3",\s*"-I",\s*"-S",\s*root\.workerScriptPath/, "Service must launch persistent worker with isolated python3")
assert.match(service, /clearEnvironment:\s*true/, "Service worker process must run in closed environment")
assert.match(service, /SplitParser\s*\{/, "Service worker output must be streamed line-by-line")
assert.match(service, /function toggleRevealScore\(matchId\)/, "Service must expose score reveal callback")
assert.match(service, /crest-batch/, "crest downloads must route through validated cache publisher")
assert.match(service, /state-write/, "state writes must route through hardened descriptor-relative writer")
assert.match(service, /function setNotifications\(enabled: bool\)/, "IPC must expose deterministic notification setter")
assert.match(service, /function setMockMode\(enabled: bool\)/, "IPC must expose runtime mock mode switch")
assert.match(service, /function getDiagnostics\(\): string/, "IPC must expose sanitized diagnostics")
assert.match(barWidget, /serviceFor\("miguel\.omasports"\)/, "BarWidget must bind to singleton Service")
assert.match(barWidget, /hasVerticalPill/, "BarWidget must support vertical-bar stacked score pill")
assert.match(hud, /WlrKeyboardFocus\.None/, "Matchday HUD must never steal keyboard focus")
assert.match(hud, /barSizeFor/, "Matchday HUD must use dynamic barSizeFor clearance")

// Deduplicated hero + virtualized ListView (no Repeater over match lists!)
assert.match(fixturesView, /Fmt\.dedupeMatches/, "FixturesView must deduplicate Hero Stage match from list")
assert.match(read("components/MatchList.qml"), /ListView\s*\{/, "MatchList must use a virtualized ListView")
assert.match(fixturesView, /MatchList\s*\{/, "FixturesView must use the virtualized MatchList")
assert.match(matchdayView, /Fmt\.dedupeMatches/, "MatchdayView must deduplicate Hero Stage match from list")
assert.match(matchdayView, /MatchList\s*\{/, "MatchdayView must use the virtualized MatchList")
assert.match(standingsView, /GridLayout\s*\{/, "StandingsView must use proportional GridLayout")
assert.match(standingsView, /tnumFeatures/, "StandingsView must enforce tabular numerals")

// Score hiding & reveal wired across MatchRow and MatchSpotlight
assert.match(matchRow, /isMatchScoreHidden/, "MatchRow must honor smart spoiler shield")
assert.match(matchRow, /toggleRevealScore/, "MatchRow must invoke score reveal callback")
assert.match(spotlight, /toggleRevealScore/, "MatchSpotlight must invoke score reveal callback")

// Provider safety invariants
assert.match(f1Provider, /current\/results\/1\.json\?limit=100/, "F1 winners must use complete-season results endpoint")
assert.match(f1Provider, /site\.api\.espn\.com\/apis\/site\/v2\/sports\/racing\/f1\/scoreboard/, "F1 must use free ESPN live scoreboard layer")
assert.match(f1Provider, /api\.openf1\.org\/v1\/stints/, "F1 must support post-session OpenF1 stints")
assert.doesNotMatch(fotmobProvider, /www\.fotmob\.com[^\n]*\?_=/, "FotMob requests must not bypass edge caching")

// Headless visual/interaction safety invariants
assert.match(visual, /refusing to run visual tests on a physical screen/, "visual tests must fail closed without headless support")
assert.match(visual, /Missing visual golden/, "visual tests must fail on missing baselines")
assert.doesNotMatch(visual, /grim -g/, "visual tests must not capture physical screen")
assert.doesNotMatch(visual, /Falling back to on-screen/, "visual tests must not silently fall back")
assert.match(interaction, /createHeadlessMonitor\(\)/, "interaction tests must provision a headless monitor")
assert.match(interaction, /getSuppressFocus/, "interaction tests must verify focus suppression")

// Bounded I/O & closed environment on helper processes
assert.doesNotMatch(networkProcess, /StdioCollector\s*\{/, "network output must not use unbounded StdioCollector")
assert.match(networkProcess, /SplitParser\s*\{/, "network output must be consumed incrementally")
assert.match(networkProcess, /maxOutputBytes/, "network output must enforce consumer cap")
assert.match(secureProcess, /clearEnvironment:\s*true/, "external processes must start with closed environment")
assert.match(secureProcess, /\/usr\/bin\/kill/, "process-group cleanup must use absolute trusted executable")
assert.match(secureProcess, /root\.signal\(9\)/, "hard cleanup must kill direct child as race-safe fallback")

// No ambient PATH execution in QML
for (const [label, src] of [["Panel.qml", panel], ["Service.qml", service], ["BarWidget.qml", barWidget]]) {
  for (const bare of ["curl", "cp", "find", "ls", "notify-send", "xdg-open"]) {
    const pattern = new RegExp(`command\\s*=\\s*\\[\\s*["']${bare}["']|command\\s*:\\s*\\[\\s*["']${bare}["']`)
    assert.doesNotMatch(src, pattern, `${label} must not execute ${bare} through ambient PATH`)
  }
}

// Diagnostics & policy invariants
assert.match(settingsView, /Copy diagnostic info/, "SettingsView must expose diagnostics button")
assert.match(diagnostics, /function errorCode\(/, "diagnostics must map raw errors to stable codes")
assert.doesNotMatch(diagnostics, /userHome|secureHome|savedState|selectedTeamIds/, "diagnostics must not read personal paths or favorites")
assert.match(policy, /function nextPollDelay\(/, "polling policy must live outside Panel.qml")

assert.match(read("components/MatchList.qml"), /rowsSport !== listSport[^\n]*rows\.values = \[\]/, "switching sport must reset the row model instead of diffing two seasons")

// A typo in a library call or a service member is only `undefined` at runtime:
// resolve every one of them here.
assert.match(service, /isTrustedCrestUrl\([\w.]+,\s*[\w.]+\)/, "crest URLs must be checked against the sport they belong to")
const strip = src => src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "").replace(/([^:"'])\/\/.*$/gm, "$1")
const topLevel = file => new Set([...read(file).matchAll(/^(?:async )?(?:function|var|const|let)\s+(\w+)/gm)].map(m => m[1]))
const qmlFiles = ["", "views/", "components/"].flatMap(dir =>
  readdirSync(new URL(`../${dir}`, import.meta.url)).filter(f => f.endsWith(".qml")).map(f => dir + f))
const serviceMembers = new Set([...service.matchAll(/^  (?:(?:readonly|default|required)\s+)*property\s+[\w.<>]+\s+(\w+)|^  function\s+(\w+)|^  signal\s+(\w+)/gm)].map(m => m[1] || m[2] || m[3]))
assert.ok(serviceMembers.size > 50, "service members must be discoverable")
let resolved = 0
for (const file of qmlFiles) {
  const src = strip(read(file))
  for (const [, alias] of src.matchAll(/(?<![\w.])(Model|Fmt|Policy|Atlas)\.\w/g)) assert.match(src, new RegExp(`^import "[^"]+" as ${alias}$`, "m"), `${file}: ${alias} is not imported`)
  for (const [, path, alias] of src.matchAll(/^import "([^"]+\.js)" as (\w+)/gm)) {
    const names = topLevel(new URL(path, `file:///${file}`).pathname.slice(1))
    for (const [, name] of src.replace(/^import .*$/gm, "").matchAll(new RegExp(`\\b${alias}\\.(\\w+)`, "g"))) {
      assert.ok(names.has(name), `${file}: ${alias}.${name} does not exist in ${path}`)
      resolved++
    }
  }
  for (const [, name] of src.matchAll(/\bservice\.(\w+)/g)) {
    assert.ok(serviceMembers.has(name) || /^(objectName|visible|parent)$/.test(name), `${file}: service.${name} does not exist in Service.qml`)
    resolved++
  }
}
assert.ok(resolved > 200, `only ${resolved} cross-file references were checked`)

console.log("QML cross-file contract passed (v2.0 modular UI, singleton worker, deduplicated hero, bounded I/O, diagnostics)")
