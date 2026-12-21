# Changelog

All notable changes to netballstats are documented in this file.

## [Unreleased]

### Added

#### Australian Diamonds International Archive
- **New section at `/international/`**: Dedicated archive for Australian Diamonds matches, leaderboards, and player profiles
- **Archive page** (`/international/`): Recent matches table (latest 10, newest first with scores), player and team leaderboards with stat selectors, tabbed player/team panel
- **Players directory** (`/international/players/`): Searchable directory of all international players
- **Player profiles** (`/international/player/`): Individual player stats across international matches
- **Compare page** (`/international/compare/`): Side-by-side Diamonds player and team comparisons
- **Ask the Stats** (`/international/query/`): Natural language query support for international data
- **Competition coverage**: Exhaustive search across all women's competitions to identify every Diamonds match — 29 competitions and 200+ matches across 13 years of data
- **Stat selectors on leaderboards**: Player and team stat dropdowns (points, goal assists, feeds, gains, intercepts, etc.) with dynamic table captions
- **Unified two-section navigation**: Top nav separates Super Netball and Australian Diamonds sections with a divider
- **Dedicated data pipeline**: International data refreshes run on Tuesday/Friday schedules
- **Database tables**: `international_matches`, `international_teams`, `international_players`, `international_player_match_stats` (long-format stats, same schema discipline as Super Netball tables)

#### Code Quality & Reliability
- **Crash Prevention**: New `coerce_seasons()` helper prevents season parameter crashes on empty arrays/NA values
- **Goals Logic Centralization**: Extracted duplicate "points calculation" logic (goal1 + 2×goal2) into `build_goals_stat_expression()` helper
- **Standardized Error Responses**: All builder errors now use consistent schema with `{status, intent_type, error, code}` structure
- **Table Availability Safety**: Trend queries now check for `team_match_stats` availability before falling back to `team_period_stats`
- **Comprehensive Testing**: 17 new regression tests covering season coercion edge cases; 40+ existing tests all passing

#### Ask the Stats - Natural Language Query Builder
- **Query Builder Interface**: New query page with free-form text input for asking questions about Super Netball history
- **Natural Language Parsing**: Parser extracts player/team, stat, operator, threshold, opponent, and season from questions
- **Confidence-Tier Guided Workflow**: Parser returns HIGH/MEDIUM/LOW confidence with prefill hints for template builder
- **10 Template Types**: COUNT THRESHOLD, SINGLE PEAK, PLAYER LIST, TEAM LOW MARK, HEAD-TO-HEAD, PLAYER COMBO, RECORD HOLDER, MULTI-TEAM, QUARTER BREAKDOWN, RISING STARS
- **4 Builder Template Shapes**: 
  - Comparison: Multi-subject stat comparisons with custom operators
  - Trend: Season-over-season analysis with year-over-year changes
  - Record: All-time record holders with context
  - Combination: Multi-filter queries with AND/OR operators
- **Extended API Endpoint**: `POST /api/ask-the-stats` now supports both:
  - Natural language queries (existing)
  - Builder-based submissions with `builder_source=true` (new)
- **Parser Improvements**:
  - 6 regex patterns for threshold extraction ("50 goals or more" → 50)
  - Team name resolution with clear documentation
  - 22 comprehensive test cases for edge cases and error handling

#### Code Quality & Reliability
- **Crash Prevention**: New `coerce_seasons()` helper prevents season parameter crashes on empty arrays/NA values
- **Goals Logic Centralization**: Extracted duplicate "points calculation" logic (goal1 + 2×goal2) into `build_goals_stat_expression()` helper
- **Standardized Error Responses**: All builder errors now use consistent schema with `{status, intent_type, error, code}` structure
- **Table Availability Safety**: Trend queries now check for `team_match_stats` availability before falling back to `team_period_stats`
- **Comprehensive Testing**: 17 new regression tests covering season coercion edge cases; 40+ existing tests all passing

#### Documentation
- Added comprehensive documentation to critical helper functions in `api/R/helpers.R` and `api/plumber.R`
- Documented 22 critical functions with security review and SQL injection risk assessment
- Created verification reports for Ask the Stats feature completeness
- Updated `AGENTS.md` with full international data integration architecture and operating notes

### Fixed

#### Reliability and hardening (21 Dec 2026)
- **Database reconnect**: `get_db_conn()` probes the shared connection, so the API recovers after a Postgres restart instead of returning 503 until restarted (`dbIsValid()` does not detect a dead server) (#87)
- **Cache headers**: one `Cache-Control` value per response (plumber's `setHeader` appends); errors are `no-store`; Caddy no longer overwrites the API's value (#87, #88)
- **Error classification**: connection-level database errors return 503 and reset the connection; malformed JSON bodies return 400 instead of 500 (#87)
- **International player search**: input is normalised like the domestic search, so full names and mixed case match (#87)
- **Telemetry**: server-side `uri` sanitising (no query string, fragment or player id), nested property values ignored, 3 s connect and statement timeouts, empty properties stored as `{}`; cross-site POSTs to `/telemetry` and `/feedback` return 403 (#87)
- **API limits**: `/ask-the-stats` capped at 500 characters; `Retry-After` on 429; rate-limit env vars parsed safely; Caddy caps request bodies at 16 KB and sets `trusted_proxies_strict` and a 60 s upstream timeout (#87)
- **Health probes**: `/health` and `/ready` reuse a passing result for 10 s; `/meta` backs off after a failed rebuild (#87)
- **Archive refresh**: the rebuild runs in a `build_stage` schema and is published with a metadata-only swap, so API reads no longer wait on `ACCESS EXCLUSIVE` locks for the whole build. Existing table grants are carried over to the new tables (#89, #92)
- **Empty filters**: `append_integer_in_filter()` treats `NULL` as "no filter" and an empty vector as "match nothing", so an empty season or ID list can no longer widen a query to every row
- **World Cup names**: the 184 Netball World Cup fixtures (2015, 2019, 2023) carry no competition name in Champion Data; a reviewed `config/international-source-competition-names.csv` now names them "Netball World Cup <year>" so they can be filtered by tournament
- **Deploys**: the old web container keeps serving and retries API requests while the API is replaced (`lb_try_duration 25s`), and the shared edge retries the web swap, so a deploy no longer takes the site down for about a minute
- **Disk**: `deploy.sh` removes release images beyond the newest three and trims the build cache after a healthy rollout; the host had reached 94% disk from 18 unpruned 1.2 GB releases
- **Unknown URLs**: unknown paths return a styled 404 page with a 404 status instead of the home page with a 200 (Caddy `handle_errors`, new `404.html`)
- **Ask the Stats capacity**: a full continuation store returns 503 and logs `ask_stats_continuation_full` instead of a generic failure
- **Deploy rollback**: the receiver restores the previous source along with `stats.env` when a deploy rolls back (#87)

- **International URL routing**: Removed double `/api/` prefix from all international page fetch calls (`buildUrl()` already prepends `/api`)
- **International match ordering**: Fixed reversed sort order; matches now display newest first
- **International match scores**: Fixed status check (`"complete"` not `"completed"`) so scores render correctly
- **International team leaders**: Aggregates from `international_player_match_stats` (no separate team stats table); uses `LEFT JOIN + COALESCE` to handle squad_id mismatches on the points stat
- **International competition discovery**: Replaced name-heuristic search with exhaustive check of all women's competitions; coverage increased from 13 to 29 competitions (60 → 200+ matches)
- **International players endpoint**: Fixed crash on empty search param (`nzchar(NULL)` → `logical(0)` → "argument is of length zero"); rewrote to use incremental params pattern
- **Docker layer cache**: Added `ARG BUILD_TIMESTAMP` to force fresh `COPY` of R files on each deploy
- **Docker Container Startup**: Fixed API startup failure by installing R packages in runtime stage (not build stage) and disabling project `.Rprofile` to prevent renv activation
- **Round Preview UX**: Player stats now grouped under single teal team heading; round preview shows in-progress rounds and auto-advances when complete
- **Parser Threshold Extraction**: Fixed 6 regex patterns for accurate threshold parsing (e.g., "50 goals or more", "at least 30 assists")
- **API Validation**: Fixed crash vulnerability in season parameter handling across all builder types

- **No SQL Injection Risks**: All builder queries use parameterized statements; user input never concatenated
- **Input Validation**: Comprehensive validation of all builder template shapes before query execution
- **Rate Limiting**: Rate limiter remains active; returns HTTP 429 on limit exceeded
- **Parameterized Queries**: All stats, seasons, operators validated against whitelist before use

### Performance

- **API workers**: `stats-api` runs `NETBALL_STATS_API_WORKERS` (2) single-threaded R workers in one container; Caddy hashes each client IP to one worker so per-process rate limits and Ask the Stats continuations stay correct (#91)
- **Image**: R packages come from a dated Posit Package Manager snapshot matching `renv.lock`; `/app` is root-owned and the API runs with a read-only root filesystem, no capabilities and no egress network (#87, #90, #91)
- **Efficient Query Building**: Builder functions execute 1-2 optimized queries per request
- **Table Index Usage**: Queries leverage indexed columns (`local_start_time`, `squad_id`, `season`)
- **Caching Ready**: Architecture supports adding response caching without changes

### Backward Compatibility

✅ All existing natural language query endpoints remain functional  
✅ URL query parameters still work (GET/POST)  
✅ Original error handling paths preserved  
✅ No breaking changes to API contract  

---

## Previous Releases

### Round Preview & Player Profile UX [Released]
- Implemented round preview page with in-progress round detection
- Fixed player stats layout to group stats under single team heading
- Added visual hierarchy with teal team heading styling
- Responsive design for mobile and desktop

### API Infrastructure [Released]
- Added the read-only statistics API and scheduled database refresh jobs
- Implemented rate limiting and error telemetry

### Initial Archive [Released]
- Homepage with historical archive navigation
- Compare page for season/team/player comparisons
- Player profile pages with career stats
- Team overview with season breakdowns

---

## Documentation

- `AGENTS.md` — Operating guidelines for future development
- `DESIGN.md` — Design tokens and system spec
- `CLAUDE.md` — Product design context for UI and copy
- `README.md` — Installation, deployment, and development guide
- `api/R/helpers.R` — Inline documentation for all query builders and helpers
- `api/plumber.R` — Inline documentation for API endpoints

---

## Support

For issues, questions, or feature requests, please refer to the repository documentation or create an issue on GitHub.
