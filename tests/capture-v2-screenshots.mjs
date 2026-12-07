#!/usr/bin/env node
// Captures real rendered v2.0 Quickshell screenshots on a headless Hyprland output.
// Invoked inside `node tests/ui-session.mjs [--palette=dark|light] -- node tests/capture-v2-screenshots.mjs --mode=<dark|light|scale1.5>`
import { execFileSync, execSync } from "node:child_process"
import { existsSync, mkdirSync, unlinkSync } from "node:fs"
import { join } from "node:path"

const ARGS = process.argv.slice(2)
const MODE = ARGS.find((a) => a.startsWith("--mode="))?.slice(7) || "dark"
const OUT_DIR = ARGS.find((a) => a.startsWith("--out="))?.slice(6) || join(process.cwd(), "test-artifacts", "v2")
const SCALE = MODE === "scale1.5" ? 1.5 : 1.25
const CROP_SCRIPT = join(process.cwd(), "tests", "crop.py")
const PYTHON = "/usr/bin/python3"

mkdirSync(OUT_DIR, { recursive: true })

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const sh = (cmd) => execSync(cmd, { stdio: "pipe", encoding: "utf8" }).trim()
const ipc = (method, ...args) => execFileSync("omarchy-shell", ["miguel.omasports", method, ...args], { stdio: "pipe", encoding: "utf8" }).trim()

function headlessMonitors() {
  return [...sh("hyprctl monitors").matchAll(/Monitor (HEADLESS-\d+)/g)].map((m) => m[1])
}

function createHeadless(scale) {
  const before = headlessMonitors()
  const out = sh("hyprctl output create headless")
  const mon = out.match(/HEADLESS-\d+/)?.[0] || headlessMonitors().find((n) => !before.includes(n))
  if (!mon) throw new Error("Failed to create HEADLESS monitor")
  try {
    sh(`hyprctl eval "hl.monitor({ output = '${mon}', mode = '1920x1080@60', position = 'auto', scale = ${scale} })"`)
  } catch {
    sh(`hyprctl keyword monitor "${mon},1920x1080@60,auto,${scale}"`)
  }
  return mon
}

function snapPanel(mon, filename) {
  const raw = join(OUT_DIR, `raw-${filename}`)
  const dst = join(OUT_DIR, filename)
  sh(`grim -o "${mon}" "${raw}"`)
  const geom = JSON.parse(ipc("getPanelGeometry"))
  const rect = [
    Math.ceil(geom.x * SCALE),
    Math.ceil(geom.y * SCALE),
    Math.floor(geom.width * SCALE) - 2,
    Math.floor(geom.height * SCALE) - 1
  ]
  execFileSync(PYTHON, [CROP_SCRIPT, raw, dst, ...rect.map(String)], { stdio: "pipe" })
  if (existsSync(raw)) unlinkSync(raw)
  console.log(`  ✓ Saved ${dst} (${rect[2]}x${rect[3]})`)
}

function snapHud(mon, filename) {
  const raw = join(OUT_DIR, `raw-${filename}`)
  const dst = join(OUT_DIR, filename)
  sh(`grim -o "${mon}" "${raw}"`)
  // Crop the top-right corner where MatchdayHud renders (scale-adjusted)
  const w = Math.round(360 * SCALE)
  const h = Math.round(160 * SCALE)
  const x = Math.max(0, 1920 - w)
  execFileSync(PYTHON, [CROP_SCRIPT, raw, dst, String(x), "0", String(w), String(h)], { stdio: "pipe" })
  if (existsSync(raw)) unlinkSync(raw)
  console.log(`  ✓ Saved ${dst} (HUD)`)
}

let mon = null
try {
  mon = createHeadless(SCALE)
  await sleep(500)
  ipc("setTargetScreen", mon)
  ipc("setSuppressFocus", "true")
  ipc("setMockMode", "true")
  ipc("setNotifications", "false")
  await sleep(600)

  if (MODE === "dark") {
    // 1. ★ Matchday unified view (Dark)
    ipc("open")
    await sleep(400)
    ipc("matchday")
    await sleep(500)
    snapPanel(mon, "omasports-matchday-dark.png")

    // 2. Football Live + PitchStage Overview
    ipc("sport", "football")
    await sleep(450)
    ipc("route", "fixtures")
    ipc("setSubTab", "overview")
    await sleep(500)
    snapPanel(mon, "omasports-football-live-dark.png")

    // 3. Football Expanded Momentum & xG Shotmap
    ipc("setSubTab", "momentum")
    await sleep(450)
    snapPanel(mon, "omasports-football-momentum-dark.png")

    // 4. F1 Monza Circuit + Live Running Order Tower
    ipc("sport", "f1")
    await sleep(450)
    ipc("route", "fixtures")
    ipc("setSubTab", "tower")
    await sleep(500)
    snapPanel(mon, "omasports-f1-circuit-dark.png")

    // 5. F1 Standings with 3px constructor livery bars
    ipc("route", "standings")
    await sleep(450)
    snapPanel(mon, "omasports-f1-standings-dark.png")

    // 6. MLB Live 82x82 Diamond + B-S-O + Linescore + Win-Prob
    ipc("sport", "mlb")
    await sleep(450)
    ipc("route", "fixtures")
    await sleep(500)
    snapPanel(mon, "omasports-mlb-diamond-dark.png")

    // 7. NFL Live 100-Yard Drive Bar + Red Zone
    ipc("sport", "nfl")
    await sleep(450)
    ipc("route", "fixtures")
    await sleep(500)
    snapPanel(mon, "omasports-nfl-drive-dark.png")

    // 8. Floating Matchday HUD overlay
    ipc("close")
    await sleep(400)
    ipc("sport", "football")
    ipc("setHudVisible", "true")
    await sleep(500)
    snapHud(mon, "omasports-hud-dark.png")
    ipc("setHudVisible", "false")
  } else if (MODE === "light") {
    ipc("open")
    await sleep(400)
    ipc("matchday")
    await sleep(500)
    snapPanel(mon, "omasports-matchday-light.png")

    ipc("sport", "football")
    await sleep(450)
    ipc("route", "fixtures")
    ipc("setSubTab", "overview")
    await sleep(500)
    snapPanel(mon, "omasports-football-light.png")
    ipc("close")
  } else if (MODE === "scale1.5") {
    ipc("open")
    await sleep(400)
    ipc("sport", "football")
    await sleep(450)
    ipc("route", "standings")
    await sleep(500)
    snapPanel(mon, "omasports-standings-scale1.5-dark.png")
    ipc("close")
  }
} finally {
  if (mon) {
    try { sh(`hyprctl output remove "${mon}"`) } catch {}
  }
}
