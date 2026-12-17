#!/usr/bin/env Rscript

source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_runtime.R")
source("R/ask_stats_builder.R")
source("R/ask_stats_international_seasonal.R")
source("scripts/fixtures/ask-stats-unit-query-seam.R")

main <- function() {
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(conn, basename(tempfile("ask_team_test_")))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", schema))
  on.exit(DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(conn, paste("SET search_path TO", schema))
  fixture <- function(sql) for (statement in sql) DBI::dbExecute(conn, statement)
  fixture(c(
    "CREATE TABLE ask_stats_versions (domain text PRIMARY KEY, token text NOT NULL)",
    "INSERT INTO ask_stats_versions VALUES ('domestic', repeat('a',64)), ('international', repeat('b',64))",
    "CREATE TABLE players (player_id integer, canonical_name text, player_name text, short_display_name text)",
    "CREATE TABLE player_aliases (player_id integer, alias_name text, alias_search_name text)",
    "CREATE TABLE teams (squad_id integer, squad_name text, squad_code text, squad_nickname text)",
    "CREATE TABLE matches (match_id integer, season integer, round_number integer, home_squad_id integer, home_squad_name text, away_squad_id integer, away_squad_name text, home_score integer, away_score integer, local_start_time timestamptz)",
    "CREATE TABLE player_match_stats (stat text, match_value numeric)",
    "CREATE TABLE team_match_stats (stat text, match_value numeric)",
    "CREATE TABLE international_players (LIKE players)",
    "CREATE TABLE international_teams (LIKE teams)",
    "CREATE TABLE international_matches (LIKE matches INCLUDING ALL)",
    "ALTER TABLE international_matches ADD COLUMN match_status text, ADD COLUMN competition_name text, ADD COLUMN utc_start_time timestamptz, ADD COLUMN application_source text DEFAULT 'fixture', ADD COLUMN player_stats_source text",
    "CREATE TABLE public_senior_womens_national_sides (application_source text, squad_id integer, squad_name text, nation text, canonical_id integer, display_name text)",
    "INSERT INTO public_senior_womens_national_sides VALUES ('fixture',11,'Australian Diamonds','Australia',11,'Australian Diamonds'),('fixture',12,'New Zealand','New Zealand',12,'New Zealand'),('fixture',13,'England','England',13,'England')",
    "ALTER TABLE matches ADD COLUMN match_status text DEFAULT 'complete'",
    "CREATE TABLE international_player_match_stats (player_id integer, match_id integer, season integer, squad_id integer, stat text, match_value numeric)",
    "CREATE TABLE international_player_match_participation (player_id integer, match_id integer, season integer, squad_id integer, minutes_played numeric, quarters_played integer)",
    "INSERT INTO teams VALUES (1,'Melbourne Vixens','VIX','Vixens'),(2,'NSW Swifts','SWI','Swifts'),(3,'Queensland Firebirds','FIR','Firebirds')",
    "INSERT INTO international_teams VALUES (11,'Australian Diamonds','AUS','Diamonds'),(12,'New Zealand','NZL','Silver Ferns'),(13,'England','ENG','Roses')",
    "INSERT INTO matches VALUES (101,2024,1,1,'Melbourne Vixens',2,'NSW Swifts',70,66,'2024-01-01'),(102,2024,2,2,'NSW Swifts',1,'Melbourne Vixens',65,70,'2024-02-01'),(103,2024,3,1,'Melbourne Vixens',2,'NSW Swifts',70,70,'2024-03-01'),(104,2024,4,1,'Melbourne Vixens',3,'Queensland Firebirds',40,60,'2024-04-01'),(105,2025,1,2,'NSW Swifts',1,'Melbourne Vixens',73,75,'2025-01-01'),(106,2025,2,1,'Melbourne Vixens',2,'NSW Swifts',50,50,'2025-02-01'),(107,2025,3,1,'Melbourne Vixens',2,'NSW Swifts',99,NULL,'2025-03-01')",
    "INSERT INTO matches SELECT 200+n,2026,n,1,'Melbourne Vixens',2,'NSW Swifts',60,50,'2026-01-01' FROM generate_series(1,25) n",
    "INSERT INTO matches VALUES (108,2024,5,1,'Melbourne Vixens',2,'NSW Swifts',100,20,'2024-05-01','scheduled'), (109,2024,6,1,'Melbourne Vixens',2,'NSW Swifts',100,20,'2024-06-01',NULL)",
    "INSERT INTO international_matches VALUES (301,2023,1,11,'Australian Diamonds',12,'New Zealand',75,68,'2023-01-01','complete','Netball World Cup','2023-01-01'),(302,2023,2,12,'New Zealand',11,'Australian Diamonds',60,60,'2023-02-01','complete','Netball World Cup','2023-02-01'),(303,2023,3,12,'New Zealand',11,'Australian Diamonds',55,70,'2023-03-01','scheduled','Netball World Cup','2023-03-01'),(304,2023,4,11,'Australian Diamonds',12,'New Zealand',70,NULL,'2023-04-01','complete','Netball World Cup','2023-04-01'),(305,2023,5,11,'Australian Diamonds',12,'New Zealand',80,70,'2023-05-01','complete','Constellation Cup','2023-05-01'),(306,2024,1,13,'England',11,'Australian Diamonds',72,70,'2024-01-01','complete','Netball World Cup','2024-01-01')"
  ))
  definitions <- parse("api/plumber.R")
  for (name in c("json_scalar", "record_to_scalars", "rows_to_records", "ask_stats_handoff_prefill")) {
    definition <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
    stopifnot(length(definition) == 1L)
    eval(definition[[1]], .GlobalEnv)
  }
  statements <- 0L
  .ask_team_trace <<- function() { statements <<- statements + 1L }
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"), tracer = quote(.ask_team_trace()), print = FALSE)
  on.exit({ untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI")); rm(.ask_team_trace, envir = .GlobalEnv) }, add = TRUE)
  run <- function(question, domain = "domestic") {
    statements <<- 0L
    catalog <- load_ask_stats_catalog(conn, domain)
    interpreted <- interpret_ask_stats_question(question, domain, catalog)
    if (!identical(interpreted$action, "answer")) return(list(action = interpreted$action, statements = statements))
    plan <- interpreted$plan[[1]]
    execution <- ask_stats_execute_plan(conn, domain, plan, catalog)
    if (is.null(execution)) return(list(action = "builder", plan = plan, statements = statements))
    response <- ask_stats_query_response(question, domain, plan, execution, catalog$seasons)
    stopifnot(statements == 2L, response$query_budget$used == 2L)
    list(action = as.character(response$action), response = response, execution = execution, plan = plan, catalog = catalog, statements = statements)
  }
  ids <- function(x) vapply(x$response$rows, `[[`, integer(1), "match_id")
  x <- run("How many times did the Vixens beat the Swifts in 2024?")
  stopifnot(x$action == "answer", x$response$summary$question_type == "team_wins", x$response$parsed$intent_type == "count", x$response$parsed$stat == "points", x$response$summary$match_count == 2L, x$response$summary$recorded_match_count == 3L, setequal(ids(x), c(101L,102L)), all(vapply(x$response$rows, `[[`, numeric(1), "total_value") == 70), x$response$rows[[1]]$opponent == "NSW Swifts", grepl("2.*3", x$response$answer), x$response$scope$opponent == "NSW Swifts")
  x <- run("How many matches did the Vixens score exactly 70 points in during 2024?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 3L, x$response$summary$recorded_match_count == 4L, setequal(ids(x), c(101L,102L,103L)), x$response$parsed$comparison == "=", x$response$parsed$threshold == 70)
  score_plan <- x$plan
  for (case in list(list(">", 70, 0L), list(">=", 70, 3L), list("=", 70, 3L), list("<", 70, 1L), list("<=", 70, 4L))) {
    score_plan$comparator <- case[[1]]; score_plan$threshold <- case[[2]]; statements <- 0L
    e <- ask_stats_execute_plan(conn, "domestic", score_plan, x$catalog)
    stopifnot(statements == 1L, e$match_count == case[[3]], e$recorded_match_count == 4L)
  }
  x <- run("How many Vixens matches were decided by fewer than five points in 2025?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 1L, x$response$summary$recorded_match_count == 1L, identical(ids(x), 105L), x$response$rows[[1]]$total_value == 2, x$response$rows[[1]]$squad_name == "Melbourne Vixens", grepl("decisive", x$response$answer, ignore.case = TRUE))
  x <- run("How many times did Australia beat New Zealand in the 2023 World Cup?", "international")
  stopifnot(x$action == "answer", x$response$summary$match_count == 1L, x$response$summary$recorded_match_count == 2L, identical(ids(x), 301L), x$response$rows[[1]]$competition_name == "Netball World Cup", x$response$rows[[1]]$total_value == 75, x$response$scope$competition == "Netball World Cup", grepl("catalogues only", x$response$scope$coverage), !grepl("participation", x$response$scope$coverage), x$response$parsed$intent_type == "count")
  international_win <- x
  typed_draft <- list(shape = "team_wins", entity = list(type = "team", name = "Diamonds"),
    opponent = list(type = "team", name = "Silver Ferns"), measure = "wins", seasons = list(2023L, 2024L), competition = "Netball World Cup")
  typed <- compile_ask_stats_builder(typed_draft, "international", x$catalog)$plan
  stopifnot(ask_stats_international_typed_wins_supported(typed, x$catalog))
  statements <- 0L
  e <- ask_stats_execute_plan(conn, "international", typed, x$catalog)
  r <- ask_stats_query_response(NULL, "international", typed, e, x$catalog$seasons, typed = TRUE)
  stopifnot(statements == 1L, r$summary$match_count == 1L, r$summary$recorded_match_count == 2L,
    r$rows[[1]]$match_id == 301L, identical(unlist(r$scope$seasons), 2023:2024), r$scope$competition == "Netball World Cup")
  for (change in list(list(extra = TRUE), list(ranking = "lowest"), list(measure = "team_match_score"),
      list(grain = "match"), list(competition = "netball world cup"), list(competition = "unknown"),
      list(opponent = typed$entity), list(opponent = list(type = "team", id = 13L, name = "New Zealand")),
      list(seasons = c(2024L, 2023L)), list(seasons = 2099L), list(seasons = numeric()),
      list(conditions = list(list(measure = "gain"))), list(season_window = list(kind = "latest_available", count = 2L)))) {
    candidate <- typed; candidate[names(change)] <- change; statements <- 0L
    stopifnot(!ask_stats_international_typed_wins_supported(candidate, x$catalog), statements == 0L)
  }
  ambiguous <- x$catalog; other <- which(ambiguous$teams$id != typed$entity$id)[[1]]
  ambiguous$teams$aliases[[other]] <- c(ambiguous$teams$aliases[[other]], typed$entity$name)
  stopifnot(!ask_stats_international_typed_wins_supported(typed, ambiguous))
  empty <- typed; empty$seasons <- 2024L
  statements <- 0L
  e <- ask_stats_execute_plan(conn, "international", empty, x$catalog)
  r <- ask_stats_query_response(NULL, "international", empty, e, x$catalog$seasons, typed = TRUE)
  stopifnot(statements == 1L, r$summary$match_count == 0L, r$summary$recorded_match_count == 0L,
    !length(r$rows), grepl("no recorded", r$answer, ignore.case = TRUE), r$scope$competition == "Netball World Cup")
  x <- run("How many times did New Zealand beat Australia in the 2023 World Cup?", "international")
  stopifnot(x$action == "answer", x$response$summary$match_count == 0L,
    x$response$summary$recorded_match_count == 2L, !length(x$response$rows))
  x <- run("How many Australia matches were decided by fewer than five points in 2023?", "international")
  stopifnot(x$action == "answer", x$response$summary$match_count == 0L,
    x$response$summary$recorded_match_count == 2L, !length(x$response$rows), grepl("Draws are excluded", x$response$answer))
  x <- run("How many matches did Australia score exactly 70 points in during 2024?", "international")
  stopifnot(x$action == "answer", x$response$summary$match_count == 1L, x$response$summary$recorded_match_count == 1L,
    identical(ids(x), 306L), x$response$rows[[1]]$squad_name == "Australian Diamonds", x$response$rows[[1]]$opponent == "England")
  x <- run("How many Australia matches were decided by fewer than five points in 2024?", "international")
  stopifnot(x$action == "answer", x$response$summary$match_count == 1L, x$response$summary$recorded_match_count == 1L,
    identical(ids(x), 306L), x$response$rows[[1]]$total_value == 2, x$response$rows[[1]]$opponent_score == 72)
  # Competition and opponent filters apply before counts, including in empty result sets.
  score_plan <- x$plan
  score_plan$measure <- "team_match_score"; score_plan$comparator <- "="; score_plan$threshold <- 75
  score_plan$seasons <- 2023L; score_plan$opponent <- international_win$plan$opponent
  score_plan$competition <- "Netball World Cup"
  statements <- 0L
  e <- ask_stats_execute_plan(conn, "international", score_plan, international_win$catalog)
  stopifnot(statements == 1L, e$match_count == 1L, e$recorded_match_count == 2L, e$rows$match_id[[1]] == 301L)
  score_plan$threshold <- 80
  statements <- 0L
  e <- ask_stats_execute_plan(conn, "international", score_plan, international_win$catalog)
  stopifnot(statements == 1L, e$match_count == 0L, e$recorded_match_count == 2L, nrow(e$rows) == 0L)
  score_plan$competition <- "Netball World Cup'; DROP TABLE international_matches; --"
  statements <- 0L
  e <- ask_stats_execute_plan(conn, "international", score_plan, international_win$catalog)
  stopifnot(statements == 1L, e$match_count == 0L, e$recorded_match_count == 0L, DBI::dbExistsTable(conn, "international_matches"))
  x <- run("How many times did the Vixens beat the Swifts in 2026?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 25L, x$response$summary$recorded_match_count == 25L, length(x$response$rows) == 20L, x$response$summary$evidence_truncated)
  x <- run("How many times did the Swifts beat the Vixens in 2024?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 0L, x$response$summary$recorded_match_count == 3L, !length(x$response$rows), grepl("0", x$response$answer))
  x <- run("How many times did the Firebirds beat the Swifts in 2024?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 0L, x$response$summary$recorded_match_count == 0L, !length(x$response$rows), grepl("no recorded", x$response$answer, ignore.case = TRUE))
  x <- run("How many matches did the Vixens score exactly 99 points in during 2024?")
  stopifnot(x$action == "answer", x$response$summary$match_count == 0L, x$response$summary$recorded_match_count == 4L, !length(x$response$rows))
  x <- run("How many Vixens matches were decided by fewer than five points in 2025?")
  p <- x$plan
  for (case in list(list("<", 5, 1L), list("<=", 2, 1L), list("=", 0, 0L), list(">", 2, 0L), list(">=", 2, 1L))) {
    p$comparator <- case[[1]]; p$threshold <- case[[2]]
    statements <- 0L
    e <- ask_stats_execute_plan(conn, "domestic", p, x$catalog)
    stopifnot(statements == 1L, e$match_count == case[[3]], e$recorded_match_count == 1L)
  }
  for (change in list(list(comparator = ">= 0; DROP TABLE matches; --"), list(threshold = NA_real_), list(threshold = Inf), list(team_filter = list(type="team", id=1L, name="Melbourne Vixens")), list(conditions = list(list(measure="gain"))), list(opponent = list(type="team", name="missing")), list(competition = "Netball World Cup"), list(grain = "season"), list(seasons = c(2025, NA)), list(season_window = list(kind = "latest_available", count = 1L)), list(opponent = list(type="team", id=1L, name="Melbourne Vixens")), list(location = "home"))) {
    candidate <- p; candidate[names(change)] <- change; statements <- 0L
    stopifnot(is.null(ask_stats_execute_plan(conn, "domestic", candidate, x$catalog)), statements == 0L)
  }
  for (q in c("How many times did the Vixens beat the Swifts in 2024 by more than ten points?", "How many Vixens matches were decided by fewer than five points in 2025 after extra time?", "How many matches did the Vixens score exactly 70 points in during 2024 on neutral courts?")) {
    y <- run(q); stopifnot(y$action != "answer")
  }
  route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
  stopifnot(length(route) == 1L)
  ask <- eval(route[[1]])
  get_db_conn <<- function() conn
  handle_request_error <<- function(error, res) stop(error)
  res <- new.env(parent = emptyenv())
  for (case in list(list("domestic", "How many times did the Vixens beat the Swifts in 2024?", 2L),
                    list("domestic", "How many matches did the Vixens score exactly 70 points in during 2024?", 3L),
                    list("domestic", "How many Vixens matches were decided by fewer than five points in 2025?", 1L),
                    list("international", "How many times did Australia beat New Zealand in the 2023 World Cup?", 1L))) {
    statements <- 0L
    body <- jsonlite::toJSON(list(domain = case[[1]], question = case[[2]]), auto_unbox = TRUE)
    answer <- ask(list(postBody = body), res)
    serialized <- jsonlite::fromJSON(jsonlite::toJSON(answer, auto_unbox = TRUE, null = "null"), simplifyVector = FALSE)
    stopifnot(statements == 2L, serialized$action == "answer", serialized$parsed$intent_type == "count",
      serialized$summary$match_count == case[[3]], serialized$query_budget$used == 2L,
      length(serialized$rows) == case[[3]])
  }
  # The existing corpus fixture lacks domestic status; do not treat scores alone as final.
  DBI::dbExecute(conn, "ALTER TABLE matches DROP COLUMN match_status")
  x <- run("How many times did the Vixens beat the Swifts in 2024?")
  stopifnot(x$action == "builder", x$statements == 2L,
    grepl("cannot confirm", x$response$reason), !length(x$response$rows))
  cat("Ask the Stats team shape PostgreSQL checks passed.\n")
}
main()
