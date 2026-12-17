#!/usr/bin/env Rscript

# Creates and destroys only its own temporary PostgreSQL cluster.
main <- function() {
  Sys.unsetenv(grep("^PG[A-Z0-9_]+$", names(Sys.getenv()), value = TRUE))
  for (tool in c("initdb", "pg_ctl")) {
    if (!nzchar(Sys.which(tool))) stop(paste("Missing", tool), call. = FALSE)
  }
  root <- tempfile("ask-catalog-test-", tmpdir = "/tmp")
  dir.create(root, mode = "0700")
  data <- file.path(root, "pg")
  log <- file.path(root, "postgres.log")
  port <- sample(20000:60000, 1L)
  start_attempted <- FALSE
  command <- function(tool, args) {
    result <- suppressWarnings(system2(tool, shQuote(args), stdout = TRUE, stderr = TRUE))
    if (!is.null(attr(result, "status"))) stop(paste(tool, "failed:", paste(result, collapse = "\n"),
      if (file.exists(log)) paste(readLines(log, warn = FALSE), collapse = "\n") else ""), call. = FALSE)
    invisible(result)
  }
  on.exit({
    stopped <- TRUE
    if (start_attempted && file.exists(file.path(data, "postmaster.pid"))) {
      stopped <- tryCatch({ command("pg_ctl", c("-D", data, "-m", "immediate", "-w", "stop")); TRUE }, error = function(e) FALSE)
    }
    if (stopped) unlink(root, recursive = TRUE) else warning(paste("Could not stop test cluster; retained", root))
  }, add = TRUE)
  command("initdb", c("-D", data, "-A", "trust", "-U", "benchowner", "--no-locale"))
  options <- paste("-h 127.0.0.1 -p", port, "-k", shQuote(root), "-c log_statement=all")
  start_attempted <- TRUE
  command("pg_ctl", c("-D", data, "-l", log, "-o", options, "-w", "start"))
  conn <- DBI::dbConnect(RPostgres::Postgres(), host = "127.0.0.1", port = port,
                         dbname = "postgres", user = "benchowner", password = "fixture", sslmode = "disable")
  on.exit(DBI::dbDisconnect(conn), add = TRUE, after = FALSE)
  sql <- c(
    "CREATE ROLE benchreader LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT",
    "CREATE TABLE ask_stats_versions (domain text PRIMARY KEY, token text NOT NULL)",
    "INSERT INTO ask_stats_versions VALUES ('domestic', repeat('a',64)), ('international', repeat('b',64))",
    "CREATE TABLE players (player_id integer, canonical_name text, player_name text, short_display_name text)",
    "CREATE TABLE player_aliases (player_id integer, alias_name text, alias_search_name text)",
    "CREATE TABLE teams (squad_id integer, squad_name text, squad_code text, squad_nickname text)",
    "CREATE TABLE matches (season integer, home_score integer, away_score integer, match_status text)",
    "CREATE TABLE player_match_stats (stat text, match_value numeric)",
    "CREATE TABLE team_match_stats (stat text, match_value numeric)",
    "CREATE TABLE international_players (LIKE players)",
    "CREATE TABLE international_teams (LIKE teams)",
    "CREATE TABLE international_matches (match_id integer, season integer, match_status text, competition_name text, home_squad_id integer, away_squad_id integer, player_stats_source text, application_source text, home_squad_name text, away_squad_name text)",
    "CREATE TABLE public_senior_womens_national_sides (application_source text, squad_id integer, squad_name text, nation text, canonical_id integer, display_name text)",
    "INSERT INTO public_senior_womens_national_sides VALUES ('fixture',1,'Team','One',1,'Team'),('fixture',2,'Other','Two',2,'Other')",
    "CREATE TABLE international_player_match_stats (stat text, match_value numeric, match_id integer, season integer, squad_id integer, player_id integer)",
    "CREATE TABLE international_player_match_participation (player_id integer, match_id integer, season integer, squad_id integer, minutes_played numeric, quarters_played integer)",
    "INSERT INTO players VALUES (1, 'Player', 'Player', 'P')",
    "INSERT INTO player_aliases VALUES (1, 'Former Player', 'formerplayer')",
    "INSERT INTO international_players SELECT * FROM players",
    "INSERT INTO teams VALUES (1, 'Team', 'T', 'Team')",
    "INSERT INTO international_teams SELECT * FROM teams",
    "INSERT INTO matches VALUES (2025, 50, 45, 'complete')",
    "INSERT INTO international_matches VALUES (1, 2025, 'complete', 'Test', 1, 2, 'playerStats', 'fixture', 'Team', 'Other')",
    "INSERT INTO player_match_stats VALUES ('gain', 1)",
    "INSERT INTO international_player_match_stats VALUES ('gain', 1, 1, 2025, 1, 1)",
    "INSERT INTO international_player_match_participation VALUES (1, 1, 2025, 1, 60, 4)",
    "INSERT INTO team_match_stats VALUES ('gain', 1)",
    "REVOKE ALL ON DATABASE postgres FROM PUBLIC",
    "GRANT CONNECT ON DATABASE postgres TO benchreader",
    "REVOKE ALL ON SCHEMA public FROM PUBLIC",
    "REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC",
    "GRANT USAGE ON SCHEMA public TO benchreader",
    "GRANT SELECT ON ALL TABLES IN SCHEMA public TO benchreader"
  )
  for (statement in sql) DBI::dbExecute(conn, statement)
  privileges <- DBI::dbGetQuery(conn, paste(
    "SELECT relname, has_table_privilege('benchreader', oid, 'SELECT') AS can_select,",
    "has_table_privilege('benchreader', oid, 'INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER') AS can_write",
    "FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r'"
  ))
  stopifnot(nrow(privileges) == 13L, all(privileges$can_select), !any(privileges$can_write),
            "ask_stats_versions" %in% privileges$relname,
            !DBI::dbGetQuery(conn, "SELECT has_schema_privilege('benchreader', 'public', 'CREATE') AS allowed")$allowed[[1]],
            !DBI::dbGetQuery(conn, "SELECT has_database_privilege('benchreader', 'postgres', 'CREATE, TEMP') AS allowed")$allowed[[1]])
  versions <- DBI::dbGetQuery(conn, "SELECT * FROM ask_stats_versions ORDER BY domain")
  stopifnot(identical(versions$domain, c("domestic", "international")),
            all(grepl("^[0-9a-f]{64}$", versions$token)))
  Sys.setenv(ASK_CATALOG_BENCHMARK_OPT_IN = "yes", ASK_CATALOG_BENCHMARK_ITERATIONS = "3",
             ASK_CATALOG_BENCHMARK_TIMEOUT_MS = "5000", ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS = "20",
             ASK_CATALOG_BENCHMARK_EXPLAIN = "yes")
  url <- sprintf("postgresql://benchreader:fixture@127.0.0.1:%d/postgres?sslmode=disable", port)
  Sys.setenv(NETBALL_STATS_DATABASE_URL = url)
  run <- function() {
    out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
      c("scripts/benchmark_ask_stats_catalog.R"), stdout = TRUE, stderr = TRUE, timeout = 30))
    list(text = paste(out, collapse = "\n"), status = if (is.null(attr(out, "status"))) 0L else attr(out, "status"))
  }
  bad_url <- sub("127.0.0.1", "example.com", url, fixed = TRUE)
  Sys.setenv(NETBALL_STATS_DATABASE_URL = bad_url)
  bad <- run()
  stopifnot(bad$status != 0L, !grepl("example.com|fixture", bad$text))
  Sys.setenv(NETBALL_STATS_DATABASE_URL = url, PGHOSTADDR = "203.0.113.1")
  bad <- run()
  stopifnot(bad$status != 0L, !grepl("203.0.113.1|fixture", bad$text))
  Sys.unsetenv("PGHOSTADDR")
  Sys.setenv(PGSERVICE = "unexpected")
  bad <- run()
  stopifnot(bad$status != 0L, !grepl("unexpected|fixture", bad$text))
  Sys.unsetenv("PGSERVICE")
  Sys.setenv(PGSERVICEFILE = "/tmp/private-service", PGOPTIONS = "-c transaction_read_only=off")
  bad <- run()
  stopifnot(bad$status != 0L, !grepl("private-service|transaction_read_only", bad$text))
  Sys.unsetenv(c("PGSERVICEFILE", "PGOPTIONS"))
  log_start <- length(readLines(log, warn = FALSE))
  result <- run()
  stopifnot(result$status == 0L, grepl("rows players +1", result$text),
            grepl("rows international_player_match_stats +1", result$text),
            grepl("domestic cold first call", result$text, fixed = TRUE),
            grepl("international cold first call", result$text, fixed = TRUE),
            grepl("domestic warm subsequent calls (n=2)", result$text, fixed = TRUE),
            grepl("international warm subsequent calls (n=2)", result$text, fixed = TRUE),
            grepl("domestic cold EXPLAIN", result$text, fixed = TRUE),
            grepl("domestic warm EXPLAIN", result$text, fixed = TRUE),
            grepl("international cold EXPLAIN", result$text, fixed = TRUE),
            grepl("international warm EXPLAIN", result$text, fixed = TRUE),
            grepl("player_aliases", result$text, fixed = TRUE), !grepl("fixture", result$text, fixed = TRUE))
  lines <- tail(readLines(log, warn = FALSE), -log_start)
  tx <- grep("(BEGIN READ ONLY|ROLLBACK)", lines, value = TRUE)
  stopifnot(length(tx) == 38L,
            all(grepl("BEGIN READ ONLY", tx[seq(1L, 38L, 2L)])),
            all(grepl("ROLLBACK", tx[seq(2L, 38L, 2L)])))
  begins <- grep("BEGIN READ ONLY", lines)
  ends <- grep("ROLLBACK", lines)
  operations <- c(rep("SELECT count\\(\\*\\) AS n FROM public", 9),
                  rep("WITH gate AS MATERIALIZED", 3), rep("EXPLAIN \\(FORMAT TEXT\\)", 2),
                  rep("WITH gate AS MATERIALIZED", 3), rep("EXPLAIN \\(FORMAT TEXT\\)", 2))
  for (i in seq_along(operations)) {
    block <- lines[begins[[i]]:ends[[i]]]
    stopifnot(any(grepl("SHOW transaction_read_only", block)), any(grepl(operations[[i]], block)))
  }
  statements <- sub("^.*(statement: |execute <unnamed>: )", "", grep("(statement: |execute <unnamed>: )", lines, value = TRUE))
  allowed <- paste0("^(BEGIN READ ONLY|ROLLBACK|SHOW transaction_read_only|",
    "set client_encoding to 'UTF-8'|SET datestyle to 'iso, mdy'|SET TIMEZONE = 'UTC'|",
    "SELECT oid, typname FROM pg_type|SET LOCAL (statement_timeout|idle_in_transaction_session_timeout|lock_timeout) = [0-9]+|",
    "SET LOCAL search_path = pg_catalog, public|SELECT count\\(\\*\\) AS n FROM public\\.\"[a-z_]+\"|",
    "WITH gate AS MATERIALIZED .+|EXPLAIN \\(FORMAT TEXT\\) WITH gate AS MATERIALIZED .+)$")
  stopifnot(all(grepl(allowed, statements)))
  queries <- grep("^WITH gate AS MATERIALIZED", statements, value = TRUE)
  explains <- grep("^EXPLAIN \\(FORMAT TEXT\\)", statements, value = TRUE)
  stopifnot(length(queries) == 6L, length(explains) == 4L,
            identical(explains, paste("EXPLAIN (FORMAT TEXT)", queries[c(1, 2, 4, 5)])),
            grepl("IS DISTINCT FROM NULL", queries[[1]], fixed = TRUE),
            grepl(paste0("IS DISTINCT FROM '", versions$token[[1]], "'"), queries[[2]], fixed = TRUE),
            grepl("IS DISTINCT FROM NULL", queries[[4]], fixed = TRUE),
            grepl(paste0("IS DISTINCT FROM '", versions$token[[2]], "'"), queries[[5]], fixed = TRUE),
            identical(versions, DBI::dbGetQuery(conn, "SELECT * FROM ask_stats_versions ORDER BY domain")))

  # Run the actual warm SQL with ANALYZE only in this disposable fixture, not in the benchmark.
  verify_warm <- function() {
    reader <- DBI::dbConnect(RPostgres::Postgres(), host = "127.0.0.1", port = port,
                             dbname = "postgres", user = "benchreader", password = "fixture", sslmode = "disable")
    on.exit(DBI::dbDisconnect(reader), add = TRUE)
    env <- new.env(parent = globalenv())
    for (file in c("R/database.R", "api/R/helpers.R", "R/ask_stats_runtime.R")) source(file, local = env)
    original <- env$query_rows
    captured <- list()
    env$query_rows <- function(conn, query, params = list()) {
      captured[[length(captured) + 1L]] <<- list(query = query, params = params)
      original(conn, query, params)
    }
    DBI::dbExecute(reader, "BEGIN READ ONLY")
    DBI::dbExecute(reader, "SET LOCAL statement_timeout = 5000")
    DBI::dbExecute(reader, "SET LOCAL idle_in_transaction_session_timeout = 10000")
    DBI::dbExecute(reader, "SET LOCAL lock_timeout = 1000")
    DBI::dbExecute(reader, "SET LOCAL search_path = pg_catalog, public")
    stopifnot(identical(DBI::dbGetQuery(reader, "SHOW transaction_read_only")[[1]][[1]], "on"))
    for (domain in c("domestic", "international")) {
      cold <- env$load_ask_stats_catalog(reader, domain)
      warm <- env$load_ask_stats_catalog(reader, domain)
      stopifnot(identical(cold, warm))
      query <- captured[[length(captured)]]
      plan <- original(reader, paste("EXPLAIN (ANALYZE, VERBOSE, FORMAT TEXT)", query$query), query$params)[[1]]
      scans <- grep("(Seq Scan|Index Scan using [^ ]+|Index Only Scan using [^ ]+|Bitmap Heap Scan|Tid Scan) on public\\.(players|player_aliases|teams|matches|player_match_stats|team_match_stats|international_players|international_teams|international_matches|international_player_match_stats)( |$)", plan, value = TRUE)
      archive_tables <- if (domain == "domestic") c("players", "player_aliases", "teams", "matches", "player_match_stats", "team_match_stats") else
        c("international_players", "international_matches", "international_player_match_stats")
      stopifnot(all(vapply(archive_tables, function(table) any(grepl(paste0(" on public.", table, " "), scans, fixed = TRUE)), logical(1))),
                all(grepl("never executed", scans, fixed = TRUE)))
    }
    stopifnot(length(captured) == 4L)
    DBI::dbExecute(reader, "ROLLBACK")
  }
  verify_warm()
  Sys.setenv(ASK_CATALOG_BENCHMARK_ITERATIONS = "2", ASK_CATALOG_BENCHMARK_EXPLAIN = "no")
  minimum <- run()
  stopifnot(minimum$status == 0L, grepl("domestic warm subsequent calls (n=1)", minimum$text, fixed = TRUE),
            grepl("international warm subsequent calls (n=1)", minimum$text, fixed = TRUE),
            !grepl("EXPLAIN", minimum$text, fixed = TRUE))
  Sys.setenv(ASK_CATALOG_BENCHMARK_ITERATIONS = "3", ASK_CATALOG_BENCHMARK_EXPLAIN = "yes")
  DBI::dbExecute(conn, "ALTER TABLE players RENAME TO players_hidden")
  bad <- run()
  stopifnot(bad$status != 0L, !grepl("players|fixture|does not exist|ERROR:", bad$text, ignore.case = TRUE))
  tx <- grep("(BEGIN READ ONLY|ROLLBACK)", readLines(log, warn = FALSE), value = TRUE)
  stopifnot(grepl("ROLLBACK", tail(tx, 1L)))
  DBI::dbExecute(conn, "CREATE VIEW players AS SELECT * FROM players_hidden WHERE pg_sleep(15) IS NULL")
  DBI::dbExecute(conn, "GRANT SELECT ON players TO benchreader")
  Sys.setenv(ASK_CATALOG_BENCHMARK_TIMEOUT_MS = "60000", ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS = "5")
  start <- proc.time()[["elapsed"]]
  bad <- run()
  duration <- proc.time()[["elapsed"]] - start
  stopifnot(bad$status != 0L, duration < 12, !grepl("fixture|pg_sleep|ERROR:", bad$text, ignore.case = TRUE))
  Sys.sleep(2)
  active <- DBI::dbGetQuery(conn, "SELECT count(*) AS n FROM pg_stat_activity WHERE usename = 'benchreader'")$n[[1]]
  stopifnot(active == 0)
  # Block the worker before it can connect, to exercise the outer wall-clock watchdog.
  profile <- file.path(root, "worker-profile.R")
  writeLines('if ("--worker" %in% commandArgs()) Sys.sleep(15)', profile)
  old_profile <- Sys.getenv("R_PROFILE_USER", unset = NA_character_)
  on.exit(if (is.na(old_profile)) Sys.unsetenv("R_PROFILE_USER") else Sys.setenv(R_PROFILE_USER = old_profile), add = TRUE)
  Sys.setenv(R_PROFILE_USER = profile)
  start <- proc.time()[["elapsed"]]
  bad <- run()
  duration <- proc.time()[["elapsed"]] - start
  stopifnot(bad$status != 0L, duration >= 4, duration < 12,
            grepl("total timeout", bad$text, fixed = TRUE), !grepl("fixture", bad$text))
  cat("PostgreSQL benchmark integration test passed.\n")
}
main()
