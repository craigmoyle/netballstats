#!/usr/bin/env Rscript
# The rebuild must happen in build_stage and be published by a short swap, never by
# DROP/CREATE on live tables (that held ACCESS EXCLUSIVE locks for the whole build).
assert_true <- function(condition, message) if (!isTRUE(condition)) stop(message, call. = FALSE)

lines <- readLines("scripts/build_database.R", warn = FALSE)
script_text <- paste(lines, collapse = "\n")
expressions <- parse("scripts/build_database.R")
named <- function(name) Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) && identical(expr[[2]], as.name(name)), expressions)
archive_tables <- eval(named("ARCHIVE_TABLES")[[1L]][[3L]])

# Every table the build creates (outside temp tables) must be published.
created <- c(
  regmatches(script_text, gregexpr('dbWriteTable\\(conn, "[a-z_]+", tables', script_text))[[1]],
  regmatches(script_text, gregexpr('CREATE TABLE [a-z_]+ AS', script_text))[[1]]
)
created <- unique(sub('.*"([a-z_]+)".*|CREATE TABLE ([a-z_]+) AS', "\\1\\2", created))
assert_true(length(created) > 15L, "Expected to find the tables the build creates.")
missing <- setdiff(created, archive_tables)
assert_true(!length(missing), paste("Tables built but not published by ARCHIVE_TABLES:", paste(missing, collapse = ", ")))

stage_at <- regexpr("SET LOCAL search_path TO build_stage", script_text, fixed = TRUE)
first_write <- regexpr('DBI::dbWriteTable(conn, "competitions"', script_text, fixed = TRUE)
assert_true(stage_at > 0 && stage_at < first_write, "The build must switch to build_stage before writing tables.")
publish_at <- regexpr("publish_staged_tables(conn)\n    advance_ask_stats_version", script_text, fixed = TRUE)
assert_true(publish_at > first_write, "Staged tables must be published before the ask-stats version advances.")

if (nzchar(Sys.getenv("NETBALL_STATS_DATABASE_URL", ""))) {
  source("R/database.R")
  eval(named("publish_staged_tables")[[1L]])
  conn <- open_database_connection()
  on.exit(DBI::dbDisconnect(conn), add = TRUE)
  DBI::dbBegin(conn)
  DBI::dbExecute(conn, "CREATE ROLE zz_swap_reader NOLOGIN")
  DBI::dbExecute(conn, "CREATE TABLE public.zz_swap_probe (v TEXT)")
  DBI::dbExecute(conn, "GRANT SELECT ON public.zz_swap_probe TO zz_swap_reader")
  DBI::dbExecute(conn, "INSERT INTO public.zz_swap_probe VALUES ('old')")
  DBI::dbExecute(conn, "CREATE SCHEMA build_stage")
  DBI::dbExecute(conn, "CREATE TABLE build_stage.zz_swap_probe (v TEXT)")
  DBI::dbExecute(conn, "INSERT INTO build_stage.zz_swap_probe VALUES ('new')")
  publish_staged_tables(conn, "zz_swap_probe")
  assert_true(identical(DBI::dbGetQuery(conn, "SELECT v FROM zz_swap_probe")$v, "new"), "Swap must publish the staged table.")
  assert_true(DBI::dbGetQuery(conn, "SELECT has_table_privilege('zz_swap_reader', 'public.zz_swap_probe', 'SELECT') AS ok")$ok,
              "Swap must keep the live table's grants (the API role reads through SELECT grants).")
  assert_true(!DBI::dbGetQuery(conn, "SELECT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'build_stage') AS e")$e, "Swap must remove build_stage.")
  DBI::dbRollback(conn)
}
cat("build_database.R stages the rebuild and publishes it with a short swap.\n")
