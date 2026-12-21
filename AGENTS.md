# AGENTS.md

Canonical operating guidance for any coding agent working in this repository (Cursor, Claude Code, Codex, Copilot, and similar tools). Read this file first; use the companion docs below when the task needs design detail.

## Documentation map

| File | Use when |
|------|----------|
| **AGENTS.md** (this file) | Architecture, validation, deployment, API/frontend conventions, known pitfalls |
| **[CLAUDE.md](./CLAUDE.md)** | Product voice, UX principles, stat/copy conventions for UI work |
| **[DESIGN.md](./DESIGN.md)** | Design tokens, typography, colour system, component rules |
| **[CONTRIBUTING.md](./CONTRIBUTING.md)** | Human contributor workflow, PR process, local setup |

Do not add harness-specific instruction files (for example `.github/copilot-instructions.md`). Keep agent guidance here so it stays tool-neutral and single-sourced.

This file captures the repo-specific context, decisions, and operating guidance that future agents should keep in mind when working in `netballstats`.

## Product and UX intent

- This product is for netball fans, writers, analysts, and curious supporters exploring Super Netball history.
- The experience should feel editorial, confident, and distinctive: more like a sports almanac or data-journalism feature than a SaaS dashboard.
- Keep the warm amber and teal palette unless there is a strong reason to change it.
- Support both dark and light themes.
- Preserve the typography system: `Fraunces` for body/editorial voice and `Teko` for display emphasis.
- Accessibility is part of the product quality bar: WCAG AA contrast, strong keyboard support, and respectful reduced-motion behaviour are non-negotiable.

## System shape

- Frontend: static HTML and vanilla JS served by Caddy from the VPS.
- API: R Plumber statistics API in `api/plumber.R`; archive tables are read-only to the API, with a separate insert-only telemetry role.
- Database: private PostgreSQL on the VPS.
- Data refresh: local systemd timers rebuild the database from Champion Data via `superNetballR` and `netballR`.

## VPS production

- `https://statsball.net` is the only public Stats site.
- Caddy serves the site and same-origin API. PostgreSQL is private and has no published host port.
- Telemetry and Ideas feedback use the private `telemetry` schema; the writer is insert-only and archive access stays read-only. The weekly SSH-readable report is root-only and prunes records older than 90 days.
- The Stats API trusts forwarded client IPs only from the fixed Caddy container IP configured in `NETBALL_STATS_TRUSTED_PROXY_IPS`.

## Operating model decisions

- The self-managed VPS with private PostgreSQL is the only supported hosted path for Stats.
- Archive/statistics data endpoints are read-only. Browser telemetry and Ideas are the approved narrow write paths; keep their database role restricted to inserts in the private telemetry schema.
- Keep validation and result caps strict. The current posture favours trustworthy, bounded queries over permissive behaviour.
- Continue using parameterized SQL and explicit request validation across the API surface.
- Avoid broad try/catch wrappers or silent fallbacks. Surface or log errors in the same explicit style already used in the repo.
- The in-memory rate limiter and Ask the Stats continuations are per process. The API runs `NETBALL_STATS_API_WORKERS` workers in one container (`scripts/run_api_workers.sh`), and Caddy hashes each client IP to one worker (`lb_policy client_ip_hash`), so both stay correct. Keep the Caddyfile upstream list and the compose worker count in step (`scripts/test_api_workers_config.sh`). Use a centralized store before changing the routing to anything that is not sticky per client.

## Telemetry decisions

- Browser usage telemetry and Ideas feedback stay privacy-safe and use the private PostgreSQL `telemetry` schema.
- Browser telemetry loads runtime config from `/meta` and posts same-origin to `/api/telemetry`. The telemetry role can insert only into telemetry tables; reports use a separate restricted role.
- Do not enable automatic fetch/XHR capture for browser telemetry; this was intentionally disabled to avoid collecting raw Ask the Stats URLs and question text.
- Do not log raw Ask the Stats free-text prompts in telemetry.
- VPS page views and custom interactions land in `telemetry.events`; feedback text is stored only in `telemetry.feedback`. The weekly report prunes records older than 90 days and is written mode 0600 under `/opt/netball/reports`.
- Existing page view names include `archive-home`, `compare`, and `player-profile`.
- Player URLs are sanitized to `/player/:id/` in telemetry.
- `scripts/weekly_usage_report.R` generates the VPS Markdown report.

## Frontend conventions

- Reuse the shared UI helpers in `assets/config.js` instead of adding page-specific one-off behaviour where a shared helper already exists.
- Use `window.NetballStatsUI.showStatusBanner` and `cycleStatusBanner` for rotating loading copy and ephemeral success states.
- Use `window.NetballStatsUI.syncResponsiveTable` for dynamic stackable tables so mobile card layouts stay labelled correctly.
- `theme.js` owns the reveal-animation observer logic. Do not reintroduce a second `IntersectionObserver` setup elsewhere.
- Keep major pages visually distinct, but within the same editorial system. The product should feel cohesive without every page feeling templated.

### Stat labels
- Use `window.NetballStatsUI.formatStatLabel(key)` everywhere a stat key needs a human-readable label. Do not hardcode display strings for stat names.
- `STAT_LABEL_OVERRIDES` in `assets/config.js` is the canonical map of camelCase stat key → label (e.g. `goalAssists` → "Goal Assists", `feeds` → "Feeds into Circle", `points` → "Points"). Add new overrides there, not in page scripts.
- Use `window.NetballStatsUI.statPrefersLowerValue(key)` to determine whether a stat should highlight the *lowest* value as best (turnovers, penalties, etc.).
- `LOW_IS_BETTER_STATS` in `assets/config.js` is the canonical set of stat keys that prefer lower values.

### Table wrapping on desktop
- Leader tables (`#player-leaders-table`, `#team-leaders-table`) use `white-space: nowrap` scoped to `@media (min-width: 681px)`. The `.table-wrapper` already provides `overflow-x: auto`, so the table scrolls horizontally rather than wrapping cells. Do not remove the `nowrap` rule.

### Round recap frontend
- `ordinalSuffix(n)` in `assets/round.js` handles 1st/2nd/3rd/11th–13th edge cases correctly.
- `standoutNote()` prepends `historical_rank` context ("34th highest all-time") before badges and date info when the entry carries a rank value.
- The rank direction ("highest" vs "lowest") is read from `entry.ranking`.

### Copy and language conventions
- Use netball terminology, not basketball terms. "First centre pass" not "tip-off". "Quarter" is correct for netball; "rebound" appears in Champion Data stats and is valid.
- Keep UI copy tight. Avoid explanatory drag — the data should speak for itself.

## Backend and data conventions

- `api/R/helpers.R` contains much of the validation, query-building, and transformation logic; prefer extending existing helpers over duplicating logic.
- `R/stat_aliases.R` is the canonical stat label and alias table shared by the archive query, parser and Ask interpreters. Add or change stat aliases there, not in per-parser copies.
- The natural-language query flow now supports a parsed `seasons` array for multi-season filters. Preserve that shape when extending query parsing.
- The API should continue logging structured request and error telemetry without dumping raw internal database errors into normal logs.
- Keep the API conservative about privacy and high-cardinality fields.

### Points vs goals
- The database has no `points` stat in `player_match_stats`. `goal1` = 1-point shots made; `goal2` = super shots (worth 2 points each).
- Player points per game = `goal1 + 2 × goal2` — computed via a self-join on `player_match_stats`.
- Team points per game come from `matches.home_score` / `matches.away_score` (the true match scores), not from player stats.
- Use "points" (not "goals") when referring to match scoring in UI copy and round summaries.
- `fetch_player_points_high()` and `fetch_team_points_high()` are dedicated helpers for this; do not try to use the generic `fetch_player_game_high_rows()` with `stat = 'points'` — "points" is a synthetic stat and that fetcher expects a real `player_match_stats` stat key.

### Historical ranking
- `compute_archive_rank()` computes all-time `COUNT(*) + 1` ranking (standard competition ranking) across all seasons.
- Four cases: player points (goal1+2×goal2 subquery), team points (matches UNION ALL), player regular stats (index scan on `idx_pms_stat_value`), team regular stats (aggregation subquery on `team_period_stats`).
- Always wrap `compute_archive_rank()` calls in `tryCatch` — a failed rank query must not crash the enclosing endpoint.
- `points_record_badges()` uses the dedicated points fetchers because synthetic "points" is not a real `player_match_stats`/`team_period_stats` stat for generic fetchers.

### SQLite compatibility
- Use `append_integer_in_filter()` for `IN (?, ?, ...)` clauses — not `ANY(ARRAY[...])`. The API must work with both PostgreSQL and SQLite (used in local dev and tests).

### Round recap
- `build_round_summary_payload()` generates 12 spotlights: 6 player stats (points, goalAssists, feeds, gain, deflections, intercepts) and 6 team stats (points, gain, deflections, intercepts, penalties, generalPlayTurnovers). The last two team stats rank lowest-is-best.
- Each spotlight entry carries `historical_rank` (integer or NULL). The frontend renders this as e.g. "34th highest all-time" or "2nd lowest all-time".
- Each round-summary call now executes ~50 DB queries. Monitor latency under expected load.

## Validation and release

- Build static files with `npm run build` and run the existing syntax checks before review.
- When API behaviour changes, run `Rscript scripts/test_api_regression.R` against the local API.
- The public site is served from `https://statsball.net` on the VPS. Releases are operator-managed; merges to `main` do not deploy.
- Keep PostgreSQL private, the API role read-only for archive tables, and refresh credentials separate.

## Repo map

- `assets/`: frontend scripts and shared UI helpers
- `query/`, `compare/`, `players/`, `player/`: major frontend pages
- `api/plumber.R`: API entry point and telemetry forwarding endpoint
- `api/R/helpers.R`: query parsing, validation, and response helpers
- `scripts/test_api_regression.R`: endpoint smoke/regression coverage
- **International additions**:
  - `api/R/international_helpers.R`: international data query and validation functions
  - `international/`: dedicated international frontend pages and assets
  - `scripts/build_international_database.R`: international data pipeline implementation

## Preferred change style

- Make surgical changes that preserve the existing product tone and operating model.
- Prefer extending existing helpers and utilities over adding parallel systems.
- Keep telemetry privacy-safe and low-cardinality.
- Keep docs aligned with the single public site at `statsball.net` and VPS operations.

## Known pitfalls

- Browser telemetry should keep using the `/meta` bootstrap plus the same-origin `/api/telemetry` route so server-side sanitization remains in force.
- Do not re-enable fetch/XHR auto-tracking in telemetry. It can capture raw Ask the Stats URLs and undo the current privacy posture.
- `theme.js` already owns reveal-observer behaviour. Reintroducing observer setup in `config.js` or page scripts creates duplication and drift.
- `assets/query.js` has historically been sensitive to missing DOM hooks. Guard page-specific selectors instead of assuming every element exists.
- If the API image/runtime changes, keep the `renv` cache outside `/root` or the non-root container user will hit broken library symlinks at runtime.
- Do not use `fetch_player_game_high_rows()` or `fetch_team_game_high_rows()` with `stat = 'points'`. "Points" is synthetic (goal1 + 2×goal2 / match scores); use `fetch_player_points_high()` and `fetch_team_points_high()` instead.
- Do not use `ANY(ARRAY[...])` syntax for IN clauses. Use `append_integer_in_filter()` to stay SQLite-compatible.
- The homepage hero `h1` uses a home-specific font-size override (`.hero-copy--home h1`) with a tighter `clamp()` than the global heading scale. Do not remove it — the global scale is too large for the 1240px shell at mid-range viewport widths.
- Archive filter toggles use `field--toggle` class (not `compare-mode-toggle`) to avoid inheriting pill-button wrapping from the compare page styles.
- `buildUrl()` and `fetchJson()` should be used from the shared `window.NetballStatsUI` module, not redefined per page script.
- The Saturday DB refresh job (`dbRefreshJobSat`) should have explicit `resources` (CPU/memory) matching the Sunday job.

## International Data Integration

The netballstats system now includes a complete international data integration for Australian Diamonds matches alongside the existing Super Netball data.

### Architecture Overview

- **Separate Tables**: International data is stored in dedicated `international_*` tables to maintain clear separation from Super Netball data
- **Dedicated API Endpoints**: Separate `/api/international/*` endpoints handle international data queries
- **Independent data pipeline**: Local VPS timers refresh international data on Tuesday and Friday
- **Unified Interface**: International data is presented through dedicated UI sections while maintaining consistent design language

### Data Sources

- **Primary Package**: `netballR` R package for accessing Champion Data international netball fixtures and results
- **Competition Discovery**: Dynamic identification of Australian Diamonds competitions by analyzing fixture team participation
- **Data Scope**: Match data, team information, and framework for player and statistics integration

### Database Structure

- `international_matches`: Complete match fixture and result data
- `international_teams`: Team information and identifiers  
- `international_players`: Player roster data (framework implemented)
- `international_player_match_stats`: Player performance statistics (framework implemented)

### Implementation Patterns

Follow the same validation, parameterization, and error handling patterns used for Super Netball data when extending international functionality.

### API Conventions

- Use dedicated international helper functions in `api/R/international_helpers.R`
- Maintain consistent response structures with Super Netball endpoints
- Apply same strict validation and result limiting practices
- Leverage existing telemetry and error logging mechanisms