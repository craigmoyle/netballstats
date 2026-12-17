#!/usr/bin/env Rscript

# Uses an isolated PostgreSQL schema and the same DBI interpolation as the API.
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_builder.R")
source("R/ask_stats_runtime.R")
source("scripts/fixtures/ask-stats-unit-query-seam.R")
source("R/ask_stats_rankings.R")
source("R/ask_stats_international_seasonal.R")

main <- function() {
  test_conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(test_conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(test_conn, basename(tempfile("ask_runtime_test_")))
  DBI::dbExecute(test_conn, paste("CREATE SCHEMA", schema))
  on.exit(DBI::dbExecute(test_conn, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(test_conn, paste("SET search_path TO", schema))
  fixture <- function(sql) for (statement in sql) DBI::dbExecute(test_conn, statement)

  # Independent match-level fixture: points are materialized by the database build.
  fixture(c(
    "CREATE TABLE ask_stats_versions (domain text PRIMARY KEY, token text NOT NULL);",
    "INSERT INTO ask_stats_versions VALUES ('domestic', repeat('a',64)), ('international', repeat('b',64));",
    "CREATE TABLE players (player_id integer, canonical_name text, player_name text, short_display_name text);",
    "CREATE TABLE player_aliases (player_id integer, alias_name text, alias_search_name text);",
    "CREATE TABLE teams (squad_id integer, squad_name text, squad_code text, squad_nickname text);",
    "CREATE TABLE matches (match_id integer, season integer, competition_phase text, round_number integer, game_number integer, home_squad_id integer, away_squad_id integer, home_squad_name text, away_squad_name text, home_score integer, away_score integer, venue_id integer, venue_name text, local_start_time timestamptz, utc_start_time timestamptz, match_status text DEFAULT 'complete');",
    "CREATE TABLE player_match_stats (player_id integer, match_id integer, season integer, round_number integer, squad_id integer, squad_name text, stat text, match_value numeric);",
    "CREATE TABLE player_match_participation (player_id integer, match_id integer, season integer, round_number integer, squad_id integer, squad_name text);",
    "CREATE TABLE team_match_stats (squad_id integer, match_id integer, season integer, round_number integer, squad_name text, stat text, match_value numeric);",
    "CREATE TABLE international_players (LIKE players);",
    "CREATE TABLE international_teams (LIKE teams);",
    "CREATE TABLE international_matches (match_id integer, season integer, round_number integer, game_number integer, competition_name text, match_type text, match_status text, home_squad_id integer, home_squad_name text, away_squad_id integer, away_squad_name text, home_score integer, away_score integer, local_start_time timestamptz, utc_start_time timestamptz, application_source text DEFAULT 'fixture');",
    "CREATE TABLE public_senior_womens_national_sides (application_source text, squad_id integer, squad_name text, nation text, canonical_id integer, display_name text);",
    "INSERT INTO public_senior_womens_national_sides VALUES ('fixture',901,'Australian Diamonds','Australia',901,'Australian Diamonds'),('fixture',902,'New Zealand','New Zealand',902,'New Zealand'),('fixture',903,'England','England',903,'England');",
    "CREATE TABLE international_player_match_stats (LIKE player_match_stats);",
    "CREATE TABLE international_player_match_participation (player_id integer NOT NULL, match_id integer NOT NULL, squad_id integer NOT NULL, season integer NOT NULL, starting_position_code varchar(5), current_position_code varchar(5), quarters_played integer, minutes_played numeric, created_at timestamp DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY (player_id, match_id));",
    "INSERT INTO players VALUES (1, 'Alex Archer', 'Alex Archer', 'A. Archer'), (2, 'Tahlia Turner', 'Tahlia Turner', 'T. Turner'), (3, 'Taylor James', 'Taylor James', 'T. James'), (4, 'Taylor James', 'Taylor James', 'T. James'), (5, 'Riley Hart', 'Riley Hart', 'R. Hart');",
    "INSERT INTO player_aliases VALUES (1, 'Alex Archer', 'alexarcher'), (1, 'Abby Foster', 'abbyfoster'), (2, 'Foster', 'foster'), (1, 'Jordan Vale', 'jordanvale'), (2, 'Jordan Vale', 'jordanvale'), (1, 'Riley Hart', 'rileyhart'), (1, 'Mia Players', 'miaplayers'), (1, 'Mia Teams', 'miateams'), (1, 'Mia And Lily', 'miaandlily'), (1, 'Mia And Rose', 'miaandrose'), (2, 'Mia And Rose', 'miaandrose'), (999, 'Orphan Alias', 'orphanalias');",
    "INSERT INTO teams VALUES (101, 'Harbour Hawks', 'HAW', 'Hawks'), (202, 'Desert Sparks', 'DSP', 'Sparks');",
    "INSERT INTO matches VALUES (5001, 2025, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 58, 54, 10, 'Arena', '2025-04-05', '2025-04-05'), (5002, 2024, 'regular', 1, 1, 202, 101, 'Desert Sparks', 'Harbour Hawks', 52, 61, 10, 'Arena', '2024-04-06', '2024-04-06');",
    "INSERT INTO player_match_stats VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'intercepts', 9), (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'intercepts', 5), (2, 5001, 2025, 1, 202, 'Desert Sparks', 'intercepts', 5), (2, 5002, 2024, 1, 202, 'Desert Sparks', 'intercepts', 6), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'netPoints', 110), (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'netPoints', 105), (2, 5001, 2025, 1, 202, 'Desert Sparks', 'netPoints', 90), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'points', 31), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'goals', 28), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'goal1', 25), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'goal2', 3), (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'points', 30), (2, 5001, 2025, 1, 202, 'Desert Sparks', 'points', 27), (2, 5002, 2024, 1, 202, 'Desert Sparks', 'points', 26);",
    "INSERT INTO player_match_participation VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks'), (1, 5002, 2024, 1, 101, 'Harbour Hawks'), (2, 5001, 2025, 1, 202, 'Desert Sparks'), (2, 5002, 2024, 1, 202, 'Desert Sparks');",
    "INSERT INTO international_players VALUES (9010, 'Liz Watson', 'Liz Watson', 'L. Watson'), (9012, 'Mia Reserve', 'Mia Reserve', 'M. Reserve'), (9013, 'Nina Unknown', 'Nina Unknown', 'N. Unknown');",
    "INSERT INTO international_teams VALUES (901, 'Australian Diamonds', 'SCH', 'Australian Schoolgirls'), (902, 'New Zealand', 'NZL', 'Silver Ferns'), (903, 'England', 'ENG', 'Vitality Roses');",
    "INSERT INTO international_matches VALUES (8801, 2022, 1, 1, 'Constellation Cup', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 65, 60, '2022-10-12', '2022-10-12'), (8802, 2023, 1, 1, 'Netball World Cup', 'international', 'complete', 901, 'Australian Diamonds', 903, 'England', 70, 65, '2023-08-05', '2023-08-05'), (8803, 2024, 1, 1, 'Constellation Cup', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 72, 69, '2024-10-12', '2024-10-12');",
    "INSERT INTO international_player_match_stats VALUES (9010, 8801, 2022, 1, 901, 'Australian Diamonds', 'netPoints', 99), (9010, 8802, 2023, 1, 901, 'Australian Diamonds', 'netPoints', 101), (9010, 8803, 2024, 1, 901, 'Australian Diamonds', 'netPoints', 110);",
    "INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played) VALUES (9010, 8801, 901, 2022, NULL, 60), (9010, 8802, 901, 2023, 4, NULL), (9010, 8803, 901, 2024, 4, 60);",
    "INSERT INTO international_matches SELECT n, 2023, 2, n, 'Netball World Cup', 'international', 'complete', 901, 'Australian Diamonds', 903, 'England', 40, 39, '2023-08-06', '2023-08-06' FROM generate_series(8810, 8820) n;",
    "INSERT INTO international_player_match_stats SELECT 9010, n, CASE WHEN n = 8820 THEN 2022 ELSE 2023 END, 2, CASE WHEN n = 8819 THEN 999 ELSE 901 END, 'Australian Diamonds', 'netPoints', CASE WHEN n >= 8816 THEN 999 ELSE 0 END FROM generate_series(8810, 8820) n;",
    "INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played) VALUES (9010, 8810, 901, 2023, 0, 0), (9010, 8811, 901, 2023, NULL, NULL), (9010, 8813, 901, 2023, 1, 0), (9010, 8814, 901, 2023, 0, NULL), (9010, 8815, 901, 2023, NULL, 0), (9010, 8816, 901, 2022, 4, 60), (9010, 8817, 903, 2023, 4, 60), (9011, 8818, 901, 2023, 4, 60), (9010, 8819, 999, 2023, 4, 60), (9010, 8820, 901, 2022, 4, 60), (9012, 8810, 901, 2023, 0, 0), (9013, 8811, 901, 2023, NULL, NULL);",
    "INSERT INTO international_player_match_stats VALUES (9012, 8810, 2023, 2, 901, 'Australian Diamonds', 'netPoints', 0), (9013, 8811, 2023, 2, 901, 'Australian Diamonds', 'netPoints', 0);"))
  fixture(c(
    "INSERT INTO matches (match_id, season, competition_phase, round_number, game_number, home_squad_id, away_squad_id, home_squad_name, away_squad_name, home_score, away_score, venue_id, venue_name, local_start_time, utc_start_time) SELECT 6000 + n, 2025, 'regular', 2, n, 101, 202, 'Harbour Hawks', 'Desert Sparks', 60, 50, 10, 'Arena', '2025-05-01', '2025-05-01' FROM generate_series(1, 25) n;",
    "INSERT INTO player_match_stats SELECT 1, 6000 + n, 2025, 2, 101, 'Harbour Hawks', 'intercepts', 1 FROM generate_series(1, 25) n;",
    "INSERT INTO player_match_participation SELECT 1, 6000 + n, 2025, 2, 101, 'Harbour Hawks' FROM generate_series(1, 25) n;",
    "INSERT INTO player_match_stats VALUES (2, 6001, 2025, 2, 202, 'Desert Sparks', 'intercepts', 999), (2, 6002, 2025, 2, 202, 'Desert Sparks', 'intercepts', 888), (2, 6003, 2025, 2, 202, 'Desert Sparks', 'intercepts', 333);",
    "INSERT INTO player_match_participation VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks'), (2, 6001, 2025, 2, 101, 'Harbour Hawks'), (1, 6002, 2025, 2, 202, 'Desert Sparks'), (2, 6003, 2024, 2, 202, 'Desert Sparks');",
    "INSERT INTO team_match_stats VALUES (101, 5002, 2024, 1, 'Harbour Hawks', 'intercepts', 7), (101, 5001, 2025, 1, 'Harbour Hawks', 'intercepts', 9), (101, 5001, 2025, 1, 'Harbour Hawks', 'teamOnly', 1), (101, 5001, 2025, 1, 'Harbour Hawks', 'nullTeamStat', NULL);",
    "INSERT INTO player_match_stats VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'playerOnly', 1), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'nullPlayerStat', NULL);",
    "INSERT INTO player_match_stats VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'gain', 2), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'gain', 3), (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'gain', 0), (2, 5002, 2024, 1, 202, 'Desert Sparks', 'netPoints', NULL);",
    "INSERT INTO matches (match_id, season, competition_phase, round_number, game_number, home_squad_id, away_squad_id, home_squad_name, away_squad_name, home_score, away_score, venue_id, venue_name, local_start_time, utc_start_time) VALUES (6100, 2025, 'regular', 3, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 99, NULL, 10, 'Arena', '2025-05-01', '2025-05-01');",
    "INSERT INTO team_match_stats VALUES (101, 6100, 2025, 3, 'Harbour Hawks', 'intercepts', 999), (202, 5002, 2024, 1, 'Desert Sparks', 'intercepts', 4);",
    "INSERT INTO player_match_stats VALUES (2, 6100, 2025, 3, 202, 'Desert Sparks', 'intercepts', 777);",
    "INSERT INTO player_match_participation VALUES (2, 6100, 2025, 3, 202, 'Desert Sparks');",
    "INSERT INTO matches VALUES (6101, 2025, 'regular', 3, 2, 101, 202, 'Harbour Hawks', 'Desert Sparks', NULL, 99, 10, 'Arena', '2025-05-01', '2025-05-01');",
    "INSERT INTO player_match_stats VALUES (2, 6101, 2025, 3, 202, 'Desert Sparks', 'intercepts', 666), (2, 5002, 2025, 3, 202, 'Desert Sparks', 'intercepts', 555), (2, 5001, 2025, 3, 303, 'Other Team', 'intercepts', 444);",
    "INSERT INTO player_match_participation VALUES (2, 6101, 2025, 3, 202, 'Desert Sparks'), (2, 5002, 2025, 3, 202, 'Desert Sparks'), (2, 5001, 2025, 3, 303, 'Other Team');",
    "UPDATE international_matches SET match_status = 'scheduled' WHERE match_id = 8803;",
    "INSERT INTO matches VALUES (7001, 2026, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', NULL, NULL, 10, 'Arena', '2026-05-01', '2026-05-01');",
    "INSERT INTO player_match_stats VALUES (1, 7001, 2026, 1, 101, 'Harbour Hawks', 'intercepts', 99);",
    "INSERT INTO player_match_participation VALUES (1, 7001, 2026, 1, 101, 'Harbour Hawks');",
    "INSERT INTO team_match_stats VALUES (101, 7001, 2026, 1, 'Harbour Hawks', 'intercepts', 99);",
    "INSERT INTO international_matches VALUES (8804, 2026, 1, 1, 'Constellation Cup', 'international', 'scheduled', 901, 'Australian Diamonds', 902, 'New Zealand', NULL, NULL, '2026-10-12', '2026-10-12');",
    "INSERT INTO international_player_match_stats VALUES (9010, 8804, 2026, 1, 901, 'Australian Diamonds', 'netPoints', 999);",
    "ALTER TABLE international_matches ADD COLUMN player_stats_source text;",
    "UPDATE international_matches SET player_stats_source='playerStats' WHERE match_id <> 8812;",
    "UPDATE international_matches SET player_stats_source='teamStats' WHERE match_id=8814;",
    "UPDATE international_player_match_participation SET minutes_played=1 WHERE player_id=9010 AND match_id=8814;",
    "INSERT INTO international_player_match_participation (player_id,match_id,squad_id,season,quarters_played,minutes_played) VALUES (9010,8812,901,2023,4,60);"))

  fixture(c(
    "INSERT INTO international_teams VALUES (904, 'Schoolgirls', 'SCH', 'Schoolgirls');",
    "INSERT INTO international_players VALUES (9099, 'School Player', 'School Player', 'S. Player');",
    "INSERT INTO international_matches VALUES (8891, 2031, 1, 1, 'School Cup', 'international', 'complete', 901, 'Australian Schoolgirls', 902, 'New Zealand', 999, 1, '2031-01-01', '2031-01-01', 'fixture', 'playerStats');",
    "INSERT INTO international_matches VALUES (8892, 2032, 1, 1, 'School Cup', 'international', 'complete', 901, 'Australian Diamonds', 904, 'Schoolgirls', 999, 1, '2032-01-01', '2032-01-01', 'fixture', 'playerStats');",
    "INSERT INTO international_player_match_participation (player_id,match_id,squad_id,season,quarters_played,minutes_played) VALUES (9099,8891,901,2031,4,60), (9010,8892,901,2032,4,60);",
    "INSERT INTO international_player_match_stats VALUES (9099,8891,2031,1,901,'Australian Schoolgirls','netPoints',9999), (9010,8892,2032,1,901,'Australian Diamonds','schoolOnly',9999);"))
  DBI::dbExecute(test_conn, paste(
    "INSERT INTO international_player_match_stats VALUES",
    "(9010, 8812, 2023, 2, 901, 'Australian Diamonds', 'unverifiedOnly', 999),",
    "(9010, 8802, 2023, 1, 901, 'Australian Diamonds', 'verifiedZero', 0),",
    "(9012, 8810, 2023, 2, 901, 'Australian Diamonds', 'reserveOnly', 999),",
    "(9010, 8802, 2023, 1, 901, 'Australian Diamonds', 'centrePassToGoalPerc', 20)"
  ))
  trusted_catalog <- load_ask_stats_catalog(test_conn, "international")
  australia_aliases <- trusted_catalog$teams$aliases[[which(trusted_catalog$teams$id == 901L)]]
  stopifnot(all(c("Diamonds", "AUS") %in% australia_aliases),
            !any(c("Australian Schoolgirls", "SCH") %in% australia_aliases),
            "verifiedZero" %in% trusted_catalog$player_stats,
            !"unverifiedOnly" %in% trusted_catalog$player_stats,
            !"centrePassToGoalPerc" %in% trusted_catalog$player_stats,
            !"schoolOnly" %in% trusted_catalog$player_stats, !"reserveOnly" %in% trusted_catalog$player_stats,
            !9099L %in% trusted_catalog$players$id, !904L %in% trusted_catalog$teams$id,
            !any(c(2031L, 2032L) %in% trusted_catalog$seasons), !"School Cup" %in% trusted_catalog$competitions)
  school_plan <- list(entity = list(type = "player", id = 9099L, name = "School Player"),
    measure = "netPoints", ranking = "highest", seasons = integer(), comparator = ">=", threshold = 0)
  stopifnot(nrow(ask_stats_player_match_record_rows(test_conn, "international", school_plan)) == 0L,
            ask_stats_threshold_match_rows(test_conn, "international", school_plan)$match_count[[1]] == 0L)
  school_plan$entity <- list(type = "player", id = 9010L, name = "Liz Watson")
  school_plan$measure <- "schoolOnly"; school_plan$seasons <- 2032L
  stopifnot(nrow(ask_stats_player_match_record_rows(test_conn, "international", school_plan)) == 0L)
  school_score <- list(entity = list(type = "team", id = 901L, name = "Australian Diamonds"),
    opponent = list(type = "team", id = 902L, name = "New Zealand"), seasons = 2031L,
    shape = "team_wins", measure = "wins", ranking = "highest")
  stopifnot(nrow(ask_stats_match_score_rows(test_conn, "international", school_score)) == 0L,
    ask_stats_team_count_rows(test_conn, "international", school_score)$recorded_match_count == 0L)
  DBI::dbExecute(test_conn, "DELETE FROM international_player_match_stats WHERE stat IN ('unverifiedOnly', 'verifiedZero', 'reserveOnly', 'centrePassToGoalPerc')")
  .ask_stats_cache$entries <- list()

  statements <- 0L
  sql_trace <- character()
  .ask_stats_trace <<- function(sql) {
    statements <<- statements + 1L
    sql_trace <<- c(sql_trace, sql)
  }
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"),
    tracer = quote(.ask_stats_trace(statement)), print = FALSE)
  on.exit({
    untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"))
    rm(.ask_stats_trace, envir = .GlobalEnv)
  }, add = TRUE)
  definitions <- parse("api/plumber.R")
  for (name in c("json_scalar", "record_to_scalars", "rows_to_records", "ask_stats_handoff_prefill", "api_log")) {
    definition <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
    stopifnot(length(definition) == 1L)
    eval(definition[[1]], .GlobalEnv)
  }

  run <- function(question, domain = "domestic") {
    statements <<- 0L
    catalog <- load_ask_stats_catalog(test_conn, domain)
    result <- interpret_ask_stats_question(question, domain, catalog)
    if (!identical(result$action, "answer")) return(list(interpretation = result, execution = NULL, statements = statements))
    plan <- result$plan[[1]]
    execution <- ask_stats_execute_plan(test_conn, domain, plan, catalog)
    if (is.null(execution)) return(list(plan = plan, execution = NULL, statements = statements))
    response <- ask_stats_query_response(question, domain, plan, execution, catalog$seasons)
    if (identical(plan$shape, "threshold_count") && identical(as.character(response$action), "answer")) {
      stopifnot(length(execution$recorded_match_count) == 1L, length(response$summary$recorded_match_count) == 1L)
    }
    stopifnot(statements <= 2L, as.integer(response$query_budget$used) == statements)
    list(plan = plan, execution = execution, response = response, statements = statements)
  }

  route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
  stopifnot(length(route) == 1L)
  ask <- eval(route[[1]])
  get_db_conn <<- function() test_conn
  handle_request_error <<- function(error, res) stop(error)
  res <- new.env(parent = emptyenv())
  request <- function(question, clarification_used = FALSE, continuation = NULL) {
    body <- list(domain = "international", question = question, clarification_used = clarification_used)
    if (!is.null(continuation)) body$continuation <- continuation
    ask(list(postBody = jsonlite::toJSON(body, auto_unbox = TRUE)), res)
  }
  statements <- 0L
  trace_start <- length(sql_trace)
  clarification <- request("What was Liz Watson's netPoints in the Constellation Cup?")
  first_turn <- statements
  stopifnot(clarification$action == "clarify", first_turn == 1L, clarification$query_budget$used == first_turn,
    !length(clarification$rows))
  answer <- request("What was Liz Watson's highest netPoints in a match in the last two seasons of the Constellation Cup?", TRUE, clarification$continuation)
  followup <- statements - first_turn
  turn_sql <- sql_trace[seq.int(trace_start + 1L, length(sql_trace))]
  stopifnot(answer$action == "answer", followup == 1L, statements == 2L, length(turn_sql) == 2L,
    grepl("SELECT DISTINCT 'player' AS kind", turn_sql[[1]], fixed = TRUE),
    grepl("international_player_match_stats", turn_sql[[2]], fixed = TRUE),
    grepl("ask_stats_versions", turn_sql[[2]], fixed = TRUE),
    answer$query_budget$used == statements, identical(unlist(answer$scope$seasons), 2022L),
    answer$summary$match_count == 1L, answer$rows[[1]]$match_id == 8801)
  statements <- 0L
  trace_start <- length(sql_trace)
  first <- request("What was Liz Watson's netPoints in the Constellation Cup?")
  second <- request("What was Liz Watson's netPoints in the Constellation Cup?", TRUE, first$continuation)
  turn_sql <- tail(sql_trace, length(sql_trace) - trace_start)
  stopifnot(first$action == "clarify", second$action == "builder", statements == 2L, length(turn_sql) == 2L,
    grepl("SELECT DISTINCT 'player' AS kind", turn_sql[[1]], fixed = TRUE),
    grepl("ask_stats_versions", turn_sql[[2]], fixed = TRUE),
    first$query_budget$used == 1L, second$query_budget$used == 2L, !length(second$rows))

  route_request <- function(question, domain = "domestic") {
    statements <<- 0L
    start <- length(sql_trace)
    body <- jsonlite::toJSON(list(domain = domain, question = question), auto_unbox = TRUE)
    response <- ask(list(postBody = body), res)
    list(response = response, sql = tail(sql_trace, length(sql_trace) - start))
  }
  # Public match labels must come from the scoped fixture, not a stale stat row.
  DBI::dbBegin(test_conn)
  DBI::dbExecute(test_conn, "UPDATE international_player_match_stats SET squad_name = 'School Club' WHERE player_id = 9010")
  label_questions <- c("What was Liz Watson's highest netPoints in a match?",
                       "How many times did Liz Watson record more than 100 netPoints in a game?")
  for (i in seq_along(label_questions)) {
    out <- run(label_questions[[i]], "international")
    if (!identical(as.character(out$response$action), "answer")) stop("Fixture label question failed: ", i, call. = FALSE)
    stopifnot(
              nrow(out$execution$rows) > 0L,
              all(out$execution$rows$team_name == "Australian Diamonds"),
              out$statements <= 2L)
  }
  DBI::dbRollback(test_conn)

  # A present but empty scope is unavailable, including for a warm catalogue.
  DBI::dbBegin(test_conn)
  DBI::dbExecute(test_conn, "DELETE FROM public_senior_womens_national_sides")
  for (warm in c(TRUE, FALSE)) {
    if (!warm) .ask_stats_cache$entries <- list()
    res$status <- 200L
    denied <- route_request("How many times did Australia beat New Zealand in 2022?", "international")
    stopifnot(identical(res$status, 503L), !is.null(denied$response$error), length(denied$sql) == 1L)
  }
  DBI::dbRollback(test_conn)
  .ask_stats_cache$entries <- list()

  for (ddl in c("ALTER TABLE international_player_match_participation DROP COLUMN minutes_played",
                "DROP TABLE international_player_match_participation",
                "ALTER TABLE international_matches DROP COLUMN player_stats_source",
                "DROP TABLE public_senior_womens_national_sides")) {
    DBI::dbBegin(test_conn)
    DBI::dbExecute(test_conn, ddl)
    .ask_stats_cache$entries <- list()
    res$status <- 200L
    failed <- route_request("How many times did Australia beat New Zealand in 2022?", "international")
    stopifnot(identical(res$status, 503L), !is.null(failed$response$error))
    DBI::dbRollback(test_conn)
    .ask_stats_cache$entries <- list()
  }
  # Historical names resolve to canonical players; colliding names never pick one ID.
  statements <- 0L
  alias_catalog <- load_ask_stats_catalog(test_conn, "domestic")
  stopifnot(statements == 1L, nrow(alias_catalog$players) == 5L)
  alex <- alias_catalog$players[alias_catalog$players$id == 1L, ]
  tahlia <- alias_catalog$players[alias_catalog$players$id == 2L, ]
  stopifnot(alex$name == "Alex Archer", setequal(alex$aliases[[1]], c("Alex Archer", "A. Archer", "Abby Foster", "Jordan Vale", "Riley Hart", "Mia Players", "Mia Teams", "Mia And Lily", "Mia And Rose")),
    setequal(tahlia$aliases[[1]], c("Tahlia Turner", "T. Turner", "Foster", "Jordan Vale", "Mia And Rose")))
  valid_alias <- route_request("How many times did Abby Foster record at least 5 gains in a game?")
  stopifnot(valid_alias$response$action == "answer", length(valid_alias$sql) == 2L,
    valid_alias$response$query_budget$used == 2L, is.null(valid_alias$response$plan[[1]]$entity$id),
    valid_alias$response$plan[[1]]$entity$name == "Alex Archer", valid_alias$response$summary$match_count == 1L,
    length(valid_alias$response$rows) == 1L, valid_alias$response$rows[[1]]$player_id == 1L,
    grepl("stats.player_id = 1", valid_alias$sql[[2]], fixed = TRUE))
  for (case in list(list("Jordan Vale", c(1L, 2L)), list("Riley Hart", c(1L, 5L)), list("Taylor James", c(3L, 4L)))) {
    out <- route_request(paste("How many times did", case[[1]], "record at least 5 gains in a game?"))
    stopifnot(out$response$action == "clarify", identical(out$response$missing, list("entity")),
      setequal(vapply(out$response$candidates, `[[`, integer(1), "id"), case[[2]]),
      length(out$sql) == 1L, out$response$query_budget$used == 1L, !length(out$response$rows))
  }
  # Each comparison subject must be resolved independently before any evidence query.
  for (case in list(
    list("Compare Jordan Vale and Alex Archer in intercepts across 2024 and 2025.", c(1L, 2L)),
    list("Compare Alex Archer and Jordan Vale in intercepts across 2024 and 2025.", c(1L, 2L)),
    list("Compare Alex Archer and Riley Hart in intercepts across 2024 and 2025.", c(1L, 5L)),
    list("Compare Riley Hart and Tahlia Turner in intercepts across 2024 and 2025.", c(1L, 5L)),
    list("Compare Jordan Vale intercepts in 2024 and 2025.", c(1L, 2L)),
    list("Compare Mia And Rose and Alex Archer in intercepts across 2024 and 2025.", c(1L, 2L)),
    list("Compare Mia And Rose intercepts in 2024 and 2025.", c(1L, 2L))
  )) {
    out <- route_request(case[[1]])
    stopifnot(out$response$action == "clarify", identical(out$response$missing, list("entity")),
      setequal(vapply(out$response$candidates, `[[`, integer(1), "id"), case[[2]]),
      length(out$sql) == 1L, grepl("SELECT DISTINCT 'player' AS kind", out$sql[[1]], fixed = TRUE),
      out$response$query_budget$used == 1L, !length(out$response$rows))
  }
  for (question in c("Show Abby Foster intercepts by season from 2024 through 2025.",
    "Compare Abby Foster and Tahlia Turner in intercepts across 2024 and 2025.",
    "Compare Mia Players and Tahlia Turner in intercepts across 2024 and 2025.",
    "Compare Mia Teams and Tahlia Turner in intercepts across 2024 and 2025.",
    "Compare Mia And Lily and Tahlia Turner in intercepts across 2024 and 2025.",
    "Compare Abby Foster and Foster in intercepts across 2024 and 2025.",
    "Compare Mia And Lily intercepts in 2024 and 2025.",
    "Compare Abby Foster intercepts in 2024 and 2025.")) {
    out <- route_request(question)
    ids <- vapply(out$response$rows, `[[`, integer(1), "player_id")
    stopifnot(out$response$action == "answer", length(out$sql) == 2L, out$response$query_budget$used == 2L,
      length(ids) > 0L, 1L %in% ids, all(ids %in% c(1L, 2L)),
      grepl("player_match_stats", out$sql[[2]], fixed = TRUE),
      grepl("s.player_id IN (1", out$sql[[2]], fixed = TRUE),
      identical(unlist(out$response$scope$seasons), c(2024L, 2025L)))
    if (grepl("Tahlia|and Foster", question)) stopifnot(2L %in% ids,
      grepl("s.player_id IN \\(1(?:::int4)?,\\s*2(?:::int4)?\\)", out$sql[[2]], perl = TRUE))
  }
  group <- route_request("Compare every Mia Players players with every Super Netball players on intercepts since 2024.")
  stopifnot(group$response$action %in% c("builder", "clarify"), length(group$sql) == 1L,
    !length(group$response$rows), group$response$query_budget$used == 1L)
  for (question in c("Compare Abby Foster and Jane Doe in intercepts across 2024 and 2025.",
    "Show Abby Foster United intercepts by season from 2024 through 2025.",
    "Show Jordan Vale intercepts by season from 2024 through 2025.",
    "Compare Jordan Vale and Alex Archer in intercepts across 2024 and 2025 while wearing bibs.",
    "Compare Abby Foster and Alex Archer in intercepts across 2024 and 2025.",
    "Show Abby Foster intercepts by season from 2024 through 2025 while wearing bibs.",
    "Compare Abby Foster and Tahlia Turner in intercepts across 2024 and 2025 while wearing bibs.")) {
    out <- route_request(question)
    stopifnot(out$response$action %in% c("builder", "clarify"), length(out$sql) == 1L,
      out$response$query_budget$used == 1L, !length(out$response$rows))
    if (out$response$action == "builder") stopifnot(identical(out$response$builder_prefill$question, question))
  }
  # The unsupported qualifier must not be discarded from a named-player threshold.
  valid <- route_request("How many times did Alex Archer record at least 5 gains in a game?")
  stopifnot(valid$response$action == "answer", length(valid$sql) == 2L,
    valid$response$summary$match_count == 1L, valid$response$rows[[1]]$total_value == 5)
  invalid <- route_request("How many times did Alex Archer record at least 5 gains in a game while wearing bibs?")
  stopifnot(invalid$response$action == "builder", length(invalid$sql) == 1L,
    grepl("SELECT DISTINCT 'player' AS kind", invalid$sql[[1]], fixed = TRUE),
    invalid$response$query_budget$used == 1L, !length(invalid$response$rows),
    invalid$response$builder_prefill$question == "How many times did Alex Archer record at least 5 gains in a game while wearing bibs?",
    invalid$response$builder_prefill$subject == "Alex Archer")
  # A recognized team count with extra wording must be rejected before the evidence query.
  valid <- route_request("How many times did the Harbour Hawks beat the Desert Sparks in 2024?")
  stopifnot(valid$response$action == "answer", length(valid$sql) == 2L,
    valid$response$summary$match_count == 1L, valid$response$rows[[1]]$match_id == 5002L)
  bad_team_question <- "How many times did the Harbour Hawks beat the Desert Sparks in 2024 while wearing bibs?"
  team_catalog <- load_ask_stats_catalog(test_conn, "domestic")
  team_interpretation <- interpret_ask_stats_question(bad_team_question, "domestic", team_catalog)
  stopifnot(team_interpretation$action == "answer", team_interpretation$plan[[1]]$shape == "team_wins",
    ask_stats_team_count_plan("domestic", team_interpretation$plan[[1]], team_catalog),
    !ask_stats_team_count_question_supported(bad_team_question, team_interpretation$plan[[1]], team_catalog$teams))
  invalid <- route_request(bad_team_question)
  stopifnot(invalid$response$action == "builder", length(invalid$sql) == 1L,
    grepl("SELECT DISTINCT 'player' AS kind", invalid$sql[[1]], fixed = TRUE),
    invalid$response$query_budget$used == 1L, !length(invalid$response$rows))
  valid <- route_request("How many matches did the Harbour Hawks score exactly 61 points in during 2024?")
  stopifnot(valid$response$action == "answer", length(valid$sql) == 2L,
    valid$response$summary$match_count == 1L, valid$response$rows[[1]]$match_id == 5002L)
  bad_score_question <- "How many matches did the Harbour Hawks score exactly 61 points in during 2024 while wearing bibs?"
  score_interpretation <- interpret_ask_stats_question(bad_score_question, "domestic", team_catalog)
  stopifnot(score_interpretation$action == "answer", score_interpretation$plan[[1]]$shape == "threshold_count",
    score_interpretation$plan[[1]]$entity$type == "team",
    ask_stats_team_count_plan("domestic", score_interpretation$plan[[1]], team_catalog),
    !ask_stats_team_count_question_supported(bad_score_question, score_interpretation$plan[[1]], team_catalog$teams))
  invalid <- route_request(bad_score_question)
  stopifnot(invalid$response$action == "builder", length(invalid$sql) == 1L,
    grepl("SELECT DISTINCT 'player' AS kind", invalid$sql[[1]], fixed = TRUE),
    invalid$response$query_budget$used == 1L, !length(invalid$response$rows))

  x <- run("Compare Alex Archer and Tahlia Turner in intercepts across 2024 and 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), x$statements == 2L,
    x$execution$match_count == 29L, nrow(x$execution$rows) == 20L,
    x$response$summary$evidence_truncated,
    grepl("Alex Archer.*2025.*34.*26", x$response$answer),
    grepl("Tahlia Turner.*2024.*6.*1", x$response$answer),
    grepl("Tahlia Turner.*2025.*5.*1", x$response$answer))
  evidence_groups <- unique(paste(x$execution$rows$entity_id, x$execution$rows$season))
  stopifnot(setequal(evidence_groups, c("1 2024", "1 2025", "2 2024", "2 2025")))

  x <- run("Show Harbour Hawks score trend from 2024 through 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("2024.*61.*1", x$response$answer),
    grepl("2025.*1558.*26", x$response$answer), x$execution$match_count == 27L,
    setequal(unique(x$execution$rows$season), c(2024, 2025)), x$response$rows[[1]]$opponent_id == 202)
  x <- run("Compare Harbour Hawks average match score in 2024 and 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("2025.*1558.*26", x$response$answer))
  x <- run("Show Liz Watson netPoints by season from 2022 through 2024.", "international")
  stopifnot(is.null(x$execution), x$statements == 1L)
  # The legacy executor does not handle I10; the route dispatches it to the international module below.
  x <- run("Compare Australia's and England's match scores in the 2023 World Cup.", "international")
  stopifnot(is.null(x$execution), x$statements == 1L)
  x <- run("Compare Harbour Hawks and Desert Sparks in match scores across 2024 and 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 54L,
    length(unique(paste(x$execution$rows$entity_id, x$execution$rows$season))) == 4L,
    grepl("shared fixtures can appear twice", x$response$answer))
  x <- run("Show Harbour Hawks intercepts by season from 2024 through 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("2024.*7.*1", x$response$answer),
    x$response$rows[[1]]$squad_name == "Harbour Hawks", is.null(x$response$rows[[1]]$player_name),
    grepl("2025.*9.*1", x$response$answer))
  x <- run("Show Alex Archer gains by season from 2024 through 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 2L,
    grepl("2024.*total 0 in 1", x$response$answer), grepl("2025.*total 5 in 1", x$response$answer),
    x$response$seasonal_results[[2]]$average_per_match == 5)
  x <- run("Show Tahlia Turner netPoints by season in 2024.")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 0L,
    length(x$response$rows) == 0L, grepl("2024.*no recorded data", x$response$answer))
  x <- run("Show Australian Diamonds intercepts by season from 2022 through 2024.", "international")
  stopifnot(is.null(x$execution), x$statements == 1L)
  x <- run("Show Alex Archer intercepts by season against Desert Sparks in 2025.")
  stopifnot(is.null(x$execution), x$statements == 1L)

  x <- run("Compare Alex Archer and Tahlia Turner in highest intercepts across 2024 and 2025.")
  stopifnot(isTRUE(x$response$action == "builder"), x$statements == 2L,
    length(x$response$rows) == 0L, x$response$builder_prefill$question == "Compare Alex Archer and Tahlia Turner in highest intercepts across 2024 and 2025.")
  x <- run("Compare Alex Archer and Tahlia Turner in intercepts across 2024 and 2025 in finals.")
  stopifnot(is.null(x$execution) || isTRUE(x$response$action == "builder"))
  x <- run("Compare Alex Archer and Tahlia Turner in netPoints across 2024 and 2025 season.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("Tahlia Turner.*2024.*no recorded data", x$response$answer))
  plan <- x$plan
  for (change in list(list(measure = "unavailable"), list(seasons = 2010L:2025L),
                      list(entities = c(plan$entities, plan$entities[1])),
                      list(threshold = 3), list(opponent = list(type = "team", id = 202L)))) {
    statements <- 0L
    candidate <- plan
    candidate[names(change)] <- change
    stopifnot(is.null(ask_stats_execute_plan(test_conn, "domestic", candidate)), statements == 0L)
  }
  x <- run("Show Alex Archer points by season from 2024 through 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), x$plan$measure == "points",
    grepl("2024.*total 30 in 1", x$response$answer), grepl("2025.*total 31 in 1", x$response$answer),
    x$response$parsed$stat_label == "Points", x$statements == 2L)
  x <- run("Compare Alex Archer and Tahlia Turner in points across 2024 and 2025.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("Alex Archer.*2024.*30", x$response$answer),
    grepl("Tahlia Turner.*2025.*27", x$response$answer), x$statements == 2L)
  x <- run("Compare Alex Archer and Tahlia Turner in points across 2024 and 2025 season.")
  stopifnot(isTRUE(x$response$action == "answer"), grepl("Tahlia Turner.*2025.*27", x$response$answer), x$statements == 2L)
  # Non-participants, wrong squads/seasons and unfinished matches must not enter records or counts.
  x <- run("Highest single-game intercepts all time")
  stopifnot(isTRUE(x$response$action == "answer"), "archive record match count" = x$execution$match_count == 29L,
    x$response$rows[[1]]$total_value == 9, !any(x$execution$rows$match_id %in% c(6100, 6101)))
  x <- run("What was Tahlia Turner's highest intercepts in a match in 2025?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$response$rows[[1]]$total_value == 5, x$response$rows[[1]]$match_id == 5001)
  x <- run("How many times did Tahlia Turner record at least 5 intercepts in a game?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 2L,
    setequal(x$execution$rows$match_id, c(5001, 5002)), all(x$execution$rows$total_value %in% c(5, 6)))
  x <- run("How many times did Tahlia Turner record more than 10 intercepts in a game?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 0L,
    x$execution$recorded_match_count == 2L, x$response$summary$recorded_match_count == 2L,
    nrow(x$execution$rows) == 0L, grepl("0 matches", x$response$answer),
    grepl("2 recorded matches", x$response$answer), x$statements == 2L)
  x <- run("How many times did Tahlia Turner record more than 10 netPoints in a game in 2024?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 0L,
    x$execution$recorded_match_count == 0L, x$response$summary$recorded_match_count == 0L,
    grepl("no recorded.*net.?points", x$response$answer, ignore.case = TRUE),
    !grepl("0 matches", x$response$answer), identical(unlist(x$response$scope$seasons), 2024L), x$statements == 2L)
  x <- run("How many times did Alex Archer record more than 0 intercepts in a game?")
  stopifnot(x$execution$match_count == 27L, x$execution$recorded_match_count == 27L,
    x$response$summary$recorded_match_count == 27L, length(x$response$rows) == 20L,
    x$response$summary$evidence_truncated, grepl("27 recorded matches", x$response$answer))
  # Duplicate participation rows must not multiply multiple recorded stat rows.
  x <- run("What was Alex Archer's highest gains in a match in 2025?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$response$rows[[1]]$total_value == 5)
  x <- run("How many times did Alex Archer record at least 5 gains in a game?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$execution$recorded_match_count == 2L, x$response$rows[[1]]$total_value == 5)
  gain_plan <- x$plan
  for (case in list(list(">", 5, 0L), list(">=", 5, 1L), list("=", 0, 1L),
                    list("<", 5, 1L), list("<=", 5, 2L))) {
    gain_plan$comparator <- case[[1]]
    gain_plan$threshold <- case[[2]]
    statements <- 0L
    result <- ask_stats_execute_plan(test_conn, "domestic", gain_plan)
    stopifnot(identical(result$match_count, case[[3]]), identical(result$recorded_match_count, 2L),
      nrow(result$rows) == case[[3]], statements == 1L)
  }
  gain_plan$seasons <- 2025L
  gain_plan$team_filter <- list(type = "team", id = 101L, name = "Harbour Hawks")
  gain_plan$opponent <- list(type = "team", id = 202L, name = "Desert Sparks")
  statements <- 0L
  result <- ask_stats_execute_plan(test_conn, "domestic", gain_plan)
  response <- ask_stats_query_response("", "domestic", gain_plan, result)
  stopifnot(result$match_count == 1L, result$recorded_match_count == 1L, statements == 1L,
    response$scope$team == "Harbour Hawks", response$scope$opponent == "Desert Sparks",
    identical(unlist(response$scope$seasons), 2025L))
  gain_plan$opponent <- list(type = "team", id = 101L, name = "Harbour Hawks")
  statements <- 0L
  result <- ask_stats_execute_plan(test_conn, "domestic", gain_plan)
  response <- ask_stats_query_response("", "domestic", gain_plan, result)
  stopifnot(result$match_count == 0L, result$recorded_match_count == 0L, statements == 1L,
    grepl("no recorded.*gain", response$answer, ignore.case = TRUE), response$scope$opponent == "Harbour Hawks")
  x <- run("How many times did Alex Archer record 0 gains or fewer in a game?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$execution$recorded_match_count == 2L, x$response$rows[[1]]$total_value == 0, x$response$rows[[1]]$match_id == 5002)
  # Reserve, unknown/missing and mismatched participation must not count; a genuine played zero must.
  x <- run("What was Liz Watson's highest netPoints in a match?", "international")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 3L,
    x$response$rows[[1]]$total_value == 101, setequal(x$execution$rows$match_id, c(8801, 8802, 8813)),
    grepl("participation metadata.*incomplete", x$response$scope$coverage),
    grepl("legacy.*exclud", x$response$scope$coverage, ignore.case = TRUE))
  lowest_plan <- x$plan
  lowest_plan$ranking <- "lowest"
  result <- ask_stats_execute_plan(test_conn, "international", lowest_plan)
  stopifnot(result$rows$match_id[[1]] == 8813, result$rows$total_value[[1]] == 0)
  lowest_plan$entity <- NULL
  lowest_plan$group_type <- "players"
  result <- ask_stats_execute_plan(test_conn, "international", lowest_plan)
  stopifnot(result$match_count == 3L, result$rows$match_id[[1]] == 8813,
    all(result$rows$entity_id == 9010))
  for (name in c("Mia Reserve", "Nina Unknown")) {
    no_data <- run(paste("How many times did", name, "record exactly 0 netPoints in a game?"), "international")
    stopifnot(no_data$execution$match_count == 0L, no_data$execution$recorded_match_count == 0L,
      !length(no_data$response$rows), grepl("no recorded", no_data$response$answer, ignore.case = TRUE),
      grepl("participation metadata.*incomplete", no_data$response$scope$coverage))
    no_record <- run(paste0("What was ", name, "'s highest netPoints in a match?"), "international")
    stopifnot(no_record$execution$match_count == 0L, !length(no_record$response$rows),
      grepl("no matching", no_record$response$answer, ignore.case = TRUE),
      grepl("participation metadata.*incomplete", no_record$response$scope$coverage))
  }
  x <- run("How many times did Liz Watson record exactly 0 netPoints in a game?", "international")
  stopifnot(x$execution$match_count == 1L, x$execution$recorded_match_count == 3L,
    x$response$rows[[1]]$match_id == 8813, x$response$rows[[1]]$total_value == 0,
    grepl("participation metadata.*incomplete", x$response$scope$coverage))
  x <- run("How many times did Liz Watson record more than 100 netPoints in a game?", "international")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$execution$recorded_match_count == 3L, x$response$rows[[1]]$total_value == 101, x$response$rows[[1]]$match_id == 8802)
  DBI::dbExecute(test_conn, "UPDATE international_matches SET player_stats_source=NULL WHERE match_id=8802")
  partial <- run("How many times did Liz Watson record more than 100 netPoints in a game?", "international")
  stopifnot(partial$execution$match_count == 0L, partial$execution$recorded_match_count == 2L,
    !length(partial$response$rows), partial$statements == 2L,
    grepl("legacy.*exclud", partial$response$scope$coverage, ignore.case = TRUE))
  DBI::dbExecute(test_conn, "UPDATE international_matches SET player_stats_source='playerStats' WHERE match_id=8802")
  x <- run("How many times did Liz Watson record more than 200 netPoints in a game?", "international")
  stopifnot(x$execution$match_count == 0L, x$execution$recorded_match_count == 3L,
    grepl("0 matches", x$response$answer), grepl("3 recorded matches", x$response$answer),
    identical(unlist(x$response$scope$seasons), c(2022L, 2023L)))
  x <- run("How many times did Liz Watson record more than 100 netPoints in a game in the 2022 Constellation Cup?", "international")
  stopifnot(x$execution$match_count == 0L, x$execution$recorded_match_count == 1L,
    x$response$scope$competition == "Constellation Cup", identical(unlist(x$response$scope$seasons), 2022L), x$statements == 2L)
  x <- run("How many times did Liz Watson record more than 100 netPoints in a game in the 2023 Constellation Cup?", "international")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$recorded_match_count == 0L,
    identical(unlist(x$response$scope$seasons), 2023L), x$statements == 2L)
  x <- run("How many times did Liz Watson record more than 100 netPoints in a game in the last two seasons of the Constellation Cup?", "international")
  stopifnot(x$execution$match_count == 0L, x$execution$recorded_match_count == 1L, x$statements == 2L,
    identical(unlist(x$response$scope$seasons), 2022L), grepl("1 recorded match", x$response$answer))
  empty_plan <- x$plan
  empty_plan$competition <- "Missing Competition"
  empty_plan$seasons <- integer()
  statements <- 0L
  result <- ask_stats_execute_plan(test_conn, "international", empty_plan, list(competition_seasons = list()))
  stopifnot(is.null(result), statements == 0L)

  domestic_catalog <- load_ask_stats_catalog(test_conn, "domestic")
  international_catalog <- load_ask_stats_catalog(test_conn, "international")
  stopifnot(identical(domestic_catalog$seasons, c(2024L, 2025L)),
    identical(international_catalog$seasons, c(2022L, 2023L)),
    "playerOnly" %in% domestic_catalog$player_stats, !"playerOnly" %in% domestic_catalog$team_stats,
    "teamOnly" %in% domestic_catalog$team_stats, !"teamOnly" %in% domestic_catalog$player_stats,
    "intercepts" %in% domestic_catalog$player_stats, "intercepts" %in% domestic_catalog$team_stats,
    !"nullPlayerStat" %in% domestic_catalog$stats, !"nullTeamStat" %in% domestic_catalog$stats,
    setequal(domestic_catalog$stats, union(domestic_catalog$player_stats, domestic_catalog$team_stats)),
    "netPoints" %in% international_catalog$player_stats, !length(international_catalog$team_stats),
    identical(international_catalog$stats, international_catalog$player_stats))

  # Real compiler, route and DBI guard: no prose is used to execute typed seasonal drafts.
  seasonal_request <- function(body) {
    statements <<- 0L
    start <- length(sql_trace)
    res$status <- 200L
    response <- ask(list(postBody = jsonlite::toJSON(body, auto_unbox = TRUE, null = "null")), res)
    list(status = res$status, response = response, sql = tail(sql_trace, length(sql_trace) - start))
  }
  # The actual route and DBI trace must execute typed group counts without prose.
  group_draft <- list(shape = "threshold_count", entity = list(type = "players"), measure = "intercepts",
    comparator = ">=", threshold = 5L, grain = "match", seasons = list(2025L))
  original_interpreter <- interpret_ask_stats_question
  interpret_ask_stats_question <<- function(...) stop("typed group used interpreter")
  out <- seasonal_request(list(domain = "domestic", draft = group_draft))
  interpret_ask_stats_question <<- original_interpreter
  if (out$status != 200L) stop("Group draft failed: ", paste(capture.output(str(out$response)), collapse = " "))
  stopifnot(out$status == 200L, out$response$action == "answer", is.null(out$response$question),
    length(out$sql) == 2L, all(grepl("ask_stats_versions", out$sql, fixed = TRUE)),
    out$response$query_budget$used == 2L, out$response$query_budget$maximum == 3L,
    identical(out$response$plan[[1]]$entity, list(type = "players")), out$response$plan[[1]]$grain == "player_match",
    out$response$parsed$stat == "intercepts", out$response$parsed$subject_type == "player",
    out$response$parsed$comparison == ">=", out$response$parsed$threshold == 5,
    identical(unlist(out$response$scope$seasons), 2025L),
    out$response$summary$match_count == 1L, out$response$summary$performance_count == 2L,
    out$response$summary$recorded_match_count == 26L, out$response$summary$recorded_performance_count == 27L,
    length(out$response$rows) == 2L, setequal(vapply(out$response$rows, `[[`, integer(1), "player_id"), c(1L, 2L)),
    all(vapply(out$response$rows, `[[`, integer(1), "match_id") == 5001L),
    setequal(vapply(out$response$rows, `[[`, numeric(1), "total_value"), c(5, 9)),
    all(vapply(out$response$rows, `[[`, character(1), "measure") == "intercepts"))
  both_seasons <- group_draft; both_seasons$seasons <- list(2025L, 2024L)
  out <- seasonal_request(list(domain = "domestic", draft = both_seasons))
  stopifnot(out$status == 200L, length(out$sql) == 2L,
    identical(unlist(out$response$plan[[1]]$seasons), c(2024L, 2025L)),
    out$response$summary$match_count == 2L, out$response$summary$performance_count == 4L,
    out$response$summary$recorded_match_count == 27L, out$response$summary$recorded_performance_count == 29L)
  for (case in list(list(">", 9L, 0L), list("=", 5L, 1L), list("<", 5L, 25L), list("<=", 5L, 26L))) {
    draft <- group_draft; draft$comparator <- case[[1]]; draft$threshold <- case[[2]]
    out <- seasonal_request(list(domain = "domestic", draft = draft))
    if (out$status != 200L) stop("Group comparator failed: ", paste(capture.output(str(out$response)), collapse = " "))
    stopifnot(out$status == 200L, length(out$sql) == 2L, out$response$summary$performance_count == case[[3]],
      out$response$summary$evidence_count == min(case[[3]], 20L),
      identical(as.logical(out$response$summary$evidence_truncated), case[[3]] > 20L))
  }
  DBI::dbExecute(test_conn, "INSERT INTO international_player_match_stats VALUES (9013, 8802, 2023, 1, 901, 'Australian Diamonds', 'netPoints', 105)")
  DBI::dbExecute(test_conn, "INSERT INTO international_player_match_participation (player_id,match_id,squad_id,season,quarters_played,minutes_played) VALUES (9013,8802,901,2023,4,60)")
  international_group <- modifyList(group_draft, list(measure = "netPoints", threshold = 100L))
  international_group$seasons <- list(2023L)
  out <- seasonal_request(list(domain = "international", draft = international_group))
  if (out$status != 200L) stop("International group failed: ", paste(capture.output(str(out$response)), collapse = " "))
  stopifnot(out$status == 200L, length(out$sql) == 2L, grepl("ask_stats_versions", out$sql[[2]], fixed = TRUE),
    out$response$plan[[1]]$grain == "player_match", out$response$summary$match_count == 1L,
    out$response$summary$performance_count == 2L, out$response$summary$recorded_match_count == 2L,
    out$response$summary$recorded_performance_count == 3L, out$response$parsed$stat == "netPoints",
    grepl("playerStats", out$response$scope$coverage, fixed = TRUE),
    setequal(vapply(out$response$rows, `[[`, integer(1), "player_id"), c(9010L, 9013L)),
    all(vapply(out$response$rows, `[[`, integer(1), "match_id") == 8802L))
  DBI::dbExecute(test_conn, "DELETE FROM international_player_match_stats WHERE player_id=9013 AND match_id=8802")
  DBI::dbExecute(test_conn, "DELETE FROM international_player_match_participation WHERE player_id=9013 AND match_id=8802")
  for (bad in list(modifyList(group_draft, list(entity = list(name = "Jordan Vale"))),
    modifyList(group_draft, list(entity = list(id = 1L))), modifyList(group_draft, list(opponent = list(type = "team", name = "Sparks"))),
    modifyList(group_draft, list(team_filter = list(type = "team", name = "Sparks"))),
    modifyList(group_draft, list(competition = "private'; DROP TABLE matches; --")),
    within(group_draft, seasons <- list(kind = "all_available")),
    modifyList(group_draft, list(season_window = list(kind = "latest_available", count = 1L))),
    modifyList(group_draft, list(measure = "teamOnly")), modifyList(group_draft, list(measure = "deflections")),
    modifyList(group_draft, list(threshold = 1.5)),
    within(group_draft, seasons <- list(2099L)), within(group_draft, seasons <- list(2025L, 2025L)))) {
    out <- seasonal_request(list(domain = "domestic", draft = bad))
    stopifnot(out$status == 400L, length(out$sql) == 1L, out$response$query_budget$used == 1L,
      is.null(out$response$rows), is.null(out$response$answer),
      !grepl("private|DROP TABLE", jsonlite::toJSON(out$response, auto_unbox = TRUE), ignore.case = TRUE))
  }
  original_compiler <- compile_ask_stats_builder
  forged_group <- original_compiler(group_draft, "domestic", domestic_catalog)$plan
  for (field in c("team_filter", "season_window", "conditions", "scope", "threshold", "seasons", "entity")) {
    forged <- forged_group
    forged[[field]] <- switch(field, scope = "all_available", threshold = 1.5, seasons = integer(),
      entity = list(type = "players", id = 1L), list(type = "team"))
    compile_ask_stats_builder <<- function(...) list(status = "ok", plan = forged)
    out <- seasonal_request(list(domain = "domestic", draft = group_draft))
    stopifnot(out$status == 400L, length(out$sql) == 1L, is.null(out$response$rows))
  }
  compile_ask_stats_builder <<- original_compiler

  # Typed ranking wire schema, points semantics, ties, counts and guarded SQL.
  leaderboard <- list(shape = "leaderboard", entity = list(type = "players"), measure = "points",
    ranking = "highest", seasons = list(2025L), team_filter = list(type = "team", name = "Harbour Hawks"))
  combination <- list(shape = "combination", entity = list(type = "players"),
    conditions = list(list(measure = "points", comparator = ">=", threshold = 27L),
      list(measure = "intercepts", comparator = ">=", threshold = 5L)),
    logic = "AND", grain = "match", seasons = list(2025L))
  original_interpreter <- interpret_ask_stats_question
  interpret_ask_stats_question <<- function(...) stop("typed rankings used prose")
  out <- seasonal_request(list(domain = "domestic", draft = leaderboard))
  stopifnot(out$status == 200L, length(out$sql) == 2L, grepl("ask_guard_token", out$sql[[2]], fixed = TRUE),
    out$response$query_budget$used == 2L, is.null(out$response$question), out$response$results[[1]]$total_value == 31,
    out$response$parsed$team_filter == "Harbour Hawks", out$response$plan[[1]]$entity$team$name == "Harbour Hawks")
  out <- seasonal_request(list(domain = "domestic", draft = combination))
  stopifnot(out$status == 200L, length(out$sql) == 2L, out$response$summary$match_count == 1L,
    out$response$summary$performance_count == 2L, out$response$summary$recorded_performance_count == 2L,
    out$response$parsed$logic == "AND", out$response$plan[[1]]$grain == "player_match",
    identical(vapply(out$response$parsed$conditions, `[[`, character(1), "measure"), c("points", "intercepts")),
    setequal(vapply(out$response$rows, `[[`, numeric(1), "points"), c(31, 27)))
  three <- combination; three$conditions[[3]] <- list(measure = "netPoints", comparator = ">=", threshold = 100L)
  three$seasons <- list(2025L, 2024L)
  out <- seasonal_request(list(domain = "domestic", draft = three))
  stopifnot(out$status == 200L, length(out$sql) == 2L, out$response$summary$match_count == 2L,
    out$response$summary$performance_count == 2L, length(out$response$parsed$conditions) == 3L,
    identical(unlist(out$response$scope$seasons), c(2024L, 2025L)),
    all(vapply(out$response$rows, function(row) row$player_id == 1L && row$netPoints >= 100, logical(1))))
  for (case in list(list(">", 30L, 1L), list(">=", 31L, 1L), list("<", 31L, 1L), list("<=", 27L, 1L), list("=", 31L, 1L), list(">", 1000001L, 0L), list(">", 2^53 - 1, 0L))) {
    draft <- combination; draft$conditions[[1]]$comparator <- case[[1]]; draft$conditions[[1]]$threshold <- case[[2]]
    out <- seasonal_request(list(domain = "domestic", draft = draft))
    stopifnot(out$status == 200L, out$response$summary$performance_count == case[[3]], length(out$sql) == 2L)
  }
  # A NUMERIC stat between adjacent large integers must not be rounded to float8.
  DBI::dbExecute(test_conn, "UPDATE player_match_stats SET match_value=9007199254740990.5 WHERE player_id=1 AND match_id=5001 AND stat='points'")
  exact <- combination; exact$conditions[[1]]$threshold <- 9007199254740990; exact$conditions[[1]]$comparator <- ">"
  out <- seasonal_request(list(domain = "domestic", draft = exact))
  stopifnot(out$status == 200L, out$response$summary$performance_count == 1L,
    grepl("AS NUMERIC", out$sql[[2]], fixed = TRUE))
  DBI::dbExecute(test_conn, "UPDATE player_match_stats SET match_value=31 WHERE player_id=1 AND match_id=5001 AND stat='points'")
  team_rank <- list(shape = "leaderboard", entity = list(type = "teams"), measure = "intercepts", ranking = "lowest", seasons = list(2024L))
  DBI::dbExecute(test_conn, "UPDATE team_match_stats SET match_value=7 WHERE squad_id=202 AND match_id=5002 AND stat='intercepts'")
  out <- seasonal_request(list(domain = "domestic", draft = team_rank))
  stopifnot(out$status == 200L, length(out$response$results) == 2L,
    all(vapply(out$response$results, `[[`, integer(1), "result_rank") == 1L),
    out$response$summary$match_count == 1L, out$response$summary$performance_count == 2L, grepl("2 teams tied", out$response$answer))
  DBI::dbExecute(test_conn, "UPDATE team_match_stats SET match_value=4 WHERE squad_id=202 AND match_id=5002 AND stat='intercepts'")
  DBI::dbExecute(test_conn, "INSERT INTO international_player_match_stats VALUES (9010,8802,2023,1,901,'Australian Diamonds','intercepts',2)")
  .ask_stats_cache$entries$international <- NULL
  intl <- leaderboard; intl$measure <- "netPoints"; intl$seasons <- list(2023L); intl$team_filter$name <- "Australian Diamonds"
  out <- seasonal_request(list(domain = "international", draft = intl))
  stopifnot(out$status == 200L, length(out$sql) == 2L, out$response$results[[1]]$total_value == 101,
    out$response$parsed$team_filter == "Australian Diamonds", grepl("playerStats", out$response$scope$coverage, fixed = TRUE))
  intl_combo <- combination; intl_combo$conditions[[1]]$measure <- "netPoints"; intl_combo$conditions[[1]]$threshold <- 100L
  intl_combo$conditions[[2]]$threshold <- 2L
  intl_combo$seasons <- list(2023L); intl_combo$team_filter <- intl$team_filter
  out <- seasonal_request(list(domain = "international", draft = intl_combo))
  stopifnot(out$status == 200L, length(out$sql) == 2L, out$response$summary$performance_count == 1L,
    out$response$rows[[1]]$netPoints == 101, out$response$rows[[1]]$intercepts == 2)
  intl_combo$conditions[[2]]$threshold <- 999L
  out <- seasonal_request(list(domain = "international", draft = intl_combo))
  stopifnot(out$status == 200L, out$response$summary$performance_count == 0L,
    out$response$summary$recorded_performance_count == 1L, length(out$response$rows) == 0L)
  DBI::dbExecute(test_conn, "DELETE FROM international_player_match_stats WHERE player_id=9010 AND match_id=8802 AND stat='intercepts'")
  .ask_stats_cache$entries$international <- NULL
  interpret_ask_stats_question <<- original_interpreter
  for (bad in list(modifyList(leaderboard, list(team_filter = list(name = "Hawks"))),
    modifyList(leaderboard, list(competition = "secret")), within(leaderboard, seasons <- list(2099L)),
    modifyList(combination, list(logic = "OR")), modifyList(combination, list(opponent = "secret")),
    within(combination, conditions[[1]]$threshold <- 1.5), within(combination, conditions[[2]]$measure <- "points"))) {
    out <- seasonal_request(list(domain = "domestic", draft = bad))
    if (out$status != 400L) stop("Unexpected typed acceptance: ", jsonlite::toJSON(bad, auto_unbox = TRUE))
    stopifnot(out$status == 400L, length(out$sql) == 1L, is.null(out$response$rows))
  }
  original_compiler <- compile_ask_stats_builder
  forged_base <- original_compiler(combination, "domestic", domestic_catalog)$plan
  for (field in c("conditions", "seasons", "team_filter", "measure")) {
    forged <- forged_base
    forged[[field]] <- switch(field, conditions = list(list(measure = "points", comparator = ">=", threshold = 1.5), forged_base$conditions[[2]]),
      seasons = integer(), team_filter = list(type = "team", id = 101L, name = "Hawks"), measure = "teamOnly")
    compile_ask_stats_builder <<- function(...) list(status = "ok", plan = forged)
    out <- seasonal_request(list(domain = "domestic", draft = combination))
    if (out$status != 400L) stop("Unexpected forged plan acceptance: ", field)
    stopifnot(out$status == 400L, length(out$sql) == 1L, is.null(out$response$rows))
  }
  compile_ask_stats_builder <<- original_compiler
  trend_draft <- list(shape = "trend", entity = list(type = "player", name = "Abby Foster"),
    measure = "gain", seasons = list(2025L, 2024L), grain = "season")
  comparison_draft <- list(shape = "comparison", entities = list(list(type = "player", name = "A. Archer"),
    list(type = "player", name = "T. Turner")), measure = "intercepts", seasons = list(2024L, 2025L),
    grain = "season", aggregation = "average")
  team_draft <- list(shape = "comparison", entities = list(list(type = "team", name = "HAW")),
    measure = "team_match_score", seasons = list(2024L, 2025L), grain = "season", aggregation = "total")
  statements <- 0L
  frozen <- compile_ask_stats_builder(trend_draft, "domestic", domestic_catalog)
  stopifnot(frozen$status == "ok", statements == 0L, identical(frozen$plan$seasons, c(2024L, 2025L)))
  team_pair <- team_draft; team_pair$entities[[2]] <- list(type = "team", name = "DSP"); team_pair$seasons <- list(2025L)
  player_periods <- comparison_draft; player_periods$entities <- player_periods$entities[1]
  team_trend <- list(shape = "trend", entity = list(type = "team", name = "Hawks"),
    measure = "team_match_score", seasons = list(2024L, 2025L), grain = "season")
  for (draft in list(trend_draft, comparison_draft, team_draft, team_pair, player_periods, team_trend)) {
    out <- seasonal_request(list(domain = "domestic", draft = draft))
    stopifnot(out$status == 200L, out$response$action == "answer", is.null(out$response$question),
      out$response$query_budget$used == 2L, out$response$query_budget$maximum == 3L,
      length(out$sql) == 2L, grepl("SELECT DISTINCT 'player' AS kind", out$sql[[1]], fixed = TRUE),
      grepl("ask_stats_versions", out$sql[[2]], fixed = TRUE),
      !grepl("Abby Foster|A\\. Archer|T\\. Turner|Hawks|Sparks", out$sql[[2]]),
      grepl("2025", out$sql[[2]], fixed = TRUE), identical(unlist(out$response$scope$seasons), sort(unlist(draft$seasons))),
      out$response$plan[[1]]$shape == draft$shape, out$response$plan[[1]]$grain == "season",
      identical(unlist(out$response$plan[[1]]$seasons), sort(unlist(draft$seasons))))
    if (draft$shape == "comparison") stopifnot(out$response$plan[[1]]$aggregation == draft$aggregation,
      is.null(out$response$plan[[1]]$entity), is.null(out$response$plan[[1]]$entities[[1]]$id))
    else stopifnot(out$response$plan[[1]]$entity$name == if (draft$entity$type == "player") "Alex Archer" else "Harbour Hawks",
      is.null(out$response$plan[[1]]$entity$id))
    if (draft$measure == "gain") {
      stopifnot(out$response$summary$match_count == 2L,
        any(vapply(out$response$seasonal_results, function(row) row$season == 2025 && row$total_value == 5 && row$matches_played == 1, logical(1))),
        any(vapply(out$response$seasonal_results, function(row) row$season == 2024 && row$total_value == 0, logical(1))),
        grepl("player_match_participation", out$sql[[2]], fixed = TRUE))
    }
    if (draft$measure == "team_match_score") stopifnot(grepl("home_score", out$sql[[2]], fixed = TRUE),
      !grepl("team_match_stats", out$sql[[2]], fixed = TRUE),
      (length(draft$seasons) == 1L || any(vapply(out$response$seasonal_results, function(row) row$season == 2024 && row$total_value == 61, logical(1)))))
  }
  missing <- trend_draft; missing$entity$name <- "Tahlia Turner"; missing$measure <- "netPoints"; missing$seasons <- list(2024L)
  out <- seasonal_request(list(domain = "domestic", draft = missing))
  stopifnot(out$response$action == "answer", !length(out$response$seasonal_results), !length(out$response$rows),
    grepl("no recorded data", out$response$answer, fixed = TRUE), length(out$sql) == 2L)
  # A safe stat observed only in team rows must not become a player measure.
  DBI::dbExecute(test_conn, "INSERT INTO team_match_stats VALUES (101, 5001, 2025, 1, 'Harbour Hawks', 'deflections', 7)")
  DBI::dbExecute(test_conn, "UPDATE ask_stats_versions SET token=repeat('f',64) WHERE domain='domestic'")
  team_only <- seasonal_request(list(domain = "domestic", draft = modifyList(trend_draft, list(measure = "deflections"))))
  stopifnot(team_only$status == 400L, team_only$response$code == "unavailable", length(team_only$sql) == 1L)
  DBI::dbExecute(test_conn, "INSERT INTO player_match_stats VALUES (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'deflections', 4), (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'penalties', 3)")
  DBI::dbExecute(test_conn, "UPDATE ask_stats_versions SET token=repeat('a',64) WHERE domain='domestic'")
  for (stat in c("deflections", "penalties")) {
    supported <- seasonal_request(list(domain = "domestic", draft = modifyList(trend_draft, list(measure = stat))))
    stopifnot(supported$response$action == "answer", length(supported$sql) == 2L,
      supported$response$plan[[1]]$measure == stat)
  }
  for (bad in list(modifyList(trend_draft, list(opponent = list(type = "team", name = "Sparks"))),
    modifyList(trend_draft, list(entity = list(id = 1L))),
    modifyList(trend_draft, list(measure = "teamOnly")),
    modifyList(trend_draft, list(entity = list(name = "private'; DROP TABLE matches; --"))),
    within(trend_draft, seasons <- list(2024L, 2024L)),
    modifyList(comparison_draft, list(aggregation = "sum")))) {
    out <- seasonal_request(list(domain = "domestic", draft = bad))
    stopifnot(out$status == 400L, length(out$sql) == 1L, out$response$query_budget$used == 1L,
      !grepl("private|DROP TABLE", jsonlite::toJSON(out$response, auto_unbox = TRUE), ignore.case = TRUE))
  }
  out <- seasonal_request(list(domain = "international", draft = trend_draft))
  stopifnot(out$status == 400L, length(out$sql) == 1L)
  private <- "What was Alex Archer's intercepts?"
  first <- seasonal_request(list(domain = "domestic", question = private))
  second <- seasonal_request(list(domain = "domestic", question = private, clarification_used = TRUE, continuation = first$response$continuation))
  # Simulate a later catalog season without changing the saved continuation snapshot.
  DBI::dbExecute(test_conn, "INSERT INTO matches VALUES (7500, 2023, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 60, 50, 10, 'Arena', '2023-01-01', '2023-01-01', 'complete')")
  third <- seasonal_request(list(domain = "domestic", draft = trend_draft, continuation = second$response$continuation))
  DBI::dbExecute(test_conn, "DELETE FROM matches WHERE match_id=7500")
  stopifnot(first$response$action == "clarify", second$response$action == "builder", third$response$action == "answer",
    length(first$sql) == 1L, length(second$sql) == 1L, length(third$sql) == 1L,
    third$response$query_budget$used == 3L, grepl("ask_stats_versions", third$sql[[1]], fixed = TRUE),
    !grepl("2023", third$sql[[1]], fixed = TRUE),
    !grepl(private, jsonlite::toJSON(third$response, auto_unbox = TRUE), fixed = TRUE),
    identical(unlist(third$response$scope$seasons), c(2024L, 2025L)))
  first <- seasonal_request(list(domain = "domestic", question = private))
  second <- seasonal_request(list(domain = "domestic", question = private, clarification_used = TRUE, continuation = first$response$continuation))
  DBI::dbExecute(test_conn, "UPDATE ask_stats_versions SET token=repeat('e',64) WHERE domain='domestic'")
  stale <- seasonal_request(list(domain = "domestic", draft = trend_draft, continuation = second$response$continuation))
  stopifnot(stale$status == 409L, stale$response$code == "archive_changed", length(stale$sql) == 1L,
    grepl("ask_stats_versions", stale$sql[[1]], fixed = TRUE))
  DBI::dbExecute(test_conn, "UPDATE ask_stats_versions SET token='invalid' WHERE domain='domestic'")
  invalid_generation <- seasonal_request(list(domain = "domestic", draft = trend_draft))
  stopifnot(invalid_generation$status == 503L, length(invalid_generation$sql) == 1L,
    is.null(invalid_generation$response$rows), is.null(invalid_generation$response$plan))
  DBI::dbExecute(test_conn, "UPDATE ask_stats_versions SET token=repeat('a',64) WHERE domain='domestic'")

  # Exercise the route and real executor through a compiler seam; the builder is owned separately.
  original_interpreter <- interpret_ask_stats_question
  original_compiler <- compile_ask_stats_builder
  interpret_ask_stats_question <<- function(...) stop("typed path called the interpreter")
  compiled_plan <- list(shape = "threshold_count", entity = list(type = "player", id = 1L, name = "Alex Archer"),
    measure = "points", comparator = ">=", threshold = 30, grain = "match", seasons = 2025L,
    opponent = list(type = "team", id = 202L, name = "Desert Sparks"))
  compile_ask_stats_builder <<- function(draft, domain, catalog) list(status = "ok", plan = compiled_plan)
  typed_request <- function(domain) {
    statements <<- 0L
    start <- length(sql_trace)
    body <- jsonlite::toJSON(list(domain = domain, draft = list(shape = "test seam")), auto_unbox = TRUE)
    response <- ask(list(postBody = body), res)
    list(response = response, sql = tail(sql_trace, length(sql_trace) - start))
  }
  typed <- typed_request("domestic")
  stopifnot(typed$response$action == "answer", is.null(typed$response$question),
    typed$response$query_budget$used == 2L, typed$response$query_budget$maximum == 3L,
    typed$response$plan[[1]]$measure == "points", typed$response$plan[[1]]$opponent$name == "Desert Sparks",
    typed$response$summary$match_count == 1L, typed$response$rows[[1]]$total_value == 31,
    length(typed$sql) == 2L, grepl("SELECT DISTINCT 'player' AS kind", typed$sql[[1]], fixed = TRUE),
    grepl("player_match_stats", typed$sql[[2]], fixed = TRUE))
  compiled_plan <- list(shape = "match_record", entity = list(type = "team", id = 901L, name = "Australian Diamonds"),
    measure = "team_match_score", ranking = "highest", seasons = 2022L,
    competition = "Constellation Cup", opponent = list(type = "team", id = 902L, name = "New Zealand"))
  typed <- typed_request("international")
  stopifnot(typed$response$action == "answer", typed$response$query_budget$maximum == 3L,
    typed$response$plan[[1]]$measure == "team_match_score", typed$response$rows[[1]]$total_value == 65,
    typed$response$scope$competition == "Constellation Cup", length(typed$sql) == 2L)
  interpret_ask_stats_question <<- original_interpreter
  compile_ask_stats_builder <<- original_compiler
  x <- run("How many times did Alex Archer record more than 0 intercepts in a game in the last season?")
  stopifnot(x$execution$match_count == 26L, x$execution$recorded_match_count == 26L,
    identical(unlist(x$response$scope$seasons), 2025L))
  x <- run("What was Liz Watson's highest netPoints in a match in the last season?", "international")
  stopifnot(x$execution$match_count == 2L, x$response$rows[[1]]$total_value == 101,
    identical(unlist(x$response$scope$seasons), 2023L))

  x <- run("What was Alex Archer's highest points in a match against Desert Sparks in 2025?")
  stopifnot(isTRUE(x$response$action == "answer"), x$response$rows[[1]]$total_value == 31, x$statements == 2L)
  x <- run("How many matches did Alex Archer score at least 30 points against Desert Sparks in 2025?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$execution$recorded_match_count == 1L, x$response$scope$opponent == "Desert Sparks",
    identical(unlist(x$response$scope$seasons), 2025L), x$response$rows[[1]]$total_value == 31, x$statements == 2L)
  x <- run("What was Alex Archer's highest intercepts in a match against Desert Sparks in 2024?")
  stopifnot(isTRUE(x$response$action == "answer"), x$execution$match_count == 1L,
    x$response$rows[[1]]$total_value == 5, x$response$rows[[1]]$opponent == "Desert Sparks")
  x <- run("What was Harbour Hawks' highest score against Desert Sparks in 2024?")
  stopifnot(isTRUE(x$response$action == "answer"), x$response$rows[[1]]$total_value == 61)
  x <- run("What was Australian Diamonds' highest score in the last two seasons of the Constellation Cup?", "international")
  stopifnot(isTRUE(x$response$action == "answer"), x$statements == 2L,
    identical(x$execution$seasons_used, 2022L), x$response$rows[[1]]$total_value == 65)

  statements <- 0L
  body <- jsonlite::toJSON(list(domain = "domestic", question = "Show Harbour Hawks score trend from 2024 through 2025."), auto_unbox = TRUE)
  answer <- ask(list(postBody = body), res)
  stopifnot(isTRUE(answer$action == "answer"), statements == 2L, answer$query_budget$used == 2L,
            answer$summary$question_type == "trend")
  statements <- 0L
  body <- jsonlite::toJSON(list(domain = "domestic", question = "How many times did Tahlia Turner record more than 10 netPoints in a game in 2024?"), auto_unbox = TRUE)
  answer <- ask(list(postBody = body), res)
  serialized <- jsonlite::fromJSON(jsonlite::toJSON(answer, auto_unbox = TRUE, null = "null"))
  stopifnot(statements == 2L, serialized$summary$match_count == 0L,
    serialized$summary$recorded_match_count == 0L, identical(serialized$scope$seasons, 2024L),
    grepl("no recorded.*net.?points", serialized$answer, ignore.case = TRUE))
  statements <- 0L
  body <- jsonlite::toJSON(list(domain = "international", question = "Compare Australia's and England's match scores in the 2023 World Cup."), auto_unbox = TRUE)
  answer <- ask(list(postBody = body), res)
  stopifnot(isTRUE(answer$action == "answer"), statements == 2L, answer$query_budget$used == 2L,
    answer$scope$competition == "Netball World Cup", answer$summary$match_count == 24L,
    any(vapply(answer$seasonal_results, function(row) row$entity_id == 901L && row$total_value == 510 && row$matches_played == 12L, logical(1))),
    any(vapply(answer$seasonal_results, function(row) row$entity_id == 903L && row$total_value == 494 && row$matches_played == 12L, logical(1))))

  # Add an older competition season after the unrelated fixture assertions above.
  fixture(c(
    "INSERT INTO international_matches VALUES (8800, 2020, 1, 1, 'Constellation Cup', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 63, 60, '2020-10-12', '2020-10-12');",
    "INSERT INTO international_player_match_stats VALUES (9010, 8800, 2020, 1, 901, 'Australian Diamonds', 'netPoints', 120);",
    "INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played) VALUES (9010, 8800, 901, 2020, 4, 60);",
    "UPDATE international_matches SET player_stats_source='playerStats' WHERE match_id=8800;",
    "UPDATE ask_stats_versions SET token=repeat('c',64) WHERE domain='international';"))
  cases <- list(
    list("What was Liz Watson's highest netPoints in a match in the Constellation Cup?", c(2020L, 2022L), c(8800L, 8801L)),
    list("What was Liz Watson's highest netPoints in a match in the last season of the Constellation Cup?", 2022L, 8801L),
    list("What was Liz Watson's highest netPoints in a match in the last two seasons of the Constellation Cup?", c(2020L, 2022L), c(8800L, 8801L)),
    list("What was Liz Watson's highest netPoints in a match in the 2022 Constellation Cup?", 2022L, 8801L),
    list("How many times did Liz Watson record more than 100 netPoints in a game in the Constellation Cup?", c(2020L, 2022L), 8800L),
    list("What was Australian Diamonds' highest score in the Constellation Cup?", c(2020L, 2022L), c(8801L, 8800L))
  )
  for (case in cases) {
    statements <- 0L
    answer <- request(case[[1]])
    if (!isTRUE(answer$action == "answer")) stop(case[[1]], ": ", answer$action)
    stopifnot(statements == 2L, answer$query_budget$used == statements,
      identical(unlist(answer$scope$seasons), case[[2]]),
      identical(vapply(answer$rows, `[[`, integer(1), "match_id"), case[[3]]),
      isTRUE(answer$scope$competition == "Constellation Cup"))
  }
  statements <- 0L
  answer <- request("What was Australian Diamonds' highest score against England in the Constellation Cup?")
  stopifnot(isTRUE(answer$action == "answer"), statements == 2L, answer$query_budget$used == 2L,
    identical(unlist(answer$scope$seasons), c(2020L, 2022L)), answer$summary$match_count == 0L, !length(answer$rows))

  catalog <- load_ask_stats_catalog(test_conn, "international")
  plan <- interpret_ask_stats_question(cases[[3]][[1]], "international", catalog)$plan[[1]]
  for (bad_catalog in list(NULL, list(competition_seasons = list()),
                           list(competition_seasons = list(`Constellation Cup` = c(2022L, NA_integer_))))) {
    statements <- 0L
    stopifnot(is.null(ask_stats_execute_plan(test_conn, "international", plan, bad_catalog)), statements == 0L)
  }
  stale_plan <- plan
  stale_plan$seasons <- 2023L
  statements <- 0L
  stopifnot(is.null(ask_stats_execute_plan(test_conn, "international", stale_plan, catalog)), statements == 0L)
  stale_plan$seasons <- integer()
  stale_plan$season_window <- NULL
  stale_plan$competition <- "Missing Competition"
  stopifnot(is.null(ask_stats_execute_plan(test_conn, "international", stale_plan, catalog)), statements == 0L)

  # The production interpolator quotes parameter values, including repeated named placeholders.
  payload <- "intercepts'; DROP TABLE matches; --"
  statements <- 0L
  repeated <- query_rows(test_conn, "SELECT ?payload AS first, ?payload AS second", list(payload = payload))
  stopifnot(statements == 1L, identical(repeated$first[[1]], payload), identical(repeated$second[[1]], payload))
  injection_plan <- x$plan
  injection_plan$measure <- payload
  statements <- 0L
  stopifnot(nrow(ask_stats_player_match_record_rows(test_conn, "domestic", injection_plan)) == 0L,
    statements == 1L, DBI::dbExistsTable(test_conn, "matches"))
  plan$measure <- payload
  statements <- 0L
  stopifnot(is.null(ask_stats_execute_plan(test_conn, "domdom", plan)), statements == 0L,
            is.null(ask_stats_execute_plan(test_conn, "domestic", plan)), statements == 0L)
  # Scored fixtures are not final unless their completion status is confirmed.
  fixture(c(
    "INSERT INTO matches VALUES (7101, 2025, 'regular', 4, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 999, 888, 10, 'Arena', '2025-06-01', '2025-06-01', 'scheduled'), (7102, 2025, 'regular', 4, 2, 101, 202, 'Harbour Hawks', 'Desert Sparks', 998, 887, 10, 'Arena', '2025-06-02', '2025-06-02', NULL), (7103, 2027, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 997, 886, 10, 'Arena', '2027-06-01', '2027-06-01', 'unknown');",
    "INSERT INTO player_match_stats SELECT 1, match_id, season, round_number, 101, 'Harbour Hawks', stat, 999 FROM matches CROSS JOIN (VALUES ('intercepts'), ('points')) AS v(stat) WHERE match_id IN (7101, 7102, 7103);",
    "INSERT INTO player_match_participation SELECT 1, match_id, season, round_number, 101, 'Harbour Hawks' FROM matches WHERE match_id IN (7101, 7102, 7103);",
    "INSERT INTO team_match_stats SELECT 101, match_id, season, round_number, 'Harbour Hawks', 'intercepts', 999 FROM matches WHERE match_id IN (7101, 7102, 7103);"))
  catalog <- load_ask_stats_catalog(test_conn, "domestic")
  stopifnot(identical(catalog$seasons, c(2024L, 2025L)))
  for (case in list(
    list("Highest single-game intercepts all time", 29L, 9),
    list("What was Alex Archer's highest intercepts in a match in 2025?", 26L, 9),
    list("How many times did Alex Archer record more than 0 intercepts in a game?", 27L, NULL),
    list("What was Harbour Hawks' highest score against Desert Sparks in 2025?", 26L, 60),
    list("Show Alex Archer intercepts by season from 2024 through 2025.", 27L, NULL),
    list("Show Alex Archer points by season from 2024 through 2025.", 2L, NULL),
    list("Compare Alex Archer and Tahlia Turner in intercepts across 2024 and 2025.", 29L, NULL),
    list("Show Harbour Hawks intercepts by season from 2024 through 2025.", 2L, NULL),
    list("Show Harbour Hawks score trend from 2024 through 2025.", 27L, NULL),
    list("Compare Harbour Hawks and Desert Sparks in match scores across 2024 and 2025.", 54L, NULL))) {
    out <- run(case[[1]])
    stopifnot(out$response$action == "answer", out$statements == 2L,
      out$response$query_budget$maximum == 3L, out$execution$match_count == case[[2]],
      !any(out$execution$rows$match_id %in% c(7101L, 7102L, 7103L)),
      identical(unlist(out$response$scope$seasons), c(2024L, 2025L)) || identical(unlist(out$response$scope$seasons), 2025L),
      grepl("complete", out$response$scope$coverage, ignore.case = TRUE))
    if (!is.null(case[[3]])) stopifnot(out$response$rows[[1]]$total_value == case[[3]])
  }
  latest <- run("How many times did Alex Archer record more than 0 intercepts in a game in the last season?")
  stopifnot(latest$execution$match_count == 26L, identical(unlist(latest$response$scope$seasons), 2025L))
  fixture(c(
    "INSERT INTO players VALUES (3, 'Casey Unknown', 'Casey Unknown', 'C. Unknown');",
    "INSERT INTO player_match_stats VALUES (3, 7102, 2025, 4, 101, 'Harbour Hawks', 'intercepts', 12);",
    "INSERT INTO player_match_participation VALUES (3, 7102, 2025, 4, 101, 'Harbour Hawks');",
    "INSERT INTO matches VALUES (7104, 2022, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 40, 35, 10, 'Arena', '2022-06-01', '2022-06-01', 'complete');",
    "UPDATE ask_stats_versions SET token=repeat('d',64) WHERE domain='domestic';"))
  for (question in c("What was Casey Unknown's highest intercepts in a match in 2025?",
    "How many times did Casey Unknown record more than 0 intercepts in a game in 2025?",
    "Show Casey Unknown intercepts by season in 2025.")) {
    out <- run(question)
    stopifnot(out$response$action == "answer", out$execution$match_count == 0L,
      !length(out$response$rows), grepl("unknown completion status.*excluded", out$response$scope$coverage),
      out$statements == 2L)
  }
  all_seasons <- run("Highest single-game intercepts all time")
  stopifnot(identical(unlist(all_seasons$response$scope$seasons), c(2022L, 2024L, 2025L)),
    all(all_seasons$execution$rows$season %in% unlist(all_seasons$response$scope$seasons)))
  statements <- 0L
  body <- function(question, used = FALSE, continuation = NULL) {
    value <- list(domain = "domestic", question = question, clarification_used = used)
    if (!is.null(continuation)) value$continuation <- continuation
    jsonlite::toJSON(value, auto_unbox = TRUE)
  }
  first <- ask(list(postBody = body("What was Alex Archer's intercepts?")), res)
  second <- ask(list(postBody = body("What was Alex Archer's highest intercepts in a match in the last season?", TRUE, first$continuation)), res)
  stopifnot(first$action == "clarify", second$action == "answer", statements == 2L,
    first$query_budget$used == 1L, second$query_budget$used == 2L,
    identical(unlist(second$scope$seasons), 2025L))

  # The scoped player relation fails closed when its provenance column is unavailable.
  DBI::dbExecute(test_conn, "ALTER TABLE international_matches DROP COLUMN player_stats_source")
  .ask_stats_cache$entries <- list()
  for (question in c("What was Liz Watson's highest netPoints in a match?",
    "How many times did Liz Watson record exactly 0 netPoints in a game?",
    "What was the Diamonds' highest score in the Constellation Cup?")) {
    res$status <- 200L
    out <- route_request(question, "international")
    stopifnot(identical(res$status, 503L), !is.null(out$response$error))
  }

  # Removing the column must produce a safe handoff, not an empty-data answer or SQL error.
  DBI::dbExecute(test_conn, "ALTER TABLE matches DROP COLUMN match_status")
  for (question in c("Highest single-game intercepts all time",
    "What was Alex Archer's highest intercepts in a match in 2025?",
    "How many times did Alex Archer record more than 0 intercepts in a game?",
    "What was Harbour Hawks' highest score against Desert Sparks in 2025?",
    "Show Alex Archer intercepts by season from 2024 through 2025.",
    "Compare Alex Archer and Tahlia Turner in intercepts across 2024 and 2025.",
    "Show Harbour Hawks intercepts by season from 2024 through 2025.",
    "Show Harbour Hawks score trend from 2024 through 2025.")) {
    out <- route_request(question)
    stopifnot(out$response$action == "builder", grepl("cannot confirm", out$response$reason),
      !length(out$response$rows), length(out$sql) == 2L,
      out$response$query_budget$used == 2L, out$response$query_budget$maximum == 3L)
  }
  missing_status <- seasonal_request(list(domain = "domestic", draft = trend_draft))
  stopifnot(missing_status$response$action == "builder", grepl("cannot confirm", missing_status$response$reason),
    !length(missing_status$response$rows), length(missing_status$sql) == 2L,
    missing_status$response$query_budget$used == 2L, is.null(missing_status$response$question))
  # The corpus is isolated from the adversarial match-level fixture above.
  corpus_schema <- DBI::dbQuoteIdentifier(test_conn, basename(tempfile("ask_corpus_test_")))
  DBI::dbExecute(test_conn, paste("CREATE SCHEMA", corpus_schema))
  on.exit(DBI::dbExecute(test_conn, paste("DROP SCHEMA", corpus_schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(test_conn, paste("SET search_path TO", corpus_schema))
  .ask_stats_cache$entries <- list()
  ask_stats_clear_continuations()
  for (file in c("scripts/ci_postgres_fixture.sql", "scripts/fixtures/ask-stats-v1-postgres.sql")) {
    sql <- paste(readLines(file, warn = FALSE), collapse = "\n")
    tryCatch(DBI::dbExecute(test_conn, sql, immediate = TRUE), error = function(e) {
      DBI::dbExecute(test_conn, "ROLLBACK")
      stop(e)
    })
  }
  corpus <- lapply(readLines("scripts/fixtures/ask-stats-v1.jsonl"), jsonlite::fromJSON, simplifyVector = FALSE)
  cases <- setNames(corpus, vapply(corpus, `[[`, character(1), "id"))
  corpus_request <- function(id) {
    case <- cases[[id]]
    out <- route_request(case$question, case$domain)
    wire <- jsonlite::fromJSON(jsonlite::toJSON(out$response, auto_unbox = TRUE, null = "null"), simplifyVector = FALSE)
    stopifnot(wire$action == "answer", wire$status == "supported", length(out$sql) == 2L,
      grepl("SELECT DISTINCT 'player' AS kind", out$sql[[1]], fixed = TRUE),
      wire$query_budget$used == 2L, wire$query_budget$maximum == 3L)
    wire
  }
  corpus_alias <- route_request("How many times did Beth Collins record more than 100 netPoints in a game?")
  stopifnot(corpus_alias$response$action == "answer", length(corpus_alias$sql) == 2L,
    corpus_alias$response$query_budget$used == 2L, is.null(corpus_alias$response$plan[[1]]$entity$id),
    corpus_alias$response$plan[[1]]$entity$name == "Liz Watson", corpus_alias$response$summary$match_count == 3L,
    length(corpus_alias$response$rows) > 0L,
    all(vapply(corpus_alias$response$rows, `[[`, integer(1), "player_id") == 11001L),
    grepl("stats.player_id = 11001", corpus_alias$sql[[2]], fixed = TRUE))
  d04 <- corpus_request("D04")
  stopifnot(d04$summary$match_count == 2L,
    setequal(vapply(d04$rows, `[[`, integer(1), "match_id"), c(11024L, 11324L)),
    setequal(vapply(d04$rows, `[[`, numeric(1), "total_value"), c(10, 9)))
  d06 <- corpus_request("D06")
  stopifnot(d06$results[[1]]$squad_name == "Sunshine Coast Lightning", d06$results[[1]]$total_value == 8,
    any(vapply(d06$rows, function(row) row$match_id == 11425L && row$total_value == 8, logical(1))))
  d11 <- corpus_request("D11")
  stopifnot(d11$summary$match_count == 1L, d11$summary$performance_count == 1L, length(d11$rows) == 1L,
    d11$rows[[1]]$match_id == 11325L, d11$rows[[1]]$player_name == "Grace Nweke",
    d11$rows[[1]]$points == 50, d11$rows[[1]]$gain == 5,
    d11$parsed$stat == "gain", d11$parsed$conditions[[1]]$measure == "points",
    d11$parsed$conditions[[2]]$measure == "gain", d11$rows[[1]]$measure == "gain",
    d11$rows[[1]]$stat_label == "Gains", d11$rows[[1]]$total_value == 5)
  group_invalid <- route_request("Which players had at least 8 gains in 2024 while wearing bibs?")
  stopifnot(group_invalid$response$action == "builder", length(group_invalid$sql) == 1L,
    grepl("SELECT DISTINCT 'player' AS kind", group_invalid$sql[[1]], fixed = TRUE),
    group_invalid$response$query_budget$used == 1L, !length(group_invalid$response$rows))
  i04 <- corpus_request("I04")
  stopifnot(i04$results[[1]]$player_name == "Liz Watson", i04$results[[1]]$total_value == 26,
    i04$results[[1]]$matches_played == 2L,
    setequal(vapply(i04$rows, `[[`, integer(1), "match_id"), c(8802L, 19023L)))
  i09 <- corpus_request("I09")
  stopifnot(i09$results[[1]]$player_name == "Jane Smith", i09$results[[1]]$total_value == 115,
    i09$rows[[1]]$match_id == 19024L)
  i10 <- corpus_request("I10")
  stopifnot(i10$scope$competition == "Netball World Cup", i10$summary$match_count == 15L,
    any(vapply(i10$seasonal_results, function(row) row$entity_id == 901L && row$total_value == 385 && row$matches_played == 8L, logical(1))),
    any(vapply(i10$seasonal_results, function(row) row$entity_id == 903L && row$total_value == 299 && row$matches_played == 7L, logical(1))),
    any(vapply(i10$rows, function(row) row$match_id == 19023L && row$squad_name == "Australian Diamonds" && row$total_value == 75, logical(1))),
    any(vapply(i10$rows, function(row) row$match_id == 8802L && row$squad_name == "England" && row$total_value == 65, logical(1))))
  # A group word that is also a shared alias must remain a group, not a player choice.
  DBI::dbExecute(test_conn, "UPDATE international_players SET short_display_name = 'Players' WHERE player_id IN (9010, 9012)")
  group_question <- "Compare every Australian Diamonds players with every Super Netball players on netPoints since 2023."
  group <- route_request(group_question, "international")
  stopifnot(group$response$action == "builder", length(group$sql) == 1L,
    group$response$query_budget$used == 1L, !length(group$response$rows),
    identical(group$response$builder_prefill$question, group_question))
  cat("Ask the Stats runtime PostgreSQL regression checks passed.\n")
}
main()
source("scripts/test_ask_stats_continuation.R")
