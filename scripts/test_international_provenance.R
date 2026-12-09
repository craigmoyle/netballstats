#!/usr/bin/env Rscript

suppressPackageStartupMessages(library(dplyr))
source("api/R/helpers.R")
source("api/R/international_helpers.R")

test_database <- Sys.getenv("ASK_STATS_TEST_PGDATABASE", "")
conn <- if (nzchar(test_database)) {
  db <- DBI::dbConnect(RPostgres::Postgres(), dbname = test_database)
  DBI::dbExecute(db, "CREATE SCHEMA international_provenance_test")
  DBI::dbExecute(db, "SET search_path TO international_provenance_test")
  db
} else DBI::dbConnect(RSQLite::SQLite(), ":memory:")
for (sql in c(
  "CREATE TABLE international_matches (match_id INTEGER, season INTEGER, match_status TEXT, home_squad_id INTEGER, away_squad_id INTEGER, home_squad_name TEXT, away_squad_name TEXT, local_start_time TEXT, competition_name TEXT, player_stats_source TEXT, stats_source TEXT)",
  "CREATE TABLE international_players (player_id INTEGER, player_name TEXT, canonical_name TEXT, firstname TEXT, surname TEXT, short_display_name TEXT, search_name TEXT)",
  "CREATE TABLE international_teams (squad_id INTEGER, squad_name TEXT)",
  "CREATE TABLE international_player_match_stats (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, squad_name TEXT, stat TEXT, match_value NUMERIC)",
  "CREATE TABLE international_player_match_participation (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, minutes_played REAL, quarters_played INTEGER)",
  "INSERT INTO international_players VALUES (101, 'Test Player', 'Test Player', 'Test', 'Player', 'T Player', 'test player')",
  "INSERT INTO international_players VALUES (102, 'Legacy Player', 'Legacy Player', 'Legacy', 'Player', 'L Player', 'legacy player')",
  "INSERT INTO international_teams VALUES (11, 'Diamonds')",
  "INSERT INTO international_matches VALUES (1, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-01', 'Test', 'playerStats', 'teamStats')",
  "INSERT INTO international_matches VALUES (2, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-02', 'Test', NULL, NULL)",
  "INSERT INTO international_matches VALUES (3, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-03', 'Test', 'teamStats', 'teamStats')",
  "INSERT INTO international_matches VALUES (4, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-04', 'Test', 'playerStats', 'teamStats')",
  "INSERT INTO international_matches VALUES (5, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-05', 'Test', 'playerStats', 'teamStats')",
  "INSERT INTO international_player_match_stats VALUES (101, 1, 11, 2024, 'Diamonds', 'goals', 10)",
  "INSERT INTO international_player_match_stats VALUES (101, 1, 11, 2024, 'Diamonds', 'zeroMetric', 0)",
  "INSERT INTO international_player_match_stats VALUES (102, 2, 33, 2024, 'Unverified Team', 'goals', 999)",
  "INSERT INTO international_player_match_stats VALUES (101, 2, 11, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_player_match_stats VALUES (101, 2, 33, 2024, 'Unverified Team', 'unverifiedOnly', 999)",
  "INSERT INTO international_player_match_stats VALUES (101, 3, 11, 2024, 'Diamonds', 'goals', 888)",
  "INSERT INTO international_player_match_stats VALUES (101, 4, 11, 2024, 'Diamonds', 'goals', 777)",
  "INSERT INTO international_player_match_stats VALUES (101, 5, 11, 2024, 'Diamonds', 'goals', 666)",
  "INSERT INTO international_player_match_participation VALUES (101, 1, 11, 2024, 60, 4)",
  "INSERT INTO international_player_match_participation VALUES (101, 2, 11, 2024, 60, 4)",
  "INSERT INTO international_player_match_participation VALUES (102, 2, 33, 2024, 60, 4)",
  "INSERT INTO international_player_match_participation VALUES (101, 3, 11, 2024, 60, 4)",
  "INSERT INTO international_player_match_participation VALUES (101, 4, 11, 2024, 0, 0)",
  "INSERT INTO international_player_match_participation VALUES (101, 5, 33, 2024, 60, 4)"
)) DBI::dbExecute(conn, sql)
for (sql in c(
  "ALTER TABLE international_matches ADD COLUMN home_score INTEGER",
  "ALTER TABLE international_matches ADD COLUMN away_score INTEGER",
  "UPDATE international_matches SET home_score = CASE match_id WHEN 1 THEN 20 WHEN 2 THEN 30 WHEN 3 THEN 40 WHEN 4 THEN 9 ELSE 1 END, away_score = CASE match_id WHEN 1 THEN 12 WHEN 2 THEN 25 WHEN 3 THEN 35 WHEN 4 THEN 7 ELSE 0 END",
  "INSERT INTO international_teams VALUES (22, 'Opponent')",
  "CREATE TABLE international_team_match_stats (squad_id INTEGER, match_id INTEGER, season INTEGER, squad_name TEXT, stat TEXT, match_value NUMERIC)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'goals', 15)",
  "INSERT INTO international_team_match_stats VALUES (22, 1, 2024, 'Opponent', 'goals', 3)",
  "INSERT INTO international_team_match_stats VALUES (11, 2, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 2, 2024, 'Diamonds', 'unverifiedOnly', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 3, 2024, 'Diamonds', 'goals', 5)",
  "INSERT INTO international_team_match_stats VALUES (11, 4, 2024, 'Diamonds', 'goals', 25)",
  "INSERT INTO international_team_match_stats VALUES (33, 5, 2024, 'Wrong squad', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 5, 2023, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 4, 2024, 'Diamonds', 'gain', 0)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'defensiveRebounds', 2)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'centrePassToGoalPerc', 75)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'points', 9999)",
  "INSERT INTO international_matches VALUES (7, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-07', 'Test', NULL, 'playerStats', 50, NULL)",
  "INSERT INTO international_team_match_stats VALUES (11, 7, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_matches VALUES (8, 2024, 'scheduled', 11, 22, 'Diamonds', 'Opponent', '2024-01-08', 'Test', NULL, 'teamStats', 50, 50)",
  "INSERT INTO international_team_match_stats VALUES (11, 8, 2024, 'Diamonds', 'goals', 999)"
)) DBI::dbExecute(conn, sql)

assert <- function(label, condition) {
  if (!isTRUE(condition)) stop(label, call. = FALSE)
  message("ok - ", label)
}
profile <- fetch_international_player_stats(conn, 101L)
assert("profile excludes unverified, wrong-source and unconfirmed stats", profile$career_stats$total[profile$career_stats$stat == "goals"] == 10 && profile$games_played == 1L)
assert("recorded trusted zero remains available", profile$career_stats$total[profile$career_stats$stat == "zeroMetric"] == 0)
assert("profile teams and season games use verified participation", nrow(profile$season_teams) == 1L && profile$season_teams$squad_id[[1]] == 11L && profile$season_teams$squad_name[[1]] == "Diamonds" && profile$season_teams$games[[1]] == 1L)
leaders <- fetch_international_player_leaders(conn, stat = "goals")
assert("player leaders exclude unverified values", nrow(leaders) == 1L && leaders$total_value[[1]] == 10 && leaders$match_count[[1]] == 1L)
teams <- fetch_international_team_leaders(conn, stat = "goals")
assert("team leaders use independently verified team totals", nrow(teams) == 2L && teams$total_value[[1]] == 45 && teams$match_count[[1]] == 3L && teams$total_value[[2]] == 3)
points <- fetch_international_team_leaders(conn, stat = "points")
assert("team points use both final scores, including unmarked matches", nrow(points) == 2L && points$total_value[[1]] == 100 && points$total_value[[2]] == 79 && points$match_count[[1]] == 5L)
zero <- fetch_international_team_leaders(conn, stat = "gain")
assert("verified team zero remains recorded", nrow(zero) == 1L && zero$total_value[[1]] == 0)
assert("additive team-only rebound counts remain available", fetch_international_team_leaders(conn, stat = "defensiveRebounds")$total_value[[1]] == 2)
season <- fetch_international_season_totals_series(conn, stat = "goals")
assert("season totals require verified values for both sides", nrow(season) == 1L && season$total_value[[1]] == 18 && season$matches_played[[1]] == 1L && season$average_value[[1]] == 18)
score_season <- fetch_international_season_totals_series(conn, stat = "points")
assert("season points count each scored fixture once", score_season$total_value[[1]] == 179 && score_season$matches_played[[1]] == 5L && score_season$average_value[[1]] == 35.8)
players_series <- fetch_international_player_season_series(conn, stat = "goals")
assert("player trends exclude unverified values", nrow(players_series) == 1L && players_series$total_value[[1]] == 10)
teams_series <- fetch_international_team_season_series(conn, stat = "goals", limit = 1L)
assert("team trends rank and return verified team totals", nrow(teams_series) == 1L && teams_series$squad_id[[1]] == 11L && teams_series$total_value[[1]] == 45)
assert("competition-filtered player leaders remain verified", fetch_international_player_leaders(conn, stat = "goals", competition_names = "Test")$total_value[[1]] == 10)
assert("competition-filtered team trends remain verified", fetch_international_team_season_series(conn, stat = "goals", competition_names = "Test")$total_value[[1]] == 45)
assert("team ranking supports lowest and limit", fetch_international_team_leaders(conn, stat = "goals", ranking = "lowest", limit = 1L)$total_value[[1]] == 3)
assert("empty season and competition filters return no data", nrow(fetch_international_team_leaders(conn, stat = "goals", seasons = 2023L)) == 0L && nrow(fetch_international_team_leaders(conn, stat = "goals", competition_names = "No such competition")) == 0L)
assert("team points average uses scored matches", fetch_international_team_leaders(conn, stat = "points", stat_mode = "average")$average_value[[1]] == 20)
assert("non-additive team percentages are rejected", all(vapply(list(
  function() fetch_international_team_leaders(conn, stat = "centrePassToGoalPerc"),
  function() fetch_international_team_season_series(conn, stat = "centrePassToGoalPerc"),
  function() fetch_international_season_totals_series(conn, stat = "centrePassToGoalPerc"),
  function() international_query_leaders(conn, "centrePassToGoalPerc", integer(), "highest", subject_type = "team")
), function(run) tryCatch({ run(); FALSE }, error = function(e) TRUE), logical(1))))
assert("team-only metrics are discovered independently", all(c("goals", "points", "gain") %in% fetch_international_meta(conn)$team_stats) && !"centrePassToGoalPerc" %in% fetch_international_meta(conn)$team_stats && !"unverifiedOnly" %in% fetch_international_meta(conn)$team_stats)
query_leaders <- international_query_leaders(conn, "goals", integer(), "highest")
assert("legacy query leaders exclude unverified values", nrow(query_leaders) == 1L && query_leaders$total_value[[1]] == 10)
query_teams <- international_query_leaders(conn, "goals", integer(), "highest", subject_type = "team")
assert("legacy query team leaders use verified team totals", nrow(query_teams) == 2L && query_teams$total_value[[1]] == 45)
query_points <- international_query_leaders(conn, "points", integer(), "highest", subject_type = "team")
assert("legacy team points use final scores", nrow(query_points) == 2L && query_points$total_value[[1]] == 100)
assert("legacy team stat discovery uses team data and final scores", "points" %in% international_query_available_stats(conn, "team") && !"points" %in% international_query_available_stats(conn, "player"))
entities <- international_query_entities(conn)
mixed_question <- "What is Test Player's highest points in a match, and which team?"
mixed <- parse_international_query_contract(mixed_question, entities, international_query_available_stats(conn, "player"), international_query_available_stats(conn, "team"))
assert("team wording cannot make a player-only record use team stats", identical(mixed$status, "unsupported"))
empty_series <- fetch_international_season_totals_series(conn, stat = "netPoints")
assert("empty series remains serializable", nrow(apply_metric_value(empty_series, "total")) == 0L)
records <- international_query_player_record(conn, 101L, "goals", integer(), "highest")
assert("legacy query records exclude unverified values", nrow(records) == 1L && records$total_value[[1]] == 10)
season_stats <- fetch_international_player_season_stats(conn, 101L)
assert("player season stats exclude unverified values", season_stats$total_value[season_stats$stat == "goals"] == 10)
match_records <- fetch_international_player_match_records(conn, 101L, stat = "goals")
assert("player records exclude unverified values", nrow(match_records) == 1L && match_records$value[[1]] == 10)
assert("legacy query does not equate points with goals", is.null(international_query_stat("who has the most points?", c("goals", "goal1"))))
assert("legacy query does not equate all goals with one-point goals", is.null(international_query_stat("who has the most goals?", "goal1")))
assert("legacy query labels goals as goals", identical(international_query_stat_label("goals"), "Goals"))
assert("unavailable compound stats do not fall back to points or goals", is.null(international_query_stat("Which team has the most net points?", "points")) && is.null(international_query_stat("Which team has the most goals from centre pass?", "goals")))
assert("available turnover alias wins a same-length tie", identical(international_query_stat("Who has the most turnovers?", "generalPlayTurnovers"), "generalPlayTurnovers"))
assert("legacy team query does not invent an unavailable compound stat", identical(as.character(answer_international_query(conn, "Which team has the most net points?")$status), "unsupported") && identical(as.character(answer_international_query(conn, "Which team has the most goals from centre pass?")$status), "unsupported"))
assert("unverified-only stat is not advertised", !"unverifiedOnly" %in% international_query_available_stats(conn) && !"unverifiedOnly" %in% fetch_international_meta(conn)$player_stats && "goals" %in% fetch_international_meta(conn)$player_stats)
assert("unverified-only team is not discovered from stats", !"Unverified Team" %in% international_query_entities(conn)$teams$squad_name)
DBI::dbExecute(conn, "INSERT INTO international_matches VALUES (6, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-06', 'Test', 'playerStats', 'teamStats', 1, 1)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_stats VALUES (101, 6, 11, 2024, 'Diamonds', 'goals', 1)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_participation VALUES (101, 6, 11, 2024, 60, 4)")
fractional_profile <- fetch_international_player_stats(conn, 101L)
assert("profile averages retain fractions", fractional_profile$career_stats$average[fractional_profile$career_stats$stat == "goals"] == 5.5 && fractional_profile$season_stats$average[fractional_profile$season_stats$stat == "goals"] == 5.5)
DBI::dbExecute(conn, "DELETE FROM international_player_match_participation WHERE match_id = 6")
DBI::dbExecute(conn, "DELETE FROM international_player_match_stats WHERE match_id = 6")
DBI::dbExecute(conn, "DELETE FROM international_matches WHERE match_id = 6")
DBI::dbExecute(conn, "ALTER TABLE international_player_match_participation DROP COLUMN minutes_played")
assert("missing minutes column fails closed", nrow(fetch_international_player_leaders(conn, stat = "goals")) == 0L && fetch_international_player_stats(conn, 101L)$games_played == 0L)
DBI::dbExecute(conn, "ALTER TABLE international_player_match_participation ADD COLUMN minutes_played REAL")
DBI::dbExecute(conn, "ALTER TABLE international_player_match_participation DROP COLUMN quarters_played")
assert("missing quarters column fails closed", nrow(fetch_international_player_leaders(conn, stat = "goals")) == 0L && fetch_international_player_stats(conn, 101L)$games_played == 0L)
DBI::dbExecute(conn, "DROP TABLE international_player_match_participation")
options(netballstats.int_pmpart_available = NULL)
assert("missing participation fails closed", nrow(fetch_international_player_leaders(conn, stat = "goals")) == 0L && fetch_international_player_stats(conn, 101L)$games_played == 0L)
DBI::dbExecute(conn, "CREATE TABLE international_player_match_participation (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, minutes_played REAL, quarters_played INTEGER)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_participation VALUES (101, 1, 11, 2024, 60, 4)")
options(netballstats.int_pmpart_available = NULL)
assert("restored verified participation is available", fetch_international_player_leaders(conn, stat = "goals")$total_value[[1]] == 10)
DBI::dbExecute(conn, "DROP TABLE international_player_match_stats")
options(netballstats.int_pms_available = NULL)
participation_only <- fetch_international_player_stats(conn, 101L)
assert("verified appearances survive missing match stats", nrow(participation_only$career_stats) == 0L && participation_only$games_played == 1L && participation_only$season_teams$squad_id[[1]] == 11L)
rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
team_answer <- answer_international_query(conn, "Which team has the most points?")
assert("legacy team scores work without player stats", identical(as.character(team_answer$status), "supported") && team_answer$rows[[1]]$total_value == 100)
mixed_answer <- answer_international_query(conn, mixed_question)
assert("team-only stat cannot trigger a missing player-stat query", identical(as.character(mixed_answer$status), "unsupported"))
assert("missing player stats source remains empty", nrow(query_rows(conn, paste("SELECT * FROM", international_player_stats_source(conn)))) == 0L)
DBI::dbExecute(conn, "CREATE TABLE international_player_match_stats (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, squad_name TEXT, stat TEXT, match_value NUMERIC)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_stats VALUES (101, 1, 11, 2024, 'Diamonds', 'goals', 10)")
options(netballstats.int_pms_available = NULL)
DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN player_stats_source")
assert("missing provenance fails closed", nrow(fetch_international_player_leaders(conn, stat = "goals")) == 0L && nrow(fetch_international_player_stats(conn, 101L)$career_stats) == 0L)
assert("team provenance is independent of player provenance", fetch_international_team_leaders(conn, stat = "goals")$total_value[[1]] == 45)
DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN stats_source")
assert("missing team provenance fails closed without hiding scores", nrow(fetch_international_team_leaders(conn, stat = "goals")) == 0L && fetch_international_team_leaders(conn, stat = "points")$total_value[[1]] == 100 && identical(international_team_available_stats(conn), "points"))
DBI::dbExecute(conn, "DROP TABLE international_team_match_stats")
options(netballstats.int_tms_available = NULL)
assert("missing team stats never fall back to players", nrow(fetch_international_team_leaders(conn, stat = "goals")) == 0L && fetch_international_team_leaders(conn, stat = "points")$total_value[[1]] == 100)
DBI::dbExecute(conn, "DROP TABLE international_player_match_stats")
options(netballstats.int_pms_available = NULL)
empty_profile <- fetch_international_player_stats(conn, 101L)
assert("missing match stats never fall back to unverified period data", identical(empty_profile$mode, "aggregated") && nrow(empty_profile$career_stats) == 0L && empty_profile$games_played == 0L)
DBI::dbExecute(conn, "DROP TABLE international_matches")
options(netballstats.int_matches_available = NULL)
definitions <- parse("api/plumber.R")
directory_route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("has_international_player_match_participation", paste(deparse(e), collapse = " "), fixed = TRUE) &&
  grepl("parse_search", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
stopifnot(length(directory_route) == 1L)
get_db_conn <- function() conn
response <- eval(directory_route[[1]])(res = new.env())
assert("player directory stays available without matches", nrow(response$players) == 2L && all(response$players$matches_played == 0L))
if (nzchar(test_database)) DBI::dbExecute(conn, "DROP SCHEMA international_provenance_test CASCADE")
DBI::dbDisconnect(conn)
message("International provenance regression tests passed.")
