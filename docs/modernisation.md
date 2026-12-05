# Archive modernisation

Baseline: `697630e`. Work branch: `feat/archive-modernisation`.

## Acceptance ledger

These are targets, not claims of completion. Preserve archive correctness,
privacy-safe telemetry, read-only public statistics, the editorial brand,
keyboard access, both themes, and the existing public routes.

| Workstream | Finish line | Status |
| --- | --- | --- |
| CI | Disposable PostgreSQL fixtures, API contracts and real browser journeys gate PRs | Implemented; GitHub run pending |
| International ingestion | Atomic publication, resumable downloads, failure-injection rollback tests | Atomic publication implemented; fresh-source policy remains deliberate; SQLite test needs DBI/RSQLite |
| Scoring | Independently calculated mixed-era points, participation and nWAR fixtures | Implemented; full PostgreSQL/API run pending |
| Questions | One validated query representation across preview, builder and archive adapters; 1,000 checked questions | Implemented; execution against live fixture remains CI-owned |
| Design | All 18 pages reviewed at mobile/desktop in both themes; keyboard and WCAG AA acceptance | 18-shell refresh implemented; screenshots/keyboard/contrast still require live CI browser approval |
| Round summaries | Fixed-dataset cold-cache baseline, identical payloads, measured 10× speedup | Existing batch path retained; external fixed-dataset timing still required |
| Domestic ingestion | Full/incremental parity, correction handling, measured 10× speedup and <1 GiB peak RSS | Historical payload spooling/cache implemented; parity, timing and RSS still require a full corpus |
| Backend reduction | Corrected API contract suite passes; 50% actual reduction, not file moves | Not met; current work prioritised correctness and added the contract module |
| Frontend reduction | Duplicate shared behaviour consolidated; no line-number CSS splitting; built-page tests pass | Implemented; visual equivalence browser run pending |
| Deployment | Staging-proven health-gated switching, rollback and zero-downtime requests | Health-gated rollback implemented and shell-tested; zero downtime blocked on external edge blue/green routing |

## Execution rules

1. Establish fixtures and executable checks before large rewrites. Prefer `/tdd`
   for each new public contract and `/debug` for recurring regressions.
2. Record measured baselines and remaining gaps. Never weaken a test to meet a
   code-size or performance target; do not report mocked performance as real.
3. Keep production credentials and data out of tests. Do not deploy, refresh the
   live archive, change shared platform networks, or delete database volumes.
4. Design changes must preserve amber/teal and Fraunces/Teko. Recommend
   `/brainstorm Statsball editorial refresh` before replacing the visual direction.
5. Keep changes reviewable and run integrated checks after parallel work merges.

## Environment

Implementation environment: Node 26 is available; R 4.6 has jsonlite/dplyr but
lacks DBI, RSQLite, RPostgres and plumber. The Docker CLI is present but no daemon
is available. Full-archive source payloads and a staging edge are not present,
so 10×/1-GiB measurements and zero-downtime load testing cannot honestly be
reported from this checkout.
