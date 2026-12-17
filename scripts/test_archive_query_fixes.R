#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(jsonlite)
})

repo_root <- normalizePath(".", winslash = "/", mustWork = TRUE)
options(netballstats.repo_root = repo_root)
helpers <- new.env(parent = globalenv())
sys.source(file.path(repo_root, "api", "R", "helpers.R"), envir = helpers)

assert_true <- function(condition, message) {
  if (!isTRUE(condition)) stop(message, call. = FALSE)
}

# Finding 1: IPv6 anonymisation masks compressed, full and IPv4-mapped forms.
assert_true(
  identical(helpers$anonymize_client_ip("2001:db8::abcd"), "2001:db8:0:0:0:0:0:0"),
  "Expected compressed IPv6 addresses to zero the last five groups."
)
assert_true(
  identical(helpers$anonymize_client_ip("::ffff:203.0.113.44"), "::ffff:203.0.113.0"),
  "Expected IPv4-mapped IPv6 addresses to mask the embedded IPv4 address."
)
assert_true(
  identical(helpers$anonymize_client_ip("2001:db8:1:2:3:4:5:6"), "2001:db8:1:0:0:0:0:0"),
  "Expected full IPv6 addresses to zero the last five groups."
)
assert_true(
  identical(helpers$anonymize_client_ip("2001:db8:::bad"), ""),
  "Expected malformed IPv6 input to be dropped."
)

# Finding 3: a goals filter must query the goals stat, not synthetic points.
calls <- list()
helpers$query_rows <- function(conn, query, params = list()) {
  calls[[length(calls) + 1L]] <<- list(query = query, params = params)
  data.frame()
}
combination <- helpers$build_combination_query(
  filters = list(list(stat = "goals", operator = ">=", threshold = 48)),
  logical_operator = "AND",
  season = 2024,
  conn = NULL
)
assert_true(identical(as.character(combination$status), "supported"), "Expected goals combination query to be supported.")
assert_true(identical(combination$filters[[1]]$stat, "goals"), "Expected filter label to remain goals.")
assert_true(identical(calls[[1]]$params$stat_1, "goals"), "Expected combination filter to bind goals, not points.")
assert_true(grepl("pms.stat = ?stat_1", calls[[1]]$query, fixed = TRUE), "Expected goals predicate in combination SQL.")

# Finding 4: team points aggregates and trends must read recorded match scores.
helpers$has_home_venue_impact_rows <- function(conn) FALSE
calls <- list()
helpers$query_rows <- function(conn, query, params = list()) {
  calls[[length(calls) + 1L]] <<- list(query = query, params = params)
  data.frame(total = 50, games = 2L, round_number = 1L, opponent = "Swifts", value = 50)
}
aggregate <- helpers$fetch_team_season_aggregate(NULL, 1105L, "points", 2025L)
assert_true(identical(aggregate$total, 50), "Expected team points aggregate total.")
assert_true(identical(aggregate$games, 2L), "Expected team points aggregate game count.")
assert_true(grepl("team_score", calls[[1]]$query, fixed = TRUE), "Expected team points aggregate to read team_score.")
assert_true(!grepl("team_period_stats", calls[[1]]$query, fixed = TRUE), "Expected team points aggregate to avoid team_period_stats.")

rounds <- helpers$fetch_team_round_breakdown(NULL, 1105L, "points", 2025L)
assert_true(length(rounds) == 1L, "Expected team points round breakdown rows.")
assert_true(grepl("team_score", calls[[2]]$query, fixed = TRUE), "Expected team points breakdown to read team_score.")

helpers$resolve_query_subject <- function(conn, subject) {
  list(subject_type = "team", team_id = 1105L, team_name = "Harbour Hawks")
}
helpers$requested_or_available_seasons <- function(conn, seasons) c(2024L, 2025L)
calls <- list()
helpers$query_rows <- function(conn, query, params = list()) {
  calls[[length(calls) + 1L]] <<- list(query = query, params = params)
  data.frame(total = 50, games = 1L)
}
trend <- helpers$build_trend_query("Harbour Hawks", "points", c(2024L, 2025L), NULL)
assert_true(identical(as.character(trend$status), "supported"), "Expected team points trend to be supported.")
assert_true(length(trend$results) == 2L, "Expected team points trend rows for both seasons.")
assert_true(
  all(vapply(calls, function(call) grepl("team_score", call$query, fixed = TRUE), logical(1))),
  "Expected team points trend queries to read team_score."
)
assert_true(
  all(vapply(calls, function(call) !grepl("team_period_stats", call$query, fixed = TRUE), logical(1))),
  "Expected team points trend queries to avoid team_period_stats."
)

cat("Archive query fix checks passed.\n")
