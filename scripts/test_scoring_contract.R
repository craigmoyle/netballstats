#!/usr/bin/env Rscript

source("R/scoring.R")

assert_true <- function(condition, message) {
  if (!isTRUE(condition)) {
    stop(message, call. = FALSE)
  }
}

fixture_row <- function(player_id, match_id, season, stat, value, period = 1L) {
  data.frame(
    player_id = as.integer(player_id),
    match_id = as.integer(match_id),
    season = as.integer(season),
    round_number = 1L,
    squad_id = 800L + as.integer(player_id),
    squad_name = paste0("Fixture ", player_id),
    stat = stat,
    value_number = as.numeric(value),
    period = as.integer(period),
    stringsAsFactors = FALSE
  )
}

period_stats <- rbind(
  # Legacy 2008-2019 goals are one-point scores, summed per match.
  fixture_row(1, 1001, 2008, "goals", 21, 1),
  fixture_row(1, 1001, 2008, "goals", 19, 2),
  fixture_row(2, 1002, 2019, "goals", 0, 1),
  # Modern matches distinguish one- and two-point made shots.
  fixture_row(3, 1003, 2020, "goal1", 15, 1),
  fixture_row(3, 1003, 2020, "goal1", 10, 2),
  fixture_row(3, 1003, 2020, "goal2", 2, 1),
  fixture_row(3, 1003, 2020, "goal2", 1, 2),
  # A missing component is zero only when the other modern component exists.
  fixture_row(4, 1004, 2021, "goal1", 24),
  fixture_row(5, 1005, 2022, "goal2", 3),
  fixture_row(6, 1006, 2023, "goal1", 0),
  # Non-scoring rows and wholly missing scoring components do not create points.
  fixture_row(7, 1007, 2024, "feeds", 12),
  fixture_row(8, 1008, 2024, "goal1", NA_real_),
  fixture_row(8, 1008, 2024, "goal2", NA_real_),
  # A native points value is authoritative, including zero; components are ignored.
  fixture_row(9, 1009, 2025, "points", 44, 1),
  fixture_row(9, 1009, 2025, "points", 3, 2),
  fixture_row(9, 1009, 2025, "goal1", 99),
  fixture_row(9, 1009, 2025, "goal2", 50),
  fixture_row(10, 1010, 2017, "points", 0),
  fixture_row(10, 1010, 2017, "goals", 30)
)

actual <- build_player_match_points(period_stats)
actual <- actual[order(actual$player_id), , drop = FALSE]

expected <- data.frame(
  player_id = c(1L, 2L, 3L, 4L, 5L, 6L, 9L, 10L),
  match_id = c(1001L, 1002L, 1003L, 1004L, 1005L, 1006L, 1009L, 1010L),
  # Independently calculated: 40; 0; 25 + 2*3; 24; 2*3; 0; 44 + 3; 0.
  match_value = c(40, 0, 31, 24, 6, 0, 47, 0)
)

assert_true(
  identical(actual$player_id, expected$player_id) &&
    identical(actual$match_id, expected$match_id) &&
    identical(actual$match_value, expected$match_value),
  "Expected one correctly calculated points row for each observed scoring contract."
)
assert_true(
  all(actual$stat == "points") && !anyDuplicated(actual[c("player_id", "match_id")]),
  "Expected authoritative points rows without duplicate per-match values."
)
assert_true(
  !any(actual$player_id %in% c(7L, 8L)),
  "Expected missing scoring data, rather than non-scoring stats or all-NA components, to stay missing."
)
assert_true(
  identical(actual$match_value[actual$player_id == 2L], 0),
  "Expected an observed legacy zero to remain an explicit zero."
)
assert_true(
  identical(actual$match_value[actual$player_id == 6L], 0),
  "Expected an observed modern zero to remain an explicit zero when its companion stat is missing."
)
assert_true(
  identical(actual$match_value[actual$player_id == 9L], 47),
  "Expected native points to win without adding component-derived points."
)
assert_true(
  identical(
    calculate_player_match_points(
      season = c(2019, 2020, 2020, 2025),
      goals = c(30, NA, NA, NA),
      goal1 = c(NA, 7, NA, 99),
      goal2 = c(NA, NA, 4, 50),
      native_points = c(NA, NA, NA, 47)
    ),
    c(30, 7, 8, 47)
  ),
  "Expected the shared pure scoring signature to preserve the era and native-value contract."
)

assert_true(
  identical(calculate_player_fantasy_scoring_points(points = c(0, 31), goal2 = c(0, 3)), c(0, 74)),
  "Expected fantasy scoring to add four points per super shot after normalised points."
)

build_text <- paste(readLines("scripts/build_database.R", warn = FALSE), collapse = "\n")
assert_true(
  grepl("for \\(table_name in c\\([^)]*player_match_participation", build_text),
  "Expected the PostgreSQL API role to receive SELECT on player_match_participation."
)

cat("scoring contract fixture tests passed\n")
