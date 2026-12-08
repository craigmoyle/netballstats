#!/usr/bin/env Rscript
# Real /ask handler and DBI send seam, using only a disposable PostgreSQL schema.
for (package in c("DBI", "RPostgres", "jsonlite", "openssl")) {
  if (!requireNamespace(package, quietly = TRUE)) stop("Required package missing: ", package)
}
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_runtime.R")
source("R/ask_stats_builder.R")
source("R/ask_stats_rankings.R")
source("R/ask_stats_international_seasonal.R")

definitions <- parse("api/plumber.R")
for (name in c("json_scalar", "record_to_scalars", "rows_to_records", "ask_stats_handoff_prefill", "api_log", "database_unavailable")) {
  expr <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
  stopifnot(length(expr) == 1L)
  eval(expr[[1]], .GlobalEnv)
}
route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
stopifnot(length(route) == 1L)
ask <- eval(route[[1]])

encode <- function(x) jsonlite::toJSON(x, auto_unbox = TRUE, null = "null")
normalize <- function(x) jsonlite::fromJSON(encode(x), simplifyVector = FALSE)
contains <- function(actual, expected) {
  if (!is.list(expected)) return(identical(actual, expected) || isTRUE(all.equal(actual, expected)))
  if (!is.list(actual)) return(FALSE)
  if (!is.null(names(expected))) return(all(vapply(names(expected), function(k) k %in% names(actual) && contains(actual[[k]], expected[[k]]), logical(1))))
  length(actual) == length(expected) && all(vapply(seq_along(expected), function(i) contains(actual[[i]], expected[[i]]), logical(1)))
}
team <- function(name) list(type = "team", name = name)
player <- function(name) list(type = "player", name = name)
leader <- function(type, measure, ranking, year) list(shape = "leaderboard", entity = list(type = type), measure = measure, ranking = ranking, seasons = list(year))
turnovers <- leader("teams", "generalPlayTurnovers", "lowest", 2025L)
diamonds <- leader("players", "goalAssists", "highest", 2023L)
diamonds$team_filter <- team("Australian Diamonds")
trend <- function(entity, measure, years) list(shape = "trend", entity = entity, measure = measure, grain = "season", seasons = as.list(years))
cases <- list(
  B01 = list(draft = turnovers, first = list(squad_name = "Sunshine Coast Lightning", total_value = 8), evidence = list(list(match_id = 11425, squad_name = "Sunshine Coast Lightning", total_value = 8)), table = "team_match_stats"),
  B02 = list(draft = trend(player("Liz Watson"), "feeds", 2023:2025), summary = 5, seasonal = list(
    list(entity_id = 11001, season = 2023, total_value = 24, matches_played = 1, average_per_match = 24),
    list(entity_id = 11001, season = 2024, total_value = 50, matches_played = 2, average_per_match = 25),
    list(entity_id = 11001, season = 2025, total_value = 47, matches_played = 2, average_per_match = 23.5)), evidence = list(
    list(match_id = 11023, player_name = "Liz Watson", total_value = 24), list(match_id = 11024, player_name = "Liz Watson", total_value = 30),
    list(match_id = 11124, player_name = "Liz Watson", total_value = 20), list(match_id = 11025, player_name = "Liz Watson", total_value = 32),
    list(match_id = 11125, player_name = "Liz Watson", total_value = 15)), table = "player_match_stats"),
  B03 = list(draft = diamonds, first = list(player_name = "Liz Watson", total_value = 26), evidence = list(
    list(match_id = 8802, player_name = "Liz Watson", total_value = 15), list(match_id = 19023, player_name = "Liz Watson", total_value = 11)), table = "international_player_match_stats"),
  B04 = list(draft = trend(team("Melbourne Vixens"), "team_match_score", 2024:2025), summary = 6, seasonal = list(
    list(entity_id = 1101, season = 2024, total_value = 195, matches_played = 3, average_per_match = 65),
    list(entity_id = 1101, season = 2025, total_value = 230, matches_played = 3)), evidence = list(
    list(match_id = 11024, squad_name = "Melbourne Vixens", total_value = 70), list(match_id = 11124, squad_name = "Melbourne Vixens", total_value = 70),
    list(match_id = 11224, squad_name = "Melbourne Vixens", total_value = 55), list(match_id = 11025, squad_name = "Melbourne Vixens", total_value = 75),
    list(match_id = 11125, squad_name = "Melbourne Vixens", total_value = 80), list(match_id = 11225, squad_name = "Melbourne Vixens", total_value = 75)), table = "matches"),
  B05 = list(draft = turnovers, first = list(squad_name = "Sunshine Coast Lightning", total_value = 8), evidence = list(list(match_id = 11425, squad_name = "Sunshine Coast Lightning", total_value = 8)), table = "team_match_stats"),
  B06 = list(draft = leader("players", "goals", "highest", 2023L), first = list(player_name = "Liz Watson", total_value = 50), evidence = list(list(match_id = 8802, player_name = "Liz Watson", total_value = 50)), table = "international_player_match_stats")
)

main <- function() {
  dbname <- Sys.getenv("ASK_STATS_TEST_PGDATABASE")
  host <- Sys.getenv("PGHOST")
  if (!identical(dbname, "ask_stats_corpus") || !host %in% c("127.0.0.1", "localhost", "::1") || !nzchar(Sys.getenv("PGPORT"))) {
    stop("Use an explicitly configured loopback disposable ask_stats_corpus database and PGPORT.")
  }
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = dbname)
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(conn, basename(tempfile("ask_handoff_corpus_")))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", schema))
  fixtures_loaded <- FALSE
  on.exit({
    # A fixture error can leave its explicit transaction aborted.
    if (!fixtures_loaded) DBI::dbExecute(conn, "ROLLBACK")
    DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE"))
  }, add = TRUE, after = FALSE)
  DBI::dbExecute(conn, paste("SET search_path TO", schema))
  for (file in c("scripts/ci_postgres_fixture.sql", "scripts/fixtures/ask-stats-v1-postgres.sql")) {
    DBI::dbExecute(conn, paste(readLines(file, warn = FALSE), collapse = "\n"), immediate = TRUE)
  }
  fixtures_loaded <- TRUE
  get_db_conn <<- function() conn
  statements <- character()
  logs <- character()
  .handoff_corpus_trace <<- function(sql) statements <<- c(statements, sql)
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"), tracer = quote(.handoff_corpus_trace(statement)), print = FALSE)
  on.exit({ untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI")); rm(.handoff_corpus_trace, envir = .GlobalEnv) }, add = TRUE, after = FALSE)
  request <- function(body) {
    statements <<- character()
    res <- new.env(parent = emptyenv()); res$status <- 200L
    result <- withCallingHandlers(ask(list(postBody = encode(body), REMOTE_ADDR = "127.0.0.1"), res), message = function(m) {
      logs <<- c(logs, conditionMessage(m)); invokeRestart("muffleMessage")
    })
    list(status = res$status, body = normalize(result), sql = statements)
  }
  corpus <- lapply(readLines("scripts/fixtures/ask-stats-v1.jsonl", warn = FALSE), jsonlite::fromJSON, simplifyVector = FALSE)
  selected <- Filter(function(x) x$id %in% names(cases), corpus)
  stopifnot(identical(vapply(selected, `[[`, character(1), "id"), names(cases)))
  tokens <- character()
  handoff <- function(c) {
    x <- request(list(domain = c$domain, question = c$question, clarification_used = FALSE))
    b <- x$body; prefill <- b$builder_prefill; interpreted <- prefill$interpreted
    stopifnot(x$status == 200L, b$action == "builder", b$status == "parse_help_needed", prefill$domain == c$domain,
      prefill$question == c$question, length(b$rows) == 0L, is.null(b$answer), is.null(b$summary),
      !length(b$results), !length(b$seasonal_results), b$query_budget$used == 1, b$query_budget$maximum == 3,
      length(x$sql) == 1L, grepl("ask_version", x$sql[[1]], fixed = TRUE), grepl("SELECT DISTINCT 'player'", x$sql[[1]], fixed = TRUE),
      is.character(b$continuation), grepl("^[0-9a-f]{64}$", b$continuation))
    expected <- c$expected$prefill
    for (key in setdiff(names(expected), "domain")) {
      value <- expected[[key]]
      if (key == "entities") stopifnot(identical(interpreted$entities$type %||% interpreted$group_type, value$type))
      else if (key == "seasons" && !is.null(value$from)) stopifnot(interpreted$seasons[[1]] == value$from, tail(unlist(interpreted$seasons), 1) == 2026)
      else if (key == "seasons" && !is.null(value$kind)) stopifnot(contains(interpreted$season_window %||% interpreted$seasons, value))
      else stopifnot(contains(interpreted[[key]], value))
    }
    if (!is.null(c$expected$reason)) stopifnot(identical(b$reason, c$expected$reason))
    stopifnot(is.list(b$unresolved), all(unlist(c$expected$unresolved) %in% unlist(b$unresolved)))
    tokens <<- c(tokens, b$continuation)
    x
  }
  sql_markers <- list(
    B01 = c("'generalPlayTurnovers'", "2025", "total_value ASC"),
    B02 = c("'feeds'", "11001", "2023", "2024", "2025", "player_match_participation"),
    B03 = c("'goalAssists'", "901", "2023", "total_value DESC", "international_player_match_participation"),
    B04 = c("home_score", "away_score", "1101", "2024", "2025"),
    B05 = c("'generalPlayTurnovers'", "2025", "total_value ASC"),
    B06 = c("'goals'", "2023", "total_value DESC", "international_player_match_participation")
  )
  evidence_counts <- c(B01 = 10L, B02 = 5L, B03 = 2L, B04 = 6L, B05 = 10L, B06 = 1L)
  for (c in selected) {
    cat("CHECK", c$id, "\n")
    case <- cases[[c$id]]
    first <- handoff(c)
    next_request <- list(domain = c$domain, draft = case$draft, continuation = first$body$continuation)
    result <- request(next_request); b <- result$body
    plan <- case$draft
    if (!is.null(plan$team_filter)) { plan$entity$team <- plan$team_filter; plan$team_filter <- NULL }
    stopifnot(result$status == 200L, b$action == "answer", b$status == "supported", is.null(b$question),
      contains(b$plan, list(normalize(plan))), contains(list(normalize(plan)), b$plan),
      b$scope$domain == c$domain, identical(b$scope$seasons, case$draft$seasons),
      identical(b$scope$team, case$draft$team_filter$name %||% NULL), is.null(b$scope$opponent), is.null(b$scope$competition),
      nzchar(b$scope$coverage), if (c$domain == "international") grepl("catalog|partial|limited", b$scope$coverage, ignore.case = TRUE) else TRUE,
      length(result$sql) == 1L, grepl("ask_guard_token", result$sql[[1]], fixed = TRUE), grepl(case$table, result$sql[[1]], fixed = TRUE),
      grepl(paste0("'", c$domain, "'"), result$sql[[1]], fixed = TRUE),
      all(vapply(sql_markers[[c$id]], grepl, logical(1), x = result$sql[[1]], fixed = TRUE)),
      length(first$sql) + length(result$sql) <= 3L, b$query_budget$used == length(first$sql) + length(result$sql), b$query_budget$maximum == 3,
      is.character(b$answer), nzchar(b$answer), length(b$rows) == evidence_counts[[c$id]],
      b$summary$evidence_count == length(b$rows), identical(b$summary$evidence_truncated, FALSE),
      all(vapply(b$rows, function(r) !is.null(r$match_id) && r$match_id > 0, logical(1))))
    if (!is.null(case$first)) {
      stopifnot(contains(b$results[[1]], case$first),
        grepl(case$first$player_name %||% case$first$squad_name, b$answer, fixed = TRUE),
        grepl(as.character(case$first$total_value), b$answer, fixed = TRUE))
    }
    for (row in case$evidence) stopifnot(any(vapply(b$rows, contains, logical(1), expected = row)))
    if (!is.null(case$seasonal)) {
      stopifnot(b$summary$match_count == case$summary, length(b$seasonal_results) == length(case$seasonal),
        length(b$rows) == length(case$evidence), identical(b$summary$evidence_truncated, FALSE))
      for (row in case$seasonal) stopifnot(any(vapply(b$seasonal_results, contains, logical(1), expected = row)),
        grepl(sprintf("%s %s: total %s in %s recorded match", case$draft$entity$name, row$season, row$total_value, row$matches_played), b$answer, fixed = TRUE))
    }
    replay <- request(next_request)
    stopifnot(replay$status == 400L, !length(replay$sql), is.null(replay$body$answer), !length(replay$body$rows))
    cat("PASS", c$id, "DBI-traced handoff and replay\n")
  }
  # The capability is single-use even when supplied to the wrong archive.
  c <- selected[[1]]; first <- handoff(c)
  misuse <- request(list(domain = "international", draft = cases[[c$id]]$draft, continuation = first$body$continuation))
  replay <- request(list(domain = c$domain, draft = cases[[c$id]]$draft, continuation = first$body$continuation))
  stopifnot(misuse$status == 400L, replay$status == 400L, !length(misuse$sql), !length(replay$sql), is.null(misuse$body$answer), !length(misuse$body$rows))
  first <- handoff(c)
  DBI::dbExecute(conn, "INSERT INTO ask_stats_version_history VALUES ('domestic', repeat('c', 64)); UPDATE ask_stats_versions SET token=repeat('c', 64) WHERE domain='domestic'", immediate = TRUE)
  stale <- request(list(domain = c$domain, draft = cases[[c$id]]$draft, continuation = first$body$continuation))
  stopifnot(stale$status == 409L, stale$body$code == "archive_changed", is.null(stale$body$answer), !length(stale$body$rows),
    length(stale$sql) == 1L, grepl("ask_guard_token", stale$sql[[1]], fixed = TRUE))
  replay <- request(list(domain = c$domain, draft = cases[[c$id]]$draft, continuation = first$body$continuation))
  stopifnot(replay$status == 400L, !length(replay$sql))
  # Force a real SQL failure after issuing a capability, to exercise the route's error log.
  first <- handoff(c)
  DBI::dbExecute(conn, "ALTER TABLE team_match_stats RENAME TO unavailable_team_match_stats")
  failed <- request(list(domain = c$domain, draft = cases[[c$id]]$draft, continuation = first$body$continuation))
  stopifnot(failed$status == 503L, is.null(failed$body$answer), any(grepl("ask_stats_request_failed", logs, fixed = TRUE)))
  for (secret in c(tokens, vapply(selected, `[[`, character(1), "question"))) stopifnot(!any(grepl(secret, logs, fixed = TRUE)))
  cat("PASS stale archive, cross-domain misuse and log privacy\n")
}
main()
