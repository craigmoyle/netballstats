#!/usr/bin/env Rscript
# append_integer_in_filter(): NULL = no filter, empty = match nothing, values = IN list.
source("R/database.R")
source("api/R/helpers.R")
stopifnot(identical(append_integer_in_filter("SELECT 1 WHERE 1 = 1", list(), "season", NULL, "s")$query, "SELECT 1 WHERE 1 = 1"))
empty <- append_integer_in_filter("SELECT 1 WHERE 1 = 1", list(a = 1L), "season", integer(0), "s")
stopifnot(identical(empty$query, "SELECT 1 WHERE 1 = 1 AND 1 = 0"), identical(empty$params, list(a = 1L)))
some <- append_integer_in_filter("SELECT 1 WHERE 1 = 1", list(), "season", c(2024L, 2025L), "s")
stopifnot(identical(some$query, "SELECT 1 WHERE 1 = 1 AND season IN (?s_1, ?s_2)"), identical(some$params, list(s_1 = 2024L, s_2 = 2025L)))
conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
DBI::dbExecute(conn, "CREATE TABLE t (season INTEGER)")
DBI::dbExecute(conn, "INSERT INTO t VALUES (2024), (2025), (2026)")
rows <- function(values) {
  filtered <- append_integer_in_filter("SELECT season FROM t WHERE 1 = 1", list(), "season", values, "s")
  nrow(query_rows(conn, filtered$query, filtered$params))
}
stopifnot(rows(NULL) == 3L, rows(integer(0)) == 0L, rows(2025L) == 1L)
DBI::dbDisconnect(conn)
cat("append_integer_in_filter checks passed.\n")
