<div align="center">
  <img src="icon.png" alt="OmaSports icon" width="96" height="96">
  <h1>OmaSports</h1>
  <p><strong>Live scores, fixtures, and standings for Omarchy.</strong></p>
  <p>
    <a href="https://github.com/basecamp/omarchy">Omarchy</a> ·
    <a href="#install">Install</a> ·
    <a href="#configuration">Configure</a> ·
    <a href="#development">Development</a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/version-1.5.1-38bdf8" alt="Version 1.5.1">
    <img src="https://img.shields.io/badge/platform-Linux-f59e0b" alt="Linux">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-22c55e" alt="MIT license"></a>
  </p>
</div>

![OmaSports football fixtures panel](preview.png)

<p align="center"><sub>Native UI preview captured on an isolated headless display using deterministic demo data.</sub></p>

## Overview

OmaSports is a native Omarchy bar plugin for keeping up with the games you follow. Open the panel for a compact score center, or leave the live ticker enabled for a quick update beside the bar icon.

It supports football, basketball, Formula 1, American football, baseball, and ice hockey without accounts or API keys.

## Features

- **Live scores and fixtures** — Browse live games, recent results, upcoming matches, and league news.
- **Standings** — View football tables, NBA/NHL conferences, NFL conferences and MLB leagues (ordered by playoff seed), and F1 driver or constructor championships.
- **Follow teams and drivers** — Combine multiple favorites into one schedule and spotlight the next important game.
- **Anti-spoiler mode** — Hide live and finished scores until you choose to reveal them.
- **Bar ticker & Matchday HUD** — Show a followed team’s live score beside the bar icon, or pin an optional non-focus-stealing Matchday HUD overlay (`H`) with configurable screen position and auto-show on live games.
- **Desktop notifications** — Receive kickoff (15m), goal, half-time, and full-time alerts through `notify-send`.
- **Match detail cards** — See broadcast information, venues, leaders, form, events, possession, and period scores when the provider supplies them.
- **Keyboard and IPC control** — Filter fixtures with `/`, jump between tabs (`1`–`3`), toggle spoiler/HUD (`S`/`H`), or script the panel with `omarchy-shell`.
- **Resilient crests & offline SVG flags** — Team crests use a validated local cache with 3-letter broadcast monogram fallbacks, and country flags render from bundled offline MIT-licensed SVGs (`assets/flags/`).

### New in 1.5.1

Omarchy 4.5 / Qt 6.12 palette compatibility, literal provider text, broader anti-spoiler coverage and a background-update preference that also stops live polling and retries. See [release verification](docs/release-checklist.md) for the tested scope.

### New in 1.5.0

A native redesign brings a compact sport picker, fixed navigation, clearer scores, flatter match lists, and grouped preferences. The spotlight starts compact, with optional match details. Recent results show a three-game preview with expansion, and fixture controls support keyboard navigation with contextual hints. ESPN refreshes prioritize today's games and cache surrounding dates and standings. Notification cancellation, postponed-game labels, inning updates, and kickoff countdowns also received fixes.

See [the changelog](CHANGELOG.md) for release notes and [RUNNING.md](RUNNING.md) for update instructions.

## Supported sports

| Sport | Coverage | Provider |
| --- | --- | --- |
| ⚽ Football / soccer | 100+ leagues and cups, including Premier League, La Liga, Primeira Liga, Serie A, Bundesliga, Champions League, MLS, and Brasileirão | [FotMob](https://www.fotmob.com/) |
| 🏀 Basketball | NBA teams, fixtures, and Eastern/Western Conference standings | [ESPN](https://www.espn.com/) |
| 🏎 Formula 1 | Grand Prix calendar, sessions, driver standings, and constructor standings | [Jolpica](https://api.jolpi.ca/ergast/f1/) |
| 🏈 American football | NFL fixtures and AFC/NFC standings | [ESPN](https://www.espn.com/) |
| ⚾ Baseball | MLB fixtures and American/National League standings | [ESPN](https://www.espn.com/) |
| 🏒 Ice hockey | NHL fixtures and Eastern/Western Conference standings | [ESPN](https://www.espn.com/) |

Provider data is public and may change, be rate-limited, or be temporarily unavailable. OmaSports does not require credentials and does not send data to a separate OmaSports service.

## Install

### From GitHub

```bash
omarchy plugin add https://github.com/27mfp/miguel.omasports --enable
```

The plugin appears in the center section of the Omarchy bar. Open it from the bar icon, then select a sport and the teams or leagues you want to follow.

### From a local checkout

Follow [Running OmaSports from source](RUNNING.md#install-the-working-tree-into-the-live-bar) for installation and updates. It covers copied installations, linked development checkouts, validation, and when to restart the shell.

To remove it:

```bash
omarchy plugin remove miguel.omasports
```

## Configuration

The panel’s settings screen controls notifications, background polling, anti-spoiler mode, refresh cadence, followed teams, the bar ticker, the spotlight card, and the league news wire. It also has a **Copy** button under Diagnostics for a sanitized support summary (plugin/Qt version, sport/provider, fetch state and cache counts; no favourites, paths, tokens or provider URLs).

With **Update in the background** off, closing the panel stops automatic score, detail, news and crest requests, including retries. Alerts then update only while the panel is open. Reopening establishes a fresh baseline so goals scored while paused are not replayed as new alerts.

Anti-spoiler also conceals the bar’s outcome colors, F1 winners and podiums, and recent form for hidden matches. The news wire stays hidden because headlines can reveal results. Crests appear from the validated local cache; unavailable crests use a monogram.

The plugin also exposes these manifest settings:

| Setting | Default | Description |
| --- | --- | --- |
| `showBarTicker` | `true` | Show a followed team’s live score in the bar. |
| `backgroundUpdates` | `true` | Fetch scores, news and crests while closed; when off, alerts update only while open. |
| `panelPosition` | `auto` | Choose automatic, icon-anchored, or centered panel placement. |
| `autoShowHudOnLive` | `false` | Automatically show the floating Matchday HUD when a followed team plays live. |
| `hudPosition` | `top-right` | Screen anchor for the optional Matchday HUD (`top-right`, `bottom-right`, `top-center`). |

Preferences are stored locally at:

```text
~/.config/omarchy/sports-favorites.json
```

Team crests are cached locally at:

```text
~/.cache/omarchy-omasports/logos/
```

## Keyboard and IPC

Inside the panel:

| Key | Action |
| --- | --- |
| `/` | Filter fixtures by team, league, or round (`Esc` to clear) |
| `1` / `2` / `3` | Switch to Fixtures, Live, or Standings |
| `r` | Refresh scores |
| `s` | Toggle anti-spoiler mode |
| `h` | Toggle the floating Matchday HUD |
| `←` / `→` | Move between tabs and controls |
| `Enter` | Activate the focused control or match |

Common shell commands:

```bash
omarchy-shell miguel.omasports toggle
omarchy-shell miguel.omasports route live
omarchy-shell miguel.omasports sport f1
omarchy-shell miguel.omasports refresh
omarchy-shell miguel.omasports toggleSpoiler
omarchy-shell miguel.omasports toggleHud
omarchy-shell miguel.omasports getActiveSport
```

The complete IPC contract, including safe headless-test controls, is documented in [DEVELOPMENT.md](DEVELOPMENT.md).

## Requirements

- Omarchy with its Quickshell-based desktop shell
- Python 3 (`/usr/bin/python3`) for bounded provider requests and secure local state/cache handling
- `xdg-open` for opening provider match pages
- `notify-send` for desktop notifications (optional; scores still work without it)

No account, API key, background daemon, or separate service is required.

## Development

Validate the plugin and run the fast local quality gate:

```bash
omarchy plugin validate .
node tests/run-all.mjs --quick
```

The repository also includes:

```bash
npm run test:marketplace                   # local replica of marketplace validation & security baseline
node tests/ui-session.mjs -- node tests/interaction.mjs # isolated IPC and navigation tests
node tests/ui-session.mjs                  # isolated visual regression suite
node tests/offline.mjs                     # frozen provider payload regressions
node tests/live.mjs all                     # live provider acceptance tests; network required
node tests/release-guard.mjs                # release payload safety checks
npm test                                    # alias for the quick quality gate
npm run test:visual:scale2                  # 2x fractional-scaling comparison
```

Optional CI-only static analysis (no runtime dependencies):

```bash
uvx ruff check secure_io.py tests/security-helper.py tests/diff.py tests/crop.py
uvx mypy secure_io.py tests/security-helper.py tests/diff.py tests/crop.py
qmllint -i /usr/share/omarchy/shell/Commons/qmldir -i /usr/share/omarchy/shell/Ui/qmldir ./*.qml
```

The UI session runs production components in a private Quickshell host with temporary preferences. Visual and interaction tests create a temporary `HEADLESS-*` Wayland monitor, suppress keyboard focus, and clean up when finished. Cross-display dismissal surfaces are disabled only in the private host; your running shell and bar layout are untouched. The visual suite uses the built-in deterministic mock mode so screenshots do not depend on changing match data.

For local UI work, launch the shell with mock data:

```bash
OMASPORTS_MOCK=1 omarchy-launch-shell
```

See [DEVELOPMENT.md](DEVELOPMENT.md) for the architecture map, provider polling floors, IPC details, and the full testing playbook, and [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## License

OmaSports is distributed under the [MIT License](LICENSE).
