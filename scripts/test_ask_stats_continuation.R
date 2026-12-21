#!/usr/bin/env Rscript
# Run against a disposable PostgreSQL instance; every SQL assertion traces DBI's send seam.
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_interpreter.R")
source("R/ask_stats_catalog_cache.R")
source("R/ask_stats_continuation.R")
source("R/ask_stats_runtime.R")
source("R/ask_stats_builder.R")
source("R/ask_stats_rankings.R")
source("R/ask_stats_international_seasonal.R")

definitions <- parse("api/plumber.R")
for (name in c("json_scalar", "record_to_scalars", "rows_to_records", "ask_stats_handoff_prefill", "api_log", "database_health_check")) {
  expr <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) && identical(e[[2]], as.name(name)), definitions)
  stopifnot(length(expr) == 1L)
  eval(expr[[1]], .GlobalEnv)
}
route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("interpret_ask_stats_question", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
stopifnot(length(route) == 1L)
ask <- eval(route[[1]])

main <- function() {
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  schema <- DBI::dbQuoteIdentifier(conn, basename(tempfile("ask_continuation_")))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", schema))
  on.exit(DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
  DBI::dbExecute(conn, paste("SET search_path TO", schema))
  DBI::dbExecute(conn, paste(readLines("scripts/ci_postgres_fixture.sql", warn = FALSE), collapse = "\n"), immediate = TRUE)
  writer <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE", "postgres"))
  on.exit(DBI::dbDisconnect(writer), add = TRUE)
  DBI::dbExecute(writer, paste("SET search_path TO", schema))
  current_conn <- conn
  get_db_conn <<- function() current_conn
  stopifnot(isTRUE(database_health_check(include_metadata = TRUE)$ok))
  DBI::dbExecute(writer, "DELETE FROM ask_stats_versions WHERE domain='international'")
  stopifnot(!isTRUE(database_health_check(include_metadata = TRUE)$ok))
  DBI::dbExecute(writer, "INSERT INTO ask_stats_versions VALUES ('international', repeat('b', 64))")
  stopifnot(isTRUE(database_health_check(include_metadata = TRUE)$ok))
  statements <- character()
  before_evidence <- NULL
  .continuation_trace <<- function(sql) {
    statements <<- c(statements, sql)
    if (!is.null(before_evidence) && grepl("ask_guard_token", sql, fixed = TRUE)) {
      f <- before_evidence; before_evidence <<- NULL; f()
    }
  }
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"), tracer = quote(.continuation_trace(statement)), print = FALSE)
  on.exit({ untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI")); rm(.continuation_trace, envir = .GlobalEnv) }, add = TRUE)
  request <- function(body) {
    statements <<- character()
    res <- new.env(parent = emptyenv()); res$status <- 200L
    result <- ask(list(postBody = jsonlite::toJSON(body, auto_unbox = TRUE, null = "null")), res)
    list(status = res$status, result = result, sql = statements)
  }
  oversized <- new.env(parent = emptyenv())
  oversized$domain <- "domestic"; oversized$version <- paste(rep("a", 64), collapse = "")
  oversized$client <- paste(rep("c", 64), collapse = "")
  oversized$catalog <- list(payload = raw(2097153)); oversized$used <- 1L
  stopifnot(inherits(tryCatch(ask_stats_issue_continuation(oversized, "clarify"), error = identity), "error"),
    length(ls(.ask_stats_continuations, all.names = TRUE)) == 0L)
  bucket <- ask_stats_client_bucket(list(REMOTE_ADDR = "192.0.2.1"))
  stopifnot(grepl("^[0-9a-f]{64}$", bucket), !grepl("192.0.2.1", bucket, fixed = TRUE),
    !identical(bucket, ask_stats_client_bucket(list(REMOTE_ADDR = "192.0.2.2"))))
  limited <- new.env(parent = emptyenv())
  limited$domain <- "domestic"; limited$version <- paste(rep("a", 64), collapse = "")
  limited$client <- bucket; limited$catalog <- list(); limited$used <- 1L
  for (i in seq_len(32L)) ask_stats_issue_continuation(limited, "clarify")
  stopifnot(inherits(tryCatch(ask_stats_issue_continuation(limited, "clarify"), error = identity), "error"))
  limited$client <- ask_stats_client_bucket(list(REMOTE_ADDR = "192.0.2.2"))
  stopifnot(is.character(ask_stats_issue_continuation(limited, "clarify")))
  ask_stats_clear_continuations()
  # Completed home and away wins, a draw, loss, and an unfinished score are distinguished by final scores.
  DBI::dbExecute(writer, "INSERT INTO matches SELECT 5010, season, competition_phase, round_number, game_number, home_squad_id, away_squad_id, home_squad_name, away_squad_name, 50, 50, venue_id, venue_name, local_start_time, utc_start_time, 'complete' FROM matches WHERE match_id=5001")
  DBI::dbExecute(writer, "INSERT INTO matches SELECT 5011, season, competition_phase, round_number, game_number, home_squad_id, away_squad_id, home_squad_name, away_squad_name, 40, 60, venue_id, venue_name, local_start_time, utc_start_time, 'complete' FROM matches WHERE match_id=5001")
  DBI::dbExecute(writer, "INSERT INTO matches SELECT 5012, season, competition_phase, round_number, game_number, home_squad_id, away_squad_id, home_squad_name, away_squad_name, 99, 1, venue_id, venue_name, local_start_time, utc_start_time, 'scheduled' FROM matches WHERE match_id=5001")
  win_question <- "How many times did the Harbour Hawks beat the Desert Sparks in 2035?"
  first_win <- request(list(domain = "domestic", question = win_question))
  second_win <- request(list(domain = "domestic", question = win_question, clarification_used = TRUE, continuation = first_win$result$continuation))
  understood <- first_win$result$understood
  prefill <- second_win$result$builder_prefill
  stopifnot(first_win$result$action == "clarify", identical(unlist(first_win$result$missing), "season_not_in_archive"),
    understood$domain == "domestic", understood$shape == "team_wins", understood$measure == "wins", understood$ranking == "highest",
    identical(understood$entity, list(type = "team", id = 101L, name = "Harbour Hawks")),
    identical(understood$opponent, list(type = "team", id = 202L, name = "Desert Sparks")), identical(understood$seasons, list()),
    second_win$result$action == "builder", prefill$shape == "wins", prefill$stat == "wins",
    prefill$subject == "Harbour Hawks", identical(prefill$opponent, understood$opponent),
    identical(prefill$interpreted, understood), identical(prefill$question, win_question),
    length(first_win$sql) == 1L, length(second_win$sql) == 1L,
    grepl("SELECT 1 AS marker", second_win$sql[[1]], fixed = TRUE))
  win_draft <- list(shape = "team_wins", entity = list(type = "team", name = "HAW"),
    opponent = list(type = "team", name = "DSP"), measure = "wins", seasons = list(2025L, 2024L))
  answer_win <- request(list(domain = "domestic", draft = win_draft, continuation = second_win$result$continuation))
  replay_win <- request(list(domain = "domestic", draft = win_draft, continuation = second_win$result$continuation))
  stopifnot(answer_win$status == 200L, answer_win$result$action == "answer", answer_win$result$query_budget$used == 3L,
    length(answer_win$sql) == 1L, grepl("ask_guard_token", answer_win$sql[[1]], fixed = TRUE),
    grepl("home_score", answer_win$sql[[1]], fixed = TRUE), !grepl("player_match_stats", answer_win$sql[[1]], fixed = TRUE),
    answer_win$result$summary$match_count == 2L, answer_win$result$summary$recorded_match_count == 4L,
    setequal(vapply(answer_win$result$rows, `[[`, integer(1), "match_id"), c(5001L, 5002L)),
    setequal(vapply(answer_win$result$rows, `[[`, numeric(1), "total_value"), c(58, 61)),
    answer_win$result$plan[[1]]$shape == "team_wins", identical(unlist(answer_win$result$scope$seasons), c(2024L, 2025L)),
    replay_win$status == 400L, length(replay_win$sql) == 0L)
  real_compiler_win <- compile_ask_stats_builder
  forged_win <- real_compiler_win(win_draft, "domestic", .ask_stats_cache$entries$domestic$catalog)$plan
  forged_win$conditions <- list(list(measure = "gain"))
  compile_ask_stats_builder <<- function(...) list(status = "ok", plan = forged_win)
  rejected_forged_win <- request(list(domain = "domestic", draft = win_draft))
  compile_ask_stats_builder <<- real_compiler_win
  stopifnot(rejected_forged_win$status == 400L, length(rejected_forged_win$sql) == 1L,
    is.null(rejected_forged_win$result$rows))
  DBI::dbExecute(writer, "ALTER TABLE matches RENAME COLUMN match_status TO hidden_status")
  no_status <- request(list(domain = "domestic", draft = win_draft))
  DBI::dbExecute(writer, "ALTER TABLE matches RENAME COLUMN hidden_status TO match_status")
  stopifnot(no_status$result$action == "builder", grepl("cannot confirm", no_status$result$reason),
    length(no_status$result$rows) == 0L)
  reverse <- win_draft; reverse$entity <- win_draft$opponent; reverse$opponent <- win_draft$entity
  reverse$seasons <- list(2024L)
  zero_win <- request(list(domain = "domestic", draft = reverse))
  stopifnot(zero_win$result$action == "answer", zero_win$result$summary$match_count == 0L,
    zero_win$result$summary$recorded_match_count == 1L, length(zero_win$result$rows) == 0L)
  draw_only <- win_draft; draw_only$seasons <- list(2025L)
  DBI::dbExecute(writer, "UPDATE matches SET home_score=50, away_score=50 WHERE match_id=5001")
  DBI::dbExecute(writer, "UPDATE matches SET match_status='scheduled' WHERE match_id=5011")
  draw_answer <- request(list(domain = "domestic", draft = draw_only))
  stopifnot(draw_answer$result$action == "answer", draw_answer$result$summary$match_count == 0L,
    draw_answer$result$summary$recorded_match_count == 2L, length(draw_answer$result$rows) == 0L)
  DBI::dbExecute(writer, "UPDATE matches SET home_score=58, away_score=54 WHERE match_id=5001")
  DBI::dbExecute(writer, "DELETE FROM matches WHERE match_id IN (5010,5011,5012)")
  # Validation retries after clarification and builder must not consume the evidence budget.
  retry_logs <- character()
  retry_request <- function(body) withCallingHandlers(request(body), message = function(message) {
    retry_logs <<- c(retry_logs, conditionMessage(message)); invokeRestart("muffleMessage")
  })
  retry_first <- retry_request(list(domain = "domestic", question = win_question))
  retry_builder <- retry_request(list(domain = "domestic", question = win_question, clarification_used = TRUE,
    continuation = retry_first$result$continuation))
  retry_token <- retry_builder$result$continuation
  saved <- .ask_stats_continuations[[retry_token]]
  bad_grain <- win_draft; bad_grain$grain <- "match"
  bad_season <- win_draft; bad_season$seasons <- list(2099L)
  bad_measure <- win_draft; bad_measure$measure <- "private_measure_4d81"
  bad_private <- win_draft; bad_private$private_field_4d81 <- "private_value_4d81"
  for (case in list(list(draft = bad_grain, code = "invalid_value", field = "grain"),
      list(draft = bad_season, code = "unavailable", field = "seasons"),
      list(draft = bad_measure, code = "invalid_value", field = "measure"),
      list(draft = bad_private, code = "unknown_field", field = NULL),
      list(draft = bad_grain, code = "invalid_value", field = "grain"))) {
    invalid_win <- retry_request(list(domain = "domestic", draft = case$draft, continuation = retry_token))
    replay <- retry_request(list(domain = "domestic", draft = case$draft, continuation = retry_token))
    next_token <- invalid_win$result$continuation
    stopifnot(invalid_win$status == 400L, length(invalid_win$sql) == 0L,
      identical(invalid_win$result$code, case$code), identical(invalid_win$result$field, case$field),
      grepl("checked against the saved archive snapshot", invalid_win$result$error, fixed = TRUE),
      grepl("current archive availability has not been verified", invalid_win$result$error, fixed = TRUE),
      invalid_win$result$query_budget$used == 2L, invalid_win$result$query_budget$maximum == 3L,
      is.null(invalid_win$result$rows), is.null(invalid_win$result$answer),
      is.character(next_token), !identical(next_token, retry_token), replay$status == 400L, !length(replay$sql),
      identical(.ask_stats_continuations[[next_token]], saved))
    visible <- paste(c(jsonlite::toJSON(invalid_win$result, auto_unbox = TRUE, null = "null"),
      capture.output(str(.ask_stats_continuations[[next_token]])), retry_logs, invalid_win$sql), collapse = " ")
    stopifnot(!grepl(win_question, visible, fixed = TRUE),
      !grepl("private_measure_4d81|private_field_4d81|private_value_4d81", visible))
    retry_token <- next_token
  }
  corrected_win <- retry_request(list(domain = "domestic", draft = win_draft, continuation = retry_token))
  retry_replay <- retry_request(list(domain = "domestic", draft = win_draft, continuation = retry_token))
  stopifnot(length(retry_first$sql) == 1L, length(retry_builder$sql) == 1L,
    grepl("SELECT 1 AS marker", retry_builder$sql[[1]], fixed = TRUE),
    corrected_win$result$action == "answer", corrected_win$result$query_budget$used == 3L,
    length(corrected_win$sql) == 1L, grepl("ask_guard_token", corrected_win$sql[[1]], fixed = TRUE),
    retry_replay$status == 400L, !length(retry_replay$sql))

  expiry_first <- retry_request(list(domain = "domestic", question = win_question))
  expiry_bad <- retry_request(list(domain = "domestic", draft = bad_grain, continuation = expiry_first$result$continuation))
  .ask_stats_continuations[[expiry_bad$result$continuation]]$expires <- unname(proc.time()[["elapsed"]]) - 1
  expiry_retry <- retry_request(list(domain = "domestic", draft = bad_grain, continuation = expiry_bad$result$continuation))
  stopifnot(expiry_bad$status == 400L, !length(expiry_bad$sql), expiry_retry$status == 400L,
    !length(expiry_retry$sql), is.null(expiry_retry$result$continuation))

  issue_first <- retry_request(list(domain = "domestic", question = win_question))
  real_issuer <- ask_stats_issue_continuation
  ask_stats_issue_continuation <<- function(...) stop("private_value_4d81")
  issue_failure <- retry_request(list(domain = "domestic", draft = bad_private, continuation = issue_first$result$continuation))
  ask_stats_issue_continuation <<- real_issuer
  issue_replay <- retry_request(list(domain = "domestic", draft = bad_private, continuation = issue_first$result$continuation))
  stopifnot(issue_failure$status == 503L, !length(issue_failure$sql), is.null(issue_failure$result$continuation),
    is.null(issue_failure$result$answer), issue_replay$status == 400L, !length(issue_replay$sql),
    !grepl("private_value_4d81", jsonlite::toJSON(issue_failure$result, auto_unbox = TRUE), fixed = TRUE),
    !any(grepl("private_value_4d81", retry_logs, fixed = TRUE)))

  failure_first <- retry_request(list(domain = "domestic", question = win_question))
  failure_bad <- retry_request(list(domain = "domestic", draft = bad_private, continuation = failure_first$result$continuation))
  DBI::dbExecute(writer, "ALTER TABLE matches RENAME TO hidden_retry_matches")
  failure <- retry_request(list(domain = "domestic", draft = win_draft, continuation = failure_bad$result$continuation))
  DBI::dbExecute(writer, "ALTER TABLE hidden_retry_matches RENAME TO matches")
  failure_replay <- retry_request(list(domain = "domestic", draft = win_draft, continuation = failure_bad$result$continuation))
  stopifnot(failure_bad$status == 400L, !length(failure_bad$sql), failure$status == 503L, length(failure$sql) == 1L,
    is.null(failure$result$answer), is.null(failure$result$rows), is.null(failure$result$continuation),
    failure_replay$status == 400L, !length(failure_replay$sql), any(grepl("ask_stats_request_failed", retry_logs, fixed = TRUE)),
    !any(grepl("private_field_4d81|private_value_4d81", retry_logs)),
    !any(grepl(win_question, c(retry_logs, failure$sql), fixed = TRUE)))
  stale_win_first <- request(list(domain = "domestic", question = win_question))
  stale_win_builder <- request(list(domain = "domestic", question = win_question, clarification_used = TRUE, continuation = stale_win_first$result$continuation))
  stale_win_bad <- request(list(domain = "domestic", draft = bad_season, continuation = stale_win_builder$result$continuation))
  stale_handoff_first <- request(list(domain = "domestic", question = win_question))
  stale_handoff_bad <- request(list(domain = "domestic", draft = bad_grain, continuation = stale_handoff_first$result$continuation))
  stopifnot(stale_win_bad$status == 400L, !length(stale_win_bad$sql), stale_win_bad$result$query_budget$used == 2L,
    stale_handoff_bad$status == 400L, !length(stale_handoff_bad$sql))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('domestic', repeat('5',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('5',64) WHERE domain='domestic'")
  })
  stale_handoff <- request(list(domain = "domestic", question = win_question, clarification_used = TRUE,
    continuation = stale_handoff_bad$result$continuation))
  stopifnot(stale_handoff$status == 409L, stale_handoff$result$code == "archive_changed", length(stale_handoff$sql) == 1L,
    grepl("SELECT 1 AS marker", stale_handoff$sql[[1]], fixed = TRUE), is.null(stale_handoff$result$continuation),
    is.null(stale_handoff$result$answer), is.null(stale_handoff$result$rows))
  stale_win <- request(list(domain = "domestic", draft = win_draft, continuation = stale_win_bad$result$continuation))
  replay_stale_win <- request(list(domain = "domestic", draft = win_draft, continuation = stale_win_bad$result$continuation))
  stopifnot(stale_win$status == 409L, stale_win$result$code == "archive_changed", length(stale_win$sql) == 1L,
    grepl("ask_guard_token", stale_win$sql[[1]], fixed = TRUE), is.null(stale_win$result$answer),
    is.null(stale_win$result$rows), is.null(stale_win$result$continuation), replay_stale_win$status == 400L, length(replay_stale_win$sql) == 0L)
  race_first <- request(list(domain = "domestic", question = win_question))
  race_builder <- request(list(domain = "domestic", question = win_question, clarification_used = TRUE, continuation = race_first$result$continuation))
  race_bad <- request(list(domain = "domestic", draft = bad_grain, continuation = race_builder$result$continuation))
  DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('domestic', repeat('4',64))")
  before_evidence <- function() DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('4',64) WHERE domain='domestic'")
  race_answer <- request(list(domain = "domestic", draft = win_draft, continuation = race_bad$result$continuation))
  stopifnot(race_bad$status == 400L, !length(race_bad$sql), race_answer$status == 409L,
    race_answer$result$code == "archive_changed", length(race_answer$sql) == 1L, is.null(before_evidence),
    is.null(race_answer$result$answer), is.null(race_answer$result$rows), is.null(race_answer$result$continuation))
  q <- "What was Liz Watson's netPoints in the Constellation Cup?"
  for (case in list(
    list(domain = "domestic", question = "What was Alex Archer's intercepts?", measure = "intercepts", season = 2025L, threshold = 5L, performances = 2L),
    list(domain = "international", question = q, measure = "netPoints", season = 2023L, threshold = 100L, performances = 1L))) {
    group <- list(shape = "threshold_count", entity = list(type = "players"), measure = case$measure,
      comparator = ">=", threshold = case$threshold, grain = "match", seasons = list(case$season))
    extra_group <- request(list(domain = case$domain, draft = group, clarification_used = FALSE))
    stopifnot(extra_group$status == 400L, length(extra_group$sql) == 0L)
    invalid_start <- request(list(domain = case$domain, question = case$question))
    invalid_group <- group; invalid_group$entity$name <- "ambiguous or injected"
    invalid_group <- request(list(domain = case$domain, draft = invalid_group, continuation = invalid_start$result$continuation))
    stopifnot(invalid_group$status == 400L, length(invalid_group$sql) == 0L,
      invalid_group$result$query_budget$used == 1L, is.null(invalid_group$result$rows))
    corrected_group <- request(list(domain = case$domain, draft = group, continuation = invalid_group$result$continuation))
    stopifnot(corrected_group$status == 200L, corrected_group$result$action == "answer",
      corrected_group$result$query_budget$used == 2L, length(corrected_group$sql) == 1L)
    first_group <- request(list(domain = case$domain, question = case$question))
    second_group <- request(list(domain = case$domain, question = case$question, clarification_used = TRUE, continuation = first_group$result$continuation))
    third_group <- request(list(domain = case$domain, draft = group, continuation = second_group$result$continuation))
    replay_group <- request(list(domain = case$domain, draft = group, continuation = second_group$result$continuation))
    stopifnot(first_group$result$action == "clarify", second_group$result$action == "builder", third_group$result$action == "answer",
      length(first_group$sql) == 1L, length(second_group$sql) == 1L, length(third_group$sql) == 1L,
      grepl("ask_stats_versions", third_group$sql[[1]], fixed = TRUE), third_group$result$query_budget$used == 3L,
      third_group$result$plan[[1]]$grain == "player_match", third_group$result$summary$performance_count == case$performances,
      replay_group$status == 400L, length(replay_group$sql) == 0L)
    expired_group <- request(list(domain = case$domain, question = case$question))
    .ask_stats_continuations[[expired_group$result$continuation]]$expires <- unname(proc.time()[["elapsed"]]) - 1
    expired_group <- request(list(domain = case$domain, draft = group, continuation = expired_group$result$continuation))
    stopifnot(expired_group$status == 400L, length(expired_group$sql) == 0L)
    stale_group <- request(list(domain = case$domain, question = case$question))
    DBI::dbWithTransaction(writer, {
      DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ($1, repeat('7',64))", params = list(case$domain))
      DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('7',64) WHERE domain=$1", params = list(case$domain))
    })
    stale_token <- stale_group$result$continuation
    stale_group <- request(list(domain = case$domain, draft = group, continuation = stale_token))
    stale_replay <- request(list(domain = case$domain, draft = group, continuation = stale_token))
    stopifnot(stale_group$status == 409L, stale_group$result$code == "archive_changed", length(stale_group$sql) == 1L,
      is.null(stale_group$result$rows), stale_replay$status == 400L, length(stale_replay$sql) == 0L)
  }
  # Typed ranking handoffs use the frozen catalogue and exactly one guarded evidence statement.
  DBI::dbExecute(writer, "INSERT INTO international_player_match_stats (player_id,match_id,squad_id,season,squad_name,stat,match_value) VALUES (9010,8802,901,2023,'Australian Diamonds','intercepts',2)")
  .ask_stats_cache$entries$international <- NULL
  for (case in list(
    list(domain = "domestic", question = "What was Alex Archer's intercepts?", season = 2025L, stat = "points", team = "Harbour Hawks"),
    list(domain = "international", question = q, season = 2023L, stat = "netPoints", team = "Australian Diamonds"))) {
    leader <- list(shape = "leaderboard", entity = list(type = "players"), measure = case$stat,
      ranking = "highest", seasons = list(case$season), team_filter = list(type = "team", name = case$team))
    combo <- list(shape = "combination", entity = list(type = "players"),
      conditions = list(list(measure = case$stat, comparator = ">=", threshold = 0L),
        list(measure = "intercepts", comparator = ">=", threshold = 0L)),
      logic = "AND", grain = "match", seasons = list(case$season), team_filter = leader$team_filter)
    for (draft in list(leader, combo)) {
      invalid_start <- request(list(domain = case$domain, question = case$question))
      invalid_draft <- draft; invalid_draft$opponent <- list(type = "team", name = case$team)
      invalid <- request(list(domain = case$domain, draft = invalid_draft, continuation = invalid_start$result$continuation))
      corrected <- request(list(domain = case$domain, draft = draft, continuation = invalid$result$continuation))
      stopifnot(invalid$status == 400L, is.null(invalid$result$rows), length(invalid$sql) == 0L,
        invalid$result$query_budget$used == 1L, corrected$status == 200L,
        corrected$result$query_budget$used == 2L, length(corrected$sql) == 1L)
      direct <- request(list(domain = case$domain, draft = draft))
      first <- request(list(domain = case$domain, question = case$question))
      second <- request(list(domain = case$domain, question = case$question, clarification_used = TRUE, continuation = first$result$continuation))
      answer <- request(list(domain = case$domain, draft = draft, continuation = second$result$continuation))
      replay <- request(list(domain = case$domain, draft = draft, continuation = second$result$continuation))
      stopifnot(direct$status == 200L, direct$result$action == "answer", length(direct$sql) == 2L,
        first$result$action == "clarify", second$result$action == "builder", answer$status == 200L,
        answer$result$action == "answer", answer$result$query_budget$used == 3L,
        length(first$sql) == 1L, length(second$sql) == 1L, length(answer$sql) == 1L,
        grepl("ask_guard_token", answer$sql[[1]], fixed = TRUE),
        identical(answer$result$summary, direct$result$summary), answer$result$plan[[1]]$shape == draft$shape,
        answer$result$plan[[1]]$entity$team$name == case$team, replay$status == 400L, !length(replay$sql))
      stale_start <- request(list(domain = case$domain, question = case$question))
      stale_builder <- request(list(domain = case$domain, question = case$question, clarification_used = TRUE, continuation = stale_start$result$continuation))
      version <- as.character(openssl::sha256(openssl::rand_bytes(32L)))
      DBI::dbWithTransaction(writer, {
        DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ($1, $2)", params = list(case$domain, version))
        DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$2 WHERE domain=$1", params = list(case$domain, version))
      })
      stale <- request(list(domain = case$domain, draft = draft, continuation = stale_builder$result$continuation))
      replay <- request(list(domain = case$domain, draft = draft, continuation = stale_builder$result$continuation))
      stopifnot(stale$status == 409L, stale$result$code == "archive_changed", length(stale$sql) == 1L,
        is.null(stale$result$rows), replay$status == 400L, !length(replay$sql))
    }
  }
  DBI::dbExecute(writer, "DELETE FROM international_player_match_stats WHERE player_id=9010 AND match_id=8802 AND stat='intercepts'")
  .ask_stats_cache$entries$international <- NULL

  # The real clarification -> builder -> typed comparison stays within three traced statements.
  for (aggregation in c("", "average", "total")) {
    question <- paste0("Compare Alex Archer and Tahlia Turner on ",
      if (nzchar(aggregation)) paste0(aggregation, " ") else "", "intercepts in 2035?")
    first_comparison <- request(list(domain = "domestic", question = question))
    second_comparison <- request(list(domain = "domestic", question = question, clarification_used = TRUE,
      continuation = first_comparison$result$continuation))
    understood <- first_comparison$result$understood
    prefill <- second_comparison$result$builder_prefill
    expected_players <- list(list(type = "player", id = 1L, name = "Alex Archer"),
      list(type = "player", id = 2L, name = "Tahlia Turner"))
    stopifnot(first_comparison$status == 200L, first_comparison$result$action == "clarify",
      first_comparison$result$query_budget$used == 1L,
      identical(unlist(first_comparison$result$missing), "season_not_in_archive"),
      understood$domain == "domestic", understood$shape == "comparison", identical(understood$entity, expected_players[[1]]),
      identical(understood$entities, expected_players), understood$measure == "intercepts", understood$ranking == "highest",
      identical(understood$seasons, list()), understood$grain == "season",
      identical(understood$aggregation, if (nzchar(aggregation)) aggregation else NULL),
      second_comparison$status == 200L, second_comparison$result$action == "builder",
      second_comparison$result$query_budget$used == 2L,
      identical(unlist(second_comparison$result$missing), "season_not_in_archive"),
      prefill$domain == "domestic", prefill$shape == "comparison", prefill$subject_type == "player",
      identical(unlist(prefill$subjects), c("Alex Archer", "Tahlia Turner")), prefill$subject == "Alex Archer",
      prefill$stat == "intercepts", prefill$ranking == "highest", identical(prefill$seasons, list()),
      identical(prefill$interpreted, understood), is.null(prefill$opponent), is.null(prefill$team_filter),
      is.null(prefill$competition), length(prefill$filters) == 0L,
      length(first_comparison$sql) == 1L, length(second_comparison$sql) == 1L,
      all(grepl("ask_stats_versions", c(first_comparison$sql, second_comparison$sql), fixed = TRUE)),
      !grepl("ask_guard_token", first_comparison$sql[[1]], fixed = TRUE),
      grepl("SELECT 1 AS marker", second_comparison$sql[[1]], fixed = TRUE),
      !grepl("per_match", second_comparison$sql[[1]], fixed = TRUE),
      is.null(first_comparison$result$answer), is.null(second_comparison$result$answer),
      length(first_comparison$result$rows) == 0L, length(second_comparison$result$rows) == 0L)
    # The user selects a valid season and, when unspecified, an aggregation in the builder.
    draft_comparison <- list(shape = prefill$shape,
      entities = lapply(prefill$subjects, function(name) list(type = prefill$subject_type, name = name)),
      measure = prefill$stat, seasons = list(2025L), grain = prefill$interpreted$grain,
      aggregation = prefill$interpreted$aggregation %||% "total")
    third_comparison <- request(list(domain = "domestic", draft = draft_comparison,
      continuation = second_comparison$result$continuation))
    replay_comparison <- request(list(domain = "domestic", draft = draft_comparison,
      continuation = second_comparison$result$continuation))
    totals <- third_comparison$result$seasonal_results
    stopifnot(third_comparison$status == 200L, third_comparison$result$action == "answer",
      third_comparison$result$query_budget$used == 3L,
      length(c(first_comparison$sql, second_comparison$sql, third_comparison$sql)) == 3L,
      length(third_comparison$sql) == 1L, grepl("ask_guard_token", third_comparison$sql[[1]], fixed = TRUE),
      third_comparison$result$plan[[1]]$shape == "comparison",
      third_comparison$result$plan[[1]]$measure == "intercepts",
      third_comparison$result$plan[[1]]$grain == "season",
      third_comparison$result$plan[[1]]$aggregation == draft_comparison$aggregation,
      identical(vapply(third_comparison$result$plan[[1]]$entities, `[[`, character(1), "name"), c("Alex Archer", "Tahlia Turner")),
      third_comparison$result$scope$domain == "domestic", identical(unlist(third_comparison$result$scope$seasons), 2025L),
      third_comparison$result$parsed$stat == "intercepts",
      is.null(third_comparison$result$scope$team), is.null(third_comparison$result$scope$opponent),
      is.null(third_comparison$result$scope$competition),
      length(totals) == 2L, totals[[1]]$entity_name == "Alex Archer", totals[[1]]$total_value == 9,
      totals[[2]]$entity_name == "Tahlia Turner", totals[[2]]$total_value == 5,
      totals[[1]]$average_per_match == 9, totals[[2]]$average_per_match == 5,
      all(vapply(totals, function(row) row$season == 2025L && row$matches_played == 1L, logical(1))),
      third_comparison$result$summary$match_count == 2L, length(third_comparison$result$rows) == 2L,
      all(vapply(third_comparison$result$rows, function(row) row$match_id == 5001L, logical(1))),
      replay_comparison$status == 400L, length(replay_comparison$sql) == 0L)
  }
  for (bad_question in c(
    "Compare Alex Archer and Tahlia Turner on intercepts in 2035 while wearing bibs?",
    "Compare Alex Archer and Alex Archer on intercepts in 2035?",
    "Compare Alex Archer and Harbour Hawks on intercepts in 2035?"
  )) {
    bad_first <- request(list(domain = "domestic", question = bad_question))
    bad_handoff <- request(list(domain = "domestic", question = bad_question, clarification_used = TRUE,
      continuation = bad_first$result$continuation))
    stopifnot(bad_first$result$action == "clarify", bad_handoff$result$action == "builder",
      is.null(bad_first$result$understood$shape), is.null(bad_handoff$result$builder_prefill$shape),
      length(bad_first$sql) == 1L, length(bad_handoff$sql) == 1L,
      grepl("SELECT 1 AS marker", bad_handoff$sql[[1]], fixed = TRUE),
      is.null(bad_first$result$answer), is.null(bad_handoff$result$answer),
      length(bad_first$result$rows) == 0L, length(bad_handoff$result$rows) == 0L)
  }
  stale_first <- request(list(domain = "domestic", question = question))
  stale_builder <- request(list(domain = "domestic", question = question, clarification_used = TRUE,
    continuation = stale_first$result$continuation))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('domestic', repeat('6',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('6',64) WHERE domain='domestic'")
  })
  stale_comparison <- request(list(domain = "domestic", draft = draft_comparison, continuation = stale_builder$result$continuation))
  stale_replay <- request(list(domain = "domestic", draft = draft_comparison, continuation = stale_builder$result$continuation))
  stopifnot(stale_first$result$action == "clarify", stale_builder$result$action == "builder",
    length(stale_first$sql) == 1L, length(stale_builder$sql) == 1L,
    stale_comparison$status == 409L, stale_comparison$result$code == "archive_changed", length(stale_comparison$sql) == 1L,
    is.null(stale_comparison$result$answer), is.null(stale_comparison$result$rows),
    stale_replay$status == 400L, length(stale_replay$sql) == 0L)
  # The unavailable international season carries only the fully recognized score comparison.
  score_question <- "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?"
  score_logs <- character()
  score_request <- function(body) withCallingHandlers(request(body), message = function(message) {
    score_logs <<- c(score_logs, conditionMessage(message)); invokeRestart("muffleMessage")
  })
  score_first <- score_request(list(domain = "international", question = score_question))
  stored_score <- .ask_stats_continuations[[score_first$result$continuation]]
  score_builder <- score_request(list(domain = "international", question = score_question, clarification_used = TRUE,
    continuation = score_first$result$continuation))
  expected_teams <- list(list(type = "team", id = 901L, name = "Australian Diamonds"),
    list(type = "team", id = 903L, name = "England"))
  score_understood <- score_first$result$understood
  score_prefill <- score_builder$result$builder_prefill
  stopifnot(score_first$status == 200L, score_first$result$action == "clarify",
    score_first$result$query_budget$used == 1L, identical(unlist(score_first$result$missing), "season_not_in_archive"),
    score_understood$domain == "international", score_understood$shape == "comparison",
    identical(score_understood$entity, expected_teams[[1]]), identical(score_understood$entities, expected_teams),
    score_understood$measure == "team_match_score", score_understood$ranking == "highest",
    identical(score_understood$seasons, list()), score_understood$grain == "season",
    score_understood$competition == "Netball World Cup", !"aggregation" %in% names(score_understood),
    score_builder$status == 200L, score_builder$result$action == "builder", score_builder$result$query_budget$used == 2L,
    identical(unlist(score_builder$result$missing), "season_not_in_archive"),
    score_prefill$shape == "comparison", score_prefill$subject_type == "team",
    identical(unlist(score_prefill$subjects), c("Australian Diamonds", "England")),
    score_prefill$subject == "Australian Diamonds", score_prefill$stat == "points",
    score_prefill$competition == "Netball World Cup", identical(score_prefill$seasons, list()),
    identical(score_prefill$interpreted, score_understood), length(score_prefill$filters) == 0L,
    is.null(score_prefill$opponent), is.null(score_prefill$team_filter),
    length(score_first$sql) == 1L, length(score_builder$sql) == 1L,
    all(grepl("ask_stats_versions", c(score_first$sql, score_builder$sql), fixed = TRUE)),
    grepl("SELECT 1 AS marker", score_builder$sql[[1]], fixed = TRUE),
    !grepl(score_question, paste(capture.output(str(stored_score)), collapse = " "), fixed = TRUE))
  score_draft <- list(shape = score_prefill$shape,
    entities = lapply(score_prefill$subjects, function(name) list(type = score_prefill$subject_type, name = name)),
    measure = score_prefill$interpreted$measure, seasons = list(2023L), grain = score_prefill$interpreted$grain,
    competition = score_prefill$competition, aggregation = "average")
  score_answer <- score_request(list(domain = "international", draft = score_draft, continuation = score_builder$result$continuation))
  score_replay <- score_request(list(domain = "international", draft = score_draft, continuation = score_builder$result$continuation))
  score_first_replay <- score_request(list(domain = "international", question = score_question, clarification_used = TRUE,
    continuation = score_first$result$continuation))
  totals <- score_answer$result$seasonal_results
  stopifnot(score_answer$status == 200L, score_answer$result$action == "answer", score_answer$result$query_budget$used == 3L,
    length(c(score_first$sql, score_builder$sql, score_answer$sql)) == 3L,
    length(score_answer$sql) == 1L, grepl("ask_guard_token", score_answer$sql[[1]], fixed = TRUE),
    grepl("home_score", score_answer$sql[[1]], fixed = TRUE), !grepl("player_match_stats", score_answer$sql[[1]], fixed = TRUE),
    all(vapply(score_answer$result$plan[[1]]$entities, function(team) team$type == "team", logical(1))),
    identical(vapply(score_answer$result$plan[[1]]$entities, `[[`, character(1), "name"), c("Australian Diamonds", "England")),
    score_answer$result$plan[[1]]$measure == "team_match_score", score_answer$result$plan[[1]]$aggregation == "average",
    score_answer$result$scope$domain == "international", score_answer$result$scope$competition == "Netball World Cup",
    identical(unlist(score_answer$result$scope$seasons), 2023L), score_answer$result$parsed$stat == "points",
    length(totals) == 2L, totals[[1]]$entity_name == "Australian Diamonds", totals[[1]]$total_value == 310,
    totals[[2]]$entity_name == "England", totals[[2]]$total_value == 299,
    all(vapply(totals, function(row) row$season == 2023L && row$matches_played == 7L, logical(1))),
    totals[[1]]$average_per_match == 310 / 7, totals[[2]]$average_per_match == 299 / 7,
    score_answer$result$summary$match_count == 14L, length(score_answer$result$rows) == 14L,
    all(vapply(score_answer$result$rows, function(row) row$match_id %in% c(8802L, 8810L:8815L), logical(1))),
    score_replay$status == 400L, length(score_replay$sql) == 0L,
    score_first_replay$status == 400L, length(score_first_replay$sql) == 0L)
  for (aggregation in c("average", "total")) {
    explicit_question <- paste("Compare Australian Diamonds and England", aggregation,
      "match scores in the 2035 Netball World Cup?")
    explicit_first <- score_request(list(domain = "international", question = explicit_question))
    explicit_builder <- score_request(list(domain = "international", question = explicit_question, clarification_used = TRUE,
      continuation = explicit_first$result$continuation))
    explicit_draft <- score_draft
    explicit_draft$aggregation <- explicit_builder$result$builder_prefill$interpreted$aggregation
    explicit_answer <- score_request(list(domain = "international", draft = explicit_draft, continuation = explicit_builder$result$continuation))
    stopifnot(explicit_first$result$action == "clarify", explicit_first$result$understood$aggregation == aggregation,
      explicit_builder$result$action == "builder", explicit_draft$aggregation == aggregation,
      explicit_answer$result$action == "answer", explicit_answer$result$plan[[1]]$aggregation == aggregation,
      explicit_answer$result$query_budget$used == 3L,
      length(c(explicit_first$sql, explicit_builder$sql, explicit_answer$sql)) == 3L,
      explicit_answer$result$scope$competition == "Netball World Cup",
      explicit_answer$result$seasonal_results[[1]]$total_value == 310,
      explicit_answer$result$seasonal_results[[2]]$total_value == 299,
      !any(grepl(explicit_question, c(score_logs, explicit_first$sql, explicit_builder$sql, explicit_answer$sql), fixed = TRUE)))
  }
  bad_score_question <- paste(score_question, "while wearing bibs")
  bad_score_first <- score_request(list(domain = "international", question = bad_score_question))
  bad_score_builder <- score_request(list(domain = "international", question = bad_score_question, clarification_used = TRUE,
    continuation = bad_score_first$result$continuation))
  stopifnot(bad_score_first$result$action == "clarify", bad_score_builder$result$action == "builder",
    is.null(bad_score_first$result$understood$shape), is.null(bad_score_builder$result$builder_prefill$shape),
    length(bad_score_first$sql) == 1L, length(bad_score_builder$sql) == 1L)
  score_stale_first <- score_request(list(domain = "international", question = score_question))
  score_stale_builder <- score_request(list(domain = "international", question = score_question, clarification_used = TRUE,
    continuation = score_stale_first$result$continuation))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('5',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('5',64) WHERE domain='international'")
  })
  score_stale <- score_request(list(domain = "international", draft = score_draft, continuation = score_stale_builder$result$continuation))
  score_stale_replay <- score_request(list(domain = "international", draft = score_draft, continuation = score_stale_builder$result$continuation))
  stopifnot(score_stale_first$result$action == "clarify", score_stale_builder$result$action == "builder",
    length(score_stale_first$sql) == 1L, length(score_stale_builder$sql) == 1L,
    score_stale$status == 409L, score_stale$result$code == "archive_changed", length(score_stale$sql) == 1L,
    is.null(score_stale$result$answer), is.null(score_stale$result$rows),
    score_stale_replay$status == 400L, length(score_stale_replay$sql) == 0L)
  score_failure_first <- score_request(list(domain = "international", question = score_question))
  score_failure_builder <- score_request(list(domain = "international", question = score_question, clarification_used = TRUE,
    continuation = score_failure_first$result$continuation))
  DBI::dbExecute(writer, "ALTER TABLE international_matches RENAME TO hidden_international_matches")
  score_failure <- score_request(list(domain = "international", draft = score_draft, continuation = score_failure_builder$result$continuation))
  DBI::dbExecute(writer, "ALTER TABLE hidden_international_matches RENAME TO international_matches")
  stopifnot(score_failure$status == 503L, length(score_failure$sql) == 1L,
    any(grepl("ask_stats_request_failed", score_logs, fixed = TRUE)),
    !any(vapply(c(score_question, "Australian Diamonds", "England", "Netball World Cup", "2035", "wearing bibs"),
      function(raw) any(grepl(raw, score_logs, fixed = TRUE)), logical(1))),
    !any(grepl(score_question, c(score_first$sql, score_builder$sql, score_answer$sql, score_failure$sql), fixed = TRUE)))

  scores <- list(shape = "comparison", entities = list(list(type = "team", name = "Diamonds"),
    list(type = "team", name = "England")), measure = "team_match_score", seasons = list(2023L),
    grain = "season", aggregation = "average", competition = "Netball World Cup")
  real_interpreter <- interpret_ask_stats_question
  interpret_ask_stats_question <<- function(...) stop("typed request must not interpret text")
  direct <- request(list(domain = "international", draft = scores))
  interpret_ask_stats_question <<- real_interpreter
  stopifnot(direct$status == 200L, direct$result$action == "answer", length(direct$sql) == 2L,
    direct$result$query_budget$used == 2L, is.null(direct$result$question),
    direct$result$plan[[1]]$entities[[1]]$name == "Australian Diamonds",
    direct$result$plan[[1]]$aggregation == "average", direct$result$scope$competition == "Netball World Cup",
    identical(unlist(direct$result$scope$seasons), 2023L),
    direct$result$seasonal_results[[1]]$total_value == 310, direct$result$seasonal_results[[2]]$total_value == 299,
    direct$result$parsed$stat == "points", all(grepl("ask_stats_versions", direct$sql, fixed = TRUE)),
    grepl("home_score", direct$sql[[2]], fixed = TRUE), !grepl("player_match_stats", direct$sql[[2]], fixed = TRUE))
  partial_scores <- scores; partial_scores$seasons <- list(2022L); partial_scores$competition <- "Constellation Cup"
  partial <- request(list(domain = "international", draft = partial_scores))
  stopifnot(partial$status == 200L, length(partial$sql) == 2L, length(partial$result$seasonal_results) == 1L,
    partial$result$seasonal_results[[1]]$total_value == 65, grepl("England 2022: no recorded data", partial$result$answer))
  empty_scores <- scores; empty_scores$seasons <- list(2022L)
  empty <- request(list(domain = "international", draft = empty_scores))
  stopifnot(empty$status == 200L, length(empty$sql) == 2L, empty$result$summary$match_count == 0L,
    length(empty$result$seasonal_results) == 0L, length(empty$result$rows) == 0L,
    grepl("no recorded data", empty$result$answer))
  extra_body <- request(list(domain = "international", draft = scores, clarification_used = FALSE))
  stopifnot(extra_body$status == 400L, length(extra_body$sql) == 0L)
  one_team <- scores; one_team$entities <- scores$entities[1]
  unavailable_scores <- scores; unavailable_scores$seasons <- list(2099L)
  for (bad in list(c(scores, list(group_type = "team")), c(scores, list(opponent = list(type = "team", name = "England"))),
      c(scores, list(conditions = list(list(measure = "goals")))), c(scores, list(second_score = "goals")),
      modifyList(scores, list(measure = "goals")), unavailable_scores,
      modifyList(scores, list(competition = "World Cup")), modifyList(scores, list(aggregation = "sum")), one_team)) {
    rejected_score <- request(list(domain = "international", draft = bad))
    if (rejected_score$status != 400L) stop("Invalid score draft accepted: ", jsonlite::toJSON(bad, auto_unbox = TRUE))
    stopifnot(length(rejected_score$sql) == 1L,
      is.null(rejected_score$result$rows), is.null(rejected_score$result$answer))
  }
  first_score <- request(list(domain = "international", question = q))
  second_score <- request(list(domain = "international", question = q, clarification_used = TRUE, continuation = first_score$result$continuation))
  third_score <- request(list(domain = "international", draft = scores, continuation = second_score$result$continuation))
  replay_score <- request(list(domain = "international", draft = scores, continuation = second_score$result$continuation))
  stopifnot(first_score$result$action == "clarify", second_score$result$action == "builder", third_score$result$action == "answer",
    length(first_score$sql) == 1L, length(second_score$sql) == 1L, length(third_score$sql) == 1L,
    third_score$result$query_budget$used == 3L, third_score$result$seasonal_results[[1]]$total_value == 310,
    replay_score$status == 400L, length(replay_score$sql) == 0L)
  # A compiler seam must not let an unvalidated typed plan reach the score executor.
  real_compiler <- compile_ask_stats_builder
  forged <- real_compiler(scores, "international", .ask_stats_cache$entries$international$catalog)$plan
  forged$conditions <- list(list(measure = "goals"))
  compile_ask_stats_builder <<- function(...) list(status = "ok", plan = forged)
  forged_result <- request(list(domain = "international", draft = scores))
  compile_ask_stats_builder <<- real_compiler
  stopifnot(forged_result$status == 400L, length(forged_result$sql) == 1L, is.null(forged_result$result$rows))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "UPDATE public_senior_womens_national_sides SET nation='Australia', display_name='Australian Diamonds' WHERE application_source='fixture' AND squad_id=902")
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('9',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('9',64) WHERE domain='international'")
  })
  ambiguous_score <- request(list(domain = "international", draft = scores))
  stopifnot(ambiguous_score$status == 400L, ambiguous_score$result$code == "ambiguous",
    ambiguous_score$result$field == "entities.1.name", length(ambiguous_score$sql) == 1L)
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "UPDATE public_senior_womens_national_sides SET nation='New Zealand', display_name='New Zealand' WHERE application_source='fixture' AND squad_id=902")
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('8',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('8',64) WHERE domain='international'")
  })
  first <- request(list(domain = "international", question = q))
  stopifnot(first$status == 200L, first$result$action == "clarify", first$result$query_budget$used == 1L,
    length(first$sql) == 1L, grepl("ask_stats_versions", first$sql[[1]], fixed = TRUE), is.character(first$result$continuation))
  stored <- .ask_stats_continuations[[first$result$continuation]]
  stopifnot(setequal(names(stored), c("domain", "version", "catalog", "used", "state", "expires", "bytes", "client")),
    !grepl(q, paste(capture.output(str(stored)), collapse = " "), fixed = TRUE))
  second <- request(list(domain = "international", question = q, clarification_used = TRUE, continuation = first$result$continuation))
  stopifnot(second$result$action == "builder", second$result$query_budget$used == 2L,
    length(second$sql) == 1L, !identical(first$result$continuation, second$result$continuation))
  replay <- request(list(domain = "international", question = q, clarification_used = TRUE, continuation = first$result$continuation))
  stopifnot(replay$status >= 400L, length(replay$sql) == 0L)
  original <- "What was Alex Archer's score?"
  initial <- request(list(domain = "domestic", question = original))
  handoff <- request(list(domain = "domestic", question = original, clarification_used = TRUE, continuation = initial$result$continuation))
  revised <- request(list(domain = "domestic", question = "What was Alex Archer's highest points in a match in 2025?",
    clarification_used = TRUE, continuation = handoff$result$continuation))
  stopifnot(handoff$result$action == "builder", length(handoff$sql) == 1L,
    revised$result$action == "answer", revised$result$query_budget$used == 3L, length(revised$sql) == 1L,
    revised$result$rows[[1]]$total_value == 31)
  draft <- list(shape = "match_record", entity = list(type = "player", name = "Liz Watson"),
    measure = "netPoints", ranking = "highest", seasons = list(2023L), competition = "Constellation Cup")
  answer <- request(list(domain = "international", draft = draft, continuation = second$result$continuation))
  stopifnot(answer$result$action == "answer", answer$result$query_budget$used == 3L,
    answer$result$query_budget$maximum == 3L, length(answer$sql) == 1L,
    grepl("ask_stats_versions", answer$sql[[1]], fixed = TRUE), answer$result$summary$match_count == 0L)
  invalid_first <- request(list(domain = "international", question = q))
  bad_draft <- draft; bad_draft$entity$id <- 9010L
  rejected <- request(list(domain = "international", draft = bad_draft, continuation = invalid_first$result$continuation))
  stopifnot(rejected$status == 400L, length(rejected$sql) == 0L,
    rejected$result$query_budget$used == 1L, !identical(rejected$result$continuation, invalid_first$result$continuation))
  corrected <- request(list(domain = "international", draft = draft, continuation = rejected$result$continuation))
  stopifnot(corrected$result$action == "answer", corrected$result$query_budget$used == 2L, length(corrected$sql) == 1L)
  stale_validation_first <- request(list(domain = "international", question = q))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('d', 64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('d', 64) WHERE domain='international'")
  })
  stale_validation <- request(list(domain = "international", draft = bad_draft, continuation = stale_validation_first$result$continuation))
  stopifnot(stale_validation$status == 400L, length(stale_validation$sql) == 0L,
    grepl("saved archive snapshot", stale_validation$result$error, fixed = TRUE),
    !is.null(stale_validation$result$continuation), is.null(stale_validation$result$answer))
  stale_after_validation <- request(list(domain = "international", draft = draft, continuation = stale_validation$result$continuation))
  stale_validation_replay <- request(list(domain = "international", draft = draft, continuation = stale_validation$result$continuation))
  stopifnot(stale_after_validation$status == 409L, stale_after_validation$result$code == "archive_changed",
    length(stale_after_validation$sql) == 1L, grepl("ask_guard_token", stale_after_validation$sql[[1]], fixed = TRUE),
    is.null(stale_after_validation$result$answer), is.null(stale_after_validation$result$rows),
    is.null(stale_after_validation$result$continuation), stale_validation_replay$status == 400L, !length(stale_validation_replay$sql))
  old_client <- request(list(domain = "international", question = q, clarification_used = TRUE))
  stopifnot(old_client$status >= 400L, length(old_client$sql) == 0L)
  mismatch_first <- request(list(domain = "international", question = q))
  mismatch <- request(list(domain = "domestic", question = q, clarification_used = TRUE, continuation = mismatch_first$result$continuation))
  stopifnot(mismatch$status >= 400L, length(mismatch$sql) == 0L)
  mismatch_replay <- request(list(domain = "international", question = q, clarification_used = TRUE, continuation = mismatch_first$result$continuation))
  stopifnot(mismatch_replay$status >= 400L, length(mismatch_replay$sql) == 0L)
  expired_first <- request(list(domain = "international", question = q))
  .ask_stats_continuations[[expired_first$result$continuation]]$expires <- unname(proc.time()[["elapsed"]]) - 1
  expired <- request(list(domain = "international", draft = draft, continuation = expired_first$result$continuation))
  stopifnot(expired$status >= 400L, length(expired$sql) == 0L)
  invalid <- request(list(domain = "international", draft = draft, continuation = paste(rep("f", 64), collapse = "")))
  stopifnot(invalid$status >= 400L, length(invalid$sql) == 0L)
  exhausted_first <- request(list(domain = "international", question = q))
  .ask_stats_continuations[[exhausted_first$result$continuation]]$used <- 3L
  exhausted <- request(list(domain = "international", draft = draft, continuation = exhausted_first$result$continuation))
  stopifnot(exhausted$status == 409L, length(exhausted$sql) == 0L, is.null(exhausted$result$answer))
  failed_first <- request(list(domain = "international", question = q))
  DBI::dbExecute(writer, "ALTER TABLE international_player_match_stats RENAME TO hidden_stats")
  failed <- request(list(domain = "international", draft = draft, continuation = failed_first$result$continuation))
  DBI::dbExecute(writer, "ALTER TABLE hidden_stats RENAME TO international_player_match_stats")
  failed_replay <- request(list(domain = "international", draft = draft, continuation = failed_first$result$continuation))
  stopifnot(failed$status == 503L, length(failed$sql) == 1L, failed_replay$status == 400L, length(failed_replay$sql) == 0L)
  third_first <- request(list(domain = "international", question = q))
  .ask_stats_continuations[[third_first$result$continuation]]$used <- 2L
  third <- request(list(domain = "international", draft = draft, continuation = third_first$result$continuation))
  stopifnot(third$status == 200L, third$result$query_budget$used == 3L, length(third$sql) == 1L)
  score_before_refresh <- request(list(domain = "international", question = q))
  DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('f', 64))")
  DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('f',64) WHERE domain='international'")
  stale_score <- request(list(domain = "international", draft = scores, continuation = score_before_refresh$result$continuation))
  stale_score_replay <- request(list(domain = "international", draft = scores, continuation = score_before_refresh$result$continuation))
  stopifnot(stale_score$status == 409L, stale_score$result$code == "archive_changed", length(stale_score$sql) == 1L,
    is.null(stale_score$result$rows), stale_score_replay$status == 400L, length(stale_score_replay$sql) == 0L)
  fresh_score <- request(list(domain = "international", draft = scores))
  stopifnot(fresh_score$status == 200L, fresh_score$result$action == "answer", length(fresh_score$sql) == 2L)
  first <- request(list(domain = "international", question = q))
  DBI::dbExecute(conn, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('c', 64))")
  DBI::dbExecute(conn, "UPDATE ask_stats_versions SET token = repeat('c', 64) WHERE domain = 'international'")
  stale <- request(list(domain = "international", draft = draft, continuation = first$result$continuation))
  stopifnot(stale$status == 409L, stale$result$code == "archive_changed", isTRUE(stale$result$retryable),
    length(stale$sql) == 1L, is.null(stale$result$answer), is.null(stale$result$rows))
  fresh <- request(list(domain = "international", draft = draft))
  stopifnot(fresh$status == 200L, fresh$result$action == "answer", length(fresh$sql) == 2L)
  warm <- request(list(domain = "international", draft = draft))
  warm_plan <- DBI::dbGetQuery(writer, paste("EXPLAIN (ANALYZE, TIMING OFF)", warm$sql[[1]]))[[1]]
  stopifnot(warm$status == 200L, length(warm$sql) == 2L,
    any(grepl("One-Time Filter", warm_plan, fixed = TRUE)),
    all(vapply(c("international_players", "international_matches", "international_player_match_stats"),
      function(table) any(grepl(table, warm_plan, fixed = TRUE) & grepl("never executed", warm_plan, fixed = TRUE)), logical(1))))
  domestic_question <- list(domain = "domestic", question = "What was Alex Archer's highest points in a match in 2025?")
  stopifnot(request(domestic_question)$result$action == "answer")
  stopifnot(request(list(domain = "international", draft = draft))$result$action == "answer")
  domestic_warm <- request(domestic_question)
  domestic_plan <- DBI::dbGetQuery(writer, paste("EXPLAIN (ANALYZE, TIMING OFF)", domestic_warm$sql[[1]]))[[1]]
  stopifnot(domestic_warm$result$action == "answer", any(grepl("One-Time Filter", domestic_plan, fixed = TRUE)),
    all(vapply(c("players", "teams", "matches", "player_match_stats"), function(table)
      any(grepl(table, domestic_plan, fixed = TRUE) & grepl("never executed", domestic_plan, fixed = TRUE)), logical(1))))
  # The catalogue statement remains conditional on a warm cache, and the evidence
  # statement must reject a refresh committed after it, for every executor family.
  race_cases <- list(
    list(domain = "domestic", question = "What was Alex Archer's highest points in a match in 2025?"),
    list(domain = "domestic", question = "How many times did Alex Archer record at least 30 points in a game in 2025?"),
    list(domain = "domestic", question = "Which players had the most intercepts in 2025?"),
    list(domain = "domestic", draft = list(shape = "threshold_count", entity = list(type = "players"), measure = "intercepts", comparator = ">=", threshold = 5L, grain = "match", seasons = list(2025L))),
    list(domain = "international", draft = list(shape = "threshold_count", entity = list(type = "players"), measure = "netPoints", comparator = ">=", threshold = 100L, grain = "match", seasons = list(2023L))),
    list(domain = "domestic", question = "Show Alex Archer points by season from 2024 through 2025."),
    list(domain = "international", question = "Compare Australia's and England's match scores in the 2023 World Cup."),
    list(domain = "international", draft = scores))
  for (i in seq_along(race_cases)) {
    case <- race_cases[[i]]
    baseline <- request(case)
    stopifnot(baseline$result$action == "answer", length(baseline$sql) == 2L,
      all(grepl("ask_stats_versions", baseline$sql, fixed = TRUE)))
    next_version <- sprintf("%064x", i)
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ($1, $2)", params = list(case$domain, next_version))
    before_evidence <- function() DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$1 WHERE domain=$2", params = list(next_version, case$domain))
    changed <- request(case)
    stopifnot(changed$status == 409L, length(changed$sql) == 2L,
      is.null(changed$result$answer), is.null(changed$result$rows), is.null(before_evidence))
  }
  # Classification and generation must change atomically, so a warm catalogue cannot
  # be used to answer against a different set of public matches.
  scope_race <- list(domain = "international", draft = scores)
  stopifnot(request(scope_race)$result$action == "answer")
  DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', lpad('20001',64,'0')), ('international', lpad('20002',64,'0'))")
  before_evidence <- function() DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "DELETE FROM public_senior_womens_national_sides WHERE application_source='fixture' AND squad_id=901")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=lpad('20001',64,'0') WHERE domain='international'")
  })
  changed_scope <- request(scope_race)
  stopifnot(changed_scope$status == 409L, length(changed_scope$sql) == 2L,
    is.null(changed_scope$result$answer), is.null(changed_scope$result$rows), is.null(before_evidence))
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture',901,'Australian Diamonds','Australia',901,'Australian Diamonds')")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=lpad('20002',64,'0') WHERE domain='international'")
  })

  # Isolate the trusted and untrusted team-stat rows for this continuation test.
  DBI::dbExecute(writer, "UPDATE international_matches SET stats_source=NULL")
  DBI::dbExecute(writer, "UPDATE international_matches SET stats_source='teamStats' WHERE match_id=8802")
  DBI::dbExecute(writer, "INSERT INTO international_team_match_stats (squad_id,match_id,season,squad_name,stat,match_value) VALUES (901,8802,2023,'Australian Diamonds','intercepts',12), (901,8801,2022,'Australian Diamonds','intercepts',999)")
  DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', lpad('10001',64,'0'))")
  DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=lpad('10001',64,'0') WHERE domain='international'")
  intl_trend <- list(shape = "trend", entity = list(type = "team", name = "Diamonds"), measure = "intercepts", seasons = list(2022L, 2023L, 2024L), grain = "season")
  intl_wins <- list(shape = "team_wins", entity = list(type = "team", name = "Diamonds"), opponent = list(type = "team", name = "England"), measure = "wins", seasons = list(2022L, 2023L), competition = "Netball World Cup")
  real_interpreter <- interpret_ask_stats_question
  real_seasonal_preflight <- ask_stats_international_seasonal_supported
  real_wins_preflight <- ask_stats_team_count_question_supported
  interpret_ask_stats_question <<- function(...) stop("typed request must not interpret text")
  ask_stats_international_seasonal_supported <<- function(...) stop("typed request must not preflight text")
  ask_stats_team_count_question_supported <<- function(...) stop("typed request must not preflight text")
  for (case in list(list(draft = intl_trend, table = "international_team_match_stats", count = 1L),
                    list(draft = intl_wins, table = "international_matches", count = 7L))) {
    direct <- request(list(domain = "international", draft = case$draft))
    warm <- request(list(domain = "international", draft = case$draft))
    stopifnot(direct$status == 200L, warm$status == 200L, direct$result$action == "answer",
      length(direct$sql) == 2L, length(warm$sql) == 2L, direct$result$query_budget$used == 2L,
      all(grepl("ask_stats_versions", direct$sql, fixed = TRUE)), grepl("ask_guard_token", direct$sql[[2]], fixed = TRUE),
      grepl(case$table, direct$sql[[2]], fixed = TRUE), !grepl("international_player_match_stats", direct$sql[[2]], fixed = TRUE),
      direct$result$summary$match_count == case$count, direct$result$plan[[1]]$entity$name == "Australian Diamonds",
      is.null(direct$result$question))
    if (case$draft$shape == "trend") stopifnot(direct$result$seasonal_results[[1]]$total_value == 12,
      direct$result$rows[[1]]$match_id == 8802L, grepl("lack trusted", direct$result$answer),
      grepl("2022: no recorded data", direct$result$answer), identical(unlist(direct$result$scope$seasons), 2022:2024))
    else stopifnot(direct$result$summary$recorded_match_count == 7L, direct$result$scope$competition == "Netball World Cup",
      direct$result$scope$opponent == "England", all(vapply(direct$result$rows, function(r) r$team_score > r$opponent_score, logical(1))))
  }
  empty_trend <- intl_trend; empty_trend$seasons <- list(2022L)
  empty_wins <- intl_wins; empty_wins$seasons <- list(2022L)
  for (new_draft in list(empty_trend, empty_wins)) {
    empty <- request(list(domain = "international", draft = new_draft))
    stopifnot(empty$status == 200L, length(empty$sql) == 2L, empty$result$summary$match_count == 0L,
      !length(empty$result$rows), grepl("no recorded", empty$result$answer, ignore.case = TRUE))
  }
  unscoped <- intl_wins; unscoped$competition <- NULL
  unscoped_answer <- request(list(domain = "international", draft = unscoped))
  stopifnot(unscoped_answer$status == 200L, is.null(unscoped_answer$result$scope$competition),
    unscoped_answer$result$summary$match_count == 7L)
  interpret_ask_stats_question <<- real_interpreter
  ask_stats_international_seasonal_supported <<- real_seasonal_preflight
  ask_stats_team_count_question_supported <<- real_wins_preflight
  for (new_draft in list(intl_trend, intl_wins)) {
    unavailable <- new_draft; unavailable$seasons <- list(2099L)
    duplicate <- new_draft; duplicate$seasons <- list(2023L, 2023L)
    invalids <- list(c(new_draft, list(location = "home")), modifyList(new_draft, list(measure = "goals")),
      unavailable, duplicate, modifyList(new_draft, list(entity = list(type = "team", name = "Unknown"))))
    if (new_draft$shape == "trend") invalids <- c(invalids, list(c(new_draft, list(competition = "Netball World Cup")),
      c(new_draft, list(opponent = list(type = "team", name = "England"))), modifyList(new_draft, list(grain = "match"))))
    else invalids <- c(invalids, list(modifyList(new_draft, list(opponent = list(type = "team", name = "AUS"))),
      modifyList(new_draft, list(competition = "netball world cup")), c(new_draft, list(grain = "match"))))
    for (bad in invalids) {
      rejected <- request(list(domain = "international", draft = bad))
      if (rejected$status != 400L) stop("Accepted invalid international draft: ", jsonlite::toJSON(bad, auto_unbox = TRUE))
      stopifnot(length(rejected$sql) == 1L, is.null(rejected$result$rows))
    }
    first_new <- score_request(list(domain = "international", question = q))
    stored_new <- .ask_stats_continuations[[first_new$result$continuation]]
    second_new <- score_request(list(domain = "international", question = q, clarification_used = TRUE, continuation = first_new$result$continuation))
    bad <- c(new_draft, list(private_field = "private_value"))
    rejected <- score_request(list(domain = "international", draft = bad, continuation = second_new$result$continuation))
    continued <- score_request(list(domain = "international", draft = new_draft, continuation = rejected$result$continuation))
    replay <- request(list(domain = "international", draft = new_draft, continuation = rejected$result$continuation))
    stopifnot(first_new$result$action == "clarify", second_new$result$action == "builder", rejected$status == 400L,
      !length(rejected$sql), rejected$result$query_budget$used == 2L, !grepl("private", jsonlite::toJSON(rejected$result), fixed = TRUE),
      !grepl(q, paste(capture.output(str(stored_new)), collapse = " "), fixed = TRUE),
      !any(grepl(q, c(first_new$sql, second_new$sql, continued$sql, score_logs), fixed = TRUE)),
      !any(grepl("private_value", score_logs, fixed = TRUE)),
      continued$result$action == "answer", continued$result$query_budget$used == 3L,
      length(c(first_new$sql, second_new$sql, continued$sql)) == 3L,
      grepl("ask_guard_token", continued$sql[[1]], fixed = TRUE), replay$status == 400L, !length(replay$sql))
    expired_start <- request(list(domain = "international", question = q))
    .ask_stats_continuations[[expired_start$result$continuation]]$expires <- unname(proc.time()[["elapsed"]]) - 1
    expired_new <- request(list(domain = "international", draft = new_draft, continuation = expired_start$result$continuation))
    stopifnot(expired_new$status == 400L, !length(expired_new$sql))
    stale_start <- request(list(domain = "international", question = q))
    version <- sprintf("%064x", if (new_draft$shape == "trend") 10002L else 10003L)
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', $1)", params = list(version))
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$1 WHERE domain='international'", params = list(version))
    stale_invalid <- request(list(domain = "international", draft = bad, continuation = stale_start$result$continuation))
    stale_new <- request(list(domain = "international", draft = new_draft, continuation = stale_invalid$result$continuation))
    replay_new <- request(list(domain = "international", draft = new_draft, continuation = stale_invalid$result$continuation))
    stopifnot(stale_invalid$status == 400L, !length(stale_invalid$sql), grepl("saved archive snapshot", stale_invalid$result$error),
      stale_new$status == 409L, stale_new$result$code == "archive_changed", length(stale_new$sql) == 1L,
      is.null(stale_new$result$rows), replay_new$status == 400L, !length(replay_new$sql))
    real_compile <- compile_ask_stats_builder
    forged <- real_compile(new_draft, "international", .ask_stats_cache$entries$international$catalog)$plan
    forged$extra <- TRUE
    compile_ask_stats_builder <<- function(...) list(status = "ok", plan = forged)
    invalid_plan <- request(list(domain = "international", draft = new_draft))
    compile_ask_stats_builder <<- real_compile
    stopifnot(invalid_plan$status == 400L, length(invalid_plan$sql) == 1L)
  }
  for (i in seq_along(list(empty_trend, empty_wins))) {
    new_draft <- list(empty_trend, empty_wins)[[i]]
    first_empty <- request(list(domain = "international", question = q))
    builder_empty <- request(list(domain = "international", question = q, clarification_used = TRUE, continuation = first_empty$result$continuation))
    answer_empty <- request(list(domain = "international", draft = new_draft, continuation = builder_empty$result$continuation))
    stopifnot(answer_empty$status == 200L, answer_empty$result$query_budget$used == 3L,
      length(c(first_empty$sql, builder_empty$sql, answer_empty$sql)) == 3L,
      answer_empty$result$summary$match_count == 0L, !length(answer_empty$result$rows),
      grepl("no recorded", answer_empty$result$answer, ignore.case = TRUE))
    stale_empty_first <- request(list(domain = "international", question = q))
    version <- sprintf("%064x", 10003L + i)
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', $1)", params = list(version))
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$1 WHERE domain='international'", params = list(version))
    stale_empty <- request(list(domain = "international", draft = new_draft, continuation = stale_empty_first$result$continuation))
    stopifnot(stale_empty$status == 409L, stale_empty$result$code == "archive_changed", length(stale_empty$sql) == 1L,
      is.null(stale_empty$result$rows), is.null(stale_empty$result$answer))
    # Also test a refresh between the direct cache check and the guarded evidence query.
    baseline <- request(list(domain = "international", draft = new_draft))
    version <- sprintf("%064x", 10005L + i)
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', $1)", params = list(version))
    before_evidence <- function() DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$1 WHERE domain='international'", params = list(version))
    raced <- request(list(domain = "international", draft = new_draft))
    stopifnot(baseline$status == 200L, length(baseline$sql) == 2L, raced$status == 409L,
      length(raced$sql) == 2L, is.null(raced$result$rows), is.null(before_evidence))
  }
  for (i in seq_along(list(intl_trend, intl_wins))) {
    new_draft <- list(intl_trend, intl_wins)[[i]]
    baseline <- request(list(domain = "international", draft = new_draft))
    version <- sprintf("%064x", 10010L + i)
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', $1)", params = list(version))
    before_evidence <- function() DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=$1 WHERE domain='international'", params = list(version))
    raced <- request(list(domain = "international", draft = new_draft))
    stopifnot(baseline$status == 200L, baseline$result$summary$match_count > 0L, length(baseline$sql) == 2L,
      raced$status == 409L, length(raced$sql) == 2L, is.null(raced$result$rows), is.null(before_evidence))
  }
  DBI::dbWithTransaction(writer, {
    DBI::dbExecute(writer, "UPDATE international_players SET short_display_name='Watto' WHERE player_id=9010")
    DBI::dbExecute(writer, "INSERT INTO ask_stats_version_history VALUES ('international', repeat('e',64))")
    DBI::dbExecute(writer, "UPDATE ask_stats_versions SET token=repeat('e',64) WHERE domain='international'")
  })
  renamed <- draft; renamed$entity$name <- "Watto"
  refreshed <- request(list(domain = "international", draft = renamed))
  stopifnot(refreshed$status == 200L, length(refreshed$sql) == 2L,
    refreshed$result$action == "answer", refreshed$result$plan[[1]]$entity$name == "Liz Watson")
  first <- request(list(domain = "international", question = q))
  current_conn <- writer
  replaced <- request(list(domain = "international", draft = draft, continuation = first$result$continuation))
  stopifnot(replaced$status >= 400L, length(replaced$sql) == 0L)
  current_conn <- conn
  # Two real statements can lead to a builder; its final attempt is the third.
  DBI::dbExecute(writer, "ALTER TABLE matches DROP COLUMN match_status")
  domestic <- request(list(domain = "domestic", question = "What was Alex Archer's highest points in a match in 2025?"))
  domestic_draft <- list(shape = "match_record", entity = list(type = "player", name = "Alex Archer"),
    measure = "points", ranking = "highest", seasons = list(2025L))
  stopifnot(domestic$result$action == "builder", length(domestic$sql) == 2L, domestic$result$query_budget$used == 2L)
  third_attempt <- request(list(domain = "domestic", draft = domestic_draft, continuation = domestic$result$continuation))
  stopifnot(third_attempt$status == 409L, length(third_attempt$sql) == 1L,
    length(c(domestic$sql, third_attempt$sql)) == 3L, is.null(third_attempt$result$answer))
  replay_third <- request(list(domain = "domestic", draft = domestic_draft, continuation = domestic$result$continuation))
  stopifnot(replay_third$status == 400L, length(replay_third$sql) == 0L)
  DBI::dbExecute(conn, "INSERT INTO ask_stats_version_history VALUES ('international', 'invalid')")
  DBI::dbExecute(conn, "UPDATE ask_stats_versions SET token='invalid' WHERE domain='international'")
  invalid_generation <- request(list(domain = "international", draft = draft))
  stopifnot(invalid_generation$status == 503L, length(invalid_generation$sql) == 1L, is.null(invalid_generation$result$answer))
  DBI::dbExecute(conn, "DELETE FROM ask_stats_versions WHERE domain = 'international'")
  missing <- request(list(domain = "international", draft = draft))
  stopifnot(missing$status >= 400L, length(missing$sql) == 1L, is.null(missing$result$answer))
  cat("Ask the Stats continuation integration checks passed.\n")
}
main()

# A full continuation store is a classed, distinguishable condition (reported as 503 by the API).
local({
  ask_stats_clear_continuations()
  context <- new.env(parent = emptyenv())
  context$domain <- "domestic"; context$version <- strrep("a", 64); context$catalog <- list(); context$used <- 0L
  context$client <- strrep("b", 64); context$expires <- NULL
  for (i in seq_len(32L)) ask_stats_issue_continuation(context, "clarify")
  full <- tryCatch(ask_stats_issue_continuation(context, "clarify"), error = function(error) error)
  stopifnot(inherits(full, "ask_stats_capacity"))
  ask_stats_clear_continuations()
  cat("Continuation capacity is a classed condition.\n")
})
