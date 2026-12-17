#!/usr/bin/env Rscript
source("R/database.R")
source("api/R/helpers.R")
source("R/international_scope.R")
source("R/ask_stats_catalog_cache.R")

conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
get_db_conn <- function() conn
api_log <- function(...) invisible(NULL)
for (table in c("matches", "teams", "players", "player_aliases", "player_period_stats", "team_period_stats", "player_match_participation", "player_match_positions", "team_match_stats")) {
  DBI::dbExecute(conn, paste("CREATE TABLE", table, "(id INTEGER)"))
}
for (sql in c(
  "CREATE TABLE metadata (key TEXT, value TEXT)",
  "INSERT INTO metadata VALUES ('refreshed_at', '2026-01-01'), ('build_mode', 'test')",
  "CREATE TABLE player_match_stats (stat TEXT)",
  "INSERT INTO player_match_stats VALUES ('points')",
  "CREATE TABLE ask_stats_versions (domain TEXT PRIMARY KEY, token TEXT)",
  "CREATE TABLE international_matches (match_id INTEGER, season INTEGER, match_status TEXT, application_source TEXT, home_squad_id INTEGER, home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT, player_stats_source TEXT, stats_source TEXT)",
  "CREATE TABLE international_player_match_participation (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, minutes_played REAL, quarters_played INTEGER)",
  "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT, canonical_id INTEGER, display_name TEXT)",
  "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 1, 'Australia', 'Australia', 1, 'Australian Diamonds')"
)) DBI::dbExecute(conn, sql)
DBI::dbExecute(conn, "INSERT INTO ask_stats_versions VALUES ('domestic', ?), ('international', ?)", params = list(strrep("a", 64), strrep("b", 64)))
definitions <- parse("api/plumber.R")
health <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) && identical(expr[[2]], as.name("database_health_check")), definitions)
stopifnot(length(health) == 1L)
eval(health[[1L]])
stopifnot(isTRUE(database_health_check(include_metadata = TRUE)$ok))
DBI::dbExecute(conn, "ALTER TABLE international_matches RENAME COLUMN player_stats_source TO unavailable_source")
stopifnot(!isTRUE(database_health_check(include_metadata = TRUE)$ok))
DBI::dbExecute(conn, "ALTER TABLE international_matches RENAME COLUMN unavailable_source TO player_stats_source")
DBI::dbExecute(conn, "ALTER TABLE international_player_match_participation RENAME COLUMN minutes_played TO unavailable_minutes")
stopifnot(!isTRUE(database_health_check(include_metadata = TRUE)$ok))
DBI::dbExecute(conn, "ALTER TABLE international_player_match_participation RENAME COLUMN unavailable_minutes TO minutes_played")
DBI::dbExecute(conn, "DROP TABLE international_player_match_participation")
stopifnot(!isTRUE(database_health_check(include_metadata = TRUE)$ok))
DBI::dbDisconnect(conn)
message("International scope readiness checks passed.")
