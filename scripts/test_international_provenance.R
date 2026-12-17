#!/usr/bin/env Rscript

suppressPackageStartupMessages(library(dplyr))
source("api/R/helpers.R")
source("R/international_scope.R")
source("api/R/international_helpers.R")

test_database <- Sys.getenv("ASK_STATS_TEST_PGDATABASE", "")
conn <- if (nzchar(test_database)) {
  db <- DBI::dbConnect(RPostgres::Postgres(), dbname = test_database)
  schema <- paste0("international_provenance_", Sys.getpid())
  DBI::dbExecute(db, paste("CREATE SCHEMA", schema))
  DBI::dbExecute(db, paste("SET search_path TO", schema))
  db
} else DBI::dbConnect(RSQLite::SQLite(), ":memory:")
for (sql in c(
  "CREATE TABLE international_matches (match_id INTEGER, season INTEGER, match_status TEXT, home_squad_id INTEGER, away_squad_id INTEGER, home_squad_name TEXT, away_squad_name TEXT, local_start_time TEXT, competition_name TEXT, player_stats_source TEXT, stats_source TEXT)",
  "CREATE TABLE international_players (player_id INTEGER, player_name TEXT, canonical_name TEXT, firstname TEXT, surname TEXT, short_display_name TEXT, search_name TEXT)",
  "CREATE TABLE international_teams (squad_id INTEGER, squad_name TEXT)",
  "CREATE TABLE international_player_match_stats (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, squad_name TEXT, stat TEXT, match_value NUMERIC)",
  "CREATE TABLE international_player_match_participation (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, minutes_played REAL, quarters_played INTEGER)",
  "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT, canonical_id INTEGER, display_name TEXT)",
  "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 11, 'Diamonds', 'Australia', 11, 'Diamonds'), ('fixture', 22, 'Opponent', 'England', 22, 'Opponent'), ('fixture', 33, 'Zero Team', 'Fiji', 33, 'Zero Team'), ('fixture', 33, 'Tie A', 'Fiji', 33, 'Zero Team'), ('fixture', 44, 'Other Team', 'Jamaica', 44, 'Other Team'), ('fixture', 44, 'Tie B', 'Jamaica', 44, 'Other Team'), ('fixture', 55, 'Close Team', 'Malawi', 55, 'Close Team'), ('fixture', 66, 'Other Team', 'Wales', 66, 'Other Team')",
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
  "INSERT INTO international_player_match_stats VALUES (101, 1, 11, 2024, 'Diamonds', 'centrePassToGoalPerc', 20)",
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
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'goalAttempts', 20)",
  "INSERT INTO international_team_match_stats VALUES (22, 1, 2024, 'Opponent', 'goals', 3)",
  "INSERT INTO international_team_match_stats VALUES (22, 1, 2024, 'Opponent', 'goalAttempts', 10)",
  "INSERT INTO international_team_match_stats VALUES (11, 2, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 2, 2024, 'Diamonds', 'goalAttempts', 1000)",
  "INSERT INTO international_team_match_stats VALUES (11, 2, 2024, 'Diamonds', 'unverifiedOnly', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 3, 2024, 'Diamonds', 'goals', 5)",
  "INSERT INTO international_team_match_stats VALUES (11, 3, 2024, 'Diamonds', 'goalAttempts', 100)",
  "INSERT INTO international_team_match_stats VALUES (22, 3, 2024, 'Opponent', 'goalAttempts', 10)",
  "INSERT INTO international_team_match_stats VALUES (11, 4, 2024, 'Diamonds', 'goals', 25)",
  "INSERT INTO international_team_match_stats VALUES (11, 4, 2024, 'Diamonds', 'goalAttempts', 25)",
  "INSERT INTO international_team_match_stats VALUES (22, 5, 2024, 'Opponent', 'goals', 0)",
  "INSERT INTO international_team_match_stats VALUES (22, 5, 2024, 'Opponent', 'goalAttempts', 0)",
  "INSERT INTO international_team_match_stats VALUES (33, 5, 2024, 'Wrong squad', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (33, 5, 2024, 'Wrong squad', 'goalAttempts', 1000)",
  "INSERT INTO international_team_match_stats VALUES (11, 5, 2023, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 5, 2023, 'Diamonds', 'goalAttempts', 1000)",
  "INSERT INTO international_team_match_stats VALUES (11, 4, 2024, 'Diamonds', 'gain', 0)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'defensiveRebounds', 2)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'goalsFromGain', 7)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'centrePassToGoalPerc', 75)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'timeInPossession', 55)",
  "INSERT INTO international_team_match_stats VALUES (11, 1, 2024, 'Diamonds', 'points', 9999)",
  "INSERT INTO international_matches VALUES (7, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-07', 'Test', NULL, 'playerStats', 50, NULL)",
  "INSERT INTO international_team_match_stats VALUES (11, 7, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 7, 2024, 'Diamonds', 'goalAttempts', 1000)",
  "INSERT INTO international_matches VALUES (8, 2024, 'scheduled', 11, 22, 'Diamonds', 'Opponent', '2024-01-08', 'Test', NULL, 'teamStats', 50, 50)",
  "INSERT INTO international_team_match_stats VALUES (11, 8, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 8, 2024, 'Diamonds', 'goalAttempts', 1000)"
)) DBI::dbExecute(conn, sql)
DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN application_source TEXT DEFAULT 'fixture'")

assert <- function(label, condition) {
  if (!isTRUE(condition)) stop(label, call. = FALSE)
  message("ok - ", label)
}
rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
profile <- fetch_international_player_stats(conn, 101L)
assert("profile excludes unverified, wrong-source and unconfirmed stats", profile$career_stats$total[profile$career_stats$stat == "goals"] == 10 && profile$games_played == 1L)
assert("recorded trusted zero remains available", profile$career_stats$total[profile$career_stats$stat == "zeroMetric"] == 0)
assert("profile teams and season games use verified participation", nrow(profile$season_teams) == 1L && profile$season_teams$squad_id[[1]] == 11L && profile$season_teams$squad_name[[1]] == "Diamonds" && profile$season_teams$games[[1]] == 1L)
assert("unverified player percentage arithmetic is unavailable", !"centrePassToGoalPerc" %in% profile$career_stats$stat && nrow(fetch_international_player_leaders(conn, stat = "centrePassToGoalPerc")) == 0L)
leaders <- fetch_international_player_leaders(conn, stat = "goals")
assert("player leaders exclude unverified values", nrow(leaders) == 1L && leaders$total_value[[1]] == 10 && leaders$match_count[[1]] == 1L)
teams <- fetch_international_team_leaders(conn, stat = "goals")
assert("team leaders use independently verified team totals", nrow(teams) == 2L && teams$total_value[[1]] == 45 && teams$match_count[[1]] == 3L && teams$total_value[[2]] == 3)
points <- fetch_international_team_leaders(conn, stat = "points")
assert("team points use both final scores, including unmarked matches", nrow(points) == 2L && points$total_value[[1]] == 100 && points$total_value[[2]] == 79 && points$match_count[[1]] == 5L)
zero <- fetch_international_team_leaders(conn, stat = "gain")
assert("verified team zero remains recorded", nrow(zero) == 1L && zero$total_value[[1]] == 0)
rate <- "goalShootingPercentage"
shooting <- fetch_international_team_leaders(conn, stat = rate)
shooting_average <- fetch_international_team_leaders(conn, stat = rate, stat_mode = "average")
assert("goal shooting pools counts across verified matches", nrow(shooting) == 2L && shooting$squad_id[[1]] == 11L && shooting$total_value[[1]] == 31.03 && shooting$goals[[1]] == 45 && shooting$attempts[[1]] == 145 && shooting$match_count[[1]] == 3L)
assert("both modes return the same pooled rate", identical(shooting$total_value, shooting_average$average_value))
assert("pooled filters preserve the verified denominator", fetch_international_team_leaders(conn, seasons = 2024L, stat = rate, competition_names = "Test")$attempts[[1]] == 145 && nrow(fetch_international_team_leaders(conn, stat = rate, competition_names = "No such competition")) == 0L)
assert("zero or missing attempts do not count as zero percent", shooting$match_count[shooting$squad_id == 22L] == 1L && shooting$total_value[shooting$squad_id == 22L] == 30)
assert("pooled shooting is advertised only with verified pairs", rate %in% fetch_international_meta(conn)$team_stats)
shooting_seasons <- fetch_international_team_season_series(conn, stat = rate, limit = 1L)
assert("team trends use the same pooled rate and counts", nrow(shooting_seasons) == 1L && shooting_seasons$total_value[[1]] == 31.03 && shooting_seasons$goals[[1]] == 45 && shooting_seasons$attempts[[1]] == 145)
shooting_archive <- fetch_international_season_totals_series(conn, stat = rate)
assert("archive rates pool both sides of complete pairs", nrow(shooting_archive) == 1L && shooting_archive$total_value[[1]] == 60 && shooting_archive$goals[[1]] == 18 && shooting_archive$attempts[[1]] == 30 && shooting_archive$matches_played[[1]] == 1L)
DBI::dbExecute(conn, "INSERT INTO international_matches VALUES (9, 2024, 'complete', 33, 44, 'Zero Team', 'Other Team', '2024-01-09', 'Test', NULL, 'teamStats', NULL, NULL, 'fixture')")
DBI::dbExecute(conn, "INSERT INTO international_team_match_stats VALUES (33, 9, 2024, 'Zero Team', 'goals', 0)")
DBI::dbExecute(conn, "INSERT INTO international_team_match_stats VALUES (33, 9, 2024, 'Zero Team', 'goalAttempts', 10)")
zero_rate <- fetch_international_team_leaders(conn, stat = rate)
assert("zero goals with positive attempts produces a real zero rate", zero_rate$total_value[zero_rate$squad_id == 33L] == 0 && zero_rate$attempts[zero_rate$squad_id == 33L] == 10)
DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE match_id = 9")
DBI::dbExecute(conn, "DELETE FROM international_matches WHERE match_id = 9")
DBI::dbExecute(conn, "INSERT INTO international_matches VALUES (9, 2024, 'complete', 33, 44, 'Tie A', 'Tie B', '2024-01-09', 'Test', NULL, 'teamStats', NULL, NULL, 'fixture')")
DBI::dbExecute(conn, "INSERT INTO international_matches VALUES (10, 2024, 'complete', 55, 66, 'Close Team', 'Other Team', '2024-01-10', 'Test', NULL, 'teamStats', NULL, NULL, 'fixture')")
for (sql in c(
  "INSERT INTO international_team_match_stats VALUES (33, 9, 2024, 'Tie A', 'goals', 30)",
  "INSERT INTO international_team_match_stats VALUES (33, 9, 2024, 'Tie A', 'goalAttempts', 40)",
  "INSERT INTO international_team_match_stats VALUES (44, 9, 2024, 'Tie B', 'goals', 75)",
  "INSERT INTO international_team_match_stats VALUES (44, 9, 2024, 'Tie B', 'goalAttempts', 100)",
  "INSERT INTO international_team_match_stats VALUES (55, 10, 2024, 'Close Team', 'goals', 121)",
  "INSERT INTO international_team_match_stats VALUES (55, 10, 2024, 'Close Team', 'goalAttempts', 390)"
)) DBI::dbExecute(conn, sql)
tied <- fetch_international_team_leaders(conn, stat = rate)
assert("equal unrounded rates share competition rank", all(tied$rank[tied$squad_id %in% c(33L, 44L)] == 1L) && tied$rank[tied$squad_id == 11L] == 3L)
assert("distinct rates with the same rounded display keep distinct ranks", tied$total_value[tied$squad_id == 11L] == tied$total_value[tied$squad_id == 55L] && tied$rank[tied$squad_id == 55L] == 4L)
lowest_tied <- fetch_international_team_leaders(conn, stat = rate, ranking = "lowest")
assert("lowest pooled rankings preserve ties and raw ordering", lowest_tied$rank[lowest_tied$squad_id == 22L] == 1L && lowest_tied$rank[lowest_tied$squad_id == 55L] == 2L && all(lowest_tied$rank[lowest_tied$squad_id %in% c(33L, 44L)] == 4L))
DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE match_id IN (9, 10)")
DBI::dbExecute(conn, "DELETE FROM international_matches WHERE match_id IN (9, 10)")
for (pair in list(c("0", "10", "yes"), c("11", "10", "no"), c("-1", "10", "no"), c("0.5", "10", "no"), c("0", "0", "no"), c("NULL", "10", "no"), c("'NaN'", "'NaN'", "no"), c("'Infinity'", "'Infinity'", "no"))) {
  DBI::dbExecute(conn, paste0("INSERT INTO international_team_match_stats VALUES (22, 4, 2024, 'Opponent', 'goals', ", pair[[1]], ")"))
  DBI::dbExecute(conn, paste0("INSERT INTO international_team_match_stats VALUES (22, 4, 2024, 'Opponent', 'goalAttempts', ", pair[[2]], ")"))
  valid <- query_rows(conn, paste("SELECT goals, attempts FROM", international_team_stats_source(conn, rate), "WHERE squad_id = 22 AND match_id = 4"))
  assert(paste("pooled pair validity", pair[[1]], pair[[2]]), if (pair[[3]] == "yes") nrow(valid) == 1L && valid$goals[[1]] == 0 else nrow(valid) == 0L)
  DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE squad_id = 22 AND match_id = 4 AND stat IN ('goals', 'goalAttempts')")
}
DBI::dbExecute(conn, "INSERT INTO international_team_match_stats VALUES (22, 4, 2024, 'Opponent', 'goals', 0)")
missing_attempt <- query_rows(conn, paste("SELECT goals FROM", international_team_stats_source(conn, rate), "WHERE squad_id = 22 AND match_id = 4"))
assert("missing attempts do not create a pooled pair", nrow(missing_attempt) == 0L)
DBI::dbExecute(conn, "DELETE FROM international_team_match_stats WHERE squad_id = 22 AND match_id = 4 AND stat = 'goals'")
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
  function() fetch_international_team_leaders(conn, stat = "timeInPossession"),
  function() fetch_international_team_season_series(conn, stat = "centrePassToGoalPerc"),
  function() fetch_international_season_totals_series(conn, stat = "centrePassToGoalPerc"),
  function() international_query_leaders(conn, "centrePassToGoalPerc", integer(), "highest", subject_type = "team")
), function(run) tryCatch({ run(); FALSE }, error = function(e) TRUE), logical(1))))
assert("team-only metrics are discovered independently", all(c("goals", "points", "gain") %in% fetch_international_meta(conn)$team_stats) && !"centrePassToGoalPerc" %in% fetch_international_meta(conn)$team_stats && !"timeInPossession" %in% fetch_international_meta(conn)$team_stats && !"unverifiedOnly" %in% fetch_international_meta(conn)$team_stats)
query_leaders <- international_query_leaders(conn, "goals", integer(), "highest")
assert("legacy query leaders exclude unverified values", nrow(query_leaders) == 1L && query_leaders$total_value[[1]] == 10)
query_teams <- international_query_leaders(conn, "goals", integer(), "highest", subject_type = "team")
assert("legacy query team leaders use verified team totals", nrow(query_teams) == 2L && query_teams$total_value[[1]] == 45)
query_points <- international_query_leaders(conn, "points", integer(), "highest", subject_type = "team")
assert("legacy team points use final scores", nrow(query_points) == 2L && query_points$total_value[[1]] == 100)
assert("legacy query does not expose pooled rates", !rate %in% international_query_available_stats(conn, "team") && tryCatch({ international_query_leaders(conn, rate, integer(), "highest", subject_type = "team"); FALSE }, error = function(e) TRUE))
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
assert("unsupported percentage wording never resolves to a count", is.null(international_query_stat("Which team has the highest percentage of goals from gain?", c("goalsFromGain", rate))) && identical(as.character(answer_international_query(conn, "Which team has the highest percentage of goals from gain?")$status), "unsupported"))
assert("win percentages do not become win counts", identical(as.character(answer_international_query(conn, "Which team has the highest percentage of wins against Opponent?")$status), "unsupported") && identical(as.character(answer_international_query(conn, "Which team has the highest per cent of wins against Opponent?")$status), "unsupported") && identical(as.character(answer_international_query(conn, "Which team has the highest ratio of wins against Opponent?")$status), "unsupported"))
assert("unverified-only stat is not advertised", !"unverifiedOnly" %in% international_query_available_stats(conn) && !"unverifiedOnly" %in% fetch_international_meta(conn)$player_stats && "goals" %in% fetch_international_meta(conn)$player_stats)
assert("unverified-only team is not discovered from stats", !"Unverified Team" %in% international_query_entities(conn)$teams$squad_name)
DBI::dbExecute(conn, "INSERT INTO international_matches VALUES (6, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', '2024-01-06', 'Test', 'playerStats', 'teamStats', 1, 1, 'fixture')")
DBI::dbExecute(conn, "INSERT INTO international_player_match_stats VALUES (101, 6, 11, 2024, 'Diamonds', 'goals', 1)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_participation VALUES (101, 6, 11, 2024, 60, 4)")
fractional_profile <- fetch_international_player_stats(conn, 101L)
assert("profile averages retain fractions", fractional_profile$career_stats$average[fractional_profile$career_stats$stat == "goals"] == 5.5 && fractional_profile$season_stats$average[fractional_profile$season_stats$stat == "goals"] == 5.5)
DBI::dbExecute(conn, "DELETE FROM international_player_match_participation WHERE match_id = 6")
DBI::dbExecute(conn, "DELETE FROM international_player_match_stats WHERE match_id = 6")
DBI::dbExecute(conn, "DELETE FROM international_matches WHERE match_id = 6")

# Mix senior fixtures with school/club and unreviewed sources, including a player in both scopes.
for (sql in c(
  "ALTER TABLE international_matches ADD COLUMN round_number INTEGER",
  "ALTER TABLE international_matches ADD COLUMN game_number INTEGER",
  "ALTER TABLE international_matches ADD COLUMN match_type TEXT",
  "ALTER TABLE international_matches ADD COLUMN utc_start_time TEXT",
  "ALTER TABLE international_teams ADD COLUMN squad_nickname TEXT",
  "ALTER TABLE international_teams ADD COLUMN squad_code TEXT",
  "CREATE TABLE international_player_reference (player_id INTEGER, identity_note TEXT)",
  "INSERT INTO international_player_reference VALUES (101, 'national'), (103, 'club')",
  "INSERT INTO international_players VALUES (103, 'Club Player', 'Club Player', 'Club', 'Player', 'C Player', 'club player')",
  "INSERT INTO international_teams (squad_id, squad_name) VALUES (77, 'School'), (88, 'Club')",
  "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, competition_name, player_stats_source, stats_source, home_score, away_score, application_source) VALUES (11, 2025, 'complete', 77, 88, 'School', 'Club', 'School cup', 'playerStats', 'teamStats', 500, 300, 'fixture'), (12, 2025, 'complete', 11, 88, 'Diamonds', 'Club', 'School cup', 'playerStats', 'teamStats', 400, 200, 'fixture'), (13, 2025, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Unknown source', 'playerStats', 'teamStats', 900, 800, 'unreviewed'), (14, 2026, 'scheduled', 11, 22, 'Diamonds', 'Opponent', 'Future Test', 'playerStats', 'teamStats', NULL, NULL, 'fixture')",
  "INSERT INTO international_player_match_participation VALUES (101, 12, 11, 2025, 60, 4), (103, 11, 77, 2025, 60, 4), (103, 12, 88, 2025, 60, 4), (103, 13, 11, 2025, 60, 4)",
  "INSERT INTO international_player_match_stats VALUES (101, 12, 11, 2025, 'Diamonds', 'goals', 999), (103, 11, 77, 2025, 'School', 'goals', 999), (103, 12, 88, 2025, 'Club', 'goals', 999), (103, 13, 11, 2025, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (11, 12, 2025, 'Diamonds', 'goals', 999), (11, 12, 2025, 'Diamonds', 'goalAttempts', 1000), (88, 12, 2025, 'Club', 'goals', 999), (88, 12, 2025, 'Club', 'goalAttempts', 1000)"
)) DBI::dbExecute(conn, sql)
assert("direct match lookup excludes clubs and unreviewed sources", all(vapply(c(11L, 12L, 13L), function(id) nrow(fetch_international_match_by_id(conn, id)) == 0L, logical(1))))
assert("direct player, identity and team lookups cannot reveal club-only IDs", is.null(fetch_international_player_profile(conn, 103L)) && nrow(fetch_international_player_identity(conn, 103L)) == 0L && nrow(fetch_international_team_by_id(conn, 88L)) == 0L)
assert("national identity and profile remain available", nrow(fetch_international_player_profile(conn, 101L)) == 1L && nrow(fetch_international_player_identity(conn, 101L)) == 1L)
profile_route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("fetch_international_player_profile", paste(deparse(e), collapse = " "), fixed = TRUE), parse("api/plumber.R"))
stopifnot(length(profile_route) == 1L)
get_db_conn <- function() conn
handle_request_error <- function(error, res, ...) stop(error)
profile_res <- new.env()
invisible(eval(profile_route[[1]])(player_id = "103", res = profile_res))
assert("club-only profile responds with 404", profile_res$status == 404L)
directory_route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("has_international_player_match_participation", paste(deparse(e), collapse = " "), fixed = TRUE) &&
  grepl("parse_search", paste(deparse(e), collapse = " "), fixed = TRUE), parse("api/plumber.R"))
stopifnot(length(directory_route) == 1L)
assert("scheduled senior fixtures remain visible in fixture lists but not recent results", nrow(fetch_international_match_by_id(conn, 14L)) == 1L && 14L %in% fetch_international_matches_by_season(conn, 2026L)$match_id && 14L %in% fetch_international_matches_filtered(conn)$match_id && !14L %in% fetch_recent_international_matches(conn)$match_id)
assert("no non-senior fixtures in filtered lists", nrow(fetch_international_matches_by_season(conn, 2025L)) == 0L && !any(fetch_international_matches_filtered(conn)$match_id %in% 11:13))
assert("mixed-scope player stats, records and participation remain senior-only", fetch_international_player_stats(conn, 101L)$games_played == 1L && fetch_international_player_stats(conn, 101L)$career_stats$total[fetch_international_player_stats(conn, 101L)$career_stats$stat == 'goals'] == 10 && nrow(fetch_international_player_season_stats(conn, 101L, 2025L)) == 0L && nrow(fetch_international_player_match_records(conn, 103L, 'goals')) == 0L && nrow(international_query_player_record(conn, 103L, 'goals', integer(), 'highest')) == 0L)
assert("leaders and trends exclude non-senior player and team values", nrow(fetch_international_player_leaders(conn, seasons = 2025L, stat = 'goals')) == 0L && nrow(fetch_international_player_season_series(conn, seasons = 2025L, stat = 'goals')) == 0L && nrow(fetch_international_team_leaders(conn, seasons = 2025L, stat = 'points')) == 0L && nrow(fetch_international_team_season_series(conn, seasons = 2025L, stat = 'goals')) == 0L && nrow(fetch_international_season_totals_series(conn, seasons = 2025L, stat = rate)) == 0L)
assert("case-insensitive leader search stays scoped", nrow(fetch_international_player_leaders(conn, stat = 'goals', search = 'test player')) == 1L && nrow(fetch_international_player_leaders(conn, stat = 'goals', search = 'club player')) == 0L)
assert("legacy wins and leaders do not expose clubs", nrow(international_query_team_wins(conn, 88L, integer(), 'highest')) == 0L && nrow(international_query_leaders(conn, 'goals', 2025L, 'highest')) == 0L && nrow(international_query_leaders(conn, 'points', 2025L, 'highest', subject_type = 'team')) == 0L)
scoped_entities <- international_query_entities(conn)
for (question in c("Which player had the most goals in the 2023 Constellation Cup?", "Which team won the most matches in the 2023 World Cup?")) {
  scoped_query <- parse_international_query_contract(question, scoped_entities, c("goals"))
  assert("legacy query never drops competition wording", identical(scoped_query$status, 'unsupported') && is.null(scoped_query$contract))
}
for (question in c("Who has the most goals in school matches?", "Which team has the most wins against an under-21 side?", "Who has the most goals in men's matches?", "Which team has the most goals in club matches?")) {
  scoped_query <- parse_international_query_contract(question, scoped_entities, c("goals"))
  assert(paste("legacy query rejects excluded-scope wording:", question), identical(scoped_query$status, 'unsupported') && is.null(scoped_query$contract))
}
ambiguous_teams <- data.frame(squad_id = c(11L, 111L), squad_name = c('Australia', 'Australia'))
ambiguous_entities <- list(players = scoped_entities$players, teams = ambiguous_teams)
ambiguous_query <- parse_international_query_contract('Which team has the most wins against Australia in 2024?', ambiguous_entities, c('goals'))
assert("ambiguous team identities never select an arbitrary source ID", identical(ambiguous_query$status, 'unsupported') && grepl('multiple', ambiguous_query$reason, ignore.case = TRUE) && is.null(ambiguous_query$contract))
scoped_meta <- fetch_international_meta(conn)
assert("entities and metadata exclude club-only identities, competitions and seasons", !103L %in% scoped_entities$players$player_id && !any(c(77L, 88L) %in% scoped_entities$teams$squad_id) && !2025L %in% scoped_meta$seasons && !any(vapply(scoped_meta$competitions, function(x) as.character(x$competition_name) %in% c('School cup', 'Unknown source'), logical(1))) && as.integer(scoped_meta$match_count) == 8L && as.integer(scoped_meta$player_count) == 1L && as.integer(scoped_meta$team_count) == 2L)
assert("raw archive remains unchanged", DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_matches WHERE match_id IN (11, 12, 13)")$n[[1]] == 3L)

# Multi-nation careers are ranked once per player, not once per side or name.
DBI::dbBegin(conn)
for (sql in c(
  "INSERT INTO international_players VALUES (104, 'Test Player', 'Test Player', 'Test', 'Player', 'T Player', 'test player'), (105, 'Other Player', 'Other Player', 'Other', 'Player', 'O Player', 'other player'), (106, 'Switch Player', 'Switch Player', 'Switch', 'Player', 'S Player', 'switch player')",
  "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, competition_name, player_stats_source, application_source) VALUES (20, 2024, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Test', 'playerStats', 'fixture'), (21, 2025, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Other', 'playerStats', 'fixture'), (22, 2025, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Other', 'playerStats', 'fixture'), (23, 2025, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Other', 'playerStats', 'fixture'), (24, 2025, 'complete', 11, 22, 'Diamonds', 'Opponent', 'Other', 'playerStats', 'fixture')",
  "INSERT INTO international_player_match_participation VALUES (101, 20, 22, 2024, 60, 4), (101, 20, 22, 2024, 30, 2), (101, 21, 22, 2025, 60, 4), (101, 22, 11, 2025, 60, 4), (101, 23, 22, 2025, 60, 4), (104, 20, 11, 2024, 60, 4), (104, 21, 11, 2025, 60, 4), (105, 20, 22, 2024, 60, 4), (105, 21, 22, 2025, 60, 4), (101, 24, 11, 2025, 60, 4), (106, 20, 22, 2024, 60, 4), (106, 21, 11, 2025, 60, 4)",
  "INSERT INTO international_player_match_stats VALUES (101, 20, 22, 2024, 'Opponent', 'goals', 20), (101, 21, 22, 2025, 'Opponent', 'goals', 6), (101, 22, 11, 2025, 'Diamonds', 'goals', 4), (101, 23, 22, 2025, 'Opponent', 'goals', NULL), (104, 20, 11, 2024, 'Diamonds', 'goals', 25), (104, 21, 11, 2025, 'Diamonds', 'goals', 11), (105, 20, 22, 2024, 'Opponent', 'goals', 19), (105, 21, 22, 2025, 'Opponent', 'goals', 20), (101, 24, 11, 2025, 'Diamonds', 'goals', 6), (106, 20, 22, 2024, 'Opponent', 'goals', 8), (106, 21, 11, 2025, 'Diamonds', 'goals', 12)"
)) DBI::dbExecute(conn, sql)
career <- fetch_international_player_leaders(conn, stat = 'goals', limit = 10L)
assert('career leaders combine nations but never same-name IDs', identical(as.integer(career$player_id), c(101L, 105L, 104L, 106L)) && career$total_value[[1]] == 46 && career$match_count[[1]] == 5 && career$average_value[[1]] == 9.2 && is.na(career$squad_id[[1]]) && is.na(career$squad_name[[1]]) && career$squad_id[[3]] == 11L && is.na(career$squad_id[[4]]))
assert('career ranking by per-game is weighted by recorded matches', identical(as.integer(fetch_international_player_leaders(conn, stat = 'goals', stat_mode = 'average')$player_id), c(105L, 104L, 106L, 101L)))
assert('season and competition filters apply before aggregation', fetch_international_player_leaders(conn, stat = 'goals', seasons = 2025L, search = 'Test Player', competition_names = 'Other')$total_value[fetch_international_player_leaders(conn, stat = 'goals', seasons = 2025L, search = 'Test Player', competition_names = 'Other')$player_id == 101L] == 16 && fetch_international_player_leaders(conn, stat = 'goals', competition_names = 'Test')$total_value[fetch_international_player_leaders(conn, stat = 'goals', competition_names = 'Test')$player_id == 101L] == 30)
directory <- eval(directory_route[[1]])(res = new.env())
multi_directory <- directory$players[directory$players$player_id == 101L, , drop = FALSE]
assert('directory labels combined nations and counts each verified match once', nrow(multi_directory) == 1L && multi_directory$squad_name[[1]] == 'Multiple nations' && multi_directory$matches_played[[1]] == 6)
filtered <- fetch_international_player_leaders(conn, stat = 'goals', team_id = 11L, search = 'Test Player')
assert('team filter restricts the side before summing', filtered$total_value[filtered$player_id == 101L] == 20 && filtered$match_count[filtered$player_id == 101L] == 3 && abs(filtered$average_value[filtered$player_id == 101L] - 20 / 3) < 1e-8 && filtered$squad_name[filtered$player_id == 101L] == 'Diamonds')
series <- fetch_international_player_season_series(conn, stat = 'goals', limit = 1L)
assert('trend ranks across career and has one combined row per season', nrow(series) == 2L && all(series$player_id == 101L) && identical(as.numeric(series$total_value), c(30, 16)) && all(is.na(series$squad_id)) && all(is.na(series$squad_name)) && identical(as.numeric(series$matches_played), c(2, 3)))
average_series <- fetch_international_player_season_series(conn, stat = 'goals', stat_mode = 'average', limit = 3L)
assert('trend average ranking is weighted across seasons', setequal(unique(average_series$player_id), c(105L, 104L, 106L)))
switch_series <- average_series[average_series$player_id == 106L, ]
assert('different nations in different seasons retain each season identity', identical(as.integer(switch_series$squad_id), c(22L, 11L)) && identical(as.numeric(switch_series$total_value), c(8, 12)))
assert('trend lowest ranking and same-name identities remain distinct', all(fetch_international_player_season_series(conn, stat = 'goals', ranking = 'lowest', limit = 1L)$player_id == 106L) && length(unique(fetch_international_player_season_series(conn, stat = 'goals', limit = 4L)$player_id)) == 4L)
legacy <- international_query_leaders(conn, 'goals', integer(), 'highest')
assert('legacy leaders agree with career and expose a multi-nation label', identical(as.integer(legacy$player_id), c(101L, 105L, 104L, 106L)) && legacy$total_value[[1]] == 46 && legacy$matches_played[[1]] == 5 && legacy$average_value[[1]] == 9.2 && is.na(legacy$squad_id[[1]]) && is.na(legacy$squad_name[[1]]) && legacy$team_name[[1]] == 'Multiple nations')
legacy_answer <- answer_international_query(conn, 'Who has the most goals in the international archive?')
assert('legacy answer labels the combined career', legacy_answer$rows[[1]]$player_id == 101L && legacy_answer$rows[[1]]$team_name == 'Multiple nations' && legacy_answer$rows[[1]]$total_value == 46)
assert('legacy team filter applies before aggregation', international_query_leaders(conn, 'goals', integer(), 'highest', team_id = 22L)$total_value[international_query_leaders(conn, 'goals', integer(), 'highest', team_id = 22L)$player_id == 101L] == 26)
career_profile <- fetch_international_player_stats(conn, 101L)
assert('profile uses the same verified recorded career', career_profile$career_stats$total[career_profile$career_stats$stat == 'goals'] == 46 && career_profile$career_stats$games[career_profile$career_stats$stat == 'goals'] == 5 && career_profile$career_stats$average[career_profile$career_stats$stat == 'goals'] == 9.2)
DBI::dbRollback(conn)

# Different source IDs and aliases represent the same nation, while raw joins remain exact.
DBI::dbBegin(conn)
for (sql in c(
  "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 111, 'Australian Diamonds', 'Australia', 11, 'Diamonds'), ('fixture', 222, 'England Roses', 'England', 22, 'Opponent')",
  "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, competition_name, player_stats_source, stats_source, home_score, away_score, application_source) VALUES (16, 2024, 'complete', 111, 222, 'Australian Diamonds', 'England Roses', 'Test', 'playerStats', 'teamStats', 20, 10, 'fixture'), (17, 2024, 'complete', 11, 111, 'Diamonds', 'Australian Diamonds', 'Test', 'playerStats', 'teamStats', 999, 999, 'fixture')",
  "INSERT INTO international_player_match_participation VALUES (101, 16, 111, 2024, 60, 4), (101, 16, 222, 2024, 60, 4), (101, 17, 11, 2024, 60, 4)",
  "INSERT INTO international_player_match_stats VALUES (101, 16, 111, 2024, 'wrong name', 'goals', 5), (101, 16, 222, 2024, 'wrong name', 'goals', 2), (101, 16, 11, 2024, 'wrong ID', 'goals', 999), (101, 17, 11, 2024, 'Diamonds', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (111, 16, 2024, 'wrong name', 'goals', 8), (111, 16, 2024, 'wrong name', 'goalAttempts', 10), (222, 16, 2024, 'wrong name', 'goals', 5), (222, 16, 2024, 'wrong name', 'goalAttempts', 10), (11, 16, 2024, 'wrong ID', 'goals', 999), (11, 16, 2024, 'wrong ID', 'goalAttempts', 1000)"
)) DBI::dbExecute(conn, sql)
canonical_players <- fetch_international_player_leaders(conn, stat = 'goals', limit = 20L)
assert('player leaders combine canonical nations and count overlapping matches once', nrow(canonical_players) == 1L && canonical_players$total_value[[1]] == 17 && canonical_players$match_count[[1]] == 2 && canonical_players$average_value[[1]] == 8.5 && is.na(canonical_players$squad_id[[1]]) && is.na(canonical_players$squad_name[[1]]))
assert('raw team filter resolves to canonical nation', fetch_international_player_leaders(conn, stat = 'goals', team_id = 111L)$total_value[[1]] == 15)
assert('unknown and empty team filters remain empty', nrow(fetch_international_player_leaders(conn, stat = 'goals', team_id = 999L)) == 0L && nrow(fetch_international_player_leaders(conn, stat = 'missingStat', team_id = 111L)) == 0L && nrow(international_query_leaders(conn, 'goals', integer(), 'highest', team_id = 999L)) == 0L)
canonical_trends <- fetch_international_player_season_series(conn, stat = 'goals', limit = 1L)
assert('player trends combine canonical nations', nrow(canonical_trends) == 1L && is.na(canonical_trends$squad_id[[1]]) && canonical_trends$total_value[[1]] == 17 && canonical_trends$matches_played[[1]] == 2)
canonical_teams <- fetch_international_team_leaders(conn, stat = rate)
assert('team shooting pools raw source IDs without cross-ID joins', canonical_teams$goals[canonical_teams$squad_id == 11L] == 53 && canonical_teams$attempts[canonical_teams$squad_id == 11L] == 155)
assert('canonical team trends and scores group source IDs', fetch_international_team_season_series(conn, stat = 'points')$total_value[fetch_international_team_season_series(conn, stat = 'points')$squad_id == 11L] == 120)
canonical_profile <- fetch_international_player_stats(conn, 101L)
assert('profile groups nation and counts overlapping appearances once per season', nrow(canonical_profile$season_teams) == 2L && canonical_profile$season_teams$games[canonical_profile$season_teams$squad_id == 11L] == 2 && all(canonical_profile$season_teams$season_games == 2L) && canonical_profile$games_played == 2L)
assert('same-nation match excluded', nrow(fetch_international_match_by_id(conn, 17L)) == 0L)
match_lists <- list(
  fetch_international_match_by_id(conn, 16L),
  fetch_international_matches_by_season(conn, 2024L, limit = 1000L),
  fetch_international_matches_filtered(conn, seasons = 2024L, limit = 1000L),
  fetch_recent_international_matches(conn, limit = 1000L)
)
assert('match responses expose canonical team IDs alongside raw source IDs', all(vapply(match_lists, function(rows) {
  row <- rows[rows$match_id == 16L, , drop = FALSE]
  nrow(row) == 1L && row$home_squad_id[[1]] == 111L && row$home_canonical_id[[1]] == 11L &&
    row$away_squad_id[[1]] == 222L && row$away_canonical_id[[1]] == 22L
}, logical(1))))
canonical_entities <- international_query_entities(conn)
assert('legacy source aliases resolve to one canonical nation', identical(parse_international_query_contract('Which team has the most wins against England Roses?', canonical_entities, c('goals'))$contract$opponent_id, 22L))
assert('legacy wins pool canonical opponents', international_query_team_wins(conn, 22L, 2024L, 'highest')$total_value[[1]] == 6L)
legacy_players <- international_query_leaders(conn, 'goals', integer(), 'highest')
assert('legacy player leaders combine nations', nrow(legacy_players) == 1L && legacy_players$total_value[[1]] == 17 && legacy_players$matches_played[[1]] == 2 && is.na(legacy_players$squad_id[[1]]) && legacy_players$team_name[[1]] == 'Multiple nations')
assert('legacy player filter resolves a national alias', identical(as.character(answer_international_query(conn, 'Who has the most goals for Australian Diamonds in 2024?')$status), 'supported') && answer_international_query(conn, 'Who has the most goals for Australian Diamonds in 2024?')$rows[[1]]$total_value == 15)
for (question in c('Which team has the most wins against England and Australia?', 'How many wins does Australia have against England?', 'Who has the most goals for England and Australia?', 'Who has the most goals for Australia and Atlantis?', 'What is Test Player\'s highest goals for Australia?', 'Who has the most goals for Atlantis?')) {
  assert(paste('legacy rejects unsupported constraints:', question), identical(as.character(answer_international_query(conn, question)$status), 'unsupported'))
}
DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 111, 'Fiji alias', 'Fiji', 33, 'Zero Team')")
DBI::dbExecute(conn, "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, application_source) VALUES (18, 2024, 'scheduled', 111, 22, 'Fiji alias', 'Opponent', 'fixture')")
assert('ambiguous raw team ID is rejected clearly', all(vapply(list(
  function() fetch_international_player_leaders(conn, stat = 'goals', team_id = 111L),
  function() fetch_international_team_by_id(conn, 111L),
  function() international_query_leaders(conn, 'goals', integer(), 'highest', team_id = 111L)
), function(run) tryCatch({ run(); FALSE }, error = function(e) grepl('multiple national identities', conditionMessage(e))), logical(1))))
for (sql in c(
  "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 333, 'Australia duplicate', 'Australia', 11, 'Diamonds'), ('fixture', 333, 'England duplicate', 'England', 22, 'Opponent')",
  "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, player_stats_source, stats_source, home_score, away_score, application_source) VALUES (19, 2024, 'complete', 333, 333, 'Australia duplicate', 'England duplicate', 'playerStats', 'teamStats', 20, 10, 'fixture')",
  "INSERT INTO international_player_match_participation VALUES (101, 19, 333, 2024, 60, 4)",
  "INSERT INTO international_player_match_stats VALUES (101, 19, 333, 2024, 'Australia duplicate', 'goals', 999)",
  "INSERT INTO international_team_match_stats VALUES (333, 19, 2024, 'Australia duplicate', 'goals', 999), (333, 19, 2024, 'Australia duplicate', 'goalAttempts', 1000)"
)) DBI::dbExecute(conn, sql)
assert('same raw ID on opposing sides cannot attribute stats or participation', nrow(query_rows(conn, paste('SELECT * FROM', international_player_stats_source(conn), 'WHERE match_id = 19'))) == 0L && nrow(query_rows(conn, paste('SELECT * FROM', international_participation_source(conn), 'WHERE match_id = 19'))) == 0L && nrow(query_rows(conn, paste('SELECT * FROM', international_team_stats_source(conn, rate), 'WHERE match_id = 19'))) == 0L && nrow(query_rows(conn, paste('SELECT * FROM', international_team_stats_source(conn, 'points'), 'WHERE match_id = 19'))) == 2L)
DBI::dbRollback(conn)

# A source can rename one team; aggregation must not split that ID when its directory name is unavailable.
DBI::dbBegin(conn)
DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 11, 'Australia', 'Australia', 11, 'Diamonds')")
DBI::dbExecute(conn, "UPDATE international_teams SET squad_name = 'Unreviewed directory alias' WHERE squad_id = 11")
DBI::dbExecute(conn, "INSERT INTO international_matches (match_id, season, match_status, home_squad_id, away_squad_id, home_squad_name, away_squad_name, competition_name, player_stats_source, stats_source, home_score, away_score, application_source) VALUES (15, 2024, 'complete', 11, 22, 'Australia', 'Opponent', 'Test', 'playerStats', 'teamStats', 50, 0, 'fixture')")
DBI::dbExecute(conn, "INSERT INTO international_player_match_participation VALUES (101, 15, 11, 2024, 60, 4)")
DBI::dbExecute(conn, "INSERT INTO international_player_match_stats VALUES (101, 15, 11, 2024, 'Australia', 'goals', 5)")
aliased_teams <- fetch_international_team_leaders(conn, seasons = 2024L, stat = 'points', limit = 20L)
aliased_players <- fetch_international_player_leaders(conn, seasons = 2024L, stat = 'goals', limit = 20L)
aliased_series <- fetch_international_team_season_series(conn, seasons = 2024L, stat = 'points', limit = 20L)
aliased_wins <- international_query_team_wins(conn, 22L, 2024L, 'highest')
assert("renamed team IDs stay grouped across leaders, trends and wins", nrow(aliased_teams[aliased_teams$squad_id == 11L, ]) == 1L && aliased_teams$total_value[aliased_teams$squad_id == 11L] == 150 && nrow(aliased_players[aliased_players$player_id == 101L, ]) == 1L && aliased_players$total_value[aliased_players$player_id == 101L] == 15 && nrow(aliased_series[aliased_series$squad_id == 11L, ]) == 1L && aliased_series$total_value[aliased_series$squad_id == 11L] == 150 && nrow(aliased_wins[aliased_wins$team_id == 11L, ]) == 1L && aliased_wins$total_value[aliased_wins$team_id == 11L] == 6)
DBI::dbRollback(conn)

DBI::dbExecute(conn, "UPDATE international_player_match_stats SET squad_name = 'Club' WHERE match_id = 1 AND squad_id = 11")
DBI::dbExecute(conn, "UPDATE international_team_match_stats SET squad_name = 'Club' WHERE match_id = 1 AND squad_id = 11")
assert("stat display names come from the scoped fixture, not untrusted stat names", all(query_rows(conn, paste("SELECT squad_name FROM", international_player_stats_source(conn), "WHERE match_id = 1"))$squad_name == 'Diamonds') && all(query_rows(conn, paste("SELECT squad_name FROM", international_team_stats_source(conn, 'goals'), "WHERE match_id = 1 AND squad_id = 11"))$squad_name == 'Diamonds') && query_rows(conn, paste("SELECT squad_name FROM", international_team_stats_source(conn, rate), "WHERE match_id = 1 AND squad_id = 11"))$squad_name[[1]] == 'Diamonds')
DBI::dbExecute(conn, "UPDATE international_player_match_stats SET squad_name = 'Diamonds' WHERE match_id = 1 AND squad_id = 11")
DBI::dbExecute(conn, "UPDATE international_team_match_stats SET squad_name = 'Diamonds' WHERE match_id = 1 AND squad_id = 11")

mapping <- DBI::dbReadTable(conn, "public_senior_womens_national_sides")
DBI::dbExecute(conn, "DELETE FROM public_senior_womens_national_sides")
assert("empty mapping fails closed across direct IDs and aggregates", is.null(fetch_international_player_profile(conn, 101L)) && nrow(fetch_international_player_identity(conn, 101L)) == 0L && nrow(fetch_international_match_by_id(conn, 1L)) == 0L && nrow(fetch_international_team_by_id(conn, 11L)) == 0L && nrow(fetch_international_team_leaders(conn, stat = 'points')) == 0L && nrow(fetch_international_player_leaders(conn, stat = 'goals')) == 0L && !length(fetch_international_meta(conn)$seasons))
profile_res <- new.env()
invisible(eval(profile_route[[1]])(player_id = "101", res = profile_res))
assert("unavailable profile responds with 404", profile_res$status == 404L)
DBI::dbExecute(conn, "DROP TABLE public_senior_womens_national_sides")
closed <- function(run) tryCatch({ value <- run(); is.null(value) || (is.data.frame(value) && nrow(value) == 0L) }, error = function(e) TRUE)
assert("missing mapping never falls back to the raw archive", all(vapply(list(function() fetch_international_player_profile(conn, 101L), function() fetch_international_match_by_id(conn, 1L), function() fetch_international_team_leaders(conn, stat = 'points')), closed, logical(1))))
DBI::dbWriteTable(conn, "public_senior_womens_national_sides", mapping)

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
team_answer <- answer_international_query(conn, "Which team has the most points?")
assert("legacy team scores work without player stats", identical(as.character(team_answer$status), "supported") && team_answer$rows[[1]]$total_value == 100)
for (question in c("Which team has the highest goal shooting percentage?",
                   "Which team has the highest Goal Shooting % in a match?",
                   "Which team has a goal shooting percentage of 90% or more?",
                   "Which team has 31.2.4 or more goal shooting percentage?")) {
  assert("legacy percentage questions remain unsupported", identical(as.character(answer_international_query(conn, question)$status), "unsupported"))
}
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
assert("missing match schema cannot advertise or fabricate pooled rates", nrow(fetch_international_team_leaders(conn, stat = rate)) == 0L && !rate %in% international_team_available_stats(conn))
definitions <- parse("api/plumber.R")
directory_route <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("function")) &&
  grepl("has_international_player_match_participation", paste(deparse(e), collapse = " "), fixed = TRUE) &&
  grepl("parse_search", paste(deparse(e), collapse = " "), fixed = TRUE), definitions)
stopifnot(length(directory_route) == 1L)
get_db_conn <- function() conn
handle_request_error <- function(error, res, ...) list(unavailable = TRUE)
response <- eval(directory_route[[1]])(res = new.env())
assert("player directory fails closed without matches", isTRUE(response$unavailable) || (is.data.frame(response$players) && nrow(response$players) == 0L))
if (nzchar(test_database)) DBI::dbExecute(conn, paste("DROP SCHEMA", schema, "CASCADE"))
DBI::dbDisconnect(conn)
message("International provenance regression tests passed.")
