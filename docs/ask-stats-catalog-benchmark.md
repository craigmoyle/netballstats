# Ask catalogue benchmark

This opt-in script calls the API's actual `load_ask_stats_catalog()` and PostgreSQL connection helpers; it does not call `/ask`, send questions, print catalogue contents, or write benchmark results to the database. Run from the repository root with R, DBI, RPostgres and (for the API's URL parser) httr installed. `Rscript scripts/benchmark_ask_stats_catalog.R --self-test` checks settings and summary calculations without a connection.

## Safety and interpretation

**Disposable local PostgreSQL only. Never run this inside the live API process or against a production database**, including one reached through a local tunnel. The script requires `ASK_CATALOG_BENCHMARK_OPT_IN=yes` and a URL whose host is exactly `127.0.0.1`; it rejects inherited `PG*` environment variables, including `PGHOSTADDR`, `PGSERVICE`, `PGSERVICEFILE` and `PGOPTIONS`. This prevents common libpq redirects, but does not prove that the local port is disposable. Use a PostgreSQL role with SELECT-only access to the required `public` tables, not an owner or superuser. Each count, catalogue call and EXPLAIN runs in its own verified read-only transaction, with search path `pg_catalog, public`, a one-second lock timeout and rollback. Read-only transactions are not a substitute for a restricted role or a trusted database: views and server-side functions can have effects outside PostgreSQL's transaction controls. Do not run against untrusted schemas.

The script issues exact `count(*)` on nine catalogue tables before timing (excluding `player_aliases` and `ask_stats_versions`, which the loader also reads). It then calls the real loader repeatedly on the same connection, grouping calls by domain. The first call per domain is **cold in the application cache**: it loads and builds the catalogue. Subsequent calls are **warm in the application cache**, provided the domain's generation stays unchanged. Each warm call still checks `ask_stats_versions` with SQL; the generation gate avoids executing the catalogue scans when it matches. The process keeps a separate cache entry per domain; this benchmark does not measure alternating-domain requests. A changed generation can also trigger a reload during the warm samples.

Neither label means cold PostgreSQL or OS buffers. Counts and earlier calls can warm those caches; connection startup, transaction setup and row counts are not timed. No database or OS cache is cleared. Reads and plans can load the server; even a short transaction may delay vacuum while it runs. Results are not a consistent snapshot: data can change between operations.

A parent process applies an elapsed-time watchdog to the worker, including its startup, connection, queries and R transformations. Each transaction also sets server-side statement and idle-in-transaction timeouts no longer than its remaining budget. Normal errors roll back and disconnect; if the watchdog terminates the worker, PostgreSQL rolls back when the connection ends. A running server statement may continue until it notices the disconnect or its timeout. R's `system2` timeout is not guaranteed for uninterruptible or signal-ignoring processes; startup of the parent itself and pathological OS/database stalls are not hard-bounded. The internal `--worker` argument is for the watchdog only; do not invoke it directly.

Output includes table row counts and, per domain, the first call's wall-clock time and R `object.size`, followed by the median, p95 and min–max object size for the subsequent calls. Times are milliseconds; p95 uses R's interpolated type-7 quantile. The default five calls produce one cold and four warm samples; at the minimum of two calls, the single warm sample is both median and p95. Object size is an estimate of the returned R object, **not** peak memory, database size or serialized response size. Small sample p95s are unstable; the timer resolution and garbage collection matter. Nothing here measures HTTP, interpretation, concurrent requests, or production performance. Counts, timings and optional plans can themselves be sensitive; handle output accordingly. Failures are reported without raw database errors or credentials; they fail the run rather than falling back or skipping a domain.

| Setting | Default | Strict range / meaning |
| --- | --- | --- |
| `ASK_CATALOG_BENCHMARK_OPT_IN` | unset | Must be exactly `yes` |
| `NETBALL_STATS_DATABASE_URL` | unset | Required PostgreSQL URL with host exactly `127.0.0.1`; no `DATABASE_URL` fallback |
| `ASK_CATALOG_BENCHMARK_ITERATIONS` | `5` | Integer 2–50 per domain |
| `ASK_CATALOG_BENCHMARK_TIMEOUT_MS` | `5000` | Integer 100–60000 per SQL statement, capped by remaining run budget; connection timeout is 5 seconds |
| `ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS` | `120` | Integer 5–300; worker wall-clock watchdog |
| `ASK_CATALOG_BENCHMARK_EXPLAIN` | `no` | Exactly `yes` or `no` |

The API URL helper supports `sslmode` in the URL (default `verify-full`, or `NETBALL_STATS_DB_SSLMODE` if set) and `NETBALL_STATS_DB_SSLROOTCERT`. The benchmark accepts `disable`, `require`, `verify-ca`, or `verify-full`, rejects other URL query options, duplicate `sslmode`, URL fragments and empty `sslmode`. Unknown CLI arguments and invalid benchmark settings fail. With `EXPLAIN=yes`, the script captures the actual SQL and parameters from the first and second calls for each domain and passes them through the same safe interpolation helper, printing PostgreSQL's **estimated** `EXPLAIN (FORMAT TEXT)` after the timed calls. It does not use `ANALYZE` or execute an extra catalogue query. Estimated plans do not prove which scans executed. Plans may reveal schema, predicates, generation tokens and row estimates; do not share them without review. Planning can have effects in an untrusted database; use only a trusted fixture.

## Disposable PostgreSQL recipe

This starts only a new temporary, loopback-only PostgreSQL cluster, loads synthetic data, creates a SELECT-only login and stops/removes that cluster on exit. Trust authentication means any local user can connect while it runs; use a private machine. Choose an unused port, and run in a shell from the repository root. `N=10000`, `100000` (default), or `1000000` controls rows **in each** player table and player-stat table; these sizes are experiments, not estimates of production. The deliberately duplicated player rows have only 200 distinct IDs (unlike the normal unique-ID archive); the fixture stresses SQL scans without creating 100,000 distinct entity objects. It also has 200 domestic historical aliases, 8 teams, 40 matches, 10 stat keys and 1,000 domestic team-stat rows. There are no production constraints, indexes, distributions or other archive tables; do not extrapolate timings.

```bash
(
set -eu
# Clear every inherited libpq variable before initdb, pg_ctl, createdb, psql or R.
while IFS= read -r name; do
  if [[ $name =~ ^PG[A-Z0-9_]+$ ]]; then unset "$name"; fi
done < <(compgen -e)
N=${N:-100000}
case "$N" in 10000|100000|1000000) ;; *) echo 'Choose N=10000, 100000 or 1000000' >&2; exit 1 ;; esac
BENCH_PORT=${BENCH_PORT:-55467} # choose an unused port
if ! [[ $BENCH_PORT =~ ^[0-9]{1,5}$ ]] || (( 10#$BENCH_PORT < 1 || 10#$BENCH_PORT > 65535 )); then
  echo 'Choose a numeric BENCH_PORT from 1 to 65535' >&2; exit 1
fi
T=$(mktemp -d /tmp/ask-catalog-bench.XXXXXX)
cleanup() {
  if [ -f "$T/pg/postmaster.pid" ]; then
    pg_ctl -D "$T/pg" -m fast -w stop >/dev/null 2>&1 || {
      echo "Could not stop fixture cluster; retained $T" >&2
      return 1
    }
  fi
  rm -rf "$T"
}
trap cleanup EXIT
initdb -D "$T/pg" -A trust -U benchowner --no-locale
pg_ctl -D "$T/pg" -l "$T/postgres.log" -o "-h 127.0.0.1 -p $BENCH_PORT -k $T" -w start
createdb -h 127.0.0.1 -p "$BENCH_PORT" -U benchowner ask_catalog_bench
psql -X -v ON_ERROR_STOP=1 -v n="$N" -h 127.0.0.1 -p "$BENCH_PORT" -U benchowner -d ask_catalog_bench <<'SQL'
BEGIN;
CREATE TABLE ask_stats_versions (domain text PRIMARY KEY, token text NOT NULL);
INSERT INTO ask_stats_versions VALUES ('domestic', repeat('a', 64)), ('international', repeat('b', 64));
CREATE TABLE players (player_id integer, canonical_name text, player_name text, short_display_name text);
CREATE TABLE player_aliases (player_id integer, alias_name text, alias_search_name text);
CREATE TABLE teams (squad_id integer, squad_name text, squad_code text, squad_nickname text);
CREATE TABLE matches (season integer, home_score integer, away_score integer, match_status text);
CREATE TABLE player_match_stats (stat text, match_value numeric);
CREATE TABLE team_match_stats (stat text, match_value numeric);
CREATE TABLE international_players (LIKE players);
CREATE TABLE international_teams (LIKE teams);
CREATE TABLE international_matches (match_id integer, season integer, match_status text, competition_name text, home_squad_id integer, away_squad_id integer, player_stats_source text);
CREATE TABLE international_player_match_stats (stat text, match_value numeric, match_id integer, season integer, squad_id integer);
INSERT INTO players SELECT (n % 200) + 1, 'Player ' || ((n % 200) + 1), 'Player ' || ((n % 200) + 1), 'P' || ((n % 200) + 1) FROM generate_series(1, :n) n;
INSERT INTO player_aliases SELECT n, 'Former Player ' || n, 'formerplayer' || n FROM generate_series(1, 200) n;
INSERT INTO international_players SELECT * FROM players;
INSERT INTO teams SELECT n, 'Team ' || n, 'T' || n, 'Side ' || n FROM generate_series(1, 8) n;
INSERT INTO international_teams SELECT * FROM teams;
INSERT INTO matches SELECT 2017 + n % 10, 50, 45, 'complete' FROM generate_series(1, 40) n;
INSERT INTO international_matches SELECT n, 2017 + n % 10, 'complete', 'Competition ' || (n % 3), 1, 2, 'playerStats' FROM generate_series(1, 40) n;
INSERT INTO player_match_stats SELECT 'stat' || (n % 10), n % 100 FROM generate_series(1, :n) n;
INSERT INTO international_player_match_stats SELECT 'stat' || (n % 10), n % 100, (n % 40) + 1, 2017 + ((n % 40) + 1) % 10, 1 FROM generate_series(1, :n) n;
INSERT INTO team_match_stats SELECT 'stat' || (n % 10), n % 100 FROM generate_series(1, 1000) n;
CREATE ROLE benchreader LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
REVOKE ALL ON DATABASE ask_catalog_bench FROM PUBLIC;
GRANT CONNECT ON DATABASE ask_catalog_bench TO benchreader;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO benchreader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO benchreader;
COMMIT;
ANALYZE;
SQL
R_PROFILE_USER=/dev/null \
  ASK_CATALOG_BENCHMARK_OPT_IN=yes \
  ASK_CATALOG_BENCHMARK_ITERATIONS=5 \
  ASK_CATALOG_BENCHMARK_TIMEOUT_MS=5000 \
  ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS=120 \
  ASK_CATALOG_BENCHMARK_EXPLAIN=no \
  NETBALL_STATS_DATABASE_URL="postgresql://benchreader:fixture@127.0.0.1:$BENCH_PORT/ask_catalog_bench?sslmode=disable" \
  Rscript scripts/benchmark_ask_stats_catalog.R
)
```

The non-empty password satisfies the API helper; this disposable cluster uses trust authentication. `R_PROFILE_USER=/dev/null` avoids project renv activation; if packages are installed elsewhere, set `R_LIBS_USER` to that library. The setup SQL is destructive if redirected to an existing database; keep the fresh cluster and explicit connection arguments together. `EXPLAIN` is off in this recipe; change `ASK_CATALOG_BENCHMARK_EXPLAIN` to `yes` if needed.

For integration coverage, run `R_PROFILE_USER=/dev/null Rscript scripts/test_ask_stats_catalog_benchmark.R` with DBI, RPostgres, httr, `initdb` and `pg_ctl` available. It creates its own loopback-only temporary cluster under `/tmp`, checks the SELECT-only grants, successful and failed runs, redirects, rollback, exact cold and warm EXPLAIN inputs, and watchdog cleanup. Separately from the benchmark, it runs `EXPLAIN ANALYZE` on the actual warm SQL in a read-only transaction and checks that fixture catalogue-table scans were not executed. It then stops and removes only that cluster. A random port collision fails the test; rerun it. Trust authentication exposes the fixture to local users while it runs.

## Historical local run

Before international provenance filtering was added, an Apple M2 Pro with PostgreSQL 18.7 and R 4.6.2 produced these timings over five calls per domain on the earlier synthetic `N=100000` fixture. They do not measure the current query:

| Domain | Cold | Warm median | Warm p95 (4 samples) |
| --- | ---: | ---: | ---: |
| Domestic | 145 ms | 8.5 ms | 21.75 ms |
| International | 75 ms | 7.5 ms | 8 ms |

These are local synthetic results, not production measurements or reliable tail-latency estimates.
