#!/usr/bin/env Rscript

script_path <- function() {
  file_arg <- grep("^--file=", commandArgs(), value = TRUE)
  if (!length(file_arg)) {
    return(normalizePath(".", mustWork = FALSE))
  }

  normalizePath(sub("^--file=", "", file_arg[[1]]), mustWork = FALSE)
}

repo_root <- normalizePath(file.path(dirname(script_path()), ".."), mustWork = FALSE)
source(file.path(repo_root, "R", "bootstrap_fixtures.R"), local = TRUE)

assert_true <- function(condition, message) {
  if (!isTRUE(condition)) {
    stop(message, call. = FALSE)
  }
}

assert_true(
  identical(normalize_fixture_round_number("R7"), 7L),
  "Expected R-prefixed round labels to normalize to integers."
)
assert_true(
  identical(normalize_fixture_round_number("7"), 7L),
  "Expected numeric string rounds to normalize to integers."
)
assert_true(
  identical(normalize_fixture_round_number(8L), 8L),
  "Expected integer rounds to pass through unchanged."
)
assert_true(
  identical(normalize_fixture_match_number(3L, 9L), 3L),
  "Expected explicit match numbers to be preferred."
)
assert_true(
  identical(normalize_fixture_match_number(NULL, 9L), 9L),
  "Expected fallback game numbers to be used when match numbers are absent."
)
assert_true(
  identical(normalize_fixture_team_name("Swifts"), "NSW Swifts"),
  "Expected known fixture team aliases to be normalized."
)
assert_true(
  identical(normalize_fixture_team_name("Net Blacks"), "Net Blacks"),
  "Expected unknown fixture team names to be preserved."
)

invalid_round_message <- tryCatch(
  {
    normalize_fixture_round_number("Final")
    NULL
  },
  error = function(error) error$message
)
assert_true(
  identical(invalid_round_message, "Fixture round number must be numeric or R-prefixed numeric."),
  "Expected invalid round labels to fail with a clear error."
)

build_database_lines <- readLines(
  file.path(repo_root, "scripts", "build_database.R"),
  warn = FALSE
)
assert_true(
  !any(grepl("\\bget_connection\\s*\\(", build_database_lines)),
  "Bootstrap should reuse the build-time database connection helper."
)
assert_true(
  !any(grepl("\\bm\\$gameNumber\\b", build_database_lines)),
  "Bootstrap should use matchNumber from the fixture API payload."
)
assert_true(
  !any(grepl("extract\\(year from local_start_time\\)", build_database_lines, fixed = TRUE)),
  "Bootstrap pre-check should not call extract(year ...) on text timestamp columns."
)
assert_true(
  !any(grepl("\\bchampion_data_match_id\\b", build_database_lines)),
  "Bootstrap insert should target the actual matches table schema."
)
assert_true(
  !any(grepl("\\bstatus\\b", build_database_lines) & grepl("INSERT INTO matches", c("", build_database_lines[-length(build_database_lines)]))),
  "Bootstrap insert should use match_status rather than a non-existent status column."
)
assert_true(
  !any(grepl('paste0\\("netball_",\\s*m\\$matchId\\)', build_database_lines)),
  "Bootstrap should preserve numeric match ids so future full builds overwrite the same matches cleanly."
)

# Exercise the production archive row and fixture INSERT, capturing the latter's
# actual DBI parameters without running a refresh or requiring a database.
walk_calls <- function(x, predicate) {
  if (is.call(x) && predicate(x)) return(list(x))
  if (is.recursive(x)) return(unlist(lapply(as.list(x), walk_calls, predicate), recursive = FALSE))
  list()
}
build_expressions <- parse(file.path(repo_root, "scripts", "build_database.R"))
archive_rows <- walk_calls(build_expressions, function(x) {
  identical(x[[1]], quote(`<-`)) && identical(x[[2]], quote(match_rows[[index]]))
})
fixture_writes <- walk_calls(build_expressions, function(x) {
  identical(x[[1]], quote(DBI::dbExecute)) &&
    length(x) >= 3L && is.character(x[[3]]) && grepl("INSERT INTO matches", x[[3]], fixed = TRUE)
})
assert_true(length(archive_rows) == 1L && length(fixture_writes) == 1L,
            "Expected one archive row builder and one fixture writer.")

`%||%` <- function(x, y) if (is.null(x)) y else x
first_or_missing_definition <- Filter(function(x) {
  is.call(x) && identical(x[[1]], quote(`<-`)) && identical(x[[2]], quote(first_or_missing))
}, as.list(build_expressions))
assert_true(length(first_or_missing_definition) == 1L, "Expected the archive's missing-value helper.")
eval(first_or_missing_definition[[1]])
capture_tibble <- function(...) list(...)
capture_execute <- function(conn, statement, params) list(statement = statement, params = params)
archive_row <- archive_rows[[1]]
archive_row[[3]][[1]] <- quote(capture_tibble)
fixture_write <- fixture_writes[[1]]
fixture_write[[1]] <- quote(capture_execute)

index <- 1L
entry <- list(season = 2026L, phase = "regular", competition_id = 291L)
home_team <- data.frame(squad_name = "Home")
away_team <- data.frame(squad_name = "Away")
scores <- data.frame(squad_id = c(1L, 2L), score = c(60, 55))
conn <- NULL
match_id <- 123L
current_season <- 2026L
competition_phase <- "regular"
round_number <- 1L
game_number <- 2L
venue_id <- 3L
home_squad_id <- 1L
away_squad_id <- 2L
home_name <- "Home"
away_name <- "Away"
statuses <- list(" CoMplete ", "  SCHEDULED\t", "", "   ", NA_character_, NULL)
expected <- c("complete", "scheduled", "", "", NA_character_, NA_character_)
for (i in seq_along(statuses)) {
  match_info <- list(matchId = match_id, roundNumber = round_number, matchNumber = game_number,
                     matchStatus = statuses[[i]], homeSquadId = 1L, awaySquadId = 2L)
  match_rows <- vector("list", 1L)
  eval(archive_row)
  assert_true(identical(match_rows[[1]]$match_status, expected[[i]]),
              paste("Unexpected archive status for case", i))
  assert_true(identical(match_rows[[1]]$home_score, 60), "Archive scores must be preserved.")

  m <- list(competitionId = 291L, matchType = "regular", matchStatus = statuses[[i]],
            localStartTime = "2026-01-01", utcStartTime = "2026-01-01", venueName = "Venue")
  written <- eval(fixture_write)
  assert_true(grepl("match_type, match_status, venue_id", written$statement, fixed = TRUE),
              "Fixture writer must bind the status between match type and venue.")
  assert_true(identical(written$params[[8]], expected[[i]]),
              paste("Unexpected fixture writer status parameter for case", i))
  assert_true(identical(written$params[[7]], "regular") && identical(written$params[[9]], 3L),
              "Fixture writer must preserve neighbouring parameters.")
}

cat("Bootstrap fixture regression checks passed\n")
