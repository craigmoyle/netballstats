#!/usr/bin/env Rscript

# Default: private cluster. Service mode requires explicit opt-in, literal loopback,
# and a disposable server with an administrator able to create databases and roles.
main <- function() {
  service <- Sys.getenv("ASK_STATS_VERSIONS_USE_SERVICE", "")
  if (nzchar(service) && service != "1") stop("ASK_STATS_VERSIONS_USE_SERVICE must be 1 or unset")
  if (service == "1") {
    host <- Sys.getenv("PGHOST"); port <- Sys.getenv("PGPORT")
    admin_user <- Sys.getenv("PGUSER"); admin_db <- Sys.getenv("PGDATABASE")
    admin_password <- Sys.getenv("PGPASSWORD")
    if (!host %in% c("127.0.0.1", "::1") || !grepl("^[0-9]+$", port) ||
        as.numeric(port) < 1 || as.numeric(port) > 65535 ||
        !grepl("^[A-Za-z_][A-Za-z0-9_]{0,62}$", admin_user) ||
        !grepl("^[A-Za-z_][A-Za-z0-9_]{0,62}$", admin_db)) {
      stop("Service mode requires explicit loopback PGHOST, PGPORT and simple PGUSER/PGDATABASE names")
    }
  }
  # Do not let libpq inherit connection overrides such as PGHOSTADDR or PGSERVICE.
  Sys.unsetenv(grep("^PG[A-Z0-9_]+$", names(Sys.getenv()), value = TRUE))
  root <- tempfile("ask-versions-", tmpdir = "/tmp")
  if (!dir.create(root, mode = "0700")) stop("Cannot create temporary directory")
  data <- file.path(root, "pg")
  log <- file.path(root, "postgres.log")
  started <- FALSE
  command <- function(tool, args) {
    out <- suppressWarnings(system2(tool, shQuote(args), stdout = TRUE, stderr = TRUE))
    if (!is.null(attr(out, "status"))) stop(tool, ": ", paste(out, collapse = "\n"))
  }
  on.exit({
    stopped <- TRUE
    if (started && file.exists(file.path(data, "postmaster.pid"))) {
      stopped <- tryCatch({ command("pg_ctl", c("-D", data, "-m", "immediate", "-w", "stop")); TRUE },
                          error = function(e) FALSE)
    }
    if (stopped) unlink(root, recursive = TRUE) else stop("Could not stop test cluster: ", root)
  }, add = TRUE)
  if (service != "1") {
    for (tool in c("initdb", "pg_ctl")) if (!nzchar(Sys.which(tool))) stop("Missing ", tool)
    host <- root; port <- sample(20000:60000, 1L)
    admin_user <- "testadmin"; admin_db <- "postgres"; admin_password <- ""
    command("initdb", c("-D", data, "-A", "trust", "-U", admin_user, "--no-locale"))
    started <- TRUE
    command("pg_ctl", c("-D", data, "-l", log, "-o", paste("-h '' -p", port, "-k", shQuote(root)), "-w", "start"))
  }
  connect_as <- function(db, user, password) DBI::dbConnect(
    RPostgres::Postgres(), host = host, port = as.integer(port), dbname = db,
    user = user, password = password, sslmode = "disable", connect_timeout = 5L)
  admin <- connect_as(admin_db, admin_user, admin_password)
  on.exit(DBI::dbDisconnect(admin), add = TRUE, after = FALSE)
  suffix <- paste(sprintf("%02x", as.integer(openssl::rand_bytes(16L))), collapse = "")
  db_name <- paste0("ask_versions_", suffix)
  owner_name <- paste0("ask_owner_", suffix)
  api_name <- paste0("ask_api_", suffix)
  password <- paste(sprintf("%02x", as.integer(openssl::rand_bytes(32L))), collapse = "")
  ident <- function(x) as.character(DBI::dbQuoteIdentifier(admin, x))
  created_db <- FALSE; created_owner <- FALSE; created_api <- FALSE
  on.exit({
    # Only drop objects whose CREATE succeeded in this invocation, never an existing name.
    if (created_db) DBI::dbExecute(admin, paste("DROP DATABASE", ident(db_name), "WITH (FORCE)"))
    if (created_api) DBI::dbExecute(admin, paste("DROP ROLE", ident(api_name)))
    if (created_owner) DBI::dbExecute(admin, paste("DROP ROLE", ident(owner_name)))
  }, add = TRUE, after = FALSE)
  quoted_password <- DBI::dbQuoteString(admin, password)
  DBI::dbExecute(admin, paste("CREATE ROLE", ident(owner_name), "LOGIN CREATEROLE PASSWORD", quoted_password))
  created_owner <- TRUE
  DBI::dbExecute(admin, paste("CREATE ROLE", ident(api_name), "LOGIN PASSWORD", quoted_password))
  created_api <- TRUE
  DBI::dbExecute(admin, paste("GRANT", ident(api_name), "TO", ident(owner_name), "WITH ADMIN OPTION"))
  DBI::dbExecute(admin, paste("CREATE DATABASE", ident(db_name), "OWNER", ident(owner_name)))
  created_db <- TRUE
  DBI::dbExecute(admin, paste("REVOKE ALL ON DATABASE", ident(db_name), "FROM PUBLIC"))
  DBI::dbExecute(admin, paste("GRANT CONNECT ON DATABASE", ident(db_name), "TO", ident(api_name)))
  connect <- function(user) connect_as(db_name, if (user == "archive_owner") owner_name else api_name, password)
  owner <- connect("archive_owner")
  on.exit(DBI::dbDisconnect(owner), add = TRUE, after = FALSE)
  source("R/international_refresh.R", local = TRUE)
  if (requireNamespace("RSQLite", quietly = TRUE)) {
    sqlite <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
    on.exit(DBI::dbDisconnect(sqlite), add = TRUE, after = FALSE)
    DBI::dbExecute(sqlite, "CREATE TABLE writes (value TEXT)")
    tryCatch(DBI::dbWithTransaction(sqlite, {
      DBI::dbExecute(sqlite, "INSERT INTO writes VALUES ('rolled back')")
      advance_ask_stats_version(sqlite, "domestic")
      stop("injected rollback")
    }), error = function(e) stopifnot(identical(conditionMessage(e), "injected rollback")))
    stopifnot(!DBI::dbExistsTable(sqlite, "ask_stats_versions"),
              !DBI::dbExistsTable(sqlite, "ask_stats_version_history"),
              DBI::dbGetQuery(sqlite, "SELECT COUNT(*) AS n FROM writes")$n == 0)
    domestic <- DBI::dbWithTransaction(sqlite, advance_ask_stats_version(sqlite, "domestic"))
    international <- DBI::dbWithTransaction(sqlite, advance_ask_stats_version(sqlite, "international"))
    sqlite_versions <- DBI::dbGetQuery(sqlite, "SELECT domain, token FROM ask_stats_versions ORDER BY domain")
    stopifnot(identical(sqlite_versions$domain, c("domestic", "international")),
              identical(sqlite_versions$token, c(domestic, international)),
              !identical(domestic, international),
              identical(sqlite_versions, DBI::dbGetQuery(sqlite, "SELECT domain, token FROM ask_stats_version_history ORDER BY domain")))
  } else {
    message("SKIP - SQLite version tests require RSQLite.")
  }
  versions <- function() DBI::dbGetQuery(owner, "SELECT domain, token FROM ask_stats_versions ORDER BY domain")
  token <- function(domain) versions()$token[versions()$domain == domain]
  fails <- function(expr) inherits(tryCatch({ force(expr); NULL }, error = identity), "error")
  check_api_grants <- function() {
    for (table in c("ask_stats_versions", "ask_stats_version_history")) {
      for (privilege in c("SELECT", "INSERT", "UPDATE", "DELETE")) {
        allowed <- DBI::dbGetQuery(owner, "SELECT has_table_privilege($1, $2, $3) AS allowed",
          params = list(api_name, paste0("public.", table), privilege))$allowed
        stopifnot(identical(allowed, table == "ask_stats_versions" && privilege == "SELECT"))
      }
    }
  }

  # A fresh R process avoids forking inherited libpq/OpenSSL state.
  worker <- parallel::makePSOCKcluster(1L, outfile = file.path(root, "worker.log"))
  worker_busy <- FALSE
  on.exit({
    if (worker_busy) try(DBI::dbRollback(owner), silent = TRUE)
    parallel::stopCluster(worker)
  }, add = TRUE, after = FALSE)
  wait_for_lock <- function(pid_file) {
    for (i in seq_len(200L)) { if (file.exists(pid_file)) break; Sys.sleep(0.05) }
    if (!file.exists(pid_file)) stop("Worker did not connect: ", paste(readLines(file.path(root, "worker.log"), warn = FALSE), collapse = "\n"))
    pid <- as.integer(readLines(pid_file))
    for (i in seq_len(200L)) {
      waiting <- DBI::dbGetQuery(admin, "SELECT wait_event_type = 'Lock' AS waiting FROM pg_stat_activity WHERE pid = $1", params = list(pid))$waiting
      if (length(waiting) && isTRUE(waiting)) return(invisible(NULL))
      Sys.sleep(0.05)
    }
    stop("Worker did not block on a PostgreSQL lock")
  }
  worker_connect <- list(host = host, port = as.integer(port), dbname = db_name,
                         user = owner_name, password = password, sslmode = "disable", connect_timeout = 5L)

  # Exercise simultaneous first use separately from the supported stopped-writers migration.
  DBI::dbExecute(owner, "CREATE SCHEMA init_race")
  DBI::dbExecute(owner, "SET search_path TO init_race")
  DBI::dbExecute(owner, "CREATE TABLE writes (value TEXT)")
  DBI::dbBegin(owner)
  DBI::dbExecute(owner, "SET LOCAL lock_timeout = '23s'")
  DBI::dbExecute(owner, "INSERT INTO writes VALUES ('parent')")
  parent_token <- advance_ask_stats_version(owner, "domestic")
  stopifnot(DBI::dbGetQuery(owner, "SHOW lock_timeout")[[1L]] == "23s")
  init_worker <- function(args, pid_file, schema = "init_race", lock_timeout = "30s", statement_timeout = "0") {
    source("R/ask_stats_versions.R")
    c <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), args))
    on.exit(DBI::dbDisconnect(c), add = TRUE)
    DBI::dbExecute(c, paste("SET search_path TO", DBI::dbQuoteIdentifier(c, schema)))
    DBI::dbGetQuery(c, "SELECT set_config('lock_timeout', $1, false)", params = list(lock_timeout))
    DBI::dbGetQuery(c, "SELECT set_config('statement_timeout', $1, false)", params = list(statement_timeout))
    writeLines(as.character(DBI::dbGetQuery(c, "SELECT pg_backend_pid() AS pid")$pid), pid_file)
    tryCatch({
      token <- DBI::dbWithTransaction(c, {
        DBI::dbExecute(c, "INSERT INTO writes VALUES ('child')")
        advance_ask_stats_version(c, "international")
      })
      list(token = token, lock_timeout = DBI::dbGetQuery(c, "SHOW lock_timeout")[[1L]])
    }, error = function(e) list(error = conditionMessage(e)))
  }
  environment(init_worker) <- globalenv()
  parallel:::sendCall(worker[[1]], init_worker, list(worker_connect, file.path(root, "init-pid")))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "init-pid"))
  DBI::dbCommit(owner)
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  if (!is.null(result$error)) stop("Concurrent initialization failed: ", result$error)
  initialized <- DBI::dbGetQuery(owner, "SELECT domain, token FROM ask_stats_versions ORDER BY domain")
  history_init <- DBI::dbGetQuery(owner, "SELECT domain, token FROM ask_stats_version_history ORDER BY domain")
  stopifnot(identical(DBI::dbGetQuery(owner, "SELECT value FROM writes ORDER BY value")$value, c("child", "parent")),
            identical(initialized$domain, c("domestic", "international")),
            identical(initialized$token, c(parent_token, result$token)),
            !identical(parent_token, result$token), identical(initialized, history_init),
            identical(result$lock_timeout, "30s"))

  # Once both tables exist, an unrelated holder of the initialization lock cannot block a writer.
  DBI::dbBegin(owner)
  DBI::dbGetQuery(owner, "SELECT pg_advisory_xact_lock(1853056098, 1937143393)")
  other_init <- connect("archive_owner")
  DBI::dbExecute(other_init, "SET search_path TO init_race")
  DBI::dbExecute(other_init, "SET lock_timeout = '1s'")
  DBI::dbWithTransaction(other_init, advance_ask_stats_version(other_init, "international"))
  stopifnot(DBI::dbGetQuery(other_init, "SHOW lock_timeout")[[1L]] == "1s",
            identical(DBI::dbGetQuery(other_init, "SELECT token FROM ask_stats_versions WHERE domain = 'domestic'")$token, parent_token))
  DBI::dbDisconnect(other_init)
  DBI::dbRollback(owner)
  DBI::dbExecute(owner, "SET search_path TO public")
  DBI::dbExecute(owner, "DROP SCHEMA init_race CASCADE")

  # Rollback removes the new tables, releases the lock, and lets the waiter initialize.
  DBI::dbExecute(owner, "CREATE SCHEMA init_rollback")
  DBI::dbExecute(owner, "SET search_path TO init_rollback")
  DBI::dbExecute(owner, "CREATE TABLE writes (value TEXT)")
  DBI::dbBegin(owner)
  DBI::dbExecute(owner, "INSERT INTO writes VALUES ('parent')")
  advance_ask_stats_version(owner, "domestic")
  parallel:::sendCall(worker[[1]], init_worker, list(worker_connect, file.path(root, "rollback-pid"), "init_rollback"))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "rollback-pid"))
  DBI::dbRollback(owner)
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  if (!is.null(result$error)) stop("Initialization after rollback failed: ", result$error)
  stopifnot(identical(DBI::dbGetQuery(owner, "SELECT value FROM writes")$value, "child"),
            identical(DBI::dbGetQuery(owner, "SELECT domain FROM ask_stats_versions")$domain, "international"),
            identical(DBI::dbGetQuery(owner, "SELECT token FROM ask_stats_versions")$token, result$token),
            DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM ask_stats_version_history")$n == 1)
  DBI::dbExecute(owner, "SET search_path TO public")
  DBI::dbExecute(owner, "DROP SCHEMA init_rollback CASCADE")

  # An intentionally held initialization lock must fail within the bound and roll back data.
  DBI::dbExecute(owner, "CREATE SCHEMA init_timeout")
  DBI::dbExecute(owner, "SET search_path TO init_timeout")
  DBI::dbExecute(owner, "CREATE TABLE writes (value TEXT)")
  DBI::dbBegin(owner)
  DBI::dbGetQuery(owner, "SELECT pg_advisory_xact_lock(1853056098, 1937143393)")
  started_at <- proc.time()[["elapsed"]]
  parallel:::sendCall(worker[[1]], init_worker, list(worker_connect, file.path(root, "timeout-pid"), "init_timeout"))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "timeout-pid"))
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  elapsed <- proc.time()[["elapsed"]] - started_at
  stopifnot(!is.null(result$error), identical(result$error,
              "Ask the Stats initialization lock timed out (maximum 5 seconds); roll back and retry."),
            elapsed < 12, DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM writes")$n == 0,
            !DBI::dbExistsTable(owner, "ask_stats_versions"), !DBI::dbExistsTable(owner, "ask_stats_version_history"))
  started_at <- proc.time()[["elapsed"]]
  parallel:::sendCall(worker[[1]], init_worker, list(worker_connect, file.path(root, "short-timeout-pid"), "init_timeout", "1s"))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "short-timeout-pid"))
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  stopifnot(identical(result$error, "Ask the Stats initialization lock timed out (maximum 5 seconds); roll back and retry."),
            proc.time()[["elapsed"]] - started_at < 4,
            DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM writes")$n == 0)
  started_at <- proc.time()[["elapsed"]]
  parallel:::sendCall(worker[[1]], init_worker, list(worker_connect, file.path(root, "statement-timeout-pid"), "init_timeout", "30s", "750ms"))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "statement-timeout-pid"))
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  stopifnot(identical(result$error, "Ask the Stats initialization lock timed out (maximum 5 seconds); roll back and retry."),
            proc.time()[["elapsed"]] - started_at < 4,
            DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM writes")$n == 0)
  DBI::dbRollback(owner)
  DBI::dbWithTransaction(owner, {
    DBI::dbExecute(owner, "INSERT INTO writes VALUES ('retry')")
    advance_ask_stats_version(owner, "domestic")
    stopifnot(DBI::dbGetQuery(owner, "SHOW lock_timeout")[[1L]] == "0")
  })
  stopifnot(identical(DBI::dbGetQuery(owner, "SELECT value FROM writes")$value, "retry"))
  DBI::dbExecute(owner, "SET search_path TO public")
  DBI::dbExecute(owner, "DROP SCHEMA init_timeout CASCADE")

  # Initialization requires a DBI transaction and a fresh READ COMMITTED snapshot.
  DBI::dbExecute(owner, "CREATE SCHEMA init_isolation")
  DBI::dbExecute(owner, "SET search_path TO init_isolation")
  DBI::dbExecute(owner, "CREATE TABLE writes (value TEXT)")
  error <- tryCatch({ advance_ask_stats_version(owner, "domestic"); "" }, error = conditionMessage)
  stopifnot(identical(error, "Ask the Stats initialization requires an active DBI transaction."))
  for (level in c("REPEATABLE READ", "SERIALIZABLE")) {
    DBI::dbBegin(owner)
    DBI::dbExecute(owner, paste("SET TRANSACTION ISOLATION LEVEL", level))
    DBI::dbExecute(owner, "INSERT INTO writes VALUES ('rolled back')")
    error <- tryCatch({ advance_ask_stats_version(owner, "domestic"); "" }, error = conditionMessage)
    stopifnot(grepl("READ COMMITTED", error, fixed = TRUE))
    DBI::dbRollback(owner)
    stopifnot(!DBI::dbExistsTable(owner, "ask_stats_versions"), !DBI::dbExistsTable(owner, "ask_stats_version_history"),
              DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM writes")$n == 0)
  }
  DBI::dbExecute(owner, "SET search_path TO public")
  DBI::dbExecute(owner, "DROP SCHEMA init_isolation CASCADE")

  # Migration from an existing, unversioned archive.
  DBI::dbWithTransaction(owner, {
    advance_ask_stats_version(owner, "domestic")
    advance_ask_stats_version(owner, "international")
  })
  stopifnot(all(grepl("^[0-9a-f]{64}$", versions()$token)))
  DBI::dbExecute(owner, paste("GRANT SELECT ON ask_stats_versions TO", ident(api_name)))
  api <- connect("archive_api")
  on.exit(DBI::dbDisconnect(api), add = TRUE, after = FALSE)
  check_api_grants()
  stopifnot(identical(DBI::dbGetQuery(api, "SELECT domain, token FROM ask_stats_versions ORDER BY domain"), versions()))
  stopifnot(fails(DBI::dbExecute(api, "UPDATE ask_stats_versions SET token = 'bad'")),
            fails(DBI::dbExecute(api, "INSERT INTO ask_stats_versions VALUES ('domestic', 'bad')")),
            fails(DBI::dbExecute(api, "DELETE FROM ask_stats_versions")),
            fails(DBI::dbGetQuery(api, "SELECT * FROM ask_stats_version_history")),
            fails(DBI::dbExecute(api, "INSERT INTO ask_stats_version_history VALUES ('domestic', 'bad')")),
            fails(DBI::dbExecute(api, "UPDATE ask_stats_version_history SET token = 'bad'")),
            fails(DBI::dbExecute(api, "DELETE FROM ask_stats_version_history")))
  stopifnot(fails(advance_ask_stats_version(owner, "other")))

  # Run the real international publication with a minimal replacement writer.
  tables <- setNames(lapply(international_refresh_table_names(), function(x) data.frame()), international_refresh_table_names())
  for (name in names(tables)) {
    DBI::dbExecute(owner, paste("CREATE TABLE", name, "(value TEXT)"))
    DBI::dbExecute(owner, paste("INSERT INTO", name, "VALUES ('old')"))
  }
  write_intl <- function(conn, tables) DBI::dbExecute(conn, "INSERT INTO international_matches VALUES ('new')")
  old_d <- token("domestic"); old_i <- token("international")
  publish_international_refresh(owner, tables, function(conn) NULL, write_intl)
  stopifnot(identical(token("domestic"), old_d), !identical(token("international"), old_i))
  old_i <- token("international")
  stopifnot(fails(publish_international_refresh(owner, tables, function(conn) NULL, function(conn, tables) {
    write_intl(conn, tables); stop("injected failure")
  })))
  stopifnot(identical(token("international"), old_i),
            identical(DBI::dbGetQuery(owner, "SELECT value FROM international_matches")$value, "new"))

  # Extract the fixture transaction directly from the production script, not a copy of its SQL.
  walk <- function(x) {
    if (is.call(x) && identical(x[[1]], quote(DBI::dbWithTransaction)) &&
        grepl("INSERT INTO matches", paste(deparse(x), collapse = " "), fixed = TRUE)) return(list(x))
    if (is.recursive(x)) return(unlist(lapply(as.list(x), walk), recursive = FALSE))
    list()
  }
  found <- walk(parse("scripts/build_database.R"))
  stopifnot(length(found) == 1L)
  DBI::dbExecute(owner, paste("CREATE TABLE matches (match_id INTEGER PRIMARY KEY, season INTEGER, competition_phase TEXT,",
    "competition_id INTEGER, round_number INTEGER, game_number INTEGER, match_type TEXT, match_status TEXT,",
    "venue_id INTEGER, local_start_time TEXT, utc_start_time TEXT, venue_name TEXT, home_squad_id INTEGER,",
    "home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT, home_score INTEGER, away_score INTEGER)"))
  fixture_env <- new.env(parent = environment())
  fixture_env$conn <- owner
  fixture_env$match_id <- 123L; fixture_env$current_season <- 2026L
  fixture_env$competition_phase <- "regular"; fixture_env$round_number <- 1L; fixture_env$game_number <- 1L
  fixture_env$venue_id <- 1L; fixture_env$home_squad_id <- 1L; fixture_env$away_squad_id <- 2L
  fixture_env$home_name <- "Home"; fixture_env$away_name <- "Away"
  fixture_env$m <- list(competitionId = 291L, matchType = "regular", matchStatus = "scheduled",
                        localStartTime = "2026-01-01", utcStartTime = "2026-01-01", venueName = "Old")
  fixture_env$`%||%` <- function(x, y) if (is.null(x)) y else x
  fixture <- function() eval(found[[1]], fixture_env)
  fixture()
  first <- token("domestic")
  stopifnot(!identical(first, old_d), identical(token("international"), old_i))
  DBI::dbExecute(owner, paste("GRANT SELECT ON matches TO", ident(api_name)))
  DBI::dbBegin(api)
  DBI::dbExecute(api, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
  snapshot <- DBI::dbGetQuery(api, "SELECT token FROM ask_stats_versions WHERE domain = 'domestic'")$token
  stopifnot(identical(snapshot, first), DBI::dbGetQuery(api, "SELECT venue_name FROM matches")$venue_name == "Old")
  fixture_env$m$venueName <- "Updated"
  fixture()
  second <- token("domestic")
  stopifnot(!identical(second, first), DBI::dbGetQuery(owner, "SELECT venue_name FROM matches")$venue_name == "Updated",
            identical(DBI::dbGetQuery(api, "SELECT token FROM ask_stats_versions WHERE domain = 'domestic'")$token, first),
            DBI::dbGetQuery(api, "SELECT venue_name FROM matches")$venue_name == "Old")
  DBI::dbCommit(api)
  stopifnot(identical(DBI::dbGetQuery(api, "SELECT token FROM ask_stats_versions WHERE domain = 'domestic'")$token, second),
            DBI::dbGetQuery(api, "SELECT venue_name FROM matches")$venue_name == "Updated")

  # Force a collision with a historical, no-longer-current token through the real writer.
  collision_bytes <- as.raw(strtoi(substring(first, seq(1L, 63L, 2L), seq(2L, 64L, 2L)), 16L))
  random_bytes <- get("rand_bytes", envir = asNamespace("openssl"))
  fixture_env$m$venueName <- "Collision must rollback"
  collision <- tryCatch({
    assignInNamespace("rand_bytes", function(n) collision_bytes, ns = "openssl")
    tryCatch({ fixture(); "unexpected success" }, error = function(e) conditionMessage(e))
  }, finally = assignInNamespace("rand_bytes", random_bytes, ns = "openssl"))
  stopifnot(grepl("duplicate key", collision, fixed = TRUE), identical(token("domestic"), second),
            DBI::dbGetQuery(owner, "SELECT venue_name FROM matches")$venue_name == "Updated")

  # A generation failure must undo the already-executed fixture and international writes.
  DBI::dbExecute(owner, "CREATE FUNCTION reject_version() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'injected'; END $$")
  DBI::dbExecute(owner, "CREATE TRIGGER reject_version BEFORE INSERT ON ask_stats_version_history FOR EACH ROW EXECUTE FUNCTION reject_version()")
  fixture_env$m$venueName <- "Should rollback"
  stopifnot(fails(fixture()), identical(token("domestic"), second),
            DBI::dbGetQuery(owner, "SELECT venue_name FROM matches")$venue_name == "Updated")
  stopifnot(fails(publish_international_refresh(owner, tables, function(conn) NULL, function(conn, tables) {
    DBI::dbExecute(conn, "INSERT INTO international_matches VALUES ('should rollback')")
  })), identical(token("international"), old_i),
  identical(DBI::dbGetQuery(owner, "SELECT value FROM international_matches")$value, "new"))
  DBI::dbExecute(owner, "DROP TRIGGER reject_version ON ask_stats_version_history")

  # Even a deferred constraint failure at COMMIT rolls back the published token and data.
  DBI::dbExecute(owner, "CREATE TABLE parent_guard (id INTEGER PRIMARY KEY)")
  DBI::dbExecute(owner, "CREATE TABLE child_guard (id INTEGER REFERENCES parent_guard(id) DEFERRABLE INITIALLY DEFERRED)")
  stopifnot(fails(publish_international_refresh(owner, tables, function(conn) NULL, function(conn, tables) {
    DBI::dbExecute(conn, "INSERT INTO international_matches VALUES ('should rollback')")
    DBI::dbExecute(conn, "INSERT INTO child_guard VALUES (42)")
  })), identical(token("international"), old_i),
  identical(DBI::dbGetQuery(owner, "SELECT value FROM international_matches")$value, "new"))
  stopifnot(fails(DBI::dbExecute(owner,
    "INSERT INTO ask_stats_version_history (domain, token) VALUES ($1, $2)", params = list("domestic", first))),
    identical(token("domestic"), second))

  # The actual domestic rebuild must roll back overwritten tables on failure.
  DBI::dbExecute(owner, "CREATE TABLE competitions (value TEXT)")
  DBI::dbExecute(owner, "INSERT INTO competitions VALUES ('old')")
  expressions <- parse("scripts/build_database.R")
  definition <- Filter(function(x) is.call(x) && identical(x[[1]], as.name("<-")) &&
                         identical(x[[2]], as.name("write_database")), as.list(expressions))
  stopifnot(length(definition) == 1L)
  build_env <- new.env(parent = environment())
  build_env$open_database_connection <- function() connect("archive_owner")
  eval(definition[[1]], build_env)
  stopifnot(fails(build_env$write_database(list(competitions = data.frame(value = "new"),
                                              matches = data.frame(value = "new")), "test")),
            identical(DBI::dbGetQuery(owner, "SELECT value FROM competitions")$value, "old"),
            DBI::dbGetQuery(owner, "SELECT venue_name FROM matches")$venue_name == "Updated",
            identical(token("domestic"), second))

  # A second fixture transaction is blocked by the first domain row, then publishes after commit.
  DBI::dbBegin(owner)
  advance_ask_stats_version(owner, "domestic")
  pending <- token("domestic")
  other <- connect("archive_owner")
  DBI::dbExecute(other, "SET lock_timeout = '2s'")
  publish_international_refresh(other, tables, function(conn) NULL, write_intl)
  new_i <- DBI::dbGetQuery(other, "SELECT token FROM ask_stats_versions WHERE domain = 'international'")$token
  stopifnot(!identical(new_i, old_i),
            identical(DBI::dbGetQuery(other, "SELECT token FROM ask_stats_versions WHERE domain = 'domestic'")$token, second))
  old_i <- new_i
  DBI::dbDisconnect(other)
  fixture_worker <- function(args, pid_file, expr, values) {
    source("R/ask_stats_versions.R")
    c <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), args))
    on.exit(DBI::dbDisconnect(c), add = TRUE)
    DBI::dbExecute(c, "SET lock_timeout = '30s'")
    env <- list2env(values, parent = globalenv())
    env$conn <- c; env$match_id <- 124L
    writeLines(as.character(DBI::dbGetQuery(c, "SELECT pg_backend_pid() AS pid")$pid), pid_file)
    eval(expr, env)
  }
  environment(fixture_worker) <- globalenv()
  values <- as.list(fixture_env); values$conn <- NULL
  parallel:::sendCall(worker[[1]], fixture_worker, list(worker_connect, file.path(root, "fixture-pid"), found[[1]], values))
  worker_busy <- TRUE
  wait_for_lock(file.path(root, "fixture-pid"))
  DBI::dbCommit(owner)
  result <- parallel:::recvOneResult(worker)$value
  worker_busy <- FALSE
  committed <- token("domestic")
  stopifnot(!inherits(result, "try-error"), !identical(committed, pending), identical(token("international"), old_i),
            DBI::dbGetQuery(owner, "SELECT COUNT(*) AS n FROM matches WHERE match_id = 124")$n == 1)
  DBI::dbBegin(owner)
  advance_ask_stats_version(owner, "domestic")
  DBI::dbRollback(owner)
  stopifnot(identical(token("domestic"), committed))
  history <- DBI::dbGetQuery(owner, "SELECT domain, token FROM ask_stats_version_history")
  stopifnot(!anyDuplicated(history), sum(history$domain == "domestic") == 5L)

  # Run the actual full publication against bundled data when available.
  if (requireNamespace("superNetballR", quietly = TRUE)) {
    extension_admin <- connect_as(db_name, admin_user, admin_password)
    DBI::dbExecute(extension_admin, "CREATE EXTENSION IF NOT EXISTS pg_trgm")
    DBI::dbDisconnect(extension_admin)
    full_env <- new.env(parent = globalenv())
    for (expr in as.list(expressions)) {
      if (is.call(expr) && identical(expr[[1]], as.name("<-")) && identical(expr[[2]], as.name("competitions"))) break
      eval(expr, full_env)
    }
    full_env$open_database_connection <- function() connect("archive_owner")
    Sys.setenv(NETBALL_STATS_API_DB_USERNAME = api_name, NETBALL_STATS_API_DB_PASSWORD = password)
    on.exit(Sys.unsetenv(c("NETBALL_STATS_API_DB_USERNAME", "NETBALL_STATS_API_DB_PASSWORD")), add = TRUE)
    sample <- full_env$prepare_match_tables(full_env$load_sample_entries(),
                                            utils::read.csv("config/competitions.csv"))
    # The bundled sample lacks points fields; provide scores to exercise the complete publication.
    sample$matches$home_score <- 60
    sample$matches$away_score <- 55
    sample$player_period_stats <- sample$player_period_stats[
      !sample$player_period_stats$stat %in% c("offensiveRebounds", "defensiveRebounds"), , drop = FALSE]
    full_env$write_database(sample, "sample")
    check_api_grants()
    full_token <- token("domestic")
    stopifnot(!identical(full_token, committed), identical(token("international"), old_i),
              DBI::dbGetQuery(owner, "SELECT home_score FROM matches")$home_score == 60,
              identical(DBI::dbGetQuery(api, "SELECT domain, token FROM ask_stats_versions ORDER BY domain"), versions()),
              fails(DBI::dbGetQuery(api, "SELECT * FROM ask_stats_version_history")),
              fails(DBI::dbExecute(api, "INSERT INTO ask_stats_version_history VALUES ('domestic', 'bad')")),
              fails(DBI::dbExecute(api, "UPDATE ask_stats_version_history SET token = 'bad'")),
              fails(DBI::dbExecute(api, "DELETE FROM ask_stats_version_history")),
              fails(DBI::dbExecute(api, "INSERT INTO ask_stats_versions VALUES ('domestic', 'bad')")),
              fails(DBI::dbExecute(api, "UPDATE ask_stats_versions SET token = 'bad'")),
              fails(DBI::dbExecute(api, "DELETE FROM ask_stats_versions")))
    DBI::dbExecute(owner, "CREATE TRIGGER reject_version BEFORE INSERT ON ask_stats_version_history FOR EACH ROW EXECUTE FUNCTION reject_version()")
    sample$matches$home_score <- 61
    stopifnot(fails(full_env$write_database(sample, "sample")), identical(token("domestic"), full_token),
              identical(token("international"), old_i),
              DBI::dbGetQuery(owner, "SELECT home_score FROM matches")$home_score == 60)
    DBI::dbExecute(owner, "DROP TRIGGER reject_version ON ask_stats_version_history")

    # Simulate migration after an older build established default SELECT privileges.
    DBI::dbBegin(owner)
    DBI::dbExecute(owner, "ALTER TABLE ask_stats_versions RENAME TO saved_versions")
    DBI::dbExecute(owner, "ALTER TABLE ask_stats_version_history RENAME TO saved_version_history")
    advance_ask_stats_version(owner, "domestic")
    history_access <- function() DBI::dbGetQuery(owner,
      "SELECT has_table_privilege($1, 'public.ask_stats_version_history', 'SELECT') AS allowed",
      params = list(api_name))$allowed
    if (history_access()) message("Existing default privileges grant history SELECT; migration must revoke it.")
    DBI::dbExecute(owner, paste("REVOKE ALL ON ask_stats_versions, ask_stats_version_history FROM PUBLIC,", ident(api_name)))
    DBI::dbExecute(owner, paste("GRANT SELECT ON ask_stats_versions TO", ident(api_name)))
    stopifnot(!history_access(), DBI::dbGetQuery(owner,
      "SELECT has_table_privilege($1, 'public.ask_stats_versions', 'SELECT') AS allowed",
      params = list(api_name))$allowed)
    DBI::dbRollback(owner)
    stopifnot(identical(token("domestic"), full_token),
              fails(DBI::dbGetQuery(api, "SELECT * FROM ask_stats_version_history")))
    message("Full sample publication and grants passed.")
  } else {
    if (identical(Sys.getenv("ASK_STATS_VERSIONS_REQUIRE_FULL"), "1")) stop("Full publication requires superNetballR")
    message("SKIP - sample full publication requires superNetballR.")
  }
  message("Ask the Stats version transaction tests passed.")
}
main()
