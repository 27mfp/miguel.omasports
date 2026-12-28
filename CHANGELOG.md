# Changelog

## 2.1.0 — 2026-12-28

### Performance

Measured against 2.0.0 with the same recorded provider responses:

- **Requests:** each provider page is reused until it can have changed. With nothing live, polling drops from 420–480 to 24–40 requests per hour, and unchanged pages are revalidated with ETags instead of downloaded. A live football page is asked for again when FotMob can have a newer copy (about 6 times an hour instead of 180). While a football match is on, one ESPN scoreboard request every 20 seconds covers every match, and each open match card adds one more.
- **Refresh:** a football round that needed 2.6 s now takes 6 ms while its pages are still valid; the other sports go from 230–600 ms to about 1 ms. A first round is still bound by the network.
- **Idle:** an open panel with nothing live no longer animates continuously (about 4% of a core before, 0% now).
- **Startup:** the worker is ready in 35 ms instead of 69 ms and uses 12 MB instead of 18 MB.

### Fixed

- Team crests from ESPN were always rejected, so NBA, NFL, MLB and NHL only showed monograms.
- An outage, a bot wall or a partial failure no longer replaces good data with an empty schedule. The footer says when data is old and why.
- Football live scores come from ESPN's scoreboard, renewed every few seconds, instead of a FotMob league page that can be an hour old. One request covers every match in play. Matches ESPN does not cover use FotMob, whose match pages are renewed every 10 minutes, and the footer shows the real age of the score. Goals, red cards, possession and shots on target in an open match card come from ESPN's match summary while the match is on, and so do lineups FotMob does not have yet; a goal FotMob publishes first is kept. xG, momentum, shot maps and player ratings still come from FotMob.
- The Lineup tab no longer shows FotMob's predicted or previous eleven as if the teams had announced it.
- Match details and links open the right match when two teams meet twice in a season.
- F1: every race has its winner (the list stopped at the fifth race), the running order shows its constructors, half points survive, and unmapped circuits no longer borrow another circuit's drawing.
- The command palette no longer reveals the F1 winner while spoilers are hidden, and upcoming US games no longer show a US Eastern time.
- The bar icon is visible again: the shell hid the button because its icon is drawn, not text.
- Palette search finds teams with or without accents, ignores scattered letters and lists live and nearest matches first.
- After waking without a network, opening the panel or refreshing works as soon as the connection is back instead of a minute later.
- Match lists start at what is live or next instead of the first match of the season, and rows show their day.
- Football standings show recent form again.
- Opening links works on every supported `xdg-open`.
- Keyboard navigation, scroll position and the standings group behave the same in every view, and each sport remembers its group.
- A corrupt cache is rebuilt, a killed worker restarts, and a hung request can no longer block the others or outlive its deadline.

### Changed

- The News tab only appears for the sports that have news.
- NBA scoring runs flash in the Matchday HUD but do not send a notification for each basket.

## 2.0.0 — 2026-12-07

### Added

- **Persistent Stdlib NDJSON Worker & SQLite WAL (`worker/`):** Replaced per-request Python double-forking with a single persistent `python3 -I -S` daemon (`worker/omasports_worker.py`) featuring 3-layer orphan protection (`PR_SET_PDEATHSIG` + `stdin` EOF exit + `shutdown` op), keep-alive `http.client.HTTPSConnection` pooling (`worker/http_pool.py`), and a SQLite WAL cache (`worker/cache.py`) for sub-millisecond SWR sport switches (`0.03 ms`) and indexed crest scanning (`1.1 ms` for 151 cached PNGs).
- **Rich Already-Fetched Provider Data (`worker/providers/{fotmob,espn,f1}.py`):**
  - FotMob lazy match details now expose `lineup`, `momentum`, `shotmap` (x/y + xG + goals), `stats` (All / 1H / 2H), and `hasPendingVAR`.
  - ESPN parallel 5-day slate fetching now exposes MLB `situation` (occupied bases, B-S-O, pitcher/batter, win probability) and NFL `situation` (down/distance, yardLine, Red Zone, timeouts, win probability).
  - 3-layer Formula 1 provider combining free live ESPN F1 scoreboard (5 sessions with real `pre|in|post` state, live lap counter, P1–P22 running order), Jolpica season calendar/standings/winners, and free post-session OpenF1 tire stints (`S/M/H/I/W`) with optional opt-in BYO token.
- **Unified `★ Matchday` Feed & Command Palette:** Aggregate followed teams and drivers across all 6 sports in `views/MatchdayView.qml`, plus fuzzy cross-sport search/pin/export via `components/CommandPalette.qml` (`/` or IPC `palette`).
- **Sport-Native GPU Visual Components (`Shape.CurveRenderer`):** `components/PitchStage.qml`, `components/DiamondWidget.qml`, `components/DriveBar.qml`, `components/CircuitMap.qml`, `components/VectorIcon.qml`, `assets/SportsAtlas.js` (24+ F1 circuits, monochrome sport/UI icons, F1 constructor liveries), and `assets/FlagPaths.js` (4:3 geometric GPU flags).
- **Heraldic Shield Fallbacks & Multi-Surface Polish:** Upgraded `TeamCrest.qml` with GPU Heraldic Shields tinted in club colors, added vertical-bar stacked 2-line score pills in `BarWidget.qml`, Smart Time-Window Spoiler Vault (`spoilerWindowHours`), `reduceMotion` gating, and atomic RFC 5545 `.ics` calendar export with strict CRLF sanitization.
- **Local Marketplace Validator & Worker Test Suite:** Added `tests/worker.test.mjs`, `benchmarks/baseline-v1.5.json`, `benchmarks/after-v2.0.json`, and `npm run test:marketplace` (`0 findings, 0 capabilities`).

### Changed & Fixed

- **Fixed Omarchy 4.5 `shell summon` Compatibility:** Narrowed `manifest.json` to `"kinds": ["service", "bar-widget"]` only; the singleton `Service.qml` lazily hosts `components/MatchdayHud.qml` and `components/CommandPalette.qml`, and `BarWidget.qml` is now stateless per monitor (`shell.serviceFor("miguel.omasports")`).
- **Dismantled Monolithic `Panel.qml`:** Reduced `Panel.qml` from 3,222 lines to 234 lines using `KeyboardPanel` lazy `content: Component`, modular `views/` (`PanelHeader`, `MatchdayView`, `FixturesView`, `LiveView`, `StandingsView`, `SettingsView`), virtualized `ListView`s, deduplicated Hero Stage (no duplicate live match cards), proportional `GridLayout` standings (zero clipping at `1.5×` scale), local `LiveClockPill` pulse timers, and a pinned 24px Vim keyboard footer.
- **Removed Legacy v1.5 Surfaces & Mock Storyline Bug:** Removed superseded root tab/overlay files (`Overlay.qml`, `ServiceBridge.js`, `ActionIcon.qml`, `*Tab.qml`), eliminated all color emojis from UI chrome, and fixed the deterministic mock storyline so live match events stay chronologically consistent with the match clock.

## 1.5.1 — 2026-11-24

### Fixed

- Resolve Omarchy palette colors through `Commons.Color` on Qt 6.12, including private test-host palette overrides.
- Treat provider names, news and other plugin-owned display text literally; escape notification-body markup.
- Conceal the bar outcome indicator, F1 winners/session results, podiums and recent form while the result is hidden. Explicit per-match reveal remains available; hide the news wire in anti-spoiler mode.
- Honor background updates as the polling switch: with the panel closed and background updates disabled, stop workers, queues and all provider retry timers. Notifications and live games no longer override this preference; reopening establishes a new alert baseline.
- Keep local cache discovery and notification-tool detection alive when canceling network rounds; explicitly stop these local helpers on teardown.
- Keep the translucent F1 live badge text legible in both palettes.
- Load crests only from the helper-published local cache. A cold or failed cache displays a monogram without a direct remote Image request, and cache publication updates the visible crest.

### Added

- Diagnostics card in Settings with a sanitized support summary (plugin/Qt, sport/provider, fetch state, cache counts; no favourites, paths, tokens or provider URLs).
- Accessible names/roles for settings controls, fixture/standings pickers and refresh/edit actions.
- Focused model suites by provider/concern, panel policy/state/detail unit tests, a 2x scaling visual baseline, and a weekly live-provider workflow.

### Changed

- Split the data engine into `model/` provider modules behind the unchanged `SportsModel.js` facade; extract polling, state, detail and diagnostics logic into `controllers/`.
- Compress large frozen provider fixtures transparently (8.5 MB → 2.5 MB including visual baselines) and read them through `tests/fixture-io.mjs`.
- Add `.gitattributes` archive exclusions, `.editorconfig`, a private `package.json`, `pyproject.toml`, `.qmllint.ini`, and ruff/mypy/qmllint CI jobs.
- Add a bounded `fetch-batch` command to `secure_io.py` for future process-spawn reduction, with per-request and aggregate byte ceilings.

### Release preparation

- Bump the manifest to 1.5.1 and retain the larger Omarchy 4.5 shared-service/UI plan as follow-up work.
- Add behavioral polling/notification regressions and an opt-in native offscreen UI test with real, unpatched Omarchy imports.

## 1.5.0 — 2026-10-10

### Added

- Compact spotlight summary with expandable match details.
- Three-result previews with expansion to all loaded results within the existing ten-result limit.
- Accessible fixture section and expansion controls, contextual keyboard hints, and two-line spotlight team names.
- Controller regression tests, an opt-in offscreen Quickshell lifecycle test, and expanded/multiple-scale visual baselines.

### Fixed

- Sport and standings selectors retaining labels from previous selections; table changes now reset scroll position.
- ESPN games-behind columns displaying points, and score differences using per-game averages instead of totals.
- Live-row accessibility labels respect hidden scores.
- Live-card period scores revealing results while scores are hidden.
- Standings and schedule dropdowns overlapping the line above them.
- F1 favorites showing a raw driver id instead of the driver's name.
- Portuguese races showing a chequered flag instead of Portugal's flag.
- Live cards shortening only one team's name, and F1 races shown as two "teams" with placeholder crests.
- Pending notifications continuing after alerts were disabled or the sport changed.
- ESPN postponed/canceled games appearing as completed results and malformed competitors interrupting scoreboard parsing.
- Inning/period-only updates retaining stale live-card and spotlight data.
- Overdue fixtures hiding the next future kickoff countdown.
- Saved-state reads and own-write echoes overriding explicit panel routes.
- Mock testing restoring canceled requests as loading or replaying notification queues.
- Mock football live fixtures being removed by a wall-clock cutoff despite the frozen preview clock.
- Mixed-sport mock details, incorrect mock standings groups, stale-source screenshot captures, and cropping at different scales.

### Changed

- Standings use spaced, aligned columns, sport-specific legends with matching colours, and explicit playoff-seeding labels.
- Spotlight home/away presentation shares one component for consistent crests, names, records, and form badges.
- Native UI redesign: fixed navigation, a compact sport picker, clearer score hierarchy, flat fixture/table rows, grouped preferences, and light-theme semantic colors.
- Keyboard cursor movement scrolls focused fixtures into view while the header remains fixed.
- UI tests can use a private Quickshell host with temporary preferences and no desktop-bar changes; screenshots crop IPC-reported geometry.
- ESPN requests prioritize today, cache today/live scoreboards for 15 seconds and surrounding dates/standings for five minutes, and reuse successful days when retrying failures.
- Keyboard row navigation follows the filtered rows actually visible on screen.
- Live-card period scores have quarter/period/inning headers and team labels.
- Positive goal and point differences show a "+" sign in every standings table; F1 constructor names fit without truncation.
- The spotlight footer shows kickoff time instead of repeating the league; F1 lists use race wording and onboarding copy mentions drivers.
- F1 tables and the favorite-driver chip drop placeholder monogram crests, since no constructor artwork is available.
- Consistent sentence-case, plain-language copy across settings, empty states, news and keyboard hints; live counts say matches, games or races per sport.
- Settings cards no longer repeat dividers, and the news card aligns with the schedule's section headings.
- Visual tests verify the loaded source, sport, and route, freeze mock time, and restore temporary display controls after testing.
- Installation documentation explains copied versus linked checkouts and host-specific reload behavior.

### Verification

The implementation passed the full local test matrix, including live provider acceptance, offscreen process lifecycle, 24 standard visual views, seven headless interaction cases, and targeted expanded/scaled captures. The redesign also received isolated light/dark palette and 100%/125%/150% scale checks, plus ten IPC/navigation interaction checks. Hosted runtime/visual matrices remain a follow-up.
