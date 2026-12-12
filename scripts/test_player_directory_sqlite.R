#!/usr/bin/env Rscript

# Exercise the actual /players route against an isolated SQLite archive.
source("R/database.R")
source("api/R/helpers.R")
conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
get_db_conn <- function() conn
database_unavailable <- function(res, error) stop(error)
handle_request_error <- function(error, res) list(error = conditionMessage(error))

expressions <- parse("api/plumber.R")
is_directory_route <- vapply(expressions, function(expr) {
  is.call(expr) && identical(expr[[1]], as.name("function")) &&
    all(c("search", "limit", "res") %in% names(expr[[2]])) &&
    grepl("player_aliases.alias_search_name", paste(deparse(expr), collapse = " "), fixed = TRUE)
}, logical(1))
stopifnot(sum(is_directory_route) == 1L)
directory <- eval(expressions[[which(is_directory_route)]])
for (sql in c(
  "CREATE TABLE players (player_id integer, canonical_name text, search_name text, short_display_name text)",
  "CREATE TABLE player_aliases (player_id integer, alias_name text, alias_search_name text)",
  "INSERT INTO players VALUES (1, 'Alex Archer', 'alexarcher', 'A. Archer'), (2, 'Tahlia Turner', 'tahliaturner', 'T. Turner'), (3, 'Zoe Reserve', 'zoereserve', 'Z. Reserve')",
  "INSERT INTO player_aliases VALUES (1, 'Alex O''Neil', 'alexoneil'), (1, 'Alex O-Neil', 'alexoneil')",
  paste0("INSERT INTO player_aliases VALUES (3, 'Long alias', '", paste(rep('z', 250), collapse = ''), "')")
)) DBI::dbExecute(conn, sql)
options(netballstats.pmpart_available = NULL)
no_participation <- directory(res = list())$data
alex <- no_participation[no_participation$player_id == 1, ]
stopifnot(nrow(no_participation) == 3L, is.na(alex$games_played[[1]]),
          identical(alex$alias_search_names[[1]], "alexoneil"),
          no_participation$alias_search_names[no_participation$player_id == 2] == "",
          nchar(no_participation$alias_search_names[no_participation$player_id == 3]) == 160L)
DBI::dbExecute(conn, "CREATE TABLE player_match_participation (player_id integer, match_id integer, season integer)")
DBI::dbExecute(conn, "INSERT INTO player_match_participation VALUES (1, 10, 2024), (1, 10, 2024), (1, 11, 2025)")
for (name in c("Alex O'Neil", "alex o-neil", "Alex Oneil", "Alex O’Neil", "Alex O%Neil", "Alex Archer")) {
  result <- directory(search = name, res = list())$data
  stopifnot(nrow(result) == 1L, result$player_name[[1]] == "Alex Archer",
            result$games_played[[1]] == 2L, result$first_season[[1]] == 2024L,
            result$last_season[[1]] == 2025L, result$alias_search_names[[1]] == "alexoneil")
}
reserve <- directory(search = "Zoe", res = list())$data
stopifnot(reserve$games_played[[1]] == 0L, is.na(reserve$first_season[[1]]), is.na(reserve$last_season[[1]]))
stopifnot(nrow(directory(limit = "1", res = list())$data) == 1L,
          directory(limit = "2001", res = list())$error == "directory request failed",
          directory(search = "%", res = list())$error == "directory request failed")
DBI::dbExecute(conn, paste(
  "WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 2001)",
  "INSERT INTO players SELECT x + 100, 'Test ' || x, 'test' || x, 'T' FROM n"
))
stopifnot(nrow(directory(res = list())$data) == 2000L)
# Many aliases and matches must not multiply each other or produce unbounded output.
DBI::dbExecute(conn, paste(
  "WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x + 1 FROM n WHERE x < 100)",
  "INSERT INTO player_aliases SELECT 1, 'Alias ' || x, 'alias' || x FROM n"
))
bounded <- directory(search = "Alex Archer", res = list())$data
stopifnot(bounded$games_played[[1]] == 2L,
          length(strsplit(bounded$alias_search_names[[1]], " ", fixed = TRUE)[[1]]) == 32L)
DBI::dbDisconnect(conn)
options(netballstats.pmpart_available = NULL)
cat("Player directory SQLite checks passed.\n")
