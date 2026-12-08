# Called inside the archive writer's existing transaction; never commits independently.
advance_ask_stats_version <- function(conn, domain) {
  if (length(domain) != 1L || is.na(domain) || !domain %in% c("domestic", "international")) {
    stop("Invalid Ask the Stats archive domain.", call. = FALSE)
  }

  if (inherits(conn, "PqConnection") &&
      (!DBI::dbExistsTable(conn, "ask_stats_version_history") || !DBI::dbExistsTable(conn, "ask_stats_versions"))) {
    # A savepoint verifies that DBI owns an active transaction; the lock must outlive this function.
    tryCatch(DBI::dbBegin(conn, name = "ask_stats_init_check"), error = function(e) {
      if (grepl("Savepoints require an active transaction", conditionMessage(e), fixed = TRUE)) {
        stop("Ask the Stats initialization requires an active DBI transaction.", call. = FALSE)
      }
      stop(e)
    })
    DBI::dbCommit(conn, name = "ask_stats_init_check")
    if (DBI::dbGetQuery(conn, "SHOW transaction_isolation")[[1L]][[1L]] != "read committed") {
      stop("Ask the Stats initialization requires READ COMMITTED isolation.", call. = FALSE)
    }

    timeout <- DBI::dbGetQuery(conn, paste(
      "SELECT current_setting('lock_timeout') AS value, setting::integer AS ms",
      "FROM pg_settings WHERE name = 'lock_timeout'"
    ))
    if (timeout$ms == 0L || timeout$ms > 5000L) {
      DBI::dbExecute(conn, "SET LOCAL lock_timeout = '5s'")
    }
    tryCatch(DBI::dbGetQuery(conn, "SELECT pg_advisory_xact_lock(1853056098, 1937143393)"), error = function(e) {
      if (grepl("(lock|statement) timeout", conditionMessage(e))) {
        stop("Ask the Stats initialization lock timed out (maximum 5 seconds); roll back and retry.", call. = FALSE)
      }
      stop(e)
    })
    DBI::dbGetQuery(conn, "SELECT set_config('lock_timeout', $1, true)", params = list(timeout$value))
  }

  if (!DBI::dbExistsTable(conn, "ask_stats_version_history")) {
    DBI::dbExecute(conn, paste(
      "CREATE TABLE IF NOT EXISTS ask_stats_version_history (",
      "domain TEXT NOT NULL CHECK (domain IN ('domestic', 'international')),",
      "token TEXT NOT NULL, PRIMARY KEY (domain, token))"
    ))
  }
  if (!DBI::dbExistsTable(conn, "ask_stats_versions")) {
    DBI::dbExecute(conn, paste(
      "CREATE TABLE IF NOT EXISTS ask_stats_versions (",
      "domain TEXT PRIMARY KEY CHECK (domain IN ('domestic', 'international')),",
      "token TEXT NOT NULL, FOREIGN KEY (domain, token)",
      "REFERENCES ask_stats_version_history (domain, token))"
    ))
  }

  token <- paste(sprintf("%02x", as.integer(openssl::rand_bytes(32L))), collapse = "")
  DBI::dbExecute(conn, "INSERT INTO ask_stats_version_history (domain, token) VALUES ($1, $2)",
                 params = list(domain, token))
  DBI::dbExecute(conn, paste(
    "INSERT INTO ask_stats_versions (domain, token) VALUES ($1, $2)",
    "ON CONFLICT (domain) DO UPDATE SET token = excluded.token"
  ), params = list(domain, token))
  invisible(token)
}
