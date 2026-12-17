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
  if (grepl("GROUP BY season", query, fixed = TRUE)) {
    return(data.frame(season = c(2024L, 2025L), total = c(50, 55), games = c(1L, 1L)))
  }
  data.frame(total = 50, games = 1L)
}
trend <- helpers$build_trend_query("Harbour Hawks", "points", c(2024L, 2025L), NULL)
assert_true(identical(as.character(trend$status), "supported"), "Expected team points trend to be supported.")
assert_true(length(trend$results) == 2L, "Expected team points trend rows for both seasons.")
assert_true(length(calls) == 1L, "Expected team points trend to batch seasons into one grouped query.")
assert_true(
  all(vapply(calls, function(call) grepl("team_score", call$query, fixed = TRUE), logical(1))),
  "Expected team points trend queries to read team_score."
)
assert_true(
  all(vapply(calls, function(call) !grepl("team_period_stats", call$query, fixed = TRUE), logical(1))),
  "Expected team points trend queries to avoid team_period_stats."
)


# Finding 16: canonical stat aliases are shared by query and parse tables.
for (alias in c("ga", "disposals", "pen", "possessions", "scores")) {
  assert_true(any(vapply(helpers$QUERY_STAT_DEFINITIONS, function(definition) alias %in% definition$aliases, logical(1))), paste("Expected query definitions to include canonical alias", alias))
}
assert_true(identical(helpers$resolve_query_stat("goal assists"), "goalAssists"), "Expected canonical goal assists alias to resolve.")
assert_true(identical(helpers$resolve_query_stat("disposals"), "disposals"), "Expected canonical disposals alias to resolve.")
parse_env <- new.env(parent = helpers)
sys.source(file.path(repo_root, "api", "R", "parse_question.R"), envir = parse_env)
assert_true(identical(parse_env$extract_stat("ga")$stat, "goalAssists"), "Expected parser GA alias to resolve to goalAssists.")
assert_true(identical(parse_env$extract_stat("disposals")$stat, "disposals"), "Expected parser disposals alias to resolve to disposals.")

# Finding 14: process caches must refresh when the archive generation changes.
helpers$archive_data_revision <- function(conn) current_revision
current_revision <- "rev-1"
calls <- list()
helpers$query_rows <- function(conn, query, params = list()) {
  calls[[length(calls) + 1L]] <<- query
  if (grepl("FROM teams", query, fixed = TRUE)) {
    return(data.frame(squad_id = 1L, squad_name = "Harbour Hawks", squad_code = "HH"))
  }
  if (grepl("FROM team_period_stats", query, fixed = TRUE)) {
    return(data.frame(stat = c("gain", "intercepts"), stringsAsFactors = FALSE))
  }
  if (grepl("FROM player_match_stats", query, fixed = TRUE)) {
    return(if (identical(current_revision, "rev-1")) data.frame(ok = 1L) else data.frame())
  }
  data.frame()
}
first_aliases <- helpers$team_alias_lookup(NULL)
second_aliases <- helpers$team_alias_lookup(NULL)
assert_true(identical(first_aliases, second_aliases), "Expected team alias lookup to remain cached within a revision.")
assert_true(sum(grepl("FROM teams", calls, fixed = TRUE)) == 1L, "Expected one team alias query per revision.")
current_revision <- "rev-2"
invisible(helpers$team_alias_lookup(NULL))
assert_true(sum(grepl("FROM teams", calls, fixed = TRUE)) == 2L, "Expected team alias lookup to refresh on revision change.")

calls <- list()
current_revision <- "rev-1"
first_stats <- helpers$available_stats(NULL, "team_period_stats")
invisible(helpers$available_stats(NULL, "team_period_stats"))
assert_true(sum(grepl("FROM team_period_stats", calls, fixed = TRUE)) == 1L, "Expected stat catalog to cache within a revision.")
current_revision <- "rev-2"
second_stats <- helpers$available_stats(NULL, "team_period_stats")
assert_true(identical(first_stats, second_stats) && sum(grepl("FROM team_period_stats", calls, fixed = TRUE)) == 2L, "Expected stat catalog to refresh on revision change.")

helpers$has_player_match_stats <- function(conn) TRUE
current_revision <- "rev-1"
assert_true(helpers$has_player_points_stat(NULL), "Expected points stat detection to find points in rev-1.")
current_revision <- "rev-2"
assert_true(!helpers$has_player_points_stat(NULL), "Expected points stat detection to refresh after revision change.")


# Finding 15: round preview batches history and player-watch lookups across fixtures.
helpers$fetch_next_upcoming_round <- function(conn, season = NULL, now_utc = NULL) {
  data.frame(season = 2025L, round_number = 5L, competition_phase = "regular", stringsAsFactors = FALSE)
}
helpers$fetch_upcoming_round_matches <- function(conn, season_value, competition_phase, round_value, now_utc) {
  data.frame(
    match_id = c(9001L, 9002L),
    home_squad_id = c(1L, 3L), away_squad_id = c(2L, 4L),
    home_squad_name = c("Harbour Hawks", "Mountain Magpies"),
    away_squad_name = c("Desert Sparks", "River Rangers"),
    venue_name = c("Arena One", "Arena Two"),
    local_start_time = c("2025-06-01T09:00:00Z", "2025-06-01T11:00:00Z"),
    stringsAsFactors = FALSE
  )
}
helpers$format_round_label <- function(...) "Round 5"
round_queries <- list()
helpers$query_rows <- function(conn, query, params = list()) {
  round_queries[[length(round_queries) + 1L]] <<- list(query = query, params = params)
  if (grepl("FROM matches", query, fixed = TRUE)) {
    return(data.frame(
      match_id = c(101L, 102L, 103L, 104L),
      season = c(2025L, 2025L, 2025L, 2024L),
      round_number = c(4L, 3L, 4L, 2L),
      local_start_time = c("2025-05-20T09:00:00Z", "2025-05-10T09:00:00Z", "2025-05-21T09:00:00Z", "2024-06-10T09:00:00Z"),
      home_squad_id = c(1L, 2L, 3L, 4L), away_squad_id = c(2L, 1L, 4L, 3L),
      home_squad_name = c("Harbour Hawks", "Desert Sparks", "Mountain Magpies", "River Rangers"),
      away_squad_name = c("Desert Sparks", "Harbour Hawks", "River Rangers", "Mountain Magpies"),
      home_score = c(50L, 40L, 60L, 45L), away_score = c(45L, 42L, 52L, 50L),
      stringsAsFactors = FALSE
    ))
  }
  if (grepl("FROM player_match_stats", query, fixed = TRUE)) {
    return(data.frame(
      match_id = c(101L, 101L, 103L),
      squad_id = c(1L, 1L, 3L),
      player_id = c(11L, 11L, 13L),
      canonical_name = c("Sample Shooter", "Sample Shooter", "Magpie Shooter"),
      stat = c("goal1", "gain", "goal1"),
      total_value = c(17, 6, 12),
      stringsAsFactors = FALSE
    ))
  }
  data.frame()
}
round_payload <- helpers$build_round_preview_payload(NULL, 2025L)
assert_true(length(round_payload$matches) == 2L, "Expected both fixtures in the batched round preview payload.")
assert_true(length(round_queries) == 2L, "Expected round preview to batch history and player stats into two queries.")
assert_true(round_payload$matches[[1]]$head_to_head$meetings == 2L, "Expected batched head-to-head counts for the first fixture.")
assert_true(grepl("Sample Shooter", round_payload$matches[[1]]$player_watch[[1]]$summary, fixed = TRUE), "Expected batched player watch summary for the home side.")
assert_true(round_payload$matches[[2]]$last_meeting$scoreline == "60-52", "Expected batched last-meeting scoreline for the second fixture.")

cat("Archive query fix checks passed.\n")
