#!/usr/bin/env Rscript
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_runtime.R")
source("scripts/fixtures/ask-stats-unit-query-seam.R")
source("R/ask_stats_rankings.R")

# Use the route's actual scalar/row conversion without sourcing the API service.
definitions <- parse("api/plumber.R")
for (name in c("json_scalar", "record_to_scalars", "rows_to_records", "ask_stats_handoff_prefill")) {
  definition <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
  stopifnot(length(definition) == 1L)
  eval(definition[[1]], .GlobalEnv)
}
main <- function() {
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(conn, basename(tempfile("ask_rankings_")))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", schema))
  on.exit(DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(conn, paste("SET search_path TO", schema))
  for (file in c("scripts/ci_postgres_fixture.sql", "scripts/fixtures/ask-stats-v1-postgres.sql")) {
    sql <- paste(readLines(file, warn = FALSE), collapse = "\n")
    tryCatch(DBI::dbExecute(conn, sql, immediate = TRUE), error = function(e) {
      DBI::dbExecute(conn, "ROLLBACK")
      stop(e)
    })
  }
  # Adversarial fixtures: wrong participation, invalid squad, incomplete and reserves.
  for (sql in c(
    "INSERT INTO player_match_participation SELECT * FROM player_match_participation WHERE player_id=11001 AND match_id=11024",
    "INSERT INTO player_match_stats SELECT * FROM player_match_stats WHERE player_id=11001 AND match_id=11024 AND stat='gain'",
    "INSERT INTO matches SELECT 99000,2024,'regular',1,1,1101,1102,'Melbourne Vixens','NSW Swifts',100,20,110,'Arena',now(),now(),'scheduled'",
    "INSERT INTO player_match_stats VALUES (11001,99000,2024,1,1101,'Melbourne Vixens','gain',999), (11002,11024,2024,1,1103,'Firebirds','gain',999)",
    "INSERT INTO player_match_participation VALUES (11001,99000,2024,1,1101,'Melbourne Vixens'),(11002,11024,2024,1,1103,'Firebirds')",
    "INSERT INTO international_player_match_stats (player_id,match_id,squad_id,season,squad_name,stat,match_value) VALUES (19011,19023,901,2023,'Australian Diamonds','goalAssists',999)",
    "INSERT INTO international_player_match_participation (player_id,match_id,squad_id,season,minutes_played,quarters_played) VALUES (19011,19023,901,2023,0,0)"
  )) DBI::dbExecute(conn, sql)
  liz_8802 <- DBI::dbGetQuery(conn, "SELECT minutes_played, quarters_played FROM international_player_match_participation WHERE player_id=9010 AND match_id=8802")
  stopifnot(nrow(liz_8802) == 1L, is.na(liz_8802$minutes_played[[1]]), liz_8802$quarters_played[[1]] == 4L)
  calls <- 0L
  sql_trace <- character()
  .rank_trace <<- function(sql) { calls <<- calls + 1L; sql_trace <<- c(sql_trace, sql) }
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"), tracer = quote(.rank_trace(statement)), print = FALSE)
  on.exit({untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI")); rm(.rank_trace, envir = .GlobalEnv)}, add = TRUE)
  corpus <- lapply(readLines("scripts/fixtures/ask-stats-v1.jsonl"), jsonlite::fromJSON, simplifyVector = FALSE)
  ids <- c("D04", "D06", "D11", "D14", "I04", "I09")
  cases <- setNames(Filter(function(x) x$id %in% ids, corpus), ids)
  catalogs <- lapply(c("domestic", "international"), function(d) load_ask_stats_catalog(conn, d))
  names(catalogs) <- c("domestic", "international")
  stopifnot(!9099L %in% catalogs$international$players$id,
    !any(c(904L, 905L) %in% catalogs$international$teams$id),
    !any(2031:2034 %in% catalogs$international$seasons),
    !any(grepl("Fixture (School|Club|Mixed|Unknown)", catalogs$international$competitions)))

  # Exercise the actual route and DBI SQL trace against category-specific availability.
  route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
  stopifnot(length(route) == 1L)
  ask <- eval(route[[1]])
  get_db_conn <<- function() conn
  resolve_rate_limit_client_key <<- function(req) "test-client"
  json_error <<- function(res, status, message) { res$status <- status; stop(message) }
  api_log <<- function(...) stop("Unexpected route error")
  request <- function(question, domain) {
    calls <<- 0L; sql_trace <<- character()
    res <- new.env(parent = emptyenv()); res$status <- 200L
    response <- ask(list(postBody = jsonlite::toJSON(list(domain = domain, question = question), auto_unbox = TRUE)), res)
    stopifnot(res$status == 200L)
    response
  }
  for (domain in c("domestic", "international")) for (q in c(
    "Which players had net points != 0 in 2024?",
    "Which players had net points!=0 in 2024?",
    "Which players had != 0 net points in 2024?",
    "Which players had net points ! = 0 in 2024?",
    "Which players had at least 0 net points and intercepts != 0 in 2024?",
    "How many times did Liz Watson record net points != 0 in 2024?",
    "How many times did Liz Watson record net points != 0 in round 4 in 2024?",
    "How many Vixens matches were decided by points != 0 in 2024?"
  )) {
    r <- request(q, domain)
    stopifnot(r$action %in% c("clarify", "unsupported"), calls == 1L, length(sql_trace) == 1L,
      grepl("WITH gate AS MATERIALIZED", sql_trace[[1]], fixed = TRUE),
      !grepl("ask_has_evidence", sql_trace[[1]], fixed = TRUE), r$query_budget$used == 1L, !length(r$rows))
  }

  # The supported symbolic operators and plus suffix still execute with their exact meaning.
  for (case in list(list("gains = 0", "=", 0L), list("gains <= 0", "<=", 0L),
                    list("gains >= 0", ">=", 2L), list("gains < 0", "<", 0L),
                    list("gains > 0", ">", 2L), list("8+ gains", ">=", 1L))) {
    r <- request(paste("How many times did Liz Watson record", case[[1]], "in 2024?"), "domestic")
    stopifnot(r$action == "answer", r$parsed$comparison == case[[2]], r$summary$match_count == case[[3]],
      r$summary$recorded_match_count == 2L, calls == 2L, length(sql_trace) == 2L,
      grepl("ask_has_evidence", sql_trace[[2]], fixed = TRUE))
  }
  r <- request("Which teams had the most intercepts in 2023?", "international")
  stopifnot(r$action != "answer", calls == 1L, length(sql_trace) == 1L,
    !grepl("ask_has_evidence", sql_trace[[1]], fixed = TRUE), !length(r$rows))

  DBI::dbBegin(conn)
  DBI::dbExecute(conn, "UPDATE international_player_match_stats SET squad_name='School Club' WHERE player_id=9010 AND match_id=8802")
  r <- request("Who had the most goal assists for the Diamonds in 2023?", "international")
  stopifnot(r$action == "answer", calls == 2L, length(r$rows) > 0L,
    all(vapply(r$rows, function(row) row$team_name == "Australian Diamonds", logical(1))))
  DBI::dbRollback(conn)

  DBI::dbBegin(conn)
  DBI::dbExecute(conn, "DELETE FROM player_match_stats WHERE stat='feeds'")
  DBI::dbExecute(conn, "DELETE FROM team_match_stats WHERE stat='gain'")
  DBI::dbExecute(conn, "INSERT INTO team_match_stats VALUES (1101,11024,2024,1,'Melbourne Vixens','feeds',10)")
  .ask_stats_cache$entries <- list()
  category_catalog <- load_ask_stats_catalog(conn, "domestic")
  stopifnot("feeds" %in% category_catalog$team_stats, !"feeds" %in% category_catalog$player_stats,
    "gain" %in% category_catalog$player_stats, !"gain" %in% category_catalog$team_stats)
  for (q in c("Which players had the most feeds in 2024?",
              "Which players had at least 0 feeds in 2024?",
              "Which players had at least 0 gains and at least 0 feeds in 2024?",
              "Which players had at least 0 feeds and at least 0 gains in 2024?",
              "Which teams had the most gains in 2024?")) {
    p <- interpret_ask_stats_question(q, "domestic", category_catalog)$plan[[1]]
    calls <- 0L
    stopifnot(!ask_stats_rankings_plan_valid("domestic", p, category_catalog),
      !ask_stats_rankings_supported("domestic", p, q, category_catalog),
      is.null(ask_stats_rankings_response(conn, "domestic", p, category_catalog)), calls == 0L)
    r <- request(q, "domestic")
    stopifnot(r$action != "answer", calls == 1L, length(sql_trace) == 1L,
      grepl("WITH gate AS MATERIALIZED", sql_trace[[1]], fixed = TRUE),
      !grepl("ask_has_evidence", sql_trace[[1]], fixed = TRUE), !length(r$rows))
  }
  # Named-player counts take a different executor and must also stop before evidence SQL.
  named_q <- "How many times did Liz Watson record at least 0 feeds in 2024?"
  full_cat <- category_catalog; full_cat$player_stats <- c(full_cat$player_stats, "feeds")
  named_plan <- interpret_ask_stats_question(named_q, "domestic", full_cat)$plan[[1]]
  calls <- 0L
  stopifnot(!ask_stats_rankings_plan_valid("domestic", named_plan, category_catalog),
    is.null(ask_stats_rankings_response(conn, "domestic", named_plan, category_catalog)), calls == 0L)
  r <- request(named_q, "domestic")
  stopifnot(r$action != "answer", calls == 1L, length(sql_trace) == 1L,
    grepl("WITH gate AS MATERIALIZED", sql_trace[[1]], fixed = TRUE),
    !grepl("ask_has_evidence", sql_trace[[1]], fixed = TRUE), !length(r$rows))
  p <- interpret_ask_stats_question("Which players had the most gains in 2024?", "domestic", category_catalog)$plan[[1]]
  for (bad in list(NULL, NA_character_, 1L, character())) {
    broken <- category_catalog; broken["player_stats"] <- list(bad)
    stopifnot(!ask_stats_rankings_plan_valid("domestic", p, broken))
  }
  for (q in c("Which players had the most gains in 2024?", "Which teams had the most feeds in 2024?")) {
    p <- interpret_ask_stats_question(q, "domestic", category_catalog)$plan[[1]]
    stopifnot(ask_stats_rankings_plan_valid("domestic", p, category_catalog))
    r <- request(q, "domestic")
    stopifnot(r$action == "answer", calls == 2L, length(sql_trace) == 2L,
      grepl("ask_has_evidence", sql_trace[[2]], fixed = TRUE), length(r$results) > 0L)
  }
  for (bad in list(NULL, NA_character_, 1L, character())) {
    broken <- category_catalog; broken["team_stats"] <- list(bad)
    stopifnot(!ask_stats_rankings_plan_valid("domestic", p, broken))
  }
  int_cat <- catalogs$international
  int_cat$team_stats <- int_cat$stats
  p <- interpret_ask_stats_question("Which teams had the most intercepts in 2023?", "international", int_cat)$plan[[1]]
  stopifnot(!ask_stats_rankings_plan_valid("international", p, int_cat),
    is.null(ask_stats_rankings_response(conn, "international", p, int_cat)))
  DBI::dbRollback(conn)
  .ask_stats_cache$entries <- list()

  calls <- 0L
  catalog_once <- load_ask_stats_catalog(conn, "domestic")
  budget_question <- cases$D04$question
  budget_plan <- interpret_ask_stats_question(budget_question, "domestic", catalog_once)$plan[[1]]
  stopifnot(calls == 1L, ask_stats_rankings_supported("domestic", budget_plan, budget_question, catalog_once))
  budget_response <- ask_stats_rankings_response(conn, "domestic", budget_plan, catalog_once)
  stopifnot(calls == 2L, budget_response$query_budget$used == 2L)
  run <- function(q, d) {
    calls <<- 0L
    cat <- catalogs[[d]]
    p <- interpret_ask_stats_question(q, d, cat)
    stopifnot(identical(p$action, "answer"), ask_stats_rankings_supported(d, p$plan[[1]], q, cat), calls == 0L)
    r <- ask_stats_rankings_response(conn, d, p$plan[[1]], cat)
    stopifnot(calls == 1L, r$query_budget$used == 2L, r$query_budget$maximum == 3L,
      r$action == "answer", r$status == "supported", r$summary$evidence_count == length(r$rows))
    list(response = r, plan = p$plan[[1]])
  }
  got <- lapply(cases, function(x) run(x$question, x$domain))
  # Even a stale or forged catalogue cannot admit excluded performances into ranks.
  DBI::dbExecute(conn, "INSERT INTO international_player_match_stats (player_id,match_id,squad_id,season,squad_name,stat,match_value) VALUES (9099,8891,901,2031,'Australian Schoolgirls','goalAssists',9999)")
  excluded_plan <- got$I04$plan; excluded_plan$seasons <- 2031L
  excluded_catalog <- catalogs$international; excluded_catalog$seasons <- sort(c(excluded_catalog$seasons, 2031L))
  excluded <- ask_stats_rankings_response(conn, "international", excluded_plan, excluded_catalog)
  stopifnot(excluded$summary$match_count == 0L, excluded$summary$result_count == 0L,
    !length(excluded$rows), !length(excluded$results))
  r <- got$D04$response
  stopifnot(r$summary$match_count == 2L, setequal(vapply(r$rows, `[[`, integer(1), "match_id"), c(11024L,11324L)), r$parsed$comparison == ">=", r$parsed$threshold == 8)
  r <- got$D06$response
  stopifnot(r$results[[1]]$squad_name == "Sunshine Coast Lightning", r$results[[1]]$total_value == 8, r$parsed$ranking == "lowest", any(vapply(r$rows, function(x) x$match_id == 11425L && x$total_value == 8, logical(1))),
    any(vapply(r$results, function(x) x$squad_name == "Melbourne Vixens" && x$total_value == 30 && x$matches_played == 3, logical(1))))
  # Independently check the synthetic D11 points against the shot components.
  shots <- DBI::dbGetQuery(conn, "SELECT MAX(match_value) FILTER (WHERE stat='goal1') AS goal1, MAX(match_value) FILTER (WHERE stat='goal2') AS goal2, MAX(match_value) FILTER (WHERE stat='goals') AS goals, MAX(match_value) FILTER (WHERE stat='points') AS points FROM player_match_stats WHERE player_id=11002 AND match_id=11325")
  stopifnot(shots$goal1 == 40, shots$goal2 == 5, shots$goals == 45,
    shots$points == shots$goal1 + 2 * shots$goal2)
  # The interpreter's primary measure is gain even when points is mentioned first.
  for (case in list(got$D11, run("Which players had 5 or more gains and 40 or more points in 2025?", "domestic"))) {
    r <- case$response
    stopifnot(case$plan$measure == "gain", r$parsed$stat == "gain", r$parsed$logic == "AND",
      r$summary$match_count == 1L, r$summary$performance_count == 1L, length(r$rows) == 1L,
      r$rows[[1]]$match_id == 11325L, r$rows[[1]]$player_name == "Grace Nweke",
      r$rows[[1]]$points == 50, r$rows[[1]]$gain == 5, r$rows[[1]]$total_value == 5,
      r$rows[[1]]$measure == "gain", r$rows[[1]]$stat_label == query_stat_label("gain"),
      all(vapply(r$parsed$conditions, function(x) r$rows[[1]][[x$measure]] >= x$threshold, logical(1))))
    wire <- jsonlite::fromJSON(jsonlite::toJSON(r, auto_unbox = TRUE, null = "null"), simplifyVector = FALSE)
    displayed <- vapply(wire$parsed$conditions, function(x) wire$rows[[1]][[x$measure]], numeric(1))
    stopifnot(identical(unname(displayed), if (wire$parsed$conditions[[1]]$measure == "points") c(50, 5) else c(5, 50)),
      wire$rows[[1]]$total_value == 5, wire$parsed$stat == "gain")
  }
  stopifnot(got$D11$plan$conditions[[1]]$measure == "points")
  r <- got$D14$response
  stopifnot(r$results[[1]]$player_name == "Grace Nweke", r$results[[1]]$total_value == 45, identical(unlist(r$scope$seasons), 2026L))
  # Four quarters with unknown minutes count; the zero-minute, zero-quarter reserve does not.
  r <- got$I04$response
  stopifnot(r$results[[1]]$player_name == "Liz Watson", r$results[[1]]$total_value == 26,
    r$results[[1]]$matches_played == 2L, r$summary$performance_count == 2L,
    setequal(vapply(r$rows, `[[`, integer(1), "match_id"), c(8802L,19023L)),
    r$scope$team == "Australian Diamonds", grepl("participation", r$scope$coverage, ignore.case = TRUE),
    grepl("legacy.*exclud", r$scope$coverage, ignore.case = TRUE))
  # Positive quarters also count when minutes are explicitly zero.
  DBI::dbExecute(conn, "UPDATE international_player_match_participation SET quarters_played=4 WHERE player_id=19011 AND match_id=19023")
  r <- run(cases$I04$question, "international")$response
  stopifnot(r$results[[1]]$player_name == "Jane Smith", r$results[[1]]$total_value == 999,
    r$summary$performance_count == 3L,
    any(vapply(r$rows, function(x) x$player_id == 19011L && x$match_id == 19023L && x$total_value == 999, logical(1))))
  r <- got$I09$response
  stopifnot(r$results[[1]]$player_name == "Jane Smith", r$results[[1]]$total_value == 115, r$rows[[1]]$match_id == 19024L)
  # NULL or absent participation is not proof of play; a positive quarter or minute is.
  r <- run("Which players recorded the most net points in 2023?", "international")$response
  stopifnot(r$results[[1]]$total_value == 101, r$results[[1]]$matches_played == 2L,
    setequal(vapply(r$rows, `[[`, integer(1), "match_id"), c(8802L, 8813L)))
  DBI::dbExecute(conn, "UPDATE international_player_match_participation SET minutes_played=1, quarters_played=NULL WHERE player_id=9010 AND match_id=8814")
  r <- run("Which players recorded the most net points in 2023?", "international")$response
  stopifnot(r$results[[1]]$total_value == 101, r$results[[1]]$matches_played == 3L,
    setequal(vapply(r$rows, `[[`, integer(1), "match_id"), c(8802L, 8813L, 8814L)))
  # A NULL stat is missing, not a zero-valued recorded performance.
  DBI::dbExecute(conn, "ALTER TABLE international_player_match_stats ALTER COLUMN match_value DROP NOT NULL")
  DBI::dbExecute(conn, "INSERT INTO international_player_match_stats (player_id,match_id,squad_id,season,squad_name,stat,match_value) VALUES (9010,19023,901,2023,'Australian Diamonds','netPoints',NULL), (9010,8802,901,2023,'Australian Diamonds','intercepts',1), (9010,8813,901,2023,'Australian Diamonds','intercepts',0)")
  r <- run("Which players had at least 0 net points and at least 0 intercepts in 2023?", "international")$response
  stopifnot(r$summary$recorded_performance_count == 2L, r$summary$performance_count == 2L,
    setequal(vapply(r$rows, `[[`, integer(1), "match_id"), c(8802L, 8813L)),
    any(vapply(r$rows, function(x) x$match_id == 8802L && x$netPoints == 101 && x$intercepts == 1, logical(1))),
    any(vapply(r$rows, function(x) x$match_id == 8813L && x$netPoints == 0 && x$intercepts == 0 && x$total_value == 0, logical(1))))
  # The legacy match has positive participation and fabricated zeros/highs, but no provenance.
  for (q in c("Which players recorded the most goals in 2023?",
    "Which players had at least 0 net points and at least 0 intercepts in 2023?",
    "Which players had exactly 0 net points in 2023?")) {
    r <- run(q, "international")$response
    stopifnot(!any(vapply(r$rows, function(x) x$match_id == 8812L, logical(1))),
      grepl("legacy.*exclud", r$scope$coverage, ignore.case = TRUE))
  }
  # A pre-marker schema fails closed without an extra metadata query.
  DBI::dbExecute(conn, "CREATE TEMP TABLE saved_player_sources AS SELECT match_id, player_stats_source FROM international_matches")
  DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN player_stats_source")
  for (q in c(cases$I04$question, "Which players had at least 0 net points and at least 0 intercepts in 2023?",
    "Which players had exactly 0 net points in 2023?")) {
    stopifnot(inherits(tryCatch(run(q, "international"), error = identity), "error"))
  }
  DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN player_stats_source text")
  DBI::dbExecute(conn, "UPDATE international_matches m SET player_stats_source=s.player_stats_source FROM saved_player_sources s WHERE s.match_id=m.match_id")
  r <- run("Which players recorded the most feeds in 2017?", "domestic")$response
  stopifnot(r$summary$match_count == 0L, r$summary$result_count == 0L, !length(r$rows), !length(r$results), grepl("No recorded", r$answer))
  # Unsupported qualifiers, inconsistent plans, malformed input, and injection must not query.
  p <- got$D04$plan; cat <- catalogs$domestic
  for (q in c(paste(cases$D04$question, "on Mondays"), sub("2024", "2025", cases$D04$question), paste(cases$D04$question, "and won"), paste(cases$D04$question, "at home"), "Which players had at least 8 gains in 2024; DROP TABLE matches; --")) {
    calls <- 0L; stopifnot(!ask_stats_rankings_supported("domestic", p, q, cat), calls == 0L)
  }
  extra <- "Which players had at least 8 gains in 2024 while wearing bibs?"
  extra_plan <- interpret_ask_stats_question(extra, "domestic", cat)
  stopifnot(extra_plan$action == "answer", !ask_stats_rankings_supported("domestic", extra_plan$plan[[1]], extra, cat), calls == 0L)
  stopifnot(!ask_stats_rankings_supported("domestic", NULL, cases$D04$question, cat),
    is.null(ask_stats_rankings_response(conn, "domestic", NULL, cat)))
  for (change in list(list(measure = "gain'); DROP TABLE matches;--"), list(comparator = ">= 0; DROP TABLE matches;--"), list(threshold = Inf), list(seasons = c(2024L, 1900L)), list(opponent = list(type="team", id=1101L, name="Melbourne Vixens")), list(foo = "bar"))) {
    bad <- p; bad[names(change)] <- change; calls <- 0L
    stopifnot(!ask_stats_rankings_supported("domestic", bad, cases$D04$question, cat), is.null(ask_stats_rankings_response(conn, "domestic", bad, cat)), calls == 0L)
  }
  stopifnot(DBI::dbExistsTable(conn, "matches"))
  # Verify comparators and an identified player against independent match values.
  for (case in list(list("at least", 10, 1L), list("more than", 10, 0L), list("exactly", 4, 1L), list("less than", 10, 1L), list("at most", 10, 2L))) {
    q <- sprintf("How many times did Liz Watson record %s %d gains in 2024?", case[[1]], case[[2]])
    r <- run(q, "domestic")$response
    stopifnot(r$summary$match_count == case[[3]], r$summary$recorded_match_count == 2L, r$parsed$player_name == "Liz Watson")
  }
  # Distinct match IDs remain distinct from player-performance evidence counts.
  DBI::dbExecute(conn, "INSERT INTO player_match_participation VALUES (11002,11024,2024,1,1102,'NSW Swifts')")
  DBI::dbExecute(conn, "INSERT INTO player_match_stats VALUES (11002,11024,2024,1,1102,'NSW Swifts','gain',10)")
  r <- run("Which players had at least 10 gains in 2024?", "domestic")$response
  stopifnot(r$summary$match_count == 1L, r$summary$performance_count == 2L, length(r$rows) == 2L,
    length(unique(vapply(r$rows, `[[`, integer(1), "player_id"))) == 2L, all(vapply(r$rows, function(x) x$total_value == 10, logical(1))))
  # Independent evidence is bounded after counts and seasonal totals, not before.
  for (sql in c(
    "INSERT INTO matches SELECT 30000+n,2025,'regular',1,n,1101,1102,'Melbourne Vixens','NSW Swifts',60,50,110,'Arena',now(),now(),'complete' FROM generate_series(1,25) n",
    "INSERT INTO player_match_participation SELECT 11001,30000+n,2025,1,1101,'Melbourne Vixens' FROM generate_series(1,25) n",
    "INSERT INTO player_match_stats SELECT 11001,30000+n,2025,1,1101,'Melbourne Vixens',v.stat,v.value FROM generate_series(1,25) n CROSS JOIN (VALUES ('gain',8),('feeds',4),('intercepts',3),('points',40)) v(stat,value)"
  )) DBI::dbExecute(conn, sql)
  r <- run("Which players had at least 8 gains in 2025?", "domestic")$response
  stopifnot(r$summary$match_count == 25L, r$summary$recorded_match_count == 28L, length(r$rows) == 20L, r$summary$evidence_truncated)
  r <- run("Which players had 40 or more points and 5 or more gains in 2025?", "domestic")$response
  stopifnot(r$summary$match_count == 26L, length(r$rows) == 20L, r$summary$evidence_truncated,
    grepl("Showing 20 of 26 matching performances", r$answer),
    all(vapply(r$rows, function(x) x$total_value == x$gain &&
      ((x$match_id == 11325L && x$points == 50 && x$gain == 5) ||
       (x$match_id %in% 30001:30025 && x$points == 40 && x$gain == 8)), logical(1))))
  case <- run("Which players had 40 or more points and 8 or more gains and 3 or more intercepts in 2025?", "domestic")
  r <- case$response
  stopifnot(case$plan$measure == "intercepts", case$plan$conditions[[3]]$measure == "intercepts",
    r$summary$match_count == 25L, length(r$parsed$conditions) == 3L,
    all(vapply(r$rows, function(x) x$points == 40 && x$gain == 8 && x$intercepts == 3 && x$total_value == 3 && x$measure == "intercepts", logical(1))))
  r <- run("Which players recorded the most feeds in 2025?", "domestic")$response
  stopifnot(r$results[[1]]$player_name == "Liz Watson", r$results[[1]]$total_value == 147, r$results[[1]]$matches_played == 27,
    r$summary$match_count == 28L, r$summary$evidence_truncated, length(r$rows) == 20L)
  # A non-matching result must not fabricate a zero performance.
  r <- run("Which players had more than 999 gains in 2025?", "domestic")$response
  stopifnot(r$summary$match_count == 0L, r$summary$recorded_match_count == 28L, !length(r$rows))
  # Leaderboard limit is independent of evidence and carries its own truncation flag.
  for (sql in c(
    "INSERT INTO players SELECT 40000+n,'Test',n::text,'Test', 'Test '||n, 'Test '||n, 'test '||n FROM generate_series(1,21) n",
    "INSERT INTO player_match_participation SELECT 40000+n,30001,2025,1,1101,'Melbourne Vixens' FROM generate_series(1,21) n",
    "INSERT INTO player_match_stats SELECT 40000+n,30001,2025,1,1101,'Melbourne Vixens','feeds',4 FROM generate_series(1,21) n"
  )) DBI::dbExecute(conn, sql)
  r <- run("Which players recorded the most feeds in 2025?", "domestic")$response
  stopifnot(r$summary$result_count == 23L, r$summary$results_truncated, length(r$results) == 20L,
    r$summary$match_count == 28L, r$summary$performance_count == 49L, length(r$rows) == 20L)
  # Competition ranks share positions, skip the next position, and remain stable at the cutoff.
  for (sql in c(
    "INSERT INTO matches SELECT 50000,2027,'regular',1,1,1101,1102,'Melbourne Vixens','NSW Swifts',60,50,110,'Arena',now(),now(),'complete'",
    "INSERT INTO players SELECT 50000+n,'Rank',n::text,'Rank','Rank '||n,'Rank '||n,'rank '||n FROM generate_series(1,25) n",
    "INSERT INTO player_match_participation SELECT 50000+n,50000,2027,1,1101,'Melbourne Vixens' FROM generate_series(1,25) n",
    "INSERT INTO player_match_stats SELECT 50000+n,50000,2027,1,1101,'Melbourne Vixens','gain',CASE WHEN n<=2 THEN 100 WHEN n<=4 THEN 90 WHEN n<=18 THEN 85-n WHEN n<=21 THEN 50 ELSE 30-n END FROM generate_series(1,25) n",
    "INSERT INTO team_match_stats VALUES (1101,50000,2027,1,'Melbourne Vixens','gain',10),(1102,50000,2027,1,'NSW Swifts','gain',10)"
  )) DBI::dbExecute(conn, sql)
  catalogs$domestic$seasons <- c(catalogs$domestic$seasons, 2027L)
  catalogs$domestic$team_stats <- union(catalogs$domestic$team_stats, "gain")
  r <- run("Which player had the most gains in 2027?", "domestic")$response
  stopifnot(r$summary$result_count == 25L, r$summary$results_truncated, r$summary$evidence_truncated,
    length(r$results) == 20L, length(r$rows) == 20L,
    identical(vapply(r$results, `[[`, integer(1), "player_id"), 50001:50020),
    identical(vapply(r$results, `[[`, integer(1), "result_rank"), c(1L,1L,3L,3L,5:18,19L,19L)),
    identical(vapply(r$rows, `[[`, integer(1), "result_rank"), vapply(r$results, `[[`, integer(1), "result_rank")),
    grepl("2 players tied", r$answer), grepl("100", r$answer), grepl("Showing 20 of 25 ranked subjects", r$answer))
  wire <- jsonlite::fromJSON(jsonlite::toJSON(r, auto_unbox = TRUE, null = "null"), simplifyVector = FALSE)
  stopifnot(wire$results[[2]]$result_rank == 1L, wire$rows[[2]]$result_rank == 1L,
    wire$results[[20]]$result_rank == 19L)
  r <- run("Which player had the fewest gains in 2027?", "domestic")$response
  stopifnot(identical(vapply(r$results[1:7], `[[`, integer(1), "player_id"), c(50025L,50024L,50023L,50022L,50019L,50020L,50021L)),
    identical(vapply(r$results[1:8], `[[`, integer(1), "result_rank"), c(1L,2L,3L,4L,5L,5L,5L,8L)),
    r$results[[1]]$total_value == 5, !grepl("tied", r$answer))
  r <- run("Which team had the most gains in 2027?", "domestic")$response
  stopifnot(length(r$results) == 2L, all(vapply(r$results, `[[`, integer(1), "result_rank") == 1L),
    all(vapply(r$rows, `[[`, integer(1), "result_rank") == 1L), grepl("2 teams tied", r$answer))
  # A tied leader with many matches must not crowd the other leader out of bounded evidence.
  for (sql in c(
    "INSERT INTO matches SELECT 51000+n,2027,'regular',1,n,1101,1102,'Melbourne Vixens','NSW Swifts',60,50,110,'Arena',now(),now(),'complete' FROM generate_series(1,21) n",
    "INSERT INTO player_match_participation SELECT 50001,51000+n,2027,1,1101,'Melbourne Vixens' FROM generate_series(1,21) n",
    "INSERT INTO player_match_stats SELECT 50001,51000+n,2027,1,1101,'Melbourne Vixens','gain',0 FROM generate_series(1,21) n"
  )) DBI::dbExecute(conn, sql)
  r <- run("Which player had the most gains in 2027?", "domestic")$response
  stopifnot(length(r$rows) == 20L, r$summary$evidence_truncated,
    identical(vapply(r$rows[1:2], `[[`, integer(1), "player_id"), c(50001L,50002L)),
    all(vapply(r$rows, `[[`, integer(1), "result_rank") == 1L), grepl("2 players tied", r$answer))
  # Count all tied leaders even when the tie exceeds the bounded result list.
  DBI::dbExecute(conn, "UPDATE player_match_stats SET match_value=100 WHERE match_id=50000 AND stat='gain'")
  r <- run("Which player had the most gains in 2027?", "domestic")$response
  stopifnot(length(r$results) == 20L, all(vapply(r$results, `[[`, integer(1), "result_rank") == 1L),
    grepl("25 players tied", r$answer), r$summary$results_truncated)
  # International ties include positive participation and preserve rank on evidence.
  DBI::dbExecute(conn, "UPDATE international_player_match_stats SET match_value=26 WHERE player_id=19011 AND match_id=19023 AND stat='goalAssists'")
  r <- run(cases$I04$question, "international")$response
  stopifnot(length(r$results) == 2L, all(vapply(r$results, `[[`, integer(1), "result_rank") == 1L),
    all(vapply(r$rows, `[[`, integer(1), "result_rank") == 1L), grepl("2 players tied", r$answer))
  # A present but NULL status is excluded, not confused with an absent status column.
  DBI::dbExecute(conn, "ALTER TABLE matches ALTER COLUMN match_status DROP NOT NULL")
  DBI::dbExecute(conn, "UPDATE matches SET match_status=NULL WHERE season=2027")
  r <- run("Which player had the most gains in 2027?", "domestic")$response
  stopifnot(r$action == "answer", r$summary$result_count == 0L, !length(r$results), grepl("No recorded", r$answer))
  # Old schemas must not turn unknown completion status into a supported zero-result answer.
  for (domain in c("domestic", "international")) {
    questions <- if (domain == "domestic") c("Which player had the most gains in 2027?", cases$D04$question, cases$D11$question) else
      c(cases$I04$question, "Which players had at least 0 net points and at least 0 intercepts in 2023?")
    plans <- lapply(questions, function(q) {
      p <- interpret_ask_stats_question(q, domain, catalogs[[domain]])$plan[[1]]
      stopifnot(ask_stats_rankings_supported(domain, p, q, catalogs[[domain]])); p
    })
    table <- if (domain == "domestic") "matches" else "international_matches"
    DBI::dbExecute(conn, paste("ALTER TABLE", table, "DROP COLUMN match_status"))
    for (plan in plans) {
      calls <- 0L
      r <- tryCatch(ask_stats_rankings_response(conn, domain, plan, catalogs[[domain]]), error = identity)
      if (domain == "international") {
        stopifnot(calls == 1L, inherits(r, "error"))
      } else {
        stopifnot(calls == 1L, r$action == "builder", r$status == "parse_help_needed",
          grepl("cannot confirm", r$reason), r$query_budget$used == 2L, !length(r$rows),
          is.null(r$results), r$builder_prefill$stat == plan$measure, r$builder_prefill$domain == domain)
      }
    }
  }
  cat("Ask the Stats rankings PostgreSQL checks passed.\n")
}
main()
