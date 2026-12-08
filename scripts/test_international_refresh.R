#!/usr/bin/env Rscript

source("R/international_refresh.R")

expect_error <- function(expr, pattern) {
  failed <- FALSE
  tryCatch(
    force(expr),
    error = function(e) {
      failed <<- TRUE
      if (!grepl(pattern, conditionMessage(e))) {
        stop("Unexpected error: ", conditionMessage(e), call. = FALSE)
      }
    }
  )
  if (!failed) stop("Expected an error matching: ", pattern, call. = FALSE)
}

table_names <- international_refresh_table_names()
empty_tables <- setNames(lapply(table_names, function(x) data.frame()), table_names)
expect_error(
  validate_international_refresh_tables(empty_tables[-1]),
  "publication contract"
)

cache_dir <- tempfile("international-refresh-cache-")
dir.create(cache_dir)
writeLines("complete", file.path(cache_dir, "last-refresh.complete"))
writeLines("old season", file.path(cache_dir, "fixture-2025-1.rds"))
writeLines("current season", file.path(cache_dir, "fixture-2026-2.rds"))
prepare_international_cache(cache_dir, current_season = 2026L)
if (file.exists(file.path(cache_dir, "fixture-2026-2.rds"))) {
  stop("Completed current-season cache should be invalidated before a refresh.", call. = FALSE)
}
if (!file.exists(file.path(cache_dir, "fixture-2025-1.rds"))) {
  stop("Verified historical cache should survive a completed refresh.", call. = FALSE)
}
if (file.exists(file.path(cache_dir, "last-refresh.complete"))) {
  stop("Interrupted-run marker must be cleared while a refresh runs.", call. = FALSE)
}
complete_international_cache(cache_dir)
if (!file.exists(file.path(cache_dir, "last-refresh.complete"))) {
  stop("Successful refresh should record cache completion.", call. = FALSE)
}
unlink(cache_dir, recursive = TRUE)

if (!requireNamespace("DBI", quietly = TRUE) || !requireNamespace("RSQLite", quietly = TRUE)) {
  message("SKIP - disposable SQLite rollback test requires DBI and RSQLite.")
  quit(save = "no", status = 0)
}

conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
for (table_name in table_names) {
  DBI::dbExecute(conn, sprintf("CREATE TABLE %s (value TEXT)", DBI::dbQuoteIdentifier(conn, table_name)))
  DBI::dbExecute(conn, sprintf("INSERT INTO %s (value) VALUES ('old')", DBI::dbQuoteIdentifier(conn, table_name)))
}

failed <- FALSE
tryCatch(
  publish_international_refresh(
    conn,
    empty_tables,
    create_schema = function(conn) NULL,
    write_tables = function(conn, tables) {
      DBI::dbExecute(conn, "INSERT INTO international_matches (value) VALUES ('new')")
      DBI::dbExecute(conn, "INSERT INTO missing_refresh_table (value) VALUES ('new')")
    }
  ),
  error = function(e) {
    failed <<- TRUE
  }
)
if (!failed) stop("Injected database write failure did not propagate.", call. = FALSE)
stopifnot(!DBI::dbExistsTable(conn, "ask_stats_versions"),
          !DBI::dbExistsTable(conn, "ask_stats_version_history"))

for (table_name in table_names) {
  values <- DBI::dbGetQuery(conn, sprintf("SELECT value FROM %s", DBI::dbQuoteIdentifier(conn, table_name)))$value
  if (!identical(values, "old")) {
    stop("Rollback did not preserve ", table_name, ".", call. = FALSE)
  }
}

publish_international_refresh(
  conn, empty_tables, create_schema = function(conn) NULL,
  write_tables = function(conn, tables) {
    for (table_name in table_names) {
      DBI::dbExecute(conn, sprintf("INSERT INTO %s (value) VALUES ('new')", DBI::dbQuoteIdentifier(conn, table_name)))
    }
  }
)
version <- DBI::dbGetQuery(conn, "SELECT domain, token FROM ask_stats_versions")
stopifnot(identical(version$domain, "international"), grepl("^[0-9a-f]{64}$", version$token))
expect_error(
  publish_international_refresh(conn, empty_tables, function(conn) NULL, function(conn, tables) {
    DBI::dbExecute(conn, "INSERT INTO missing_refresh_table VALUES ('failure')")
  }), "missing_refresh_table"
)
stopifnot(identical(version, DBI::dbGetQuery(conn, "SELECT domain, token FROM ask_stats_versions")))
invisible(DBI::dbExecute(conn, paste(
  "CREATE TRIGGER reject_version BEFORE INSERT ON ask_stats_version_history",
  "BEGIN SELECT RAISE(ABORT, 'injected generation failure'); END"
)))
expect_error(
  publish_international_refresh(conn, empty_tables, function(conn) NULL, function(conn, tables) {
    DBI::dbExecute(conn, "INSERT INTO international_matches (value) VALUES ('should rollback')")
  }), "injected generation failure"
)
stopifnot(identical(version, DBI::dbGetQuery(conn, "SELECT domain, token FROM ask_stats_versions")),
          identical(DBI::dbGetQuery(conn, "SELECT value FROM international_matches")$value, "new"))
DBI::dbDisconnect(conn)
message("International refresh transaction rollback tests passed.")
