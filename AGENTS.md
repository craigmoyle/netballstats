# AGENTS.md

Canonical operating guidance for any coding agent working in this repository (Cursor, Claude Code, Codex, Copilot, and similar tools). This file is the **how**: commands, conventions, guardrails. Keep it lean; it is loaded on every task.

For domain logic, user workflows, data rules and feature scope, read **[PRODUCT.md](./PRODUCT.md)** before planning or implementing features.

## Documentation map

| File | Use when |
|------|----------|
| **AGENTS.md** (this file) | Architecture, validation, deployment, API/frontend conventions, known pitfalls |
| **[PRODUCT.md](./PRODUCT.md)** | What the product does and the rules it must keep: workflows, domain rules, data freshness, privacy, non-goals, design context |
| **[CLAUDE.md](./CLAUDE.md)** | Product voice, UX principles, stat/copy conventions for UI work |
| **[DESIGN.md](./DESIGN.md)** | Design tokens, typography, colour system, component rules |
| **[CONTRIBUTING.md](./CONTRIBUTING.md)** | Human contributor workflow, PR process, local setup |
| **[deploy/vps/README.md](./deploy/vps/README.md)** | VPS layout, deploy, rollback, refresh and recovery runbook |
| **[docs/](./docs)** | Ask the Stats v1 spec, international scope, test fixtures |

Do not add harness-specific instruction files (for example `.github/copilot-instructions.md`). Keep agent guidance here so it stays tool-neutral and single-sourced.

## System shape

- Frontend: static HTML and vanilla JS served by Caddy (`stats-web`) from the VPS.
- API: R Plumber in `api/plumber.R`, in the `stats-api` container. Archive tables are read-only to the API; a separate insert-only role writes telemetry.
- Database: private PostgreSQL on the VPS (no published port).
- Refresh: local systemd timers rebuild the database from Champion Data via `superNetballR` and `netballR`.
- Shared platform (PostgreSQL, the TLS edge and the nightly encrypted Backblaze B2 backup) lives in the separate `craigmoyle/netball-vps` repo; Stats deploys on top of it.
- `https://statsball.net` is the only public Stats site. Releases are operator-managed; merging to `main` does not deploy.

## Operating rules

- Archive/statistics endpoints are read-only. Telemetry and Ideas are the approved narrow write paths; keep their role limited to inserts in the private `telemetry` schema.
- Keep validation and result caps strict. Use parameterized SQL and explicit request validation. Avoid broad try/catch wrappers or silent fallbacks; surface or log errors in the existing explicit style.
- **Workers.** R serves one request at a time, so `stats-api` runs `NETBALL_STATS_API_WORKERS` workers in one container (`scripts/run_api_workers.sh`, ports 8000 upward). Caddy hashes each client IP to one worker (`lb_policy client_ip_hash`). That keeps the per-process rate limiter and Ask the Stats continuations correct. Keep the Caddyfile upstream list and the compose count in step (`scripts/test_api_workers_config.sh`). Use a centralized store before routing that is not sticky per client.
- **Refresh.** `scripts/build_database.R` builds every table in the `build_stage` schema (`search_path` is `build_stage` only) and `publish_staged_tables()` swaps them in. Never DROP/CREATE live tables in the build: that holds `ACCESS EXCLUSIVE` locks and breaks API reads. A new table must be added to `ARCHIVE_TABLES` (a test enforces it). Moved tables keep the ACL they were created with, so the swap carries the live grants across. Test refresh changes without the API credentials set, as production runs.
- **Headers.** plumber's `res$setHeader()` appends. Use `set_response_header()` so a name has one value. `json_error()` sets `no-store`; only successful responses set `public, max-age`. Caddy sets `Cache-Control "no-cache"` as a default only (`?Cache-Control`), so the API's value passes through.
- **Errors.** Connection-level `RPostgres_error`s return 503 and reset the shared connection (`handle_request_error`, `get_db_conn`). Do not rely on `DBI::dbIsValid()`: it does not detect a dead server.
- **Telemetry privacy.** Browser telemetry loads config from `/meta` and posts same-origin to `/api/telemetry` so server-side sanitising applies. Do not re-enable fetch/XHR auto-capture. Never log raw Ask the Stats text. Full rules are in PRODUCT.md.
- **Deploys.** `deploy.sh` replaces the API first while the old `stats-web` keeps serving, then replaces web. Caddy retries cover both gaps (`lb_try_duration 25s` for the API in this repo, `10s` for `stats-web` in the shared `netball-vps` edge). `deploy.sh` also prunes old release images and build cache after a healthy rollout (keep three). Do not reintroduce a `stop stats-web` before the API swap, and keep both retry settings in step with startup times.
- **Image.** R packages come from a dated Posit Package Manager snapshot that matches `renv.lock`. Change `renv.lock` and the Dockerfile snapshot date together. `/app` is root-owned and the API runs read-only with a tmpfs `/tmp`, no capabilities and no egress network; anything that writes must use a mounted volume. Keep the `renv` cache outside `/root` or the non-root user hits broken library symlinks.
- Keep PostgreSQL private, the API role read-only for archive tables, and refresh credentials separate.

## Frontend conventions

- Reuse the shared helpers in `assets/config.js` instead of page-specific behaviour: `buildUrl()` and `fetchJson()` from `window.NetballStatsUI`; `showStatusBanner` / `cycleStatusBanner` for loading copy and ephemeral success; `syncResponsiveTable` for dynamic stackable tables.
- Stat labels: use `window.NetballStatsUI.formatStatLabel(key)`; add overrides to `STAT_LABEL_OVERRIDES` in `assets/config.js`, never hardcode stat names. Use `statPrefersLowerValue(key)` / `LOW_IS_BETTER_STATS` for lower-is-better stats.
- `theme.js` owns the reveal-animation observer. Do not add another `IntersectionObserver` elsewhere.
- Leader tables (`#player-leaders-table`, `#team-leaders-table`) keep `white-space: nowrap` under `@media (min-width: 681px)`; `.table-wrapper` scrolls horizontally. Do not remove the rule.
- `assets/round.js`: `ordinalSuffix(n)` handles 1st/2nd/3rd/11th-13th; `standoutNote()` prepends `historical_rank` context and reads direction from `entry.ranking`.
- The homepage hero `h1` has a home-specific `clamp()` (`.hero-copy--home h1`). Keep it. Archive filter toggles use `field--toggle`, not `compare-mode-toggle`.
- `assets/query.js` is sensitive to missing DOM hooks; guard page-specific selectors.
- Keep UI copy tight and use netball terms (see PRODUCT.md and CLAUDE.md).

## Backend conventions

- `api/R/helpers.R` holds most validation, query building and transformation; extend it rather than duplicating. `R/stat_aliases.R` is the canonical stat label and alias table shared by the archive query, parser and Ask interpreters.
- Multi-season filters use the parsed `seasons` array; preserve that shape.
- Use `append_integer_in_filter()` for `IN (...)` clauses, never `ANY(ARRAY[...])`: the API must work on PostgreSQL and SQLite (local dev and tests). `NULL` adds no filter; an empty vector matches nothing (`AND 1 = 0`), so pass `NULL` when you mean "no filter".
- Points: do not call `fetch_player_game_high_rows()` / `fetch_team_game_high_rows()` with `stat = 'points'`. Use `fetch_player_points_high()` / `fetch_team_points_high()`. `points_record_badges()` uses those fetchers too.
- Wrap `compute_archive_rank()` in `tryCatch`; a failed rank query must not crash its endpoint.
- Each round-summary call runs about 50 queries; watch latency.
- International code lives in `api/R/international_helpers.R` and `R/international_scope.R`; use the scope relations for every public path and follow the same validation and error patterns. Tables are `international_*`; pipeline is `scripts/build_international_database.R`.
- Log structured request and error telemetry without dumping raw internal database errors.

## Validation and release

- `npm run build`, then `npm run verify` (frontend and static checks) before review.
- API behaviour changes: run `Rscript scripts/test_api_regression.R` against a local API (setup in `docs/api-regression-fixture.md`). R tests run in CI inside the API image with `/app` read-only, so tests must write to temp dirs.
- CI runs `frontend`, `r-tests`, `api-contract` and four `browser-tests` shards in parallel; `postgres-contract-and-browser` (the required check) only reports their results. A new Playwright script must be added to a shard in `scripts/run_browser_tests.mjs` (it throws if one is missing); the Ask the Stats browser corpus has its own `ask` shard. Ask PostgreSQL suites run side by side on copies of the fixture database, so a new one needs its own database name there.
- Deploy/infra changes: `scripts/test_vps_deploy.sh`, `scripts/test_github_deploy_receiver.sh`, `scripts/test_api_workers_config.sh`, `docker compose ... config -q` and `caddy validate`.
- Releases: run **Deploy Stats Production** from `main` (`check`, then `deploy`). Details and rollback in `deploy/vps/README.md`. Update `CHANGELOG.md` and `changelog/index.html` for user-visible changes.

## Repo map

- `assets/`, `index.html`, and page folders (`query/`, `compare/`, `players/`, `player/`, `round/`, `round-preview/`, `scoreflow/`, `nwar/`, `league-composition/`, `home-court-advantage/`, `international/`, `ideas/`, `changelog/`): frontend
- `api/plumber.R`: entry point and telemetry endpoints; `api/R/`: helpers, parser, telemetry sink
- `R/`: shared database, scope, Ask the Stats runtime and rankings
- `scripts/`: refresh jobs, API runners, tests, fixtures
- `deploy/vps/`: Compose, Caddyfile, deploy and receiver scripts, systemd units
- `config/`: competitions manifest, player reference, international side mapping

## Preferred change style

- Make surgical changes that preserve the product tone and operating model.
- Extend existing helpers rather than adding parallel systems.
- Keep telemetry privacy-safe and low-cardinality.
- Keep docs aligned with the single public site at `statsball.net`.

## Known pitfalls and gaps

- Do not add `ANY(ARRAY[...])`, fetch/XHR telemetry capture, or a second reveal observer (see above).
- Ask the Stats continuations are per process and capped (128 tokens, 32 per client, 2 MB per catalogue, 120 s). A full store returns 503 and logs `ask_stats_continuation_full`; raise the caps in `R/ask_stats_continuation.R` if that event appears in production logs.
- Open product-level gaps (backup alerting, read-only restore rehearsal, the planned PostgreSQL 18 upgrade, accepted Caddy findings) are listed in PRODUCT.md under Known product gaps.
- The platform Postgres has SSL off; API and job connections use `sslmode=disable` on the private Docker network. Enabling TLS is a platform change (see `deploy/vps/README.md`).
- Unknown URLs return a styled 404 from `404.html` (Caddy `handle_errors`). Add new top-level pages to `build_static.mjs` and the Caddy routes will serve them; nothing falls back to the home page.
