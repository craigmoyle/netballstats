#!/usr/bin/env Rscript

source("api/R/helpers.R")
source("R/international_scope.R")
source("api/R/international_helpers.R")
source("api/R/parse_question.R")
source("R/query_contract.R")

assert_true <- function(value, message) {
  if (!isTRUE(value)) stop(message, call. = FALSE)
}

entities <- list(
  players = data.frame(
    player_id = c(101L, 102L),
    player_name = c("Grace Nweke", "Liz Watson"),
    canonical_name = c("Grace Nweke", "Liz Watson"),
    stringsAsFactors = FALSE
  ),
  teams = data.frame(
    squad_id = c(201L, 202L),
    squad_name = c("Australian Diamonds", "New Zealand"),
    stringsAsFactors = FALSE
  )
)
available_stats <- c("gain", "goalAssists", "goals", "intercepts")

expected_domestic <- list(
  list("How many times has Grace Nweke scored 45+ goals in 2024?", "count"),
  list("Which players had 5+ gains in 2024?", "list"),
  list("What is Grace Nweke's highest goal assist total in 2024?", "record"),
  list("Vixens vs Swifts goal assists in 2025", "comparison"),
  list("Grace Nweke goal assists across 2023, 2024, 2025", "trend"),
  list("Highest single-game intercepts all time", "record"),
  list("Players with 40+ goals and 5+ gains in 2024", "combination"),
  list("Which teams had the lowest general play turnovers in 2024?", "record")
)

case_count <- 0L
for (index in seq_len(75L)) {
  for (case in expected_domestic) {
    question <- case[[1]]
    preview <- preview_ask_the_stats_parse(question)
    assert_true(isTRUE(preview$success) || identical(preview$status, "supported"), paste("Domestic parse failed:", question))
    contract <- query_contract_from_domestic_preview(preview)
    assert_true(identical(contract$shape, case[[2]]), paste("Wrong contract shape:", question))
    validate_query_contract(contract)
    case_count <- case_count + 1L
  }
}

international_cases <- list(
  list("Which players have the most goals in 2024?", "player_leaders"),
  list("Which teams have the most goal assists in 2024?", "team_leaders"),
  list("What is Grace Nweke's highest goals in a match in 2024?", "player_record"),
  list("Which teams have the most wins against New Zealand?", "team_wins"),
  list("Who leads in gains in 2023?", "player_leaders")
)
for (index in seq_len(50L)) {
  for (case in international_cases) {
    parsed <- parse_international_query_contract(case[[1]], entities, available_stats)
    assert_true(identical(parsed$status, "supported"), paste("International parse failed:", case[[1]]))
    assert_true(identical(parsed$contract$shape, case[[2]]), paste("Wrong international shape:", case[[1]]))
    validate_query_contract(parsed$contract)
    case_count <- case_count + 1L
  }
}

unsupported_cases <- c(
  "Tell me a poem about netball",
  "Will the Vixens win next week?",
  "Compare every player with every team forever",
  "Show the weather for Melbourne",
  "Why are turnovers interesting?"
)
for (index in seq_len(30L)) {
  for (question in unsupported_cases) {
    domestic <- preview_ask_the_stats_parse(question)
    assert_true(!isTRUE(domestic$success) && !identical(domestic$status, "supported"), paste("Unsupported domestic question accepted:", question))
    international <- parse_international_query_contract(question, entities, available_stats)
    assert_true(identical(international$status, "unsupported"), paste("Unsupported international question accepted:", question))
    case_count <- case_count + 1L
  }
}

assert_true(identical(case_count, 1000L), sprintf("Expected 1000 generated cases, got %s", case_count))

for (stat in c("centrePassToGoalPerc", "gainToGoalPerc", "turnoverToGoalPerc", "timeInPossession", "missedShotConversion", "goalShootingPercentage")) {
  contract <- query_contract(domain = "domestic", shape = "record", subject_type = "teams", stat = stat, scope = "match")
  assert_true(inherits(contract, "query_contract_error"), paste("Unsafe percentage aggregation must be rejected:", stat))
}
unsafe_filter <- query_contract(domain = "domestic", shape = "combination", subject_type = "players",
  filters = list(list(stat = "timeInPossession", operator = ">=", threshold = 1)), logical_operator = "AND")
assert_true(inherits(unsafe_filter, "query_contract_error"), "Unsafe percentage combination must be rejected.")

bad_contract <- query_contract(
  domain = "domestic",
  shape = "comparison",
  subject_type = "entity",
  subjects = "Vixens",
  stat = "goals",
  seasons = 2025L
)
assert_true(isTRUE(inherits(bad_contract, "query_contract_error")), "Invalid comparison should be explicit, not executable.")

for (missing_shape in list(NULL, NA, character())) {
  missing_builder_shape <- query_contract_from_domestic_builder(list(shape = missing_shape, subject = "Vixens"))
  assert_true(inherits(missing_builder_shape, "query_contract_error") &&
                identical(missing_builder_shape$reason, "Shape is required."),
              "Missing builder shape must return a structured shape validation error.")
  missing_preview_shape <- query_contract_from_domestic_preview(list(shape = missing_shape))
  assert_true(inherits(missing_preview_shape, "query_contract_error") &&
                identical(missing_preview_shape$reason, "Shape is required."),
              "Missing preview shape must return a structured shape validation error.")
  missing_contract_shape <- query_contract(domain = "domestic", shape = missing_shape)
  assert_true(inherits(missing_contract_shape, "query_contract_error") &&
                identical(missing_contract_shape$reason, "Shape is required."),
              "Missing contract shape must return a structured shape validation error.")
}

all_time_record <- query_contract_from_domestic_builder(list(
  shape = "record",
  subjects = NA,
  subject = NA,
  stat = "intercepts",
  seasons = NA,
  filters = NA,
  logical_operator = NA,
  limit = 12L
))
assert_true(identical(all_time_record$scope, "all_time"),
            "Plumber NA defaults must not turn an all-time record builder request into a match query.")
assert_true(!length(all_time_record$subjects),
            "Plumber NA subjects must not become a literal subject name.")

if (requireNamespace("jsonlite", quietly = TRUE)) {
  captured_combination_query <- NULL
  env <- new.env(parent = globalenv())
  sys.source("api/R/helpers.R", envir = env)
  env$api_log <- function(...) NULL
  env$query_rows <- function(conn, query, params = list()) {
    captured_combination_query <<- list(query = query, params = params)
    data.frame()
  }
  env$build_combination_query(
    filters = list(
      list(stat = "goals", operator = ">=", threshold = 40),
      list(stat = "feeds", operator = ">=", threshold = 20)
    ),
    logical_operator = "AND",
    season = 2024L,
    conn = NULL
  )
  assert_true(grepl("pms.stat IN", captured_combination_query$query, fixed = TRUE),
              "Combination SQL should pivot one materialized stats row set.")
  assert_true(grepl("filter_1 >= ?threshold_1", captured_combination_query$query, fixed = TRUE),
              "Combination SQL should apply the first threshold to its aggregate.")
  assert_true(grepl("filter_2 >= ?threshold_2", captured_combination_query$query, fixed = TRUE),
              "Combination SQL should apply the second threshold independently.")
  assert_true(identical(captured_combination_query$params$stat_1, "goals"),
              "Goals combination filters should query goals rather than synthetic points.")
  assert_true(identical(captured_combination_query$params$season, 2024L),
              "Combination season should use the per-match season filter.")
}

cat("Query contract corpus passed (1,000 deterministic cases).\n")
