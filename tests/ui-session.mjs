#!/usr/bin/env node
// Run the real panel in a private Quickshell host on the current compositor.
// Existing visual/interaction runners create and remove their own HEADLESS
// outputs. The desktop shell, bar layout and user preferences are untouched.
import { spawn, spawnSync } from "node:child_process"
import { copyFileSync, cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { dirname, join, resolve } from "node:path"
import { fileURLToPath } from "node:url"
import { listRuntimeFiles, listRuntimeFilesAtRef } from "./stage-files.mjs"

const repository = resolve(dirname(fileURLToPath(import.meta.url)), "..")
const directory = mkdtempSync(join(tmpdir(), "omasports-ui-session-"))
const shell = join(directory, "shell")
const home = join(directory, "private-home")
const args = process.argv.slice(2)
// Keep regression captures independent of the desktop's current theme.
const palette = args.find(arg => arg.startsWith("--palette="))?.slice(10) || "dark"
if (palette && !["light", "dark"].includes(palette)) throw new Error("Palette must be light or dark")
// Real providers with a private HOME, for manual checks and benchmarks.
const live = args.includes("--live")
const ref = args.find(arg => arg.startsWith("--source-ref="))?.slice(13)
const separator = args.indexOf("--")
const command = separator >= 0 ? args.slice(separator + 1) : ["node", "tests/visual.mjs", "--sport=all", "--tab=all"]
if (!command.length) throw new Error("A command must follow --")
let host
let log = ""
let status = 1
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
try {
  mkdirSync(join(shell, "sports"), { recursive: true })
  mkdirSync(join(home, ".config", "omarchy"), { recursive: true })
  const preferences = args.includes("--empty") ? { sport: "football", notifications: false } : {
    sport: "football", notifications: false,
    football: { leagueIds: ["47", "61"], teamIds: ["9825", "9772", "9767", "9775"], teamName: "Arsenal", standingsLeagueId: "47" },
    nba: { teamIds: ["13", "9"], teamName: "Los Angeles Lakers", standingsGroup: "Western Conference" },
    f1: { teamIds: ["max_verstappen"], teamName: "Max Verstappen", standingsGroup: "Drivers" },
    nfl: { teamIds: ["3", "2", "1"], teamName: "Chicago Bears", standingsGroup: "American Football Conference" },
    mlb: { teamIds: ["2", "10", "1"], teamName: "Boston Red Sox", standingsGroup: "American League" },
    nhl: { teamIds: ["1", "2"], teamName: "Boston Bruins", standingsGroup: "Eastern Conference" }
  }
  writeFileSync(join(home, ".config", "omarchy", "sports-favorites.json"), JSON.stringify(preferences))
  const systemShell = join(process.env.OMARCHY_PATH || "/usr/share/omarchy", "shell")
  for (const name of ["Commons", "Ui"]) cpSync(join(systemShell, name), join(shell, name), { recursive: true })
  // The host's cross-output dismiss windows would intercept real desktop
  // clicks during headless tests. Disable them only in this private host.
  const keyboardPanel = join(shell, "Ui", "KeyboardPanel.qml")
  const keyboardSource = readFileSync(keyboardPanel, "utf8")
  // Omarchy has changed the condition in front of this list, so match any of them.
  const dismissModel = /model: root\.open\b[^\n?]*\? Quickshell\.screens : \[\]/g
  if ((keyboardSource.match(dismissModel) || []).length !== 1) throw new Error("Headless dismissal isolation contract changed")
  writeFileSync(keyboardPanel, keyboardSource.replace(dismissModel, "model: []"))
  const runtimeFiles = ref ? listRuntimeFilesAtRef(ref, repository) : listRuntimeFiles(repository)
  for (const name of runtimeFiles) {
    const target = join(shell, "sports", name)
    mkdirSync(dirname(target), { recursive: true })
    if (ref) {
      const result = spawnSync("git", ["show", `${ref}:${name}`], { cwd: repository, encoding: "utf8" })
      if (result.status !== 0) throw new Error(result.stderr)
      writeFileSync(target, result.stdout)
    } else copyFileSync(join(repository, name), target)
  }
  // Stage private home in both secure_io.py and worker/security.py so tests
  // never touch real user preferences or caches.
  for (const rel of ["secure_io.py", "worker/security.py"]) {
    const helper = join(shell, "sports", rel)
    try {
      const source = readFileSync(helper, "utf8")
      const original = "    entry = pwd.getpwuid(os.geteuid())\n    path = os.path.abspath(entry.pw_dir)"
      if (source.includes(original)) {
        writeFileSync(helper, source.replace(original, `    path = ${JSON.stringify(home)}`))
      }
    } catch {}
  }
  const paletteSnippet = palette ? `Commons.Color.foreground = "${palette === "light" ? "#242a32" : "#c7d0dd"}"; Commons.Color.background = "${palette === "light" ? "#f4f2ee" : "#1a1f29"}"; Commons.Color.accent = "${palette === "light" ? "#245f93" : "#64b8ef"}"; Commons.Color.urgent = "${palette === "light" ? "#bb3944" : "#ef777e"}"; Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, {"popups.background": Commons.Color.background.toString(), "popups.text": Commons.Color.foreground.toString(), "popups.border": Commons.Color.accent.toString()});` : ""
  writeFileSync(join(shell, "shell.qml"), `import QtQuick\nimport Quickshell\nimport qs.Commons\nimport qs.Commons as Commons\nimport "sports" as Sports\nShellRoot {\n  Sports.Service {\n    id: svc\n    suppressFocus: true\n  }\n  Sports.Panel {\n    id: sports\n    externalService: svc\n    suppressFocus: true\n    Timer { interval: 600; running: true; onTriggered: { ${paletteSnippet} svc.suppressFocus = true; ${live ? "" : "sports.setMockModeForTesting(true); sports.startRound();"} } }\n  }\n}\n`)
  const env = { ...process.env, HOME: home, OMARCHY_PATH: directory, ...(live ? {} : { OMASPORTS_MOCK: "1" }), OMASPORTS_PRIVATE_UI_TEST: "1" }
  host = spawn("quickshell", ["--no-color", "--path", shell], { env, stdio: ["ignore", "pipe", "pipe"] })
  host.stdout.on("data", data => { log += data })
  host.stderr.on("data", data => { log += data })
  let ready = false
  for (let attempt = 0; attempt < 50; attempt++) {
    await sleep(100)
    const check = spawnSync("omarchy-shell", ["miguel.omasports", "getSuppressFocus"], { env, encoding: "utf8" })
    if (check.status === 0 && check.stdout.trim() === "true") { ready = true; break }
    if (host.exitCode !== null) break
  }
  if (!ready) throw new Error(`Private UI host failed to start:\n${log}`)
  await sleep(900)
  console.log("Private Quickshell host ready; user shell and preferences untouched.")
  const result = await new Promise((resolve, reject) => {
    // Headless output creation/removal is shared compositor state. Keep
    // concurrent sessions from racing output discovery and screenshots.
    const lock = join(process.env.XDG_RUNTIME_DIR || tmpdir(), `omasports-ui-session-${process.getuid()}.lock`)
    const child = spawn("flock", ["--exclusive", lock, command[0], ...command.slice(1)], { env, cwd: repository, stdio: "inherit" })
    child.on("error", reject)
    child.on("exit", code => resolve(code ?? 1))
  })
  status = result
} catch (error) {
  console.error(error.message)
} finally {
  if (host && host.exitCode === null) {
    const stopped = new Promise(resolve => host.once("exit", resolve))
    host.kill("SIGTERM")
    await stopped
  }
  mkdirSync(join(repository, "test-artifacts"), { recursive: true })
  writeFileSync(join(repository, "test-artifacts", "ui-session.log"), log)
  if (/TypeError|ReferenceError|Failed to load configuration/.test(log)) {
    console.error("UI runtime errors found; see test-artifacts/ui-session.log")
    status = 1
  }
  rmSync(directory, { recursive: true, force: true })
}
process.exitCode = status
