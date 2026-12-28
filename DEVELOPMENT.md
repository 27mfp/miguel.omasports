# 🛠️ Development & Engineering Playbook: OmaSports (`miguel.omasports`)

This document is the operational manual for developers working on the `miguel.omasports` Omarchy plugin. Follow these instructions, conventions, and architectural contracts to prevent regressions and maintain desktop harmony.

---

## 1. Prime Directive: Zero Desktop Interruption

When developing or executing tests on the user's live system:
- **NEVER steal keyboard focus**: Layer-shell popups in Wayland (`KeyboardPanel`) acquire exclusive keyboard focus by default. Any automated test or background script **must** set `setSuppressFocus(true)` via IPC.
- **NEVER popup windows on the active screen**: Always run visual tests using the non-interruptive headless test harness (`node tests/visual.mjs`), which provisions a virtual headless Wayland monitor (`HEADLESS-N`) and routes the panel there.
- **Clean up after yourself**: If a test or script creates a headless monitor or changes settings, always guarantee restoration in a `finally` block.

---

## 2. Architecture & Codebase Map

The plugin uses a clean decoupled architecture: **pure JavaScript data engine** + **modular QML views**.

```
miguel.omasports/
├── SportsModel.js         # Public facade: QML .imports the model modules and re-exports the same API
├── model/
│   ├── core.js            # Catalogs, constants, state parsing, provider-neutral helpers
│   ├── urls.js            # Provider URL validation and safe external-link resolution
│   ├── matches.js         # Selection, grouping, merging, live-clock and identity helpers
│   ├── mock.js            # Deterministic OMASPORTS_MOCK=1 simulation
│   ├── notifications.js   # Notification diffing and markup-safe delivery helpers
│   └── providers/
│       ├── espn.js        # ESPN scoreboards, standings, broadcast, leaders, news
│       ├── f1.js          # Jolpica calendar, standings, results, podium, pole
│       └── fotmob.js      # FotMob league/team pages, match details, events, stats
├── stores/
│   ├── Formatters.js      # Every display rule: ordering, dates, states, tickers, spoiler-safe text
│   └── ServiceStore.js    # Resolves the singleton service from the shell
├── controllers/
│   ├── PanelPolicy.js     # Pure polling, back-off, footer and IPC policy used by Service.qml
│   ├── PanelDiagnostics.js# Sanitized support summary builder
│   └── PanelDetails.js, PanelState.js # v1.5 helpers, exercised by tests only
├── assets/                # SportsAtlas.js (circuits, icons, liveries), FlagPaths.js
├── Service.qml            # Singleton: worker, snapshots, polling, alerts, preferences, IPC "miguel.omasports"
├── BarWidget.qml          # One stateless bar widget per monitor: ticker, sport icon, live dot
├── Panel.qml              # Panel shell: lazy content, keyboard, footer
├── views/                 # PanelHeader, MatchdayView, FixturesView (+ News), LiveView, StandingsView, SettingsView
├── components/
│   ├── MatchList.qml      # The one match list behind Matchday, Schedule and Live
│   ├── MatchRow.qml, MatchSpotlight.qml, LiveClockPill.qml, VectorIcon.qml
│   ├── PitchStage.qml, DiamondWidget.qml, DriveBar.qml, CircuitMap.qml # one stage per sport
│   └── MatchdayHud.qml, CommandPalette.qml # hosted by Service.qml
├── TeamCrest.qml, FlagBadge.qml, PlainText.qml, Theme.qml # shared primitives
├── worker/
│   ├── omasports_worker.py# Persistent NDJSON process: one request per line on stdin
│   ├── resources.py       # Per-URL cache: TTL, provider floor, ETag, last good value
│   ├── http_pool.py       # Keep-alive HTTPS with host allowlist, byte and time limits
│   ├── cache.py           # SQLite: resources, snapshots, crest index
│   ├── security.py        # Private paths, allowlisted hosts and tools
│   └── providers/         # espn.py, f1.py (Jolpica, ESPN, OpenF1), fotmob.py, football_scores.py (ESPN)
├── NetworkProcess.qml, SecureProcess.qml, RetryTimer.qml, secure_io.py # v1.5 process boundary, kept under test
├── manifest.json          # Omarchy plugin manifest
├── package.json           # Dev scripts only (private, zero runtime dependencies)
├── pyproject.toml         # Optional ruff/mypy configuration
├── .qmllint.ini           # qmllint profile for Quickshell's qs.* imports
└── tests/
    ├── run-all.mjs        # Unified test orchestrator (--quick / --full / --runtime)
    ├── model-loader.mjs   # Expands QML .import modules for Node tests
    ├── fixture-io.mjs     # Transparent .gz fixture reader
    ├── stage-files.mjs    # Stages nested runtime files into private Quickshell roots
    ├── sportsmodel.test.mjs # Aggregates the focused model suites in tests/model/
    ├── model/
    │   ├── harness.mjs    # Shared model loader/test counter and export contract
    │   ├── core.test.mjs  # Helpers, state, catalogs, mock mode
    │   ├── espn.test.mjs
    │   ├── f1.test.mjs
    │   ├── fotmob.test.mjs
    │   ├── matches.test.mjs
    │   └── notifications.test.mjs
    ├── panel-logic.test.mjs # PanelPolicy and sanitized diagnostics tests
    ├── compatibility.mjs  # Native offscreen palette, markup, F1 and crest checks
    ├── controller-regressions.mjs # Panel controller regressions (notifications, kickoff, mock state)
    ├── espn-sequence.mjs  # ESPN day sequencing, today-first ordering, cache and retry cases
    ├── offline.mjs        # Offline golden tests against frozen provider payloads
    ├── scenarios.mjs      # Chaos & edge-case scenario tests (429 rate limit, shootouts, red cards)
    ├── notifications.mjs  # Notification delivery, pacing & security tests
    ├── crest-resilience.mjs # Crest cache resilience & 404/corrupt fallback tests
    ├── burnin.mjs         # Burn-in & memory stability tests (mock cycles, TTL pruning)
    ├── security-hardening.mjs # Process/file hardening checks
    ├── release-guard.mjs  # Installable payload guard (agent-control files)
    ├── manifest.mjs       # Manifest/package structure contract checks
    ├── qml-contract.mjs   # Static cross-file QML wiring and harness contracts
    ├── runtime.mjs        # Opt-in offscreen Quickshell process-lifecycle test (uses runtime/shell.qml)
    ├── ui-session.mjs     # Private Quickshell host with temporary preferences for UI tests
    ├── interaction.mjs    # Opt-in headless interaction tests (routing, toggles, lifecycle)
    ├── visual.mjs         # Headless visual test runner with perceptual diff comparisons
    ├── diff.py            # Perceptual diffing engine (pixel mismatch % & heatmaps)
    ├── crop.py            # Popup card crop from IPC-reported geometry
    ├── live.mjs           # Live E2E integration tests against real provider APIs
    ├── capture-fixtures.mjs # Captures new real-world payloads for offline testing (network required)
    └── fixtures/
        ├── *.json|*.html|*.gz # Frozen payloads; large files are gzip-compressed
        └── visual-goldens/# Approved baseline visual PNG snapshots
```

---

## 3. Quickshell IPC Protocol

All IPC commands are sent via the running Omarchy shell:
`omarchy-shell miguel.omasports <method> [args...]`

| Method | Arguments | Description |
| :--- | :--- | :--- |
| `route` | `tabName: string` (`"fixtures"`, `"live"`, `"standings"`, `"settings"`; `"news"` for NBA, NFL, MLB and NHL) | Opens the panel and routes directly to the requested tab. |
| `sport` | `sportName: string` (`"football"`, `"f1"`, `"nba"`, `"nfl"`, `"mlb"`, `"nhl"`) | Switches active sport and triggers background fetch. |
| `getActiveSport` | *none* | Returns the currently active sport string (e.g. `"football"`). |
| `getRoute` / `getOpened` | *none* | Returns current panel route / visibility for safe test orchestration. |
| `getAntiSpoiler` / `getNotifications` | *none* | Returns notification privacy settings. |
| `getBackgroundUpdates` / `getBarTicker` / `getSpotlight` | *none* | Returns display and polling settings. |
| `getSuppressFocus` / `getTargetScreen` | *none* | Returns test-isolation state for verification and restoration. |
| `matchday` / `setMatchdayFilter` | — / `filterName: string` | Opens the unified feed / filters it (`all`, `live`, `today`, `upcoming`, `results`). |
| `palette`, `hud` | *none* | Toggles the command palette / the floating HUD. |
| `scheduleSection` | `sub: string` | Filters the schedule (`all`, `upcoming`, `recent`). |
| `exportIcs` | *none* | Exports the calendar file. |
| `getDiagnostics` / `copyDiagnostics` | *none* | Returns / copies the sanitized support summary. |
| `toggleSpoiler` | *none* | Toggles Anti-Spoiler Shield globally. |
| `refresh` | *none* | Force-refreshes the current sport and the followed ones. |
| `open` | *none* | Opens the panel window. |
| `close` | *none* | Closes the panel window. |
| `toggle` | *none* | Toggles panel visibility. |
| `setSuppressFocus` | `suppress: bool` | Enables/disables layer-shell keyboard focus acquisition (critical for automated testing). |
| `setTargetScreen` | `screenName: string` | Directs the panel to render on a specific monitor (e.g. `"HEADLESS-1"`). Empty string resets to default. |

---

## 4. Testing Playbook

### A. Unified S-Tier Master Runner (Run Everything)
Executes the local quality gates across pure JS logic, goldens, manifest/package integrity, scenarios, notifications, crest resilience, burn-in memory stability, plugin validation, live E2E integration, and perceptual visual diffs. Desktop interaction testing is opt-in:
```bash
node tests/run-all.mjs           # standard full verification (includes live E2E and visual diff)
node tests/run-all.mjs --quick   # non-desktop logic gates
node tests/run-all.mjs --quick --interactive # opt-in safe headless interaction gate
node tests/run-all.mjs --full --runtime # all sports/tabs plus isolated runtime gate
```

### B. Unit Tests (Pure Model Engine)
Always run before committing changes to `SportsModel.js` or `model/`:
```bash
node tests/sportsmodel.test.mjs          # all focused model suites
node tests/model/espn.test.mjs           # one provider in isolation
node tests/panel-logic.test.mjs          # PanelPolicy / diagnostics
node tests/worker.test.mjs               # NDJSON protocol and provider parsers
node tests/worker-resilience.test.mjs    # outages, polling budget, ETag, deadlines
```
Use the suite output for the current case count; new regressions are added as bugs are fixed.

### C. Offline Golden Regression Tests
Verifies parser output against frozen real-world provider payloads without touching the network:
```bash
node tests/offline.mjs
```
Use the suite output for the current case count.
> **Note**: Only update goldens via `node tests/capture-fixtures.mjs` if you are intentionally updating data schemas.

### D. QML Cross-File Contract Suite
Checks score-reveal/anti-spoiler wiring, provider retry floors, and fail-closed desktop test harness contracts without starting Quickshell. It also resolves every `Model.`, `Fmt.`, `Policy.`, `Atlas.` and `service.` reference in QML, so a renamed member fails here instead of rendering `undefined`:
```bash
node tests/qml-contract.mjs
```

### E. Chaos & Edge-Case Scenario Suite
Verifies resilience against penalty shootouts, extra time (`AET`), red cards, HTTP 429 rate limits, HTML bot-walls, and extreme team names:
```bash
node tests/scenarios.mjs
```
Use the suite output for the current case count.

### F. Safe Headless Interaction Suite
Tests real-time UI state toggling only on a dedicated virtual monitor with confirmed focus suppression:
```bash
node tests/interaction.mjs
```
The suite provisions a dedicated headless monitor and restores its saved session state.

### G. Notification & Delivery Suite
Validates desktop notification diffing, goal alerts, anti-spoiler concealment, lifecycle transitions, crest key sanitization, queue capping, 500ms toast pacing, and `notify-send` argument escaping:
```bash
node tests/notifications.mjs
```
Use the suite output for the current case count.

### H. Crest Cache Resilience & Fallback Suite
Validates monogram derivation, safe cache keys, trusted URL rules and log hygiene. Real cold/published image behavior is checked by `tests/compatibility.mjs`; malformed cache images are exercised by `tests/security-hardening.mjs`:
```bash
node tests/crest-resilience.mjs
```
Use the suite output for the current case count.

### I. Burn-In & Memory Stability Suite
Simulates 100 consecutive mock polling cycles, verifies array and queue bounds (`detailQueue ≤ 8`, `notificationQueue ≤ 5`), tests `seenMap` TTL pruning (6h), and measures heap stability:
```bash
node tests/burnin.mjs
```
Use the suite output for the current case count.

### J. Isolated Quickshell runtime check

```bash
node tests/runtime.mjs
```

This opt-in suite runs an offscreen Quickshell process. It checks the real network worker's completion and restart behavior without attaching to the Omarchy shell or opening a window. It requires Quickshell locally and is separate from hosted syntax checks.

### K. Omarchy Plugin Validation
Validates QML syntax, plugin structure, and manifest integrity:
```bash
omarchy plugin validate .
```
*Must always exit with return code 0.*

### K2. Optional Python and QML static analysis
These tools are CI-only and are not runtime dependencies:
```bash
uvx ruff check secure_io.py worker tests/security-helper.py tests/diff.py tests/crop.py
uvx --with pillow mypy
qmllint -i /usr/share/omarchy/shell/Commons/qmldir -i /usr/share/omarchy/shell/Ui/qmldir ./*.qml views/*.qml components/*.qml
```
`.qmllint.ini` documents the Quickshell-specific false positives that are
intentionally non-blocking. CI runs ruff/mypy and a syntax-focused qmllint pass.

### L. Live Provider E2E Integration
Hits real provider APIs (FotMob, ESPN, Jolpica) to verify parsers work against live data. Requires network access; only runs in standard and `--full` modes:
```bash
node tests/live.mjs football   # football only (default in standard mode)
node tests/live.mjs all        # all 6 sports (used in --full mode)
```
Case counts and skips depend on provider availability; inspect the current suite output.
> **Note**: Excluded from `--quick` to avoid blocking commits on third-party network issues.

### M. Isolated visual and interaction checks

Use the private host for UI development; installing or reloading the plugin in
the user's desktop shell is unnecessary:

```bash
node tests/ui-session.mjs
node tests/ui-session.mjs -- node tests/interaction.mjs
node tests/ui-session.mjs -- node tests/visual.mjs --sport=football --tab=all --capture-only
node tests/ui-session.mjs --palette=light -- node tests/visual.mjs --sport=football --tab=all --capture-only --artifacts=test-artifacts/light-ui
node tests/ui-session.mjs -- node tests/visual.mjs --sport=mlb --tab=fixtures --expanded --scale=1.5 --capture-only
node tests/ui-session.mjs -- node tests/visual.mjs --sport=mlb --tab=fixtures --scale=2 --capture-only
node tests/ui-session.mjs --live -- <command>   # real providers, private home
node tests/ui-session.mjs --source-ref=HEAD --empty -- node tests/visual.mjs --sport=football --tab=fixtures --capture-only
```

`ui-session.mjs` copies the installed Commons/Ui kit and the current production
components into a temporary directory. Only its staged secure helper uses a
private home. The test host disables cross-display dismissal windows, which
otherwise intercept physical-screen clicks even with keyboard focus suppressed.
Sessions serialize compositor mutations with `flock`. The runner restores state and removes its headless monitor; the host is stopped
and its staging directory removed in `finally`.

The session seeds representative favorites for every sport. `--empty` exercises
onboarding/empty selections. Palette overrides apply only in the private process.
Captures use `getPanelGeometry` and the requested output scale, so neither the
wallpaper nor a particular border color affects cropping. Pillow is required;
the runner uses the system Python if the default interpreter lacks it.

`--capture-only` writes candidates marked REVIEW without modifying baselines.
After inspecting candidates, use `--update-goldens` or copy the reviewed captures
into `tests/fixtures/visual-goldens`. Expanded and non-default-scale states have
separate filenames. Compare approved baselines with the default session command.
The report is `test-artifacts/visual-report.html` (or the `--artifacts` directory).

### N. Before every commit
Run the quick suite. Git hooks are not part of the repository:
```bash
node tests/run-all.mjs --quick
```

### O. Reloading Omarchy Shell
To apply QML changes to the live desktop environment without restarting the user session:
```bash
omarchy-restart-shell
```

---

## 5. Critical Engineering Rules & Gotchas

1. **One model, many panels**: `Service.qml` owns all state. Views and the bar read from it, and never fetch or keep a second copy.

2. **React to the property you read**: a derived binding can still be stale inside another object's change handler. Handle the derived property's own signal (`onSurfaceVisibleChanged`), not its inputs.

3. **Row models**: `MatchList` feeds a `ScriptModel` keyed by id so that a refresh updates rows in place. Diffing two unrelated seasons (800+ rows) blocks the shell for more than 100 ms, so `MatchList` clears the model first when the sport changes or the list length jumps.

4. **Anti-Spoiler Concealment**: every surface that can show a result goes through `service.isMatchScoreHidden(match)`, including the palette, ticker, tooltips and F1 winners. `service.toggleRevealScore(matchId)` reveals one match.

5. **API Rate Limits**: `worker/resources.py` enforces the floors, and a forced refresh does not go below them.
   - **FotMob**: match pages **20 s**; league and team pages **60 s**, because their edge copy can be up to an hour old. The edge keeps a live match page for 10 minutes (`s-maxage=600`, measured 2026-12-28), so `ResourceCache` waits for `s-maxage - Age` (at most 10 minutes) before asking again. A round reports the age of the oldest live score it shows. Live scores come from ESPN's `soccer/all` scoreboard (**20 s**, one request per New York day, `football_scores.py`), matched by kickoff and both team names; a match it does not know falls back to `/match/<id>`, for followed teams and, while the panel is open, up to four others; the rest keep the newest copy already read. A match page at most 4 minutes older than ESPN's answer wins when it has more goals, because ESPN can add them late; its goals then stay in the open card too. An open match card also reads ESPN's `summary?event=<id>` (**20 s**) from 90 minutes before kickoff until FotMob's page has the final result; `_with_summary` replaces only events, possession, shots on target, goals per player and a missing lineup, and events only when their goals add up to the score. In FotMob's payload `pageUrl` is shared by every meeting of the two teams. `/api/*` is disallowed by robots.txt: do not use it.
   - **F1 (Jolpica, OpenF1, ESPN)**: **20 s**.
   - **ESPN (NBA, NFL, MLB, NHL)**: **15 s**.
   - Each resource is reused until it can have changed: a schedule expires at the next kickoff, and only live matches are polled.

6. **A failed fetch is not an empty one**: parsers raise or return `None` on an unexpected payload, so the last good data stays on screen and the footer says it is old. Live matches whose own source failed carry `asOf`, and stop counting as live after 30 minutes. F1 drops the frozen live feed after the same 30 minutes and follows the race clock.

## Omarchy 4.5 compatibility patch (1.5.1)

Run `node tests/run-all.mjs --quick --runtime` on an installed Omarchy host. The runtime option includes `tests/compatibility.mjs`, which stages the production components and installed Commons/Ui imports in a temporary Quickshell root. It uses the offscreen platform, a private home and a synthetic local crest, with no `OmarchyLoadPatch`, windows or live provider requests. It verifies palette resolution, literal markup, hidden/revealed F1 results and local cache publication. The Node controller suite exercises the real polling/dispatcher functions against paused and resumed state.

All plugin-owned text derives from `PlainText.qml`. All image downloads use the bounded helper cache; TeamCrest consumes the published key map through the tab/row components. Keep these files in copied installations. The original redesign notes are in [the 4.5 plan](docs/omarchy-4.5-plan.md); 2.0.0 implements the shared service.

The private UI harness defaults to a fixed dark palette; use `--palette=light` for the second palette. Its HOME and preferences are temporary, so the mock screenshots exercise the cold-cache monogram path without live CDN fallback. The checked-in dark baselines were reviewed for Omarchy 4.5 / Qt 6.12; see [release evidence](docs/release-checklist.md) before updating them. The installed desktop theme does not determine these captures.

Fractional-scaling coverage includes 1x, 1.5x and 2x baselines for the MLB
fixtures card. `--full` runs the 2x case; the npm scripts `test:visual:scale1`,
`test:visual:scale1.5` and `test:visual:scale2` run each scale directly.

## 6. Localization readiness

User-facing text currently lives in QML string literals and is written whole
(with `%1`-style placeholders where a value is interpolated). This keeps the
strings ready for translation, but the plugin does **not** ship translation
catalogs yet. Omarchy's runtime localization path is `Commons.Translations`
with flat JSON files in an `i18n/` directory beside the QML; a full pass should
introduce `en.json` first, then add languages, and must preserve visual goldens
because English output stays byte-identical. Do not substitute `qsTr()` alone
for this: it would not use Omarchy's language selection.

## 7. Continuous integration

`.github/workflows/tests.yml` runs the Node suites, Python ruff/mypy, and a
qmllint syntax pass on every push and pull request.
`.github/workflows/live-providers.yml` runs `tests/live.mjs all` weekly and on
demand to catch FotMob/ESPN/Jolpica schema drift. Dev tooling is never imported
by runtime code.
