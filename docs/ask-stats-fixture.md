# Ask the Stats v1 live corpus fixture

This acceptance test posts all 48 canonical questions to the public `/ask` endpoint. It reads expected actions and plans from `scripts/fixtures/ask-stats-v1.jsonl` and independent, literal result/evidence expectations from `scripts/fixtures/ask-stats-v1-results.jsonl`. Literal headline anchors and leaderboard evidence totals are in `scripts/test_ask_stats_v1_api.mjs`, independently checked against the SQL fixture. The test checks scope, headline anchors, values, match IDs, exposed interpretation fields, clarification targets, builder handoff, unsupported reasons, evidence limits and the reported query budget. It prints every failure and exits nonzero if any case fails.

The SQL overlay is **synthetic**, not historical netball results. It must be loaded after `scripts/ci_postgres_fixture.sql` in a **new disposable database**, not into the browser-journey database or any real archive. The base fixture defines domestic `match_status` with a `complete` default; the overlay adds complete matches and an international team-stat table; existing journey values, including the international reserve/participation examples and synthetic Liz Watson goals, remain untouched. Player and team stat rows are selected fixture coverage, not complete match sheets; missing rows do not mean zero. Domestic player points are materialized as `goal1 + 2 * goal2`, while goals are `goal1 + goal2`; team scores come from match records. International team intercepts are independent totals, deliberately greater than the recorded player totals. Seasons 2017–2026 exist in both archives, so the latest five are 2022–2026. Aliases come from the team names, nicknames and codes, plus the API's Diamonds aliases.

## Local run

Requires Node with `fetch`, PostgreSQL tools (`initdb`, `pg_ctl`, `createdb`, `psql`), R and the API's R packages. Choose unused ports; this starts and stops only the temporary processes it creates. `R_PROFILE_USER=/dev/null` avoids project renv activation hiding a separately installed `R_LIBS_USER`.

```bash
set -eu
T=$(mktemp -d "${TMPDIR:-/tmp}/ask-corpus.XXXXXX")
PGPORT=55439
APIPORT=18089
api_pid=
cleanup() {
  if [ -n "$api_pid" ]; then kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; fi
  pg_ctl -D "$T/pg" -m fast stop >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap cleanup EXIT
initdb -D "$T/pg" -A trust -U askfixture --no-locale
pg_ctl -D "$T/pg" -l "$T/postgres.log" -o "-h 127.0.0.1 -p $PGPORT -k $T" start
createdb -h 127.0.0.1 -p "$PGPORT" -U askfixture ask_stats_corpus
psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U askfixture -d ask_stats_corpus -f scripts/ci_postgres_fixture.sql
psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U askfixture -d ask_stats_corpus -f scripts/fixtures/ask-stats-v1-postgres.sql
PGHOST=127.0.0.1 PGPORT="$PGPORT" PGUSER=askfixture ASK_STATS_TEST_PGDATABASE=ask_stats_corpus \
  R_PROFILE_USER=/dev/null Rscript scripts/test_ask_stats_handoff_corpus.R
R_PROFILE_USER=/dev/null \
  NETBALL_STATS_DATABASE_URL="postgresql://askfixture:fixture@127.0.0.1:$PGPORT/ask_stats_corpus?sslmode=disable" \
  NETBALL_STATS_REQUEST_TELEMETRY=false NETBALL_STATS_RATE_LIMIT_MAX_REQUESTS=500 \
  NETBALL_STATS_HOST=127.0.0.1 NETBALL_STATS_PORT="$APIPORT" \
  Rscript scripts/run_api.R >"$T/api.log" 2>&1 &
api_pid=$!
ready=false
for attempt in $(seq 1 30); do
  if kill -0 "$api_pid" 2>/dev/null && grep -q "Running plumber API at http://127.0.0.1:$APIPORT" "$T/api.log" && curl -fsS "http://127.0.0.1:$APIPORT/ready" >/dev/null; then ready=true; break; fi
  sleep 1
done
if [ "$ready" != true ]; then printf 'API did not become ready:\n' >&2; tail -n 50 "$T/api.log" >&2; exit 1; fi
NETBALL_STATS_API_BASE_URL="http://127.0.0.1:$APIPORT" npm run test:ask-corpus
npm run build
NETBALL_STATS_API_BASE_URL="http://127.0.0.1:$APIPORT" node scripts/test_ask_stats_v1_browser.mjs
```

The browser run also requires Playwright's Chromium (`npx playwright install chromium`). The fixture's PostgreSQL trust authentication is for the isolated loopback-only temporary cluster. The non-empty password in the URL satisfies API configuration validation; it is not a production credential. The default test URL is `http://127.0.0.1:8000`; set `NETBALL_STATS_API_BASE_URL` explicitly when needed. The npm script runs the fixture/comparator self-test and then all 48 live cases; either failure makes it exit nonzero. The self-test exercises wrong headlines, non-answer results, evidence limits and truncation, international coverage, and exposed plan fields; it does not replace the live run.

## CI

The PostgreSQL contract and browser job keeps its existing `netballstats` smoke database and API on port 8000. After the browser journeys, CI creates a separate `ask_stats_corpus` database on the disposable PostgreSQL service, loads the base fixture and overlay, and starts a second container from the already-built API image on port 18089. `npm run test:ask-corpus` targets that API; any failing case fails the job. CI stops the second container and drops its database even on failure. Both databases use synthetic fixtures; neither is an archive.

CI also runs `scripts/test_ask_stats_handoff_corpus.R` against that database, independently of the browser and live API processes. It creates a random schema, loads both SQL fixtures through DBI and invokes the real `/ask` handler with the real interpreter, compiler, metadata and executors. DBI `dbSendQuery` tracing checks one metadata SQL for each original B01–B06 question and the matching guarded evidence SQL for each browser-equivalent typed continuation, with a cumulative budget of at most three. Independent literal results, evidence, scope, prefill, unresolved details and canonical plans are checked. The test also checks replay, cross-domain misuse, a changed archive version and prompt/token absence from captured route logs, including a forced SQL error. Its schema is dropped on success or failure; it requires an explicitly configured loopback `ask_stats_corpus` database. It does not need `psql`, and missing DBI, RPostgres, jsonlite or openssl fails rather than skips. Set `R_LIBS_USER` if the required packages are installed outside the default R library.

The PostgreSQL team-shapes, rankings and international-seasonal R tests also use isolated schemas. CI runs these tests and the traced handoff test even if the live corpus fails, provided the fixture loaded. All run in the API image; any test failure fails CI.

`query_budget.used` is an API-reported count, not independent database query tracing. This HTTP-only test checks that non-answers report at most one metadata operation and contain no result-bearing fields; it cannot prove no other SQL executed. Every evidence row must have a match ID, but browser link rendering is outside this test. Evidence is capped at 20, and the reported count, truncation flag and truncation label are checked against independent fixture totals (subject-match performances for leaderboards and comparisons). International coverage must explicitly indicate that catalogues or fixtures are partial; incomplete participation alone is not enough. Headline anchors check relevant literal values and, where specified, their subjects in the same clause, not every possible claim in free text.

For answers, the API exposes an allow-listed canonical plan. The HTTP test compares every plan operation and semantic field against the corpus, rejecting missing or unexpected fields, and separately checks resolved seasons and fixture results. The browser corpus exercises all 48 questions and the six typed handoffs against the disposable API. The separate DBI-traced test covers those same six handoffs through the real handler, not SQL executed by the browser's API process. Independent SQL tracing of the other live corpus cases remains an acceptance gap; failures are not skipped.

## Independent count audit

Run this SQL in the disposable database and compare its output with the literals in `ask-stats-v1-results.jsonl` and the four leaderboard evidence totals in the test, not API responses. It computes all 24 literal summary counts, four leaderboard performance counts and all 18 seasonal totals and match counts; D16's averages are each total divided by its count. Two entities in the same match count as two subject-match records. International player stats require positive recorded minutes or quarters; team stats do not depend on player participation. D08 and D11 calculate points directly from shot components rather than the materialized points row.

```sql
WITH
  d AS (
    SELECT match_id,season,home_squad_id AS team,away_squad_id AS opponent,home_score AS score,away_score AS opposing_score FROM matches WHERE match_status='complete'
    UNION ALL SELECT match_id,season,away_squad_id,home_squad_id,away_score,home_score FROM matches WHERE match_status='complete'
  ),
  i AS (
    SELECT match_id,season,competition_name,home_squad_id AS team,away_squad_id AS opponent,home_score AS score,away_score AS opposing_score FROM international_matches WHERE match_status='complete'
    UNION ALL SELECT match_id,season,competition_name,away_squad_id,home_squad_id,away_score,home_score FROM international_matches WHERE match_status='complete'
  ),
  dp AS (
    SELECT s.* FROM player_match_stats s JOIN d ON d.match_id=s.match_id AND d.team=s.squad_id AND d.season=s.season
    WHERE EXISTS (SELECT 1 FROM player_match_participation p WHERE p.player_id=s.player_id AND p.match_id=s.match_id AND p.squad_id=s.squad_id AND p.season=s.season)
  ),
  ip AS (
    SELECT s.* FROM international_player_match_stats s JOIN i ON i.match_id=s.match_id AND i.team=s.squad_id AND i.season=s.season
    WHERE EXISTS (SELECT 1 FROM international_player_match_participation p WHERE p.player_id=s.player_id AND p.match_id=s.match_id AND p.squad_id=s.squad_id AND p.season=s.season AND (p.minutes_played>0 OR p.quarters_played>0))
  ),
  dt AS (SELECT t.* FROM team_match_stats t JOIN d ON d.match_id=t.match_id AND d.team=t.squad_id AND d.season=t.season),
  it AS (SELECT t.* FROM international_team_match_stats t JOIN i ON i.match_id=t.match_id AND i.team=t.squad_id AND i.season=t.season),
  shots AS (
    SELECT player_id,match_id,squad_id,season,
      sum(match_value) FILTER (WHERE stat='goal1') + 2*sum(match_value) FILTER (WHERE stat='goal2') AS points
    FROM dp WHERE stat IN ('goal1','goal2') GROUP BY player_id,match_id,squad_id,season
  ),
  counts AS (
    SELECT * FROM (VALUES
      ('D01','match_count',(SELECT count(*) FROM d WHERE team=1101 AND season=2025)),
      ('D02','match_count',(SELECT count(*) FROM d WHERE team=1101 AND season BETWEEN 2022 AND 2026)),
      ('D03','match_count',(SELECT count(*) FROM dp WHERE player_id=11001 AND stat='netPoints' AND match_value>100)),
      ('D03','recorded_match_count',(SELECT count(*) FROM dp WHERE player_id=11001 AND stat='netPoints')),
      ('D04','match_count',(SELECT count(*) FROM dp WHERE stat='gain' AND season=2024 AND match_value>=8)),
      ('D05','match_count',(SELECT count(*) FROM dp WHERE stat='intercepts')),
      ('D07','match_count',(SELECT count(*) FROM d WHERE team=1101 AND opponent=1102 AND season=2024 AND score>opposing_score)),
      ('D08','match_count',(SELECT count(*) FROM shots JOIN d USING(match_id,season) WHERE player_id=11002 AND shots.squad_id=d.team AND d.opponent=1103 AND season=2025)),
      ('D09','match_count',(SELECT count(*) FROM dp WHERE player_id IN (11001,11002) AND season IN (2023,2024) AND stat='goalAssists')),
      ('D10','match_count',(SELECT count(*) FROM dt WHERE squad_id=1105 AND season BETWEEN 2021 AND 2025 AND stat='netPoints')),
      ('D11','match_count',(SELECT count(*) FROM shots JOIN dp gain USING(player_id,match_id,squad_id,season) WHERE shots.season=2025 AND shots.points>=40 AND gain.stat='gain' AND gain.match_value>=5)),
      ('D12','match_count',(SELECT count(*) FROM d WHERE team=1101 AND season=2024 AND score=70)),
      ('D13','match_count',(SELECT count(*) FROM d WHERE team=1104 AND opponent=1102 AND season=2023)),
      ('D15','match_count',(SELECT count(*) FROM d WHERE team=1101 AND season=2025 AND abs(score-opposing_score)<5)),
      ('D16','match_count',(SELECT count(*) FROM d WHERE team=1102 AND season IN (2024,2025))),
      ('I01','match_count',(SELECT count(*) FROM i WHERE team=901 AND season BETWEEN 2022 AND 2026)),
      ('I02','match_count',(SELECT count(*) FROM i WHERE team=901 AND season=2023 AND competition_name='Netball World Cup')),
      ('I03','match_count',(SELECT count(*) FROM ip WHERE player_id=9010 AND stat='netPoints' AND match_value>100)),
      ('I03','recorded_match_count',(SELECT count(*) FROM ip WHERE player_id=9010 AND stat='netPoints')),
      ('I05','match_count',(SELECT count(*) FROM i WHERE team=901 AND opponent=902 AND season=2023 AND competition_name='Netball World Cup' AND score>opposing_score)),
      ('I06','match_count',(SELECT count(*) FROM ip WHERE player_id=9010 AND season=2023 AND stat='goals')),
      ('I07','match_count',(SELECT count(*) FROM i WHERE season=2019 AND competition_name='Netball World Cup')),
      ('I08','match_count',(SELECT count(*) FROM it WHERE squad_id=901 AND season BETWEEN 2021 AND 2025 AND stat='intercepts')),
      ('I10','match_count',(SELECT count(*) FROM i WHERE team IN (901,903) AND season=2023 AND competition_name='Netball World Cup')),
      ('D06','performance_count',(SELECT count(*) FROM dt WHERE season=2025 AND stat='generalPlayTurnovers')),
      ('D14','performance_count',(SELECT count(*) FROM dp WHERE season=2026 AND stat='feeds')),
      ('I04','performance_count',(SELECT count(*) FROM ip WHERE squad_id=901 AND season=2023 AND stat='goalAssists')),
      ('I09','performance_count',(SELECT count(*) FROM ip WHERE squad_id=902 AND season=2024 AND stat='netPoints'))
    ) AS c(id,field,actual)
  ),
  seasonal AS (
    SELECT 'D09' AS id,player_id AS entity_id,season,sum(match_value) AS total_value,count(*) AS matches_played FROM dp WHERE player_id IN (11001,11002) AND season IN (2023,2024) AND stat='goalAssists' GROUP BY player_id,season
    UNION ALL SELECT 'D10',squad_id,season,sum(match_value),count(*) FROM dt WHERE squad_id=1105 AND season BETWEEN 2021 AND 2025 AND stat='netPoints' GROUP BY squad_id,season
    UNION ALL SELECT 'D16',team,season,sum(score),count(*) FROM d WHERE team=1102 AND season IN (2024,2025) GROUP BY team,season
    UNION ALL SELECT 'I08',squad_id,season,sum(match_value),count(*) FROM it WHERE squad_id=901 AND season BETWEEN 2021 AND 2025 AND stat='intercepts' GROUP BY squad_id,season
    UNION ALL SELECT 'I10',team,season,sum(score),count(*) FROM i WHERE team IN (901,903) AND season=2023 AND competition_name='Netball World Cup' GROUP BY team,season
  )
SELECT id,field,actual::text AS value FROM counts
UNION ALL SELECT id,format('season %s entity %s: total/matches',season,entity_id),format('%s/%s',total_value,matches_played) FROM seasonal
ORDER BY 1,2;
```

As a separate scoring check, join each `points` row to the same player and match's `goal1`, `goal2` and `goals` rows. All 14 rows agree with both formulas; Nweke in match 11325 has 40 one-point goals, 5 super shots, 45 goals and 50 points. For I08, the team totals are 12–16, while the corresponding recorded player totals are 2–6.
