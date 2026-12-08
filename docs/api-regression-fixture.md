# API regression fixture

`scripts/fixtures/api-regression-postgres.sql` is an overlay for `scripts/ci_postgres_fixture.sql`, not a replacement. Load both, in that order, into a **new disposable database**. Do not load either into an archive or the browser-journey database. The overlay is not idempotent and is not shared with the Ask the Stats corpus fixture.

The data is synthetic, not historical: it adds completed matches in 2012 and 2020–2026, two real team names with fictional players, player aliases, both home and away matches at multiple venues, and shooter/defender nWAR coverage in both eras. Recorded player sheets are partial; absence is not zero. Period totals for added players and teams are compressed into period 1, not quarter-by-quarter histories. Team goals and zone shots reconcile with match scores (super shots count twice for points), and player shot totals cannot exceed team scores. The overlay derives home-venue tables, includes synthetic symmetric scoreflow for modern matches and no scoreflow for 2012, and supplies synthetic league-composition aggregates. Its SQL assertions check the scoring and scoreflow relationships on load. The base international data remains intact.

## Isolated local run

Requires R, PostgreSQL tools, `curl`, and access to a CRAN mirror for the temporary R library. Run from the repository root. Choose **unused** ports (Plumber requires 1024–49151). The temporary cluster uses trust authentication on loopback; the password in the URL only satisfies API configuration validation. The trap stops only the processes started here and removes their data. No existing database is reset.

```bash
set -eu
T=$(mktemp -d "${TMPDIR:-/tmp}/api-regression.XXXXXX")
PGPORT=35439
APIPORT=38089
api_pid=
cleanup() {
  if [ -n "$api_pid" ]; then kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; fi
  pg_ctl -D "$T/pg" -m fast stop >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap cleanup EXIT
mkdir "$T/lib"
export R_PROFILE_USER=/dev/null R_LIBS_USER="$T/lib"
Rscript -e 'install.packages(c("plumber", "DBI", "RPostgres", "httr", "jsonlite"), lib=Sys.getenv("R_LIBS_USER"), repos="https://cloud.r-project.org")'
initdb -D "$T/pg" -A trust -U regression --no-locale
pg_ctl -D "$T/pg" -l "$T/postgres.log" -o "-h 127.0.0.1 -p $PGPORT -k $T" start
createdb -h 127.0.0.1 -p "$PGPORT" -U regression regression
psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U regression -d regression \
  -f scripts/ci_postgres_fixture.sql -f scripts/fixtures/api-regression-postgres.sql
export NETBALL_STATS_DATABASE_URL="postgresql://regression:fixture@127.0.0.1:$PGPORT/regression?sslmode=disable"
NETBALL_STATS_HOST=127.0.0.1 NETBALL_STATS_PORT="$APIPORT" \
  NETBALL_STATS_REQUEST_TELEMETRY=false NETBALL_STATS_RATE_LIMIT_MAX_REQUESTS=1000 \
  Rscript scripts/run_api.R >"$T/api.log" 2>&1 &
api_pid=$!
ready=false
for attempt in $(seq 1 30); do
  if kill -0 "$api_pid" 2>/dev/null && grep -q "Running plumber API at http://127.0.0.1:$APIPORT" "$T/api.log" && curl -fsS "http://127.0.0.1:$APIPORT/ready" >/dev/null; then ready=true; break; fi
  sleep 1
done
if [ "$ready" != true ]; then tail -n 50 "$T/api.log" >&2; exit 1; fi
NETBALL_STATS_API_BASE_URL="http://127.0.0.1:$APIPORT" Rscript scripts/test_api_regression.R
```

The database URL is also exported to the test process so its database-backed scoreflow checks run rather than skip. With Node installed, `npm run test:api-regression` is an alternative to the final `Rscript` command. The local command does not enforce the CI no-skip checks below.

## CI

The PostgreSQL contract and browser job creates `api_regression` on its disposable PostgreSQL service, separate from the `netballstats` browser database and the `ask_stats_corpus` database. It loads the base fixture and this overlay, then starts another container from the API image on `127.0.0.1:18090`. The full `scripts/test_api_regression.R` runs in that image with both `NETBALL_STATS_DATABASE_URL` and `NETBALL_STATS_API_BASE_URL` pointing to the isolated resources. It runs after the corpus steps, even if they fail, provided the image built and its own setup succeeds.

A nonzero test exit, a reported skip, or a missing success marker for the nWAR unit tests, database-backed scoreflow validation, international query checks or final suite completion fails CI. These markers also catch the nWAR block's silent skip when its helpers file is missing. On failure CI prints the API container logs; an always-run cleanup removes the regression containers and drops only `api_regression`. A forcibly terminated runner can still interrupt cleanup, but the service and containers are disposable.
