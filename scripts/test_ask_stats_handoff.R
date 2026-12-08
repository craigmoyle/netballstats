#!/usr/bin/env Rscript

# Exercise the route without a database or a running Plumber server.
source("R/database.R")
source("R/ask_stats_continuation.R")
source("R/ask_stats_catalog_cache.R")
expressions <- parse("api/plumber.R")
load_definition <- function(name) {
  matches <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("<-")) && identical(expr[[2]], as.name(name))
  }, expressions)
  stopifnot(length(matches) == 1L)
  eval(matches[[1]], envir = .GlobalEnv)
}
load_definition("ask_stats_handoff_prefill")
load_definition("api_log")
real_api_log <- api_log
route <- Filter(function(expr) {
  is.call(expr) && identical(expr[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(expr), collapse = " "), fixed = TRUE)
}, expressions)
stopifnot(length(route) == 1L)
ask <- eval(route[[1]])

json_error <- function(res, status, message) { res$status <- status; list(error = message) }
database_unavailable <- function(res, error) stop(error)
handle_request_error <- function(error, res) stop(error)
logs <- list()
api_log <- function(...) {
  logs[[length(logs) + 1L]] <<- list(...)
  real_api_log(...)
}
get_db_conn <- function() TRUE
resolve_rate_limit_client_key <- function(req) "test-client"
queries <- 0L
ask_stats_evidence_rows <- function(conn, query, params, context) {
  ask_stats_reserve_sql(context)
  queries <<- queries + 1L
  data.frame(marker = 1L)
}
load_ask_stats_catalog <- function(conn, domain, context) {
  ask_stats_reserve_sql(context)
  context$version <- paste(rep("a", 64), collapse = "")
  queries <<- queries + 1L
  list(seasons = c(2023L, 2024L))
}
seen_domain <- NULL
seen_catalog <- NULL
seen_draft <- NULL
compiled <- NULL
compile_ask_stats_builder <- function(draft, domain, catalog) {
  seen_draft <<- list(draft = draft, domain = domain, catalog = catalog)
  compiled
}
executions <- 0L
seasonal_entities <- NULL
seasonal_supported <- FALSE
seen_seasonal_plan <- NULL
seen_seasonal_question <- NULL
interpret_ask_stats_question <- function(question, domain, catalog) {
  seen_domain <<- domain
  interpretation
}
ask_stats_rankings_supported <- function(domain, plan, question, catalog) FALSE
ask_stats_international_seasonal_supported <- function(plan, question, catalog) FALSE
team_count_supported <- FALSE
team_wording_supported <- FALSE
seen_team_wording <- NULL
ask_stats_team_count_plan <- function(domain, plan, catalog) team_count_supported
ask_stats_team_count_question_supported <- function(question, plan, teams) {
  seen_team_wording <<- list(question = question, plan = plan)
  team_wording_supported
}
ask_stats_seasonal_plan <- function(domain, plan) {
  seen_seasonal_plan <<- list(domain = domain, plan = plan)
  seasonal_entities
}
ask_stats_seasonal_question_supported <- function(question, plan, entities) {
  seen_seasonal_question <<- list(question = question, plan = plan, entities = entities)
  seasonal_supported
}
ask_stats_execute_plan <- function(conn, domain, plan, catalog, context) {
  seen_catalog <<- catalog
  executions <<- executions + 1L
  if (identical(domain, "domestic") && (identical(plan$measure, "points") || plan$shape %in% c("comparison", "trend", "team_wins"))) {
    ask_stats_reserve_sql(context)
    queries <<- queries + 1L
    list(rows = data.frame())
  } else NULL
}
ask_stats_query_response <- function(question, domain, plan, execution, seasons, typed = FALSE) {
  list(action = "answer", question = question, measure = plan$measure, domain = domain, query_budget = list(used = 2L, maximum = 3L))
}
ask_stats_clarification_text <- function(missing) "What is missing?"

request <- function(body) {
  res <- new.env(parent = emptyenv())
  res$status <- 200L
  result <- ask(list(postBody = body), res)
  list(status = res$status, result = result)
}
encode <- function(value) jsonlite::toJSON(value, auto_unbox = TRUE, null = "null")
response_json <- function(result) jsonlite::fromJSON(encode(result), simplifyVector = FALSE)

for (body in c("[]", "[{}]", "null", "{", '{"domain":"domestic","domain":"international","question":"x"}',
               '{"domain":"domestic","question":"x","clarification_used":null}',
               '{"domain":"domestic","question":"x","clarification_used":"true"}',
               '{"domain_extra":"domestic","question":"x"}',
               '{"domain":"domestic","question_extra":"x"}')) {
  before <- queries
  before_executions <- executions
  stopifnot(request(body)$status == 400L, queries == before, executions == before_executions)
}

plan <- list(
  shape = "comparison", entity = list(type = "player", id = 1L, name = "Alex"),
  entities = list(list(type = "player", id = 1L, name = "Alex"), list(type = "player", id = 2L, name = "Sam")),
  measure = "netPoints", ranking = "lowest", seasons = c(2023L, 2024L),
  season_window = list(kind = "latest_available", count = 2L),
  opponent = list(type = "team", id = 3L, name = "Hawks"), competition = "World Cup",
  team_filter = list(type = "team", id = 4L, name = "Diamonds"), grain = "season"
)
interpretation <- list(action = "answer", plan = list(plan))
before_queries <- queries
before_executions <- executions
out <- response_json(request('{"domain":"international","question":"compare"}')$result)
prefill <- out$builder_prefill
stopifnot(queries == before_queries + 1L, executions == before_executions,
          identical(seen_domain, "international"), out$action == "builder", prefill$domain == "international", prefill$shape == "comparison",
          identical(unlist(prefill$subjects), c("Alex", "Sam")), prefill$ranking == "lowest",
          prefill$season_window$count == 2, prefill$opponent$name == "Hawks",
          prefill$competition == "World Cup", prefill$team_filter == "Diamonds",
          prefill$interpreted$shape == "comparison", prefill$interpreted$grain == "season",
          length(prefill$interpreted$entities) == 2, length(prefill$seasons) == 2)

plan$shape <- "combination"
plan$conditions <- list(list(measure = "netPoints", comparator = ">", threshold = 100),
                        list(measure = "gain", comparator = ">=", threshold = 5))
interpretation <- list(action = "answer", plan = list(plan))
prefill <- response_json(request('{"domain":"domestic","question":"both"}')$result)$builder_prefill
stopifnot(prefill$shape == "combination", length(prefill$filters) == 2,
          prefill$filters[[1]]$operator == ">", prefill$filters[[2]]$stat == "gain",
          length(prefill$interpreted$conditions) == 2)

interpretation <- list(action = "clarify", missing = c("scope"),
                       understood = list(entity = plan$entity, measure = "points", seasons = 2024L))
out <- response_json(request('{"domain":"international","question":"score","clarification_used_extra":true}')$result)
stopifnot(identical(out$action, "clarify"), identical(out$understood$domain, "international"),
          is.list(out$understood$seasons), length(out$understood$seasons) == 1)
first <- response_json(request('{"domain":"domestic","question":"score"}')$result)
before_queries <- queries
before_executions <- executions
out <- response_json(request(encode(list(domain = "domestic", question = "score", clarification_used = TRUE, continuation = first$continuation)))$result)
stopifnot(queries == before_queries + 1L, executions == before_executions,
          out$action == "builder", out$builder_prefill$domain == "domestic",
          is.null(out$builder_prefill$shape), out$builder_prefill$subject == "Alex",
          out$builder_prefill$stat == "points", out$missing[[1]] == "scope")

interpretation <- list(action = "builder", prefill = list(domain = "domestic", ranking = "lowest"), reason = "broad")
before_queries <- queries
before_executions <- executions
prefill <- response_json(request('{"domain":"international","question":"broad"}')$result)$builder_prefill
stopifnot(queries == before_queries + 1L, executions == before_executions,
          prefill$domain == "international", prefill$ranking == "lowest", is.null(prefill$shape))

interpretation <- list(action = "answer", plan = list(modifyList(plan, list(shape = "match_record", ranking = "lowest"))))
prefill <- response_json(request('{"domain":"domestic","question":"lowest"}')$result)$builder_prefill
stopifnot(prefill$shape == "lowest", prefill$interpreted$shape == "match_record")

interpretation <- list(action = "answer", plan = list(plan, modifyList(plan, list(seasons = 2024L))))
before_queries <- queries
before_executions <- executions
out <- response_json(request('{"domain":"domestic","question":"multi-step"}')$result)
stopifnot(queries == before_queries + 1L, executions == before_executions, identical(out$action, "builder"), length(out$builder_prefill$interpreted_plan) == 2,
          is.list(out$builder_prefill$interpreted_plan[[2]]$seasons), length(out$builder_prefill$interpreted_plan[[2]]$seasons) == 1)

for (shape in c("comparison", "trend")) {
  seasonal_plan <- list(shape = shape, entity = plan$entity, entities = plan$entities,
                        measure = "netPoints", seasons = c(2023L, 2024L))
  interpretation <- list(action = "answer", plan = list(seasonal_plan))
  seasonal_entities <- NULL
  seen_seasonal_question <- NULL
  before_queries <- queries
  before_executions <- executions
  out <- response_json(request('{"domain":"domestic","question":"seasonal"}')$result)
  stopifnot(out$action == "builder", queries == before_queries + 1L, executions == before_executions,
            out$query_budget$used == 1, length(out$rows) == 0,
            out$builder_prefill$question == "seasonal", out$builder_prefill$shape == shape,
            identical(seen_seasonal_plan, list(domain = "domestic", plan = seasonal_plan)),
            is.null(seen_seasonal_question))

  seasonal_entities <- if (shape == "comparison") seasonal_plan$entities else list(seasonal_plan$entity)
  seasonal_supported <- FALSE
  before_queries <- queries
  before_executions <- executions
  out <- response_json(request('{"domain":"domestic","question":"seasonal"}')$result)
  stopifnot(out$action == "builder", queries == before_queries + 1L, executions == before_executions,
            out$query_budget$used == 1, length(out$rows) == 0,
            out$builder_prefill$question == "seasonal", out$builder_prefill$shape == shape,
            identical(seen_seasonal_question, list(question = "seasonal", plan = seasonal_plan, entities = seasonal_entities)))

  seasonal_supported <- TRUE
  before_queries <- queries
  before_executions <- executions
  out <- response_json(request('{"domain":"domestic","question":"seasonal"}')$result)
  stopifnot(out$action == "answer", queries == before_queries + 2L, executions == before_executions + 1L,
            out$measure == "netPoints", out$domain == "domestic")

  interpretation <- list(action = "answer", plan = list(seasonal_plan, seasonal_plan))
  seen_seasonal_question <- NULL
  before_queries <- queries
  before_executions <- executions
  out <- response_json(request('{"domain":"domestic","question":"multi-step seasonal"}')$result)
  stopifnot(out$action == "builder", queries == before_queries + 1L, executions == before_executions,
            length(out$builder_prefill$interpreted_plan) == 2, is.null(seen_seasonal_question))
}

interpretation <- list(action = "answer", plan = list(list(
  shape = "match_record", entity = list(type = "player", id = 1L, name = "Alex"),
  measure = "points", ranking = "highest", seasons = 2024L
)))
before_queries <- queries
before_executions <- executions
out <- response_json(request('{"domain":"domestic","question":"Alex points"}')$result)
stopifnot(identical(out$action, "answer"), queries == before_queries + 2L, executions == before_executions + 1L,
          identical(out$measure, "points"), identical(out$domain, "domestic"),
          identical(seen_catalog$seasons, c(2023L, 2024L)))

team_plan <- list(shape = "team_wins", entity = list(type = "team", id = 1L, name = "Hawks"),
                  opponent = list(type = "team", id = 2L, name = "Sparks"), measure = "team_match_score")
interpretation <- list(action = "answer", plan = list(team_plan))
team_count_supported <- TRUE
before_queries <- queries
before_executions <- executions
out <- response_json(request('{"domain":"domestic","question":"invalid team wording"}')$result)
stopifnot(out$action == "builder", queries == before_queries + 1L, executions == before_executions,
          out$query_budget$used == 1L, !length(out$rows),
          identical(seen_team_wording, list(question = "invalid team wording", plan = team_plan)))
team_wording_supported <- TRUE
before_queries <- queries
before_executions <- executions
out <- response_json(request('{"domain":"domestic","question":"valid team wording"}')$result)
stopifnot(out$action == "answer", queries == before_queries + 2L, executions == before_executions + 1L)

missing_shape <- ask_stats_handoff_prefill(list(shape = "match_record"), "domestic", "x")
missing_subject <- ask_stats_handoff_prefill(list(shape = "threshold_count"), "domestic", "x")
stopifnot(is.null(missing_shape$shape), is.null(missing_subject$shape))
# The compiler is a seam here: no dependency on a concurrent builder implementation.
typed_plan <- list(shape = "threshold_count", entity = list(type = "player", id = 1L, name = "Alex"),
  measure = "points", comparator = ">=", threshold = 30, grain = "match", seasons = 2024L)
typed_draft <- list(shape = "threshold_count", entity = list(type = "player", name = "Alex"),
  measure = "points", comparator = ">=", threshold = 30, grain = "match", seasons = list(2024L))
compiled <- list(status = "ok", plan = typed_plan)
before_queries <- queries
before_executions <- executions
out <- response_json(request(encode(list(domain = "domestic", draft = typed_draft)))$result)
stopifnot(identical(out$action, "answer"), "question" %in% names(out), is.null(out$question), out$query_budget$used == 2,
  out$query_budget$maximum == 3, out$plan[[1]]$shape == "threshold_count",
  out$plan[[1]]$entity$name == "Alex", out$plan[[1]]$threshold == 30,
  seen_draft$domain == "domestic", identical(seen_draft$catalog, seen_catalog),
  queries == before_queries + 2L, executions == before_executions + 1L)

# A typed seasonal plan skips wording only after the seasonal validator accepts it.
seasonal_plan <- list(shape = "comparison", entity = typed_plan$entity, entities = list(typed_plan$entity),
  measure = "netPoints", grain = "season", seasons = c(2023L, 2024L), aggregation = "average")
compiled <- list(status = "ok", plan = seasonal_plan)
seasonal_entities <- seasonal_plan$entities
seasonal_supported <- FALSE
seen_seasonal_question <- NULL
before_queries <- queries
out <- response_json(request(encode(list(domain = "domestic", draft = list(shape = "comparison"))))$result)
stopifnot(out$action == "answer", is.null(out$question), queries == before_queries + 2L,
  is.null(seen_seasonal_question), out$plan[[1]]$aggregation == "average",
  length(out$plan[[1]]$entities) == 1L, is.null(out$plan[[1]]$entity))
seasonal_entities <- NULL
before_queries <- queries
stopifnot(request(encode(list(domain = "domestic", draft = list(shape = "comparison"))))$status == 400L,
  queries == before_queries + 1L)

for (body in c('{"domain":"domestic"}',
  '{"domain":"domestic","question":"x","draft":{}}',
  '{"domain":"domestic","question":null,"draft":{}}',
  '{"domain":"domestic","draft":{},"clarification_used":true}',
  '{"domain":"domestic","draft":{},"continuation_token":null}',
  '{"domain":"domestic","draft":{},"clarification_token":"x"}',
  '{"domain":"domestic","draft":{},"token":"x"}',
  '{"domain":"domestic","draft":{},"extra":"ignored"}')) {
  before_queries <- queries
  before_executions <- executions
  stopifnot(request(body)$status == 400L, queries == before_queries, executions == before_executions)
}
compiled <- list(status = "error", code = "invalid_measure", field = "measure")
before_queries <- queries
before_executions <- executions
invalid <- request(encode(list(domain = "domestic", draft = typed_draft)))
stopifnot(invalid$status == 400L, invalid$result$code == "invalid_measure", invalid$result$field == "measure",
  invalid$result$query_budget$used == 1L, invalid$result$query_budget$maximum == 3L,
  queries == before_queries + 1L, executions == before_executions)
# Even a misbehaving compiler must not enable team counts or invalid seasonal shapes.
seasonal_entities <- NULL
for (bad_plan in list(modifyList(typed_plan, list(entity = list(type = "team", id = 1L, name = "Hawks"))),
                      modifyList(typed_plan, list(shape = "trend")))) {
  compiled <- list(status = "ok", plan = bad_plan)
  before_queries <- queries
  before_executions <- executions
  stopifnot(request(encode(list(domain = "domestic", draft = typed_draft)))$status == 400L,
    queries == before_queries + 1L, executions == before_executions)
}
private_question <- "private ask prompt 4d81"
private_sql <- "SELECT private_sql_4d81"
assert_private_failure <- function(body, error_class = "simpleError") {
  logs <<- list()
  emitted <- character()
  result <- withCallingHandlers(request(body), message = function(message) {
    emitted <<- c(emitted, conditionMessage(message))
    invokeRestart("muffleMessage")
  })
  stopifnot(result$status == 503L,
    identical(result$result$error, "The statistics API is currently unavailable. Please try again shortly."),
    identical(logs, list(list("ERROR", "ask_stats_request_failed", error_class = error_class))),
    length(emitted) == 1L)
  visible <- paste(c(encode(result$result), unlist(logs), emitted), collapse = " ")
  stopifnot(!grepl(private_question, visible, fixed = TRUE), !grepl(private_sql, visible, fixed = TRUE))
}

# Catalog, execution, and compiler failures must not expose the prompt or SQL.
question_body <- encode(list(domain = "domestic", question = private_question))
saved_catalog <- load_ask_stats_catalog
load_ask_stats_catalog <- function(...) stop(paste(private_question, private_sql))
assert_private_failure(question_body)
load_ask_stats_catalog <- saved_catalog
interpretation <- list(action = "answer", plan = list(list(
  shape = "match_record", entity = list(type = "player", id = 1L, name = "Alex"),
  measure = "points", ranking = "highest", seasons = 2024L
)))
ask_stats_execute_plan <- function(...) {
  executions <<- executions + 1L
  stop(structure(list(message = paste(db_failure, private_question, private_sql)),
    class = c("postgres_error", "error", "condition")))
}
for (db_failure in c("database failure", "statement timeout")) {
  before_queries <- queries
  before_executions <- executions
  assert_private_failure(question_body, "postgres_error")
  stopifnot(queries == before_queries + 1L, executions == before_executions + 1L)
}
compile_ask_stats_builder <- function(...) stop(paste(private_question, private_sql))
assert_private_failure(encode(list(domain = "domestic", draft = typed_draft)))

# With the disposable browser fixture, trace the real route, compiler and SQL together.
trace_real_route <- function(dbname) {
  source("api/R/helpers.R", local = .GlobalEnv)
  source("R/ask_stats_builder.R", local = .GlobalEnv)
  source("R/ask_stats_runtime.R", local = .GlobalEnv)
  for (name in c("json_scalar", "record_to_scalars", "rows_to_records")) load_definition(name)
  conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = dbname)
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  get_db_conn <<- function() conn
  interpret_ask_stats_question <<- function(...) stop("A standalone draft must not call the interpreter")
  sql <- character()
  .ask_handoff_trace <<- function(statement) sql <<- c(sql, statement)
  trace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"),
    tracer = quote(.ask_handoff_trace(statement)), print = FALSE)
  on.exit({
    untrace("dbSendQuery", signature = "PqConnection", where = asNamespace("DBI"))
    rm(.ask_handoff_trace, envir = .GlobalEnv)
  }, add = TRUE)
  run <- function(body) {
    sql <<- character()
    result <- request(encode(body))
    list(status = result$status, body = response_json(result$result), sql = sql)
  }
  draft <- list(shape = "match_record", entity = list(type = "player", name = "A. Archer"),
    measure = "points", ranking = "highest", seasons = list(kind = "all_available"))
  out <- run(list(domain = "domestic", draft = draft))
  stopifnot(out$status == 200L, out$body$action == "answer", is.null(out$body$question),
    out$body$plan[[1]]$entity$name == "Alex Archer", out$body$plan[[1]]$seasons$kind == "all_available",
    identical(unlist(out$body$scope$seasons), c(2024L, 2025L)), out$body$rows[[1]]$match_id == 5001L,
    out$body$rows[[1]]$total_value == 31, length(out$sql) == 2L,
    grepl("SELECT DISTINCT 'player' AS kind", out$sql[[1]], fixed = TRUE),
    grepl("player_match_stats", out$sql[[2]], fixed = TRUE),
    out$body$query_budget$used == 2L, out$body$query_budget$maximum == 3L)
  out <- run(list(domain = "domestic", draft = draft, clarification_used = FALSE))
  stopifnot(out$status == 200L, out$body$action == "answer", is.null(out$body$question), length(out$sql) == 2L)
  seasonal <- list(shape = "comparison", entities = list(list(type = "player", name = "A. Archer"),
    list(type = "player", name = "T. Turner")), measure = "points", seasons = list(2024L, 2025L),
    grain = "season", aggregation = "total")
  out <- run(list(domain = "domestic", draft = seasonal))
  stopifnot(out$status == 200L, out$body$action == "answer", is.null(out$body$question),
    out$body$plan[[1]]$aggregation == "total", out$body$plan[[1]]$entities[[1]]$name == "Alex Archer",
    length(out$body$seasonal_results) == 4L, length(out$sql) == 2L,
    grepl("player_match_participation", out$sql[[2]], fixed = TRUE),
    grepl("ask_stats_versions", out$sql[[2]], fixed = TRUE), out$body$query_budget$used == 2L)
  private_draft <- draft
  private_draft[["private_field_4d81"]] <- "private_value_4d81"
  out <- run(list(domain = "domestic", draft = private_draft))
  stopifnot(out$status == 400L, out$body$code == "unknown_field", is.null(out$body$field), length(out$sql) == 1L,
    !grepl("private_field_4d81|private_value_4d81", encode(out$body)))
  draft$seasons <- list(2035L)
  out <- run(list(domain = "domestic", draft = draft))
  stopifnot(out$status == 400L, out$body$code == "unavailable", out$body$field == "seasons",
    length(out$sql) == 1L, out$body$query_budget$used == 1L, is.null(out$body$rows))
  out <- run(list(domain = "domestic", draft = draft, clarification_used = TRUE))
  stopifnot(out$status == 400L, length(out$sql) == 0L)
  draft$entity$name <- "Liz Watson"; draft$measure <- "netPoints"; draft$seasons <- list(2023L)
  draft$competition <- "Constellation Cup"
  out <- run(list(domain = "international", draft = draft))
  stopifnot(out$status == 200L, out$body$action == "answer", out$body$summary$match_count == 0L,
    length(out$body$rows) == 0L, identical(unlist(out$body$scope$seasons), 2023L),
    out$body$scope$competition == "Constellation Cup", length(out$sql) == 2L,
    grepl("international_player_match_stats", out$sql[[2]], fixed = TRUE),
    out$body$query_budget$used == 2L)
}
fixture_db <- Sys.getenv("ASK_STATS_HANDOFF_PGDATABASE")
if (nzchar(fixture_db)) trace_real_route(fixture_db) else cat("SKIP real route SQL trace: set ASK_STATS_HANDOFF_PGDATABASE and PG connection variables for the disposable browser fixture.\n")
cat("Ask the Stats handoff contract checks passed.\n")
