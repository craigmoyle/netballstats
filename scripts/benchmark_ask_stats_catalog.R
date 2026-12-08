#!/usr/bin/env Rscript

# Run from the repository root. No database access occurs in self-test mode.
strict_int <- function(value, name, minimum, maximum) {
  if (length(value) != 1L || is.na(value) || !grepl("^[0-9]+$", value)) {
    stop(paste(name, "must be an integer in range"), call. = FALSE)
  }
  number <- suppressWarnings(as.numeric(value))
  if (!is.finite(number) || number < minimum || number > maximum) {
    stop(paste(name, "must be an integer in range"), call. = FALSE)
  }
  as.integer(number)
}

benchmark_config <- function(getenv = Sys.getenv) {
  if (!identical(getenv("ASK_CATALOG_BENCHMARK_OPT_IN", ""), "yes")) {
    stop("Set ASK_CATALOG_BENCHMARK_OPT_IN=yes to authorize database reads", call. = FALSE)
  }
  if (length(grep("^PG[A-Z0-9_]+$", names(Sys.getenv()), value = TRUE))) {
    stop("Unset inherited PostgreSQL environment variables", call. = FALSE)
  }
  url <- getenv("NETBALL_STATS_DATABASE_URL", "")
  if (!nzchar(url) || !identical(url, trimws(url))) {
    stop("Set an explicit NETBALL_STATS_DATABASE_URL", call. = FALSE)
  }
  explain <- getenv("ASK_CATALOG_BENCHMARK_EXPLAIN", "no")
  if (!explain %in% c("yes", "no")) stop("EXPLAIN must be yes or no", call. = FALSE)
  list(url = url,
       iterations = strict_int(getenv("ASK_CATALOG_BENCHMARK_ITERATIONS", "5"), "iterations", 2L, 50L),
       timeout_ms = strict_int(getenv("ASK_CATALOG_BENCHMARK_TIMEOUT_MS", "5000"), "timeout", 100L, 60000L),
       total_seconds = strict_int(getenv("ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS", "120"), "total timeout", 5L, 300L),
       explain = identical(explain, "yes"))
}

validate_url_shape <- function(parsed) {
  query <- parsed$query
  # A numeric IPv4 address avoids DNS, socket and multi-host redirects.
  host <- if (!is.null(parsed$hostname)) parsed$hostname else parsed$host
  if (!identical(host, "127.0.0.1") ||
      !is.null(parsed$fragment) || !is.null(parsed$params) ||
      (length(query) && (!identical(names(query), "sslmode") ||
                         !is.character(query[[1]]) || !nzchar(query[[1]])))) {
    stop("Unsupported database URL options", call. = FALSE)
  }
  invisible(TRUE)
}

summarize_samples <- function(elapsed, sizes) {
  stopifnot(length(elapsed) >= 1L, length(elapsed) == length(sizes),
            all(is.finite(elapsed)), all(elapsed >= 0), all(is.finite(sizes)), all(sizes >= 0))
  c(median_ms = unname(stats::median(elapsed)),
    p95_ms = unname(stats::quantile(elapsed, 0.95, type = 7)),
    size_min_bytes = min(sizes), size_max_bytes = max(sizes))
}

explain_catalog_query <- function(conn, captured, query_fn) {
  query_fn(conn, paste("EXPLAIN (FORMAT TEXT)", captured$query), captured$params)[[1]]
}

self_test <- function() {
  fake <- function(values) function(name, unset = "") if (name %in% names(values)) values[[name]] else unset
  fails <- function(expr) inherits(tryCatch({ force(expr); NULL }, error = identity), "error")
  valid <- c(ASK_CATALOG_BENCHMARK_OPT_IN = "yes", NETBALL_STATS_DATABASE_URL = "postgresql://127.0.0.1/db")
  cfg <- benchmark_config(fake(valid))
  captured <- list(query = "SELECT ?value", params = list(value = "a'b; SELECT 1"))
  fake_query <- function(conn, query, params) {
    stopifnot(identical(query, "EXPLAIN (FORMAT TEXT) SELECT ?value"), identical(params, captured$params))
    list("plan")
  }
  stopifnot(identical(explain_catalog_query(NULL, captured, fake_query), "plan"))
  stopifnot(cfg$iterations == 5L, cfg$timeout_ms == 5000L, !cfg$explain,
            fails(benchmark_config(fake(character()))),
            fails(benchmark_config(fake(c(valid, ASK_CATALOG_BENCHMARK_ITERATIONS = "2.5")))),
            fails(benchmark_config(fake(c(valid, ASK_CATALOG_BENCHMARK_ITERATIONS = "51")))),
            fails(benchmark_config(fake(c(valid, ASK_CATALOG_BENCHMARK_TIMEOUT_MS = "0")))),
            fails(benchmark_config(fake(c(valid, ASK_CATALOG_BENCHMARK_TOTAL_TIMEOUT_SECONDS = "301")))),
            fails(benchmark_config(fake(c(valid, ASK_CATALOG_BENCHMARK_EXPLAIN = "true")))),
            fails(benchmark_config(fake(c(ASK_CATALOG_BENCHMARK_OPT_IN = "yes")))),
            isTRUE(validate_url_shape(list(hostname = "127.0.0.1", query = list(sslmode = "require")))),
            fails(validate_url_shape(list(hostname = "localhost"))),
            fails(validate_url_shape(list(hostname = "127.0.0.1", query = list(sslmode = "")))),
            fails(validate_url_shape(list(hostname = "127.0.0.1", query = list(sslmode = "require", host = "elsewhere")))),
            fails(validate_url_shape(list(hostname = "127.0.0.1", fragment = "extra"))),
            identical(unname(summarize_samples(c(1, 2, 3), c(10, 20, 10))), c(2, 2.9, 10, 20)),
            identical(unname(summarize_samples(1, 2)), c(1, 1, 2, 2)),
            fails(summarize_samples(numeric(), numeric())))
  cat("Self-test passed (no database connection).\n")
}

run_benchmark <- function(config) {
  phase <- "loading API helpers"
  deadline <- proc.time()[["elapsed"]] + config$total_seconds
  tryCatch({
    source("R/database.R", local = TRUE)
    source("api/R/helpers.R", local = TRUE)
    source("R/ask_stats_runtime.R", local = TRUE)

    phase <- "validating connection settings"
    # The API helper otherwise accepts DATABASE_URL and permissive timeout defaults.
    Sys.setenv(NETBALL_STATS_DB_CONNECT_TIMEOUT_SECONDS = "5",
               NETBALL_STATS_DB_STATEMENT_TIMEOUT_MS = as.character(config$timeout_ms))
    validate_url_shape(httr::parse_url(config$url))
    args <- postgres_connection_args()
    if (!identical(args$host, "127.0.0.1") || is.na(args$port) || args$port < 1L || args$port > 65535L ||
        !args$sslmode %in% c("disable", "require", "verify-ca", "verify-full")) {
      stop("Invalid connection settings")
    }

    phase <- "connecting"
    conn <- open_database_connection()
    on.exit({
      if (!tryCatch({ DBI::dbDisconnect(conn); TRUE }, error = function(e) FALSE)) {
        stop("Database cleanup failed", call. = FALSE)
      }
    }, add = TRUE)
    read_only <- function(operation) {
      remaining_ms <- floor((deadline - proc.time()[["elapsed"]]) * 1000)
      if (remaining_ms < 1) stop("Benchmark deadline exceeded")
      DBI::dbExecute(conn, "BEGIN READ ONLY")
      on.exit(DBI::dbExecute(conn, "ROLLBACK"), add = TRUE)
      DBI::dbExecute(conn, sprintf("SET LOCAL statement_timeout = %d", min(config$timeout_ms, remaining_ms)))
      DBI::dbExecute(conn, sprintf("SET LOCAL idle_in_transaction_session_timeout = %d", remaining_ms))
      DBI::dbExecute(conn, "SET LOCAL lock_timeout = 1000")
      DBI::dbExecute(conn, "SET LOCAL search_path = pg_catalog, public")
      if (!identical(DBI::dbGetQuery(conn, "SHOW transaction_read_only")[[1]][[1]], "on")) {
        stop("Read-only transaction not active")
      }
      operation()
    }

    tables <- list(domestic = c("players", "teams", "matches", "player_match_stats", "team_match_stats"),
                   international = c("international_players", "international_teams", "international_matches", "international_player_match_stats"))
    cat(sprintf("Catalogue benchmark: %d calls/domain; statement timeout %d ms; short read-only transactions.\n",
                config$iterations, config$timeout_ms))
    phase <- "counting dataset rows"
    for (table in unlist(tables, use.names = FALSE)) {
      count <- read_only(function() DBI::dbGetQuery(conn, paste("SELECT count(*) AS n FROM public", DBI::dbQuoteIdentifier(conn, table), sep = "."))$n[[1]])
      cat(sprintf("rows %-34s %s\n", table, format(count, scientific = FALSE, trim = TRUE)))
    }

    # Capture the loader's actual SQL and parameters for the cold and warm plans.
    api_query_rows <- query_rows
    captured <- list()
    query_rows <- function(conn, query, params = list()) {
      captured[[length(captured) + 1L]] <<- list(query = query, params = params)
      api_query_rows(conn, query, params)
    }
    for (domain in names(tables)) {
      phase <- paste("loading", domain, "catalogue")
      plans <- list()
      elapsed <- numeric(config$iterations)
      sizes <- numeric(config$iterations)
      for (i in seq_len(config$iterations)) {
        captured <- list()
        sample <- read_only(function() {
          start <- proc.time()[["elapsed"]]
          catalog <- load_ask_stats_catalog(conn, domain)
          c(elapsed = (proc.time()[["elapsed"]] - start) * 1000, size = as.numeric(object.size(catalog)))
        })
        if (config$explain && i <= 2L) {
          if (length(captured) != 1L) stop("Expected one catalogue query per call")
          plans[[if (i == 1L) "cold" else "warm"]] <- captured[[1L]]
        }
        elapsed[[i]] <- sample[["elapsed"]]
        sizes[[i]] <- sample[["size"]]
      }
      summary <- summarize_samples(elapsed[-1L], sizes[-1L])
      cat(sprintf("%s cold first call: %.3f ms; result size %.0f bytes\n", domain, elapsed[[1]], sizes[[1]]))
      cat(sprintf("%s warm subsequent calls (n=%d): median %.3f ms; p95 %.3f ms; result size %.0f–%.0f bytes\n",
                  domain, config$iterations - 1L, summary[["median_ms"]], summary[["p95_ms"]],
                  summary[["size_min_bytes"]], summary[["size_max_bytes"]]))
      if (config$explain) {
        phase <- paste("explaining", domain, "catalogue")
        for (temperature in names(plans)) {
          captured_plan <- plans[[temperature]]
          plan <- read_only(function() explain_catalog_query(conn, captured_plan, api_query_rows))
          cat(sprintf("%s %s EXPLAIN (estimated, not executed):\n", domain, temperature))
          cat(paste0(plan, collapse = "\n"), "\n")
        }
      }
    }
    TRUE
  }, error = function(e) {
    # Database diagnostics can contain credentials, SQL or values; do not print them.
    cat(sprintf("Benchmark failed during %s; no raw database error is reported.\n", phase), file = stderr())
    FALSE
  })
}

main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (identical(args, "--self-test")) return(self_test())
  if (length(args) && !identical(args, "--worker")) stop("Only --self-test is supported", call. = FALSE)
  config <- benchmark_config()
  if (identical(args, "--worker")) {
    if (!suppressWarnings(run_benchmark(config))) quit(status = 1L)
    return(invisible(NULL))
  }
  output <- tempfile("catalog-benchmark-")
  on.exit(unlink(output), add = TRUE)
  status <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
    c("scripts/benchmark_ask_stats_catalog.R", "--worker"), stdout = output, stderr = FALSE,
    timeout = config$total_seconds))
  if (!identical(status, 0L)) {
    cat("Benchmark failed or exceeded its total timeout; no raw database error is reported.\n", file = stderr())
    return(FALSE)
  }
  cat(paste0(readLines(output, warn = FALSE), collapse = "\n"), "\n", sep = "")
  TRUE
}
tryCatch({
  if (identical(main(), FALSE)) quit(status = 1L)
}, error = function(e) {
  cat("Invalid benchmark settings or self-test failure; see documentation.\n", file = stderr())
  quit(status = 1L)
})
