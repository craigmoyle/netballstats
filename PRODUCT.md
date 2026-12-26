# Product spec

What Statsball is, who it is for, and the rules the product must keep. For how to work in the repo (commands, conventions, guardrails) read [AGENTS.md](./AGENTS.md). Deeper specs: [Ask the Stats v1](./docs/ask-the-stats-v1-spec.md), [international senior scope](./docs/international-senior-scope.md), [glossary](./GLOSSARY.md). Release history is in [CHANGELOG.md](./CHANGELOG.md).

## Purpose

An editorial netball archive at `https://statsball.net`, the only public site. Netball fans, writers, analysts and curious supporters use it to find trustworthy historical stats, season comparisons, and player or team context quickly. The data comes from Champion Data (via `superNetballR` and `netballR`) and is rebuilt on a schedule. The site answers from the archive and shows its evidence; it does not guess.

## Workflows

| Workflow | Where | What the user gets |
|---|---|---|
| Browse the archive | `/` | Season, team and round filters; leaderboards, season trend lines, recent matches |
| Round recap and preview | `/round/`, `/round-preview/` | Standout performances with all-time rank context; the upcoming round |
| Compare | `/compare/` | Side-by-side players or teams |
| Players | `/players/`, `/player/` | Directory and profiles with career and season summaries |
| Ask the Stats | `/query/` | Plain-language questions answered with match evidence, one clarification, a builder handoff, or an honest "unsupported" |
| Scoreflow | `/scoreflow/` | Comeback and lead records from scoring timelines |
| Home court advantage | `/home-court-advantage/` | Venue and home-side effects |
| League composition | `/league-composition/` | Age, experience, debut and import share by season |
| nWAR | `/nwar/` | Wins-above-replacement leaderboard |
| International archive | `/international/` | Matches, leaders, players, compare and Ask the Stats for senior women's national teams, filterable by competition (including Netball World Cup 2015, 2019 and 2023) |
| Ideas desk | `/ideas/` | Feature suggestions and data questions |
| Changelog | `/changelog/` | Short release ledger |

The archive covers the ANZ Championship (2008-2016) and Super Netball (2017 onward). Stat coverage varies by season and source; absence is not zero.

## Domain rules

- **Points vs goals.** Match scoring is "points". The database has no player `points` stat from the source: `goal1` is one-point shots and `goal2` is super shots worth two, so player points = `goal1 + 2 x goal2` (materialised into `player_match_stats`). Team points come from `matches.home_score` / `away_score`, never from summing player rows. `netPoints` is a different Champion Data stat.
- **Lower is better** for turnovers, penalties and similar stats. Round recaps rank those lowest-first.
- **Percentages need a verified aggregation.** The API refuses percentage stats rather than averaging averages.
- **All-time rank** uses standard competition ranking (`COUNT(*) + 1`) across all seasons and reads as "34th highest all-time" or "2nd lowest all-time".
- **Round recap** shows 12 spotlights: 6 player stats (points, goal assists, feeds, gain, deflections, intercepts) and 6 team stats (points, gain, deflections, intercepts, penalties, general-play turnovers; the last two lowest-is-best).
- **International scope.** Only senior women's national teams. A fixture is eligible only when both sides map to the curated national-side list and the nations differ. School, club, age-grade, A, men's and invitational sides are retained in the raw data but never public. Fixture visibility is not statistics verification: appearance and stat queries still require positive minutes and trusted provenance. Match `129690101` (the 2025 series decider) is excluded from Test results. **Competition names** come from Champion Data. Where the source leaves one blank (the three Netball World Cups), a reviewed, source-keyed mapping in `config/international-source-competition-names.csv` supplies "Netball World Cup <year>"; a name from the source always wins, and an unmapped source stays unnamed. Never infer a name from season, team or date.
- **Netball terms.** "First centre pass" not "tip-off"; "quarter" is correct; "rebound" appears in Champion Data stats and is valid. Say "points" for match scoring.
- **Ask the Stats** never invents a result. It answers from returned data, uses at most three read-only SQL statements per request (including follow-ups), and reports "past N years" as the latest N seasons with the seasons shown. Question text is never sent to an external model, telemetry, normal logs or storage.

## Data and freshness

| Job | Schedule (UTC) | Notes |
|---|---|---|
| Domestic archive rebuild | Sat 11:00, Sun 08:00, Tue 09:00 | Built in a staging schema and swapped in; readers are not blocked |
| International refresh | Tue 11:00, Fri 11:00 | Separate `international_*` tables |
| Weekly usage report | Mon 08:00 Sydney | Root-only Markdown on the VPS |
| Database backup | Daily 02:30 UTC (platform, `netball-vps`) | Encrypted on the VPS, uploaded to a private Backblaze B2 bucket; expires after 35 days through a bucket lifecycle rule |
| Image security scan | Weekly and on changes to the images | Fails on fixable HIGH/CRITICAL findings; base images are pinned by digest and OS packages upgraded at build |

- Browsers may cache `/meta` for 30 minutes and the round recap and preview for 5, so new rounds can take that long to appear after a refresh. Errors are never cached.
- Ask the Stats caches are tied to an archive generation token; a refresh invalidates them and in-flight follow-ups ask the user to start again.
- A deploy is near-zero-downtime: visitors may see a slower request for a few seconds while the API and then the web container are replaced; there is no blue/green routing.

## Guarantees

- **Read-only archive.** Archive and statistics endpoints only read. The narrow write paths are browser telemetry and Ideas feedback, which insert into a private `telemetry` schema.
- **Bounded.** Validation and result caps are strict; queries are parameterized; requests are size-limited and rate-limited per client.
- **Available during refresh.** A refresh must not make the API return errors; one slow request must not stall every visitor.
- **Accessible.** WCAG AA contrast, strong keyboard support and respectful reduced motion are part of quality, not polish.
- **Honest errors.** Unknown URLs return a styled 404 (never the home page); malformed requests get a 400 and oversized ones a 413, not a server error; database failures return 503 and the API reconnects on its own. Only successful responses are cacheable; errors are `no-store`.
- **Recoverable.** The database is backed up nightly, encrypted before it leaves the VPS (Backblaze sees only ciphertext). The upload key can write but not read or delete, so a compromised VPS cannot erase its backups. A restore needs the encryption key and a separate read-only key, both kept in the password manager, not on the VPS. The restore path has been exercised end to end with the read-only key.
- **Guarded supply chain.** Deploys accept only an allowlisted set of settings from CI, run from a verified `main` commit, and roll back on failure; release images are scanned weekly and old ones pruned after a healthy deploy.

## Privacy and telemetry

- Usage telemetry is privacy-safe and low-cardinality: page views and a fixed list of event names, stored in `telemetry.events`; feedback text only in `telemetry.feedback`. Records older than 90 days are pruned by the weekly report.
- The browser loads config from `/meta` and posts same-origin to `/api/telemetry`. Player URLs are sanitised to `/player/:id/`; query strings and fragments are dropped, on the client and on the server.
- Automatic fetch/XHR capture stays off (it would collect raw Ask the Stats URLs). Raw Ask the Stats text is never logged.
- Client IPs are anonymised before storage. Cross-site POSTs to the write endpoints are rejected.

## Non-goals

- Not a live scores, betting or fantasy product.
- No accounts, personalisation or user-generated content beyond the ideas desk.
- No external AI services; no causal claims or predictions in Ask the Stats.
- No unverified or non-national international matches in public results.
- No percentage stats without a verified aggregation.

## Known product gaps

- **Backup alerting not switched on yet.** The backup reports to Healthchecks.io (start, success, fail and alerts on silence; `netball-vps` PR 17), but it only runs once the check's ping URL is stored as the `HEALTHCHECKS_PING_URL` platform secret and the platform is redeployed. Until then a failed backup is silent.
- **PostgreSQL 16 until December 2027.** Supported to about November 2028; the upgrade to 18 is planned and tracked in `netball-vps` issue 13 after a clean rehearsal (identical API responses on 18 and 19).
- **No TLS on database connections.** They stay on the private Docker network; the platform database has SSL off.
- **Caddy findings accepted to 2027-02-01.** Listed with expiry in `.trivyignore.yaml`; revisit when a fixed Caddy image is available.
- **Deploys are not blue/green.** A slower request for a few seconds at most, by design.

## Design Context

### Users
This product is for netball fans, writers, analysts, and curious supporters exploring Super Netball history.

The core job is to help them find trustworthy historical stats, season comparisons, and player or team context quickly and confidently. The experience should feel like a serious reference surface for evidence and exploration, not a casual novelty tool.

### Brand Personality
The brand should feel **editorial, confident, and distinctive**.

The interface should evoke confidence, clarity, and a sense of depth rather than hype. It should feel informed and composed, with the tone of a sharp sports almanac or data-journalism feature rather than a sales dashboard.

### Aesthetic Direction
Lean into an editorial sports almanac feel with modern data-visualisation polish.

Keep the current warm amber and teal direction unless there is a strong reason to change it. Support both dark and light themes. Preserve the custom typography system (`Fraunces` for body voice, `Teko` for display emphasis) and use it to create hierarchy with intent rather than ornament.

Domain cues can borrow from Champion Data and the official Super Netball ecosystem in terms of seriousness, specificity, and subject matter, but the product should explicitly avoid looking like a generic SaaS dashboard or a shiny gambling-style sports site.

### Design Principles
1. **Evidence first.** Interfaces should foreground trustworthy stats, clear labels, and traceable supporting detail over decorative flourish.
2. **Editorial, not dashboard.** Use layout, typography, and pacing that feel curated and story-aware instead of generic widget grids.
3. **Dense without confusion.** Complex data is welcome, but it must be progressively disclosed and easy to scan on both desktop and mobile.
4. **Accessibility is part of the aesthetic.** Maintain WCAG AA contrast, strong keyboard support, and respectful reduced-motion behaviour as non-negotiable design qualities.
5. **Distinctive consistency.** Reuse the shared visual system, but give major pages their own emphasis and hierarchy so the site feels cohesive without becoming templated.
