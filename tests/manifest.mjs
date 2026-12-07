#!/usr/bin/env node
// Repository-local manifest/package contract check for OmaSports v2.0.
import { existsSync, readdirSync, readFileSync } from "node:fs"
import assert from "node:assert/strict"

const root = new URL("../", import.meta.url)
const manifest = JSON.parse(readFileSync(new URL("manifest.json", root), "utf8"))

assert.equal(manifest.schemaVersion, 1, "manifest schemaVersion must be 1")
assert.match(String(manifest.id), /^[a-z0-9]+(?:\.[a-z0-9-]+)+$/, "manifest id is invalid")
assert.ok(String(manifest.name).trim(), "manifest name is required")
assert.match(String(manifest.version), /^\d+\.\d+\.\d+(?:[-+].*)?$/, "manifest version is invalid")

// v2.0 Omarchy 4.5 summon fix: declare ONLY ["service", "bar-widget"] (never overlay/menu!)
assert.deepEqual(manifest.kinds, ["service", "bar-widget"], "manifest kinds must be strictly ['service', 'bar-widget']")
assert.equal(manifest.entryPoints?.service, "Service.qml", "service entry point drifted")
assert.equal(manifest.entryPoints?.barWidget, "BarWidget.qml", "bar widget entry point drifted")
assert.equal(manifest.entryPoints?.overlay, undefined, "overlay entry point must not be declared (hosted lazily by Service.qml)")
assert.ok(existsSync(new URL(manifest.entryPoints.service, root)), "service entry point is missing")
assert.ok(existsSync(new URL(manifest.entryPoints.barWidget, root)), "bar widget entry point is missing")

const schema = manifest.barWidget?.schema
assert.ok(Array.isArray(schema), "bar widget settings schema is required")
const keys = schema.map((setting) => {
  assert.match(String(setting.key), /^[a-z][A-Za-z0-9]*$/, `invalid setting key: ${setting.key}`)
  assert.ok(["boolean", "string", "number", "enum"].includes(setting.type), `invalid setting type: ${setting.type}`)
  assert.ok(String(setting.label).trim(), `missing label for ${setting.key}`)
  if (setting.type === "enum") {
    assert.ok(Array.isArray(setting.options) && setting.options.length > 0, `enum ${setting.key} needs options`)
  }
  return setting.key
})
assert.equal(new Set(keys).size, keys.length, "manifest setting keys must be unique")

for (const file of [
  "Service.qml", "BarWidget.qml", "Panel.qml", "PlainText.qml", "Theme.qml",
  "TeamCrest.qml", "FlagBadge.qml", "NetworkProcess.qml", "SecureProcess.qml",
  "secure_io.py", "RetryTimer.qml", "SportsModel.js",
  "worker/omasports_worker.py", "worker/cache.py", "worker/http_pool.py", "worker/security.py",
  "worker/providers/fotmob.py", "worker/providers/espn.py", "worker/providers/f1.py",
  "assets/SportsAtlas.js", "assets/FlagPaths.js",
  "stores/ServiceStore.js", "stores/Formatters.js",
  "views/PanelHeader.qml", "views/MatchdayView.qml", "views/FixturesView.qml",
  "views/LiveView.qml", "views/StandingsView.qml", "views/SettingsView.qml",
  "components/VectorIcon.qml", "components/PitchStage.qml", "components/DiamondWidget.qml",
  "components/DriveBar.qml", "components/CircuitMap.qml", "components/MatchSpotlight.qml",
  "components/MatchRow.qml", "components/MatchdayHud.qml", "components/CommandPalette.qml"
]) {
  assert.ok(existsSync(new URL(file, root)), `required runtime file is missing: ${file}`)
}

const rootQml = readdirSync(new URL("../", import.meta.url)).filter((f) => f.endsWith(".qml"))
const viewQml = readdirSync(new URL("../views", import.meta.url)).filter((f) => f.endsWith(".qml"))
const compQml = readdirSync(new URL("../components", import.meta.url)).filter((f) => f.endsWith(".qml"))
const totalQml = rootQml.length + viewQml.length + compQml.length
assert.ok(totalQml >= 20, "unexpectedly incomplete QML package")

for (const file of ["Panel.qml", "Service.qml"]) {
  const src = readFileSync(new URL(file, root), "utf8")
  const m = src.match(/readonly property string pluginVersion:\s*"([^"]+)"/)
  assert.ok(m, `${file} must expose pluginVersion for diagnostics`)
  assert.equal(m[1], manifest.version, `${file} pluginVersion drifted from manifest.json`)
}

console.log(`Manifest contract passed (${manifest.id} ${manifest.version}; ${keys.length} settings; ${totalQml} QML files)`)
