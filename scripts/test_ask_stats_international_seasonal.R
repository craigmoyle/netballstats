#!/usr/bin/env Rscript

# Run with RENV_CONFIG_AUTOLOADER_ENABLED=FALSE and a temporary R library if needed.
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_runtime.R")
source("scripts/fixtures/ask-stats-unit-query-seam.R")
source("R/ask_stats_international_seasonal.R")
source("R/ask_stats_builder.R")

definitions <- parse("api/plumber.R")
for (name in c("json_scalar", "record_to_scalars", "rows_to_records")) {
  definition <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
  stopifnot(length(definition) == 1L)
  eval(definition[[1]], .GlobalEnv)
}

main <- function() {
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(conn, basename(tempfile("ask_international_seasonal_")))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", schema))
  on.exit(DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(conn, paste("SET search_path TO", schema))
  for (path in c("scripts/ci_postgres_fixture.sql", "scripts/fixtures/ask-stats-v1-postgres.sql")) {
    sql <- paste(readLines(path, warn = FALSE), collapse = "\n")
    if (identical(Sys.getenv("ASK_STATS_TEST_SKIP_FIXTURE_AUDIT"), "1")) {
      # Some local servers cannot load plpgsql after a PostgreSQL upgrade.
      sql <- sub("(?s)DO \\$\\$.*?\\$\\$;", "", sql, perl = TRUE)
    }
    tryCatch(DBI::dbExecute(conn, sql, immediate = TRUE), error = function(e) {
      DBI::dbExecute(conn, "ROLLBACK")
      stop(e)
    })
  }
  statements <- 0L
  .seasonal_trace <<- function() { statements <<- statements + 1L }
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"), tracer = quote(.seasonal_trace()), print = FALSE)
  on.exit({ untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI")); rm(.seasonal_trace, envir = .GlobalEnv) }, add = TRUE)
  catalog <- load_ask_stats_catalog(conn, "international")
  plan_for <- function(question) {
    result <- interpret_ask_stats_question(question, "international", catalog)
    stopifnot(identical(result$action, "answer"), length(result$plan) == 1L)
    result$plan[[1]]
  }
  trend_question <- "Show Australia's intercepts by season from 2021 through 2025."
  compare_question <- "Compare Australia's and England's match scores in the 2023 World Cup."
  trend <- plan_for(trend_question)
  comparison <- plan_for(compare_question)
  run <- function(plan, question) {
    statements <<- 0L
    stopifnot(isTRUE(ask_stats_international_seasonal_supported(plan, question, catalog)), statements == 0L)
    response <- ask_stats_international_seasonal_response(conn, plan, catalog)
    stopifnot(statements == 1L, response$action == "answer", response$query_budget$used == 2L)
    jsonlite::fromJSON(jsonlite::toJSON(response, auto_unbox = TRUE, null = "null"), simplifyVector = FALSE)
  }
  # Simulate a pre-migration archive, regardless of the shared fixture's schema.
  DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN IF EXISTS stats_source")
  old <- run(trend, trend_question)
  stopifnot(old$summary$match_count == 0L, length(old$rows) == 0L,
    length(old$seasonal_results) == 0L, grepl("0 of 1 completed", old$answer),
    grepl("lack trusted", old$answer))
  old_scores <- run(comparison, compare_question)
  stopifnot(old_scores$summary$match_count == 15L)
  DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN stats_source text")
  DBI::dbExecute(conn, "UPDATE international_matches SET stats_source = 'teamStats' WHERE match_id BETWEEN 19021 AND 19025")
  DBI::dbExecute(conn, "UPDATE international_matches SET stats_source = 'playerStats' WHERE match_id = 8801")
  DBI::dbExecute(conn, "INSERT INTO international_team_match_stats (squad_id,match_id,season,squad_name,stat,match_value) VALUES (901,8801,2022,'Australian Diamonds','intercepts',999), (901,8803,2024,'Australian Diamonds','intercepts',999)")
  a <- run(trend, trend_question)
  stopifnot(grepl("1 of 2 completed", a$answer), grepl("1 lack trusted", a$answer),
    !any(vapply(a$rows, function(r) r$total_value == 999, logical(1))),
    identical(unlist(a$scope$seasons), 2021:2025), a$parsed$team_name == "Australian Diamonds",
    a$parsed$stat == "intercepts", a$summary$match_count == 5L, a$summary$evidence_count == 5L,
    identical(vapply(a$seasonal_results, `[[`, numeric(1), "total_value"), 12:16 * 1.0),
    all(vapply(a$seasonal_results, `[[`, integer(1), "matches_played") == 1L),
    any(vapply(a$rows, function(r) r$match_id == 19021L && r$total_value == 12 && r$squad_name == "Australian Diamonds", logical(1))),
    grepl("catalog", a$scope$coverage, ignore.case = TRUE), grepl("recorded", a$answer, ignore.case = TRUE))
  b <- run(comparison, compare_question)
  totals <- b$seasonal_results
  stopifnot(identical(unlist(b$scope$seasons), 2023L), b$scope$competition == "Netball World Cup",
    b$parsed$subject_type == "team", b$parsed$stat == "points", grepl("England", b$parsed$subject_label),
    b$summary$match_count == 15L, length(b$rows) == 15L,
    totals[[1]]$entity_id == 901L, totals[[1]]$total_value == 385, totals[[1]]$matches_played == 8L,
    totals[[1]]$average_per_match == 385 / 8, totals[[2]]$entity_id == 903L,
    totals[[2]]$total_value == 299, totals[[2]]$matches_played == 7L,
    any(vapply(b$rows, function(r) r$match_id == 19023L && r$total_value == 75, logical(1))),
    any(vapply(b$rows, function(r) r$match_id == 8802L && r$squad_name == "England" && r$total_value == 65, logical(1))))

  trend_draft <- list(shape = "trend", entity = list(type = "team", name = "Diamonds"), measure = "intercepts",
    seasons = list(2025L, 2021L, 2023L), grain = "season")
  typed_trend <- compile_ask_stats_builder(trend_draft, "international", catalog)$plan
  stopifnot(ask_stats_international_typed_trend_supported(typed_trend, catalog))
  statements <- 0L
  typed_answer <- ask_stats_international_seasonal_response(conn, typed_trend, catalog)
  stopifnot(statements == 1L, typed_answer$summary$match_count == 3L,
    identical(unlist(typed_answer$scope$seasons), c(2021L, 2023L, 2025L)),
    all(vapply(typed_answer$rows, function(r) r$total_value != 999, logical(1))))
  for (change in list(list(extra = TRUE), list(ranking = "highest"), list(entities = list(typed_trend$entity)),
      list(measure = "gain"), list(grain = "match"), list(competition = "Netball World Cup"),
      list(opponent = typed_trend$entity), list(seasons = c(2021L, 2099L)), list(seasons = c(2023L, 2021L)),
      list(seasons = c(2021L, 2021L)), list(seasons = numeric()), list(season_window = list(kind = "latest_available", count = 1L)),
      list(conditions = list(list(measure = "gain"))), list(entity = list(type = "team", id = 903L, name = "Australian Diamonds")))) {
    candidate <- typed_trend; candidate[names(change)] <- change; statements <- 0L
    stopifnot(!ask_stats_international_typed_trend_supported(candidate, catalog), statements == 0L)
  }
  ambiguous_trend <- catalog; ambiguous_trend$teams$aliases[[2]] <- c(ambiguous_trend$teams$aliases[[2]], typed_trend$entity$name)
  stopifnot(!ask_stats_international_typed_trend_supported(typed_trend, ambiguous_trend))

  draft <- list(shape = "comparison", entities = list(list(type = "team", name = "Diamonds"),
    list(type = "team", name = "England")), measure = "team_match_score", seasons = list(2023L),
    grain = "season", aggregation = "total", competition = "Netball World Cup")
  for (aggregation in c("total", "average")) {
    draft$aggregation <- aggregation
    typed <- compile_ask_stats_builder(draft, "international", catalog)$plan
    statements <- 0L
    stopifnot(ask_stats_international_typed_comparison_supported(typed, catalog), statements == 0L)
    answer <- ask_stats_international_seasonal_response(conn, typed, catalog)
    stopifnot(statements == 1L, answer$parsed$stat == "points", answer$summary$match_count == 15L,
      answer$seasonal_results[[1]]$total_value == 385, answer$seasonal_results[[2]]$total_value == 299,
      answer$seasonal_results[[1]]$average_per_match == 385 / 8,
      answer$scope$competition == "Netball World Cup")
  }
  for (change in list(list(extra = TRUE), list(group_type = "teams"), list(ranking = "highest"),
      list(conditions = list(list(measure = "goals"))), list(opponent = typed$entities[[2]]),
      list(measure = "goals"), list(seasons = c(2022L, 2023L)), list(seasons = 2099L),
      list(competition = "netball world cup"), list(aggregation = "sum"), list(grain = "match"),
      list(entity = typed$entities[[2]]), list(entities = list(typed$entities[[1]], typed$entities[[1]])))) {
    candidate <- typed; candidate[names(change)] <- change
    statements <- 0L
    stopifnot(!ask_stats_international_typed_comparison_supported(candidate, catalog), statements == 0L)
  }
  candidate <- typed; candidate$entities[[1]]$id <- 903L
  stopifnot(!ask_stats_international_typed_comparison_supported(candidate, catalog))
  candidate <- typed; candidate$entities[[1]]$extra <- TRUE; candidate$entity <- candidate$entities[[1]]
  stopifnot(!ask_stats_international_typed_comparison_supported(candidate, catalog))
  ambiguous_typed <- catalog; ambiguous_typed$teams$aliases[[2]] <- c(ambiguous_typed$teams$aliases[[2]], typed$entities[[1]]$name)
  stopifnot(!ask_stats_international_typed_comparison_supported(typed, ambiguous_typed))
  draft$seasons <- list(2022L)
  typed_empty <- compile_ask_stats_builder(draft, "international", catalog)$plan
  stopifnot(ask_stats_international_typed_comparison_supported(typed_empty, catalog))
  statements <- 0L
  answer <- ask_stats_international_seasonal_response(conn, typed_empty, catalog)
  stopifnot(statements == 1L, answer$summary$match_count == 0L, length(answer$rows) == 0L,
    length(answer$seasonal_results) == 0L, grepl("no recorded data", answer$answer))

  # Wording and every plan field must be checked before querying, not only after execution.
  for (q in c("Show Australia's intercepts by season from 2021 through 2025 in finals.",
      "Show Australia's intercepts by season from 2021 through 2024.",
      "Show Australia's intercepts by season from 2021 through 2025 against England.",
      "Show Australia's intercepts and gains by season from 2021 through 2025.",
      "Show Australia's intercepts by season from 2021 through 2025+.",
      "Show England's intercepts by season from 2021 through 2025.",
      "Show Australia's average intercepts by season from 2021 through 2025.")) {
    statements <- 0L
    stopifnot(!ask_stats_international_seasonal_supported(trend, q, catalog), statements == 0L)
  }
  for (q in c("Compare Australia's and England's match scores in the 2023 World Cup final.",
      "Compare Australia's and England's match scores in the 2022 World Cup.",
      "Compare Australia's and England's match scores in the 2023 Constellation Cup.",
      "Compare Australia's and New Zealand's match scores in the 2023 World Cup.",
      "Compare Australia's and England's highest match scores in the 2023 World Cup.",
      "Compare Australia's and England's match scores in the 2023 World Cup excluding losses.")) {
    stopifnot(!ask_stats_international_seasonal_supported(comparison, q, catalog))
  }
  for (change in list(list(seasons = c(2021L, 2025L)), list(seasons = c(2021L, NA_integer_)),
      list(season_window = list(kind = "latest_available", count = 5L)), list(competition = "Constellation Cup"),
      list(opponent = list(type = "team", id = 903L, name = "England")), list(threshold = 1),
      list(conditions = list(list(measure = "gain"))), list(grain = "match"), list(ranking = "lowest"),
      list(extra = TRUE), list(entity = list(type = "team", id = 903L, name = "Australian Diamonds")))) {
    candidate <- trend; candidate[names(change)] <- change
    statements <- 0L
    stopifnot(!ask_stats_international_seasonal_supported(candidate, trend_question, catalog), statements == 0L)
  }
  candidate <- comparison; candidate$entities[[2]] <- candidate$entities[[1]]
  stopifnot(!ask_stats_international_seasonal_supported(candidate, compare_question, catalog))
  candidate <- comparison; candidate$entity <- candidate$entities[[2]]
  stopifnot(!ask_stats_international_seasonal_supported(candidate, compare_question, catalog))
  ambiguous <- catalog; ambiguous$teams$aliases[[2]] <- c(ambiguous$teams$aliases[[2]], "Australia")
  stopifnot(!ask_stats_international_seasonal_supported(trend, trend_question, ambiguous))
  ambiguous <- catalog; ambiguous$players$aliases[[1]] <- c(ambiguous$players$aliases[[1]], "Australia")
  stopifnot(!ask_stats_international_seasonal_supported(trend, trend_question, ambiguous))
  stopifnot(ask_stats_international_seasonal_supported(trend, "Show Diamonds intercepts by season from 2021 to 2025?", catalog),
    ask_stats_international_seasonal_supported(comparison, "Compare Diamonds and England match scores in the 2023 Netball World Cup.", catalog))
  empty_comparison <- comparison; empty_comparison$seasons <- 2022L
  empty <- run(empty_comparison, "Compare Australia and England match scores in the 2022 World Cup.")
  stopifnot(empty$summary$match_count == 0L, length(empty$rows) == 0L,
    length(empty$seasonal_results) == 0L, empty$scope$competition == "Netball World Cup",
    grepl("no recorded data", empty$answer), identical(unlist(empty$scope$seasons), 2022L))

  # Extra score records: unfinished, null scores and other competitions must be excluded.
  DBI::dbExecute(conn, "INSERT INTO international_matches (match_id,season,round_number,game_number,competition_name,match_type,match_status,home_squad_id,home_squad_name,away_squad_id,away_squad_name,home_score,away_score,local_start_time,utc_start_time) SELECT 20000+n, 2023, 1, n, 'Netball World Cup', 'international', 'complete', 901, 'Australian Diamonds', 903, 'England', 10, 20, '2023-08-01', '2023-08-01' FROM generate_series(1,25) n")
  DBI::dbExecute(conn, "INSERT INTO international_matches (match_id,season,round_number,game_number,competition_name,match_type,match_status,home_squad_id,home_squad_name,away_squad_id,away_squad_name,home_score,away_score,local_start_time,utc_start_time) VALUES (21000,2023,1,1,'Netball World Cup','international','scheduled',901,'Australian Diamonds',903,'England',999,999,'2023-08-01','2023-08-01'), (21001,2023,1,1,'Netball World Cup','international','complete',901,'Australian Diamonds',903,'England',999,NULL,'2023-08-01','2023-08-01'), (21002,2023,1,1,'Other Cup','international','complete',901,'Australian Diamonds',903,'England',999,999,'2023-08-01','2023-08-01')")
  b <- run(comparison, compare_question)
  stopifnot(b$summary$match_count == 65L, length(b$rows) == 20L, b$summary$evidence_truncated,
    setequal(vapply(b$rows, `[[`, integer(1), "squad_id"), c(901L, 903L)),
    b$seasonal_results[[1]]$total_value == 635, b$seasonal_results[[2]]$total_value == 799,
    !any(vapply(b$rows, function(r) r$match_id %in% 21000:21002, logical(1))))
  # Team stats: missing values are not zero; wrong season, team and incomplete fixtures do not count.
  DBI::dbExecute(conn, "UPDATE international_team_match_stats SET match_value = NULL WHERE match_id = 8801 AND squad_id = 901")
  DBI::dbExecute(conn, "INSERT INTO international_team_match_stats (squad_id,match_id,season,squad_name,stat,match_value) VALUES (901,21000,2023,'Australian Diamonds','intercepts',999), (901,8802,2022,'Australian Diamonds','intercepts',999), (903,19025,2025,'England','intercepts',999)")
  DBI::dbExecute(conn, "UPDATE international_matches SET stats_source = 'teamStats' WHERE match_id IN (8802,21000)")
  DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE match_id = 19022 AND squad_id = 901")
  a <- run(trend, trend_question)
  stopifnot(a$summary$match_count == 4L, length(a$seasonal_results) == 4L,
    grepl("2022: no recorded data", a$answer), grepl("0 of 2 completed matches have trusted recorded data \\(1 lack trusted teamStats provenance; 1 have trusted provenance but no recorded stat\\)", a$answer),
    !any(vapply(a$rows, function(r) r$total_value == 999, logical(1))))
  # A stale/sparse catalog must never widen the validated plan to include 2022 data.
  DBI::dbExecute(conn, "INSERT INTO international_team_match_stats (squad_id,match_id,season,squad_name,stat,match_value) VALUES (901,19022,2022,'Australian Diamonds','intercepts',999)")
  sparse_catalog <- catalog; sparse_catalog$seasons <- setdiff(catalog$seasons, 2022L)
  sparse_plan <- trend; sparse_plan$seasons <- setdiff(trend$seasons, 2022L)
  statements <- 0L
  stopifnot(ask_stats_international_seasonal_supported(sparse_plan, trend_question, sparse_catalog), statements == 0L)
  sparse <- ask_stats_international_seasonal_response(conn, sparse_plan, sparse_catalog)
  stopifnot(statements == 1L, identical(unlist(sparse$scope$seasons), sparse_plan$seasons),
    identical(unlist(sparse$parsed$seasons), sparse_plan$seasons), !grepl("2022", sparse$answer),
    !any(vapply(sparse$rows, function(r) r$season == 2022 || r$total_value == 999, logical(1))))
  route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
  stopifnot(length(route) == 1L)
  ask <- eval(route[[1]])
  get_db_conn <<- function() conn
  handle_request_error <<- function(error, res) stop(error)
  original_catalog <- load_ask_stats_catalog
  load_ask_stats_catalog <<- function(conn, domain, context) {
    current <- original_catalog(conn, domain, context)
    current$seasons <- setdiff(current$seasons, 2022L)
    current
  }
  statements <- 0L
  wire <- ask(list(postBody = jsonlite::toJSON(list(domain = "international", question = trend_question), auto_unbox = TRUE)), new.env())
  load_ask_stats_catalog <<- original_catalog
  stopifnot(wire$action == "answer", statements == 2L, wire$query_budget$used == 2L,
    identical(unlist(wire$plan[[1]]$seasons), sparse_plan$seasons),
    identical(unlist(wire$scope$seasons), unlist(wire$plan[[1]]$seasons)),
    !any(vapply(wire$rows, function(r) r$season == 2022 || r$total_value == 999, logical(1))))
  DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE match_id=19022 AND squad_id=901")
  # The cap must not remove evidence for sparsely represented seasons.
  DBI::dbExecute(conn, "INSERT INTO international_matches (match_id,season,round_number,game_number,competition_name,match_type,match_status,home_squad_id,home_squad_name,away_squad_id,away_squad_name,home_score,away_score,local_start_time,utc_start_time,stats_source) SELECT 30000+y*100+n, y, 1, n, 'Test', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', NULL, NULL, make_timestamptz(y,1,1,0,0,0,'UTC'), make_timestamptz(y,1,1,0,0,0,'UTC'), 'teamStats' FROM generate_series(2021,2025) y CROSS JOIN generate_series(1,25) n")
  DBI::dbExecute(conn, "INSERT INTO international_team_match_stats (squad_id,match_id,season,squad_name,stat,match_value) SELECT 901, 30000+y*100+n, y, 'Australian Diamonds', 'intercepts', 0 FROM generate_series(2021,2025) y CROSS JOIN generate_series(1,25) n")
  a <- run(trend, trend_question)
  stopifnot(a$summary$match_count == 129L, length(a$rows) == 20L, a$summary$evidence_truncated,
    setequal(vapply(a$rows, `[[`, integer(1), "season"), 2021:2025),
    any(vapply(a$rows, function(r) r$total_value == 0, logical(1))),
    a$seasonal_results[[2]]$matches_played == 25L, a$seasonal_results[[2]]$total_value == 0)
  DBI::dbExecute(conn, "UPDATE international_team_match_stats SET match_value = NULL WHERE match_id = 19021 AND squad_id = 901")
  a <- run(trend, trend_question)
  stopifnot(a$summary$match_count == 128L, grepl("25 of 26 completed matches have trusted recorded data", a$answer),
    grepl("1 have trusted provenance but no recorded stat", a$answer))
  DBI::dbExecute(conn, "DELETE FROM international_team_match_stats")
  a <- run(trend, trend_question)
  stopifnot(a$summary$match_count == 0L, length(a$rows) == 0L, length(a$seasonal_results) == 0L,
    grepl("no recorded data", a$answer), grepl("missing data is not zero", a$answer, ignore.case = TRUE))
  cat("International seasonal PostgreSQL checks passed.\n")
}
main()
