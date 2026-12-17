#!/usr/bin/env Rscript
source("R/database.R")
source("api/R/helpers.R")
source("R/international_scope.R")
source("R/ask_stats_catalog_cache.R")

conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
DBI::dbExecute(conn, "CREATE TABLE international_matches (match_id INTEGER, season INTEGER, match_status TEXT, application_source TEXT, home_squad_id INTEGER, home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT)")
get_db_conn <- function() conn
has_international_matches <- function(conn) DBI::dbExistsTable(conn, "international_matches")
with_statement_timeout <- function(conn, timeout, code) force(code)
meta_statement_timeout_ms <- function() 5000L
api_log <- function(...) invisible(NULL)
handle_request_error <- function(error, res) stop(error)
.international_meta_cache <- new.env(parent = emptyenv())
calls <- 0L
race <- FALSE
fetch_international_meta <- function(conn) {
  calls <<- calls + 1L
  if (race) DBI::dbExecute(conn, "UPDATE ask_stats_versions SET token = ? WHERE domain = 'international'", params = list(strrep("c", 64)))
  list(serial = calls)
}
expressions <- parse("api/plumber.R")
path_helper <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) && identical(expr[[2]], as.name("request_path_for_logs")), expressions)
stopifnot(length(path_helper) == 1L)
eval(path_helper[[1]])
filters <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("function")) &&
  grepl("international_scope_ready", paste(deparse(expr), collapse = " "), fixed = TRUE) &&
  grepl("plumber::forward", paste(deparse(expr), collapse = " "), fixed = TRUE), expressions)
stopifnot(length(filters) == 1L)
scope_filter <- eval(filters[[1]])
routes <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("function")) &&
  grepl("fetch_international_meta", paste(deparse(expr), collapse = " "), fixed = TRUE), expressions)
stopifnot(length(routes) == 1L)
route <- eval(routes[[1]])
res <- new.env(parent = emptyenv())
res$setHeader <- function(name, value) { res$headers[[name]] <- value }
res$headers <- list()
invoke <- function() { res$status <- 200L; route(res) }

# Missing or empty scope and an unavailable generation are never presented as valid metadata.
for (path in c("/international/matches", "/api/international/matches")) {
  res$status <- 200L
  stopifnot(!is.null(scope_filter(list(PATH_INFO = path), res)$error), res$status == 503L)
}
stopifnot(isTRUE(scope_filter(list(PATH_INFO = "/api/ask"), res)))
stopifnot(!is.null(invoke()$error), res$status == 503L, identical(res$headers[["Cache-Control"]], "no-store"))
DBI::dbExecute(conn, "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT)")
DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 901, 'Australian Diamonds', 'Australia')")
stopifnot(!isTRUE(scope_filter(list(PATH_INFO = "/api/international/matches"), res)), res$status == 503L)
DBI::dbExecute(conn, "DROP TABLE public_senior_womens_national_sides")
DBI::dbExecute(conn, "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT, canonical_id INTEGER NOT NULL, display_name TEXT NOT NULL)")
stopifnot(!is.null(invoke()$error), res$status == 503L)
DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 901, 'Australian Diamonds', 'Australia', 901, 'Australian Diamonds')")
stopifnot(isTRUE(scope_filter(list(PATH_INFO = "/api/international/matches"), res)))
DBI::dbExecute(conn, "ALTER TABLE international_matches RENAME COLUMN application_source TO unavailable_source")
stopifnot(!is.null(scope_filter(list(PATH_INFO = "/api/international/matches"), res)$error), res$status == 503L)
DBI::dbExecute(conn, "ALTER TABLE international_matches RENAME COLUMN unavailable_source TO application_source")
stopifnot(!is.null(invoke()$error), res$status == 503L)
DBI::dbExecute(conn, "CREATE TABLE ask_stats_versions (domain TEXT PRIMARY KEY, token TEXT NOT NULL)")
DBI::dbExecute(conn, "INSERT INTO ask_stats_versions VALUES ('international', ?)", params = list(strrep("a", 64)))
stopifnot(invoke()$serial == 1L, res$status == 200L, invoke()$serial == 1L, calls == 1L)

# A transactional publication changes the generation and invalidates the process cache.
DBI::dbWithTransaction(conn, {
  DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 903, 'England', 'England', 903, 'England')")
  DBI::dbExecute(conn, "UPDATE ask_stats_versions SET token = ? WHERE domain = 'international'", params = list(strrep("b", 64)))
})
stopifnot(invoke()$serial == 2L, calls == 2L)

# Never cache a payload built across two policy generations.
DBI::dbExecute(conn, "UPDATE ask_stats_versions SET token = ? WHERE domain = 'international'", params = list(strrep("d", 64)))
race <- TRUE
stopifnot(!is.null(invoke()$error), res$status == 503L, calls == 3L)
race <- FALSE
stopifnot(invoke()$serial == 4L, calls == 4L, invoke()$serial == 4L, calls == 4L)
.international_meta_cache$meta$ts <- Sys.time() - 1801
stopifnot(invoke()$serial == 5L, calls == 5L)
DBI::dbExecute(conn, "DELETE FROM public_senior_womens_national_sides")
stopifnot(!is.null(invoke()$error), res$status == 503L, calls == 5L)

# A replacement DB connection cannot reuse a catalogue from an earlier connection.
old_conn <- conn
conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
DBI::dbExecute(conn, "CREATE TABLE international_matches (match_id INTEGER, season INTEGER, match_status TEXT, application_source TEXT, home_squad_id INTEGER, home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT)")
DBI::dbExecute(conn, "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT, canonical_id INTEGER NOT NULL, display_name TEXT NOT NULL)")
DBI::dbExecute(conn, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 901, 'Australian Diamonds', 'Australia', 901, 'Australian Diamonds')")
DBI::dbExecute(conn, "CREATE TABLE ask_stats_versions (domain TEXT PRIMARY KEY, token TEXT NOT NULL)")
DBI::dbExecute(conn, "INSERT INTO ask_stats_versions VALUES ('international', ?)", params = list(strrep("c", 64)))
stopifnot(invoke()$serial == 6L, calls == 6L)
DBI::dbDisconnect(old_conn)
DBI::dbDisconnect(conn)
message("International metadata generation cache checks passed.")
