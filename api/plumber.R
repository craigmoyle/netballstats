suppressPackageStartupMessages({
  library(plumber)
  library(DBI)
})

resolve_repo_root <- function() {
  configured_root <- Sys.getenv("NETBALL_STATS_REPO_ROOT", "")
  candidates <- unique(Filter(
    nzchar,
    c(
      configured_root,
      getwd(),
      dirname(getwd())
    )
  ))

  for (candidate in candidates) {
    candidate <- normalizePath(candidate, mustWork = FALSE)

    if (file.exists(file.path(candidate, "api", "R", "helpers.R"))) {
      return(candidate)
    }

    if (
      basename(candidate) == "api" &&
      file.exists(file.path(candidate, "R", "helpers.R"))
    ) {
      return(dirname(candidate))
    }
  }

  stop(
    "Could not locate the repository root. Set NETBALL_STATS_REPO_ROOT explicitly.",
    call. = FALSE
  )
}

repo_root_path <- resolve_repo_root()
options(netballstats.repo_root = repo_root_path)
source(file.path(repo_root_path, "R", "database.R"), local = TRUE)
source(file.path(repo_root_path, "R", "player_reference.R"), local = TRUE)
source(file.path(repo_root_path, "api", "R", "helpers.R"), local = TRUE)
source(file.path(repo_root_path, "api", "R", "telemetry_sink.R"), local = TRUE)
source(file.path(repo_root_path, "R", "international_scope.R"), local = TRUE)
source(file.path(repo_root_path, "api", "R", "international_helpers.R"), local = TRUE)
source(file.path(repo_root_path, "api", "R", "parse_question.R"), local = TRUE)
source(file.path(repo_root_path, "R", "query_contract.R"), local = TRUE)
source(file.path(repo_root_path, "R", "ask_stats_interpreter.R"), local = TRUE)
source(file.path(repo_root_path, "R", "ask_stats_runtime.R"), local = TRUE)
source(file.path(repo_root_path, "R", "ask_stats_builder.R"), local = TRUE)
source(file.path(repo_root_path, "R", "ask_stats_rankings.R"), local = TRUE)
source(file.path(repo_root_path, "R", "ask_stats_international_seasonal.R"), local = TRUE)

# Shared in-process cache for /meta responses (30-minute TTL).
.meta_cache <- new.env(parent = emptyenv())
.international_meta_cache <- new.env(parent = emptyenv())

set_public_cache_headers <- function(res, max_age = 300L) {
  set_response_header(res, "Cache-Control", paste0("public, max-age=", as.integer(max_age)))
}

# Middleware: Per-client rate limiter using sliding window
# Tracks requests per client IP (extracted from X-Forwarded-For) over a time window
# Uses leftmost IP in X-Forwarded-For to prevent spoofing via appended IPs
# Periodically prunes stale entries to prevent unbounded memory growth
# Returns 429 Too Many Requests if limit exceeded; sets X-RateLimit-* headers
# Configuration: NETBALL_STATS_RATE_LIMIT_WINDOW_SECONDS (default 60), NETBALL_STATS_RATE_LIMIT_MAX_REQUESTS (default 60)
request_limiter <- local({
  entries <- new.env(parent = emptyenv())
  # Cache rate-limit config at build time — Sys.getenv is called once, not
  # on every request, since these values don't change while the process is live.
  window_seconds <- parse_positive_env_int("NETBALL_STATS_RATE_LIMIT_WINDOW_SECONDS", 60L)
  max_requests   <- parse_positive_env_int("NETBALL_STATS_RATE_LIMIT_MAX_REQUESTS", 60L)
  prune_interval <- 600L   # prune stale entries every 10 minutes
  last_prune     <- as.numeric(Sys.time())

  function(req, res) {
    client_key <- resolve_rate_limit_client_key(req)
    now <- as.numeric(Sys.time())

    current <- if (exists(client_key, envir = entries, inherits = FALSE)) {
      get(client_key, envir = entries, inherits = FALSE)
    } else {
      list(start = now, count = 0L)
    }

    if ((now - current$start) > window_seconds) {
      current <- list(start = now, count = 0L)
    }

    current$count <- current$count + 1L
    assign(client_key, current, envir = entries)

    # Periodically prune stale entries so the env doesn't grow indefinitely.
    if ((now - last_prune) > prune_interval) {
      stale <- Filter(
        function(k) (now - get(k, envir = entries)$start) > window_seconds,
        ls(envir = entries)
      )
      if (length(stale)) rm(list = stale, envir = entries)
      last_prune <<- now
    }

    res$setHeader("X-RateLimit-Limit", as.character(max_requests))
    res$setHeader(
      "X-RateLimit-Remaining",
      as.character(max(0L, max_requests - current$count))
    )

    if (current$count > max_requests) {
      res$status <- 429
      res$setHeader("Retry-After", as.character(max(1L, ceiling(window_seconds - (now - current$start)))))
      return(list(error = "Rate limit exceeded. Try again shortly."))
    }

    plumber::forward()
  }
})

# Stricter per-IP limiter for public feedback submissions.
enforce_feedback_rate_limit <- local({
  entries <- new.env(parent = emptyenv())
  window_seconds <- 3600L
  max_requests <- 3L
  prune_interval <- 600L
  last_prune <- as.numeric(Sys.time())

  function(req, res) {
    client_key <- resolve_rate_limit_client_key(req)
    now <- as.numeric(Sys.time())

    current <- if (exists(client_key, envir = entries, inherits = FALSE)) {
      get(client_key, envir = entries, inherits = FALSE)
    } else {
      list(start = now, count = 0L)
    }

    if ((now - current$start) > window_seconds) {
      current <- list(start = now, count = 0L)
    }

    current$count <- current$count + 1L
    assign(client_key, current, envir = entries)

    if ((now - last_prune) > prune_interval) {
      stale <- Filter(
        function(k) (now - get(k, envir = entries)$start) > window_seconds,
        ls(envir = entries)
      )
      if (length(stale)) rm(list = stale, envir = entries)
      last_prune <<- now
    }

    if (current$count > max_requests) {
      res$status <- 429
      return(FALSE)
    }

    TRUE
  }
})

request_telemetry_enabled <- function() {
  identical(tolower(Sys.getenv("NETBALL_STATS_REQUEST_TELEMETRY", "true")), "true")
}

request_slow_threshold_ms <- function() {
  parse_positive_env_int("NETBALL_STATS_REQUEST_SLOW_MS", 1500L)
}

request_path_for_logs <- function(req) {
  raw_path <- req$PATH_INFO %||% req$REQUEST_URI %||% "/"
  sub("\\?.*$", "", raw_path)
}

browser_telemetry_enabled <- function() {
  !identical(telemetry_sink_mode(), "none")
}

meta_json_scalar <- function(value, default = NULL) {
  if (is.null(value) || length(value) == 0L) {
    return(if (is.null(default)) NULL else jsonlite::unbox(default))
  }

  scalar <- value[[1]]
  if (is.null(scalar) || length(scalar) == 0L || (length(scalar) == 1L && is.na(scalar))) {
    return(if (is.null(default)) NULL else jsonlite::unbox(default))
  }

  jsonlite::unbox(unname(scalar))
}

allowed_browser_page_types <- c(
  "archive-home",
  "ask-stats",
  "compare",
  "player-directory",
  "player-profile",
  "round-recap",
  "scoreflow-archive",
  "league-composition",
  "round-preview",
  "home-court-advantage",
  "nwar",
  "changelog",
  "international",
  "international-query",
  "international-compare",
  "international-players",
  "international-player-:id",
  "ideas"
)

allowed_browser_event_names <- c(
  "archive_filters_applied",
  "archive_filters_reset",
  "ask_stats_submitted",
  "ask_stats_completed",
  "ask_stats_cleared",
  "compare_submitted",
  "compare_completed",
  "compare_reset",
  "player_profile_loaded",
  "player_directory_loaded",
  "home_edge_loaded",
  "nwar_loaded",
  "scoreflow_loaded",
  "ask_stats_template_selected",
  "international_compare_completed",
  "international_compare_error",
  "international_compare_viewed",
  "international_player_profile_loaded",
  "international_players_viewed",
  "international_query_submitted",
  "international_query_error",
  "international_query_viewed",
  "international_home_viewed",
  "feedback_submitted"
)

allowed_browser_traffic_classes <- c("public", "internal", "testing")

# Safely trim and normalize telemetry string values
# Collapses whitespace, trims leading/trailing space, enforces max length
# Prevents high-cardinality telemetry (e.g., free-text URLs, user IDs) from bloating logs
# @param value Value to trim (coerced to character; NULL → "")
# @param max_length Maximum allowed length (default: 120 chars)
# @return Trimmed, normalized string (or empty string if input was NULL/NA)
telemetry_trim_string <- function(value, max_length = 120L) {
  trimmed <- gsub("\\s+", " ", trimws(as.character(value %||% "")))
  substr(trimmed, 1L, max_length)
}

telemetry_normalise_traffic_class <- function(value) {
  normalised <- tolower(telemetry_trim_string(value %||% "", 20L))
  if (!nzchar(normalised) || !(normalised %in% allowed_browser_traffic_classes)) {
    return("")
  }

  normalised
}

telemetry_default_traffic_class <- function(req = NULL) {
  host <- tolower(trimws(as.character(req$HTTP_HOST %||% "")[[1]]))
  host <- sub(":\\d+$", "", host)
  testing_hosts <- tolower(trimws(strsplit(Sys.getenv("NETBALL_STATS_TESTING_HOSTS", ""), ",", fixed = TRUE)[[1]]))
  testing_hosts <- testing_hosts[nzchar(testing_hosts)]
  if (host %in% testing_hosts) return("testing")
  telemetry_normalise_traffic_class(Sys.getenv("NETBALL_STATS_DEFAULT_TRAFFIC_CLASS", ""))
}

telemetry_normalise_site_mode <- function(value) {
  normalised <- tolower(telemetry_trim_string(value %||% "", 20L))
  if (normalised %in% c("domestic", "international")) {
    return(normalised)
  }

  ""
}

telemetry_normalise_visit_hour_local <- function(value) {
  normalised <- tolower(telemetry_trim_string(value %||% "", 20L))
  if (normalised %in% c("morning", "afternoon", "evening", "night", "unknown")) {
    return(normalised)
  }

  ""
}

# Sanitize custom telemetry properties before storing them
# Validates property names (alphanumeric + underscore only), trims values
# Filters out NULL, NA, empty values to prevent sparse log rows
# @param properties List of custom properties (key → value)
# @return Filtered, sanitized list of properties safe for telemetry
telemetry_sanitise_properties <- function(properties) {
  if (is.null(properties) || !is.list(properties)) {
    return(list())
  }

  output <- list()
  property_names <- head(names(properties) %||% character(), TELEMETRY_MAX_PROPERTIES * 4L)
  if (!length(property_names)) {
    return(output)
  }

  for (property_name in property_names) {
    if (length(output) >= TELEMETRY_MAX_PROPERTIES) {
      break
    }
    if (!grepl("^[a-z0-9_]+$", property_name)) {
      next
    }

    if (property_name %in% TELEMETRY_BLOCKED_PROPERTY_NAMES) {
      next
    }

    value <- properties[[property_name]]
    if (is.null(value) || length(value) == 0L) {
      next
    }

    scalar <- value[[1]]
    if (!is.atomic(scalar) || length(scalar) != 1L || is.na(scalar)) {
      next
    }

    output[[property_name]] <- telemetry_trim_string(scalar)
  }

  output
}

# Sanitize browser telemetry context (session/user metadata, device info)
# Extracts and trims well-known context fields with field-specific max lengths
# Only includes non-empty fields to minimize log cardinality
# Validates field names and normalizes whitespace
# @param context List of context metadata from browser (session_id, user_id, viewport_bucket, etc.)
# @return Filtered, trimmed list of context fields safe for storage
telemetry_sanitise_context <- function(context) {
  if (is.null(context) || !is.list(context)) {
    return(list())
  }

  output <- list()

  session_id <- telemetry_trim_string(context$session_id %||% "", 80L)
  user_id <- telemetry_trim_string(context$user_id %||% "", 80L)
  operation_id <- telemetry_trim_string(context$operation_id %||% "", 80L)
  viewport_bucket <- telemetry_trim_string(context$viewport_bucket %||% "", 20L)
  browser_language <- telemetry_trim_string(context$browser_language %||% "", 20L)
  referrer_host <- telemetry_trim_string(context$referrer_host %||% "", 80L)
  timezone <- telemetry_trim_string(context$timezone %||% "", 60L)
  device_type <- telemetry_trim_string(context$device_type %||% "", 20L)
  device_os <- telemetry_trim_string(context$device_os %||% "", 40L)
  device_os_version <- telemetry_trim_string(context$device_os_version %||% "", 80L)
  traffic_class <- telemetry_normalise_traffic_class(context$traffic_class %||% "")
  site_mode <- telemetry_normalise_site_mode(context$site_mode %||% "")
  visit_hour_local <- telemetry_normalise_visit_hour_local(context$visit_hour_local %||% "")

  if (nzchar(session_id)) {
    output$session_id <- session_id
  }
  if (nzchar(user_id)) {
    output$user_id <- user_id
  }
  if (nzchar(operation_id)) {
    output$operation_id <- operation_id
  }
  if (nzchar(viewport_bucket)) {
    output$viewport_bucket <- viewport_bucket
  }
  if (nzchar(browser_language)) {
    output$browser_language <- browser_language
  }
  if (nzchar(referrer_host)) {
    output$referrer_host <- referrer_host
  }
  if (nzchar(timezone)) {
    output$timezone <- timezone
  }
  if (nzchar(device_type)) {
    output$device_type <- device_type
  }
  if (nzchar(device_os)) {
    output$device_os <- device_os
  }
  if (nzchar(device_os_version)) {
    output$device_os_version <- device_os_version
  }
  if (nzchar(traffic_class)) {
    output$traffic_class <- traffic_class
  }
  if (nzchar(site_mode)) {
    output$site_mode <- site_mode
  }
  if (nzchar(visit_hour_local)) {
    output$visit_hour_local <- visit_hour_local
  }

  output
}

parse_browser_telemetry_request <- function(req) {
  raw_body <- req$postBody %||% ""
  if (!nzchar(raw_body)) {
    stop("Telemetry body is required.", call. = FALSE)
  }
  if (nchar(raw_body, type = "bytes") > TELEMETRY_MAX_BODY_BYTES) {
    stop("Telemetry body must be 8 KB or smaller.", call. = FALSE)
  }

  parsed <- jsonlite::fromJSON(raw_body, simplifyVector = FALSE)
  if (!is.list(parsed)) {
    stop("Telemetry body must be a JSON object.", call. = FALSE)
  }

  kind <- parsed$kind %||% ""
  if (!kind %in% c("pageView", "event")) {
    stop("Telemetry kind must be pageView or event.", call. = FALSE)
  }

  payload <- parsed$payload
  if (!is.list(payload)) {
    stop("Telemetry payload is required.", call. = FALSE)
  }

  payload$name <- telemetry_trim_string(payload$name, 80L)
  if (!nzchar(payload$name)) {
    stop("Telemetry name is required.", call. = FALSE)
  }

  if (identical(kind, "pageView") && !payload$name %in% allowed_browser_page_types) {
    stop("Telemetry page type is not allowed.", call. = FALSE)
  }

  if (identical(kind, "event") && !payload$name %in% allowed_browser_event_names) {
    stop("Telemetry event name is not allowed.", call. = FALSE)
  }

  # Mirror the browser's sanitising: no query string or fragment, no player ids.
  payload$uri <- telemetry_trim_string(sub("[?#].*$", "", telemetry_trim_string(payload$uri, 400L)), 200L)
  payload$uri <- sub("/player/[0-9]+(?=/|$)", "/player/:id", payload$uri, perl = TRUE)
  payload$properties <- telemetry_sanitise_properties(payload$properties)
  payload$context <- telemetry_sanitise_context(payload$context)
  default_traffic_class <- telemetry_default_traffic_class(req)
  if (nzchar(default_traffic_class)) {
    payload$context$traffic_class <- default_traffic_class
  }

  list(kind = kind, payload = payload)
}

# Browsers always send Origin on cross-site POSTs. Reject those from unknown sites
# (a text/plain POST needs no CORS preflight); same-origin and non-browser clients pass.
cross_site_post_rejected <- function(req) {
  origin <- trimws(as.character(req$HTTP_ORIGIN %||% "")[[1]])
  if (!nzchar(origin) || origin %in% allowed_origins()) return(FALSE)
  host <- tolower(trimws(as.character(req$HTTP_HOST %||% "")[[1]]))
  !(nzchar(host) && tolower(sub("^https?://", "", origin)) == host)
}

request_telemetry_ignored <- function(path) {
  path %in% c("/live", "/ready", "/health", "/api/live", "/api/ready", "/api/health", "/telemetry", "/api/telemetry")
}

response_status_code <- function(res, default = 200L) {
  status <- suppressWarnings(as.integer(res$status %||% default))
  if (is.na(status)) {
    return(default)
  }
  status
}

request_log_level <- function(status, duration_ms) {
  if (!is.na(status) && status >= 500L) {
    return("ERROR")
  }
  if (!is.na(status) && status >= 400L) {
    return("WARN")
  }
  if (!is.na(duration_ms) && duration_ms >= request_slow_threshold_ms()) {
    return("WARN")
  }
  "INFO"
}

request_log_event <- function(status, duration_ms) {
  if (!is.na(status) && status >= 500L) {
    return("request_failed")
  }
  if (!is.na(status) && status >= 400L) {
    return("request_rejected")
  }
  if (!is.na(duration_ms) && duration_ms >= request_slow_threshold_ms()) {
    return("request_slow")
  }
  "request_complete"
}

#* @apiTitle Netball Stats API
#* @apiDescription Super Netball statistics API with read-only archive endpoints and narrow telemetry/feedback writes to PostgreSQL.

#* @filter security_headers
function(req, res) {
  origin <- req$HTTP_ORIGIN %||% ""
  allowed <- allowed_origins()

  if (nzchar(origin) && origin %in% allowed) {
    res$setHeader("Access-Control-Allow-Origin", origin)
    res$setHeader("Vary", "Origin")
  }

  res$setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
  res$setHeader("Access-Control-Allow-Headers", "Content-Type")
  res$setHeader("Cache-Control", "no-store")
  res$setHeader("X-Content-Type-Options", "nosniff")
  res$setHeader("X-Frame-Options", "DENY")
  res$setHeader("Referrer-Policy", "strict-origin-when-cross-origin")
  res$setHeader("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
  if (identical(tolower(Sys.getenv("NETBALL_STATS_ENABLE_HSTS", "true")), "true")) {
    res$setHeader("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
  }

  if (identical(req$REQUEST_METHOD, "OPTIONS")) {
    res$status <- 204
    return(list())
  }

  plumber::forward()
}

#* @filter request_telemetry
function(req, res) {
  path <- request_path_for_logs(req)
  if (
    !request_telemetry_enabled() ||
    identical(req$REQUEST_METHOD, "OPTIONS") ||
    request_telemetry_ignored(path)
  ) {
    return(plumber::forward())
  }

  start_time <- Sys.time()
  result <- tryCatch(
    plumber::forward(),
    error = function(error) {
      duration_ms <- round(as.numeric(difftime(Sys.time(), start_time, units = "secs")) * 1000)
      api_log(
        "ERROR",
        "request_failed",
        method = req$REQUEST_METHOD %||% "GET",
        path = path,
        status = 500L,
        duration_ms = duration_ms,
        error_class = class(error)[[1]] %||% "unknown"
      )
      stop(error)
    }
  )

  duration_ms <- round(as.numeric(difftime(Sys.time(), start_time, units = "secs")) * 1000)
  status <- response_status_code(res)
  api_log(
    request_log_level(status, duration_ms),
    request_log_event(status, duration_ms),
    method = req$REQUEST_METHOD %||% "GET",
    path = path,
    status = status,
    duration_ms = duration_ms
  )

  result
}

#* @filter rate_limit
function(req, res) {
  request_limiter(req, res)
}

#* @filter international_scope
function(req, res) {
  path <- request_path_for_logs(req)
  if (!grepl("^(/api)?/international/", path)) return(plumber::forward())
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) return(database_unavailable(res, conn))
  if (!international_scope_ready(conn)) {
    api_log("WARN", "db_international_scope_unavailable")
    return(json_error(res, 503, "The international archive scope is unavailable."))
  }
  plumber::forward()
}

database_health_check <- function(include_metadata = FALSE) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    api_log("ERROR", "db_health_connection_failed", error_class = class(conn)[[1]] %||% "unknown")
    return(list(ok = FALSE, error = "The statistics database is currently unavailable."))
  }

  query_check <- tryCatch(
    query_rows(conn, "SELECT 1 AS ok"),
    error = function(error) error
  )
  if (inherits(query_check, "error")) {
    api_log("ERROR", "db_health_query_failed", error_class = class(query_check)[[1]] %||% "unknown")
    return(list(ok = FALSE, error = "The statistics database is currently unavailable."))
  }

  if (!include_metadata) {
    return(list(ok = TRUE, metadata = NULL))
  }

  if (!DBI::dbExistsTable(conn, "metadata")) {
    api_log("WARN", "db_metadata_missing")
    return(list(
      ok = FALSE,
      error = "Database metadata table not found. Seed the database first."
    ))
  }

  required_tables <- c(
    "matches", "teams", "players", "player_aliases", "player_period_stats", "team_period_stats",
    "player_match_stats", "player_match_participation", "player_match_positions", "team_match_stats",
    "ask_stats_versions"
  )
  missing_tables <- required_tables[!vapply(required_tables, function(table) DBI::dbExistsTable(conn, table), logical(1))]
  if (length(missing_tables)) {
    api_log("WARN", "db_schema_incomplete", error_message = paste(missing_tables, collapse = ","))
    return(list(ok = FALSE, error = "The statistics database schema is incomplete. Rebuild the archive first."))
  }
  if (DBI::dbExistsTable(conn, "international_matches")) {
    required_international_fields <- c("application_source", "home_squad_id", "home_squad_name", "away_squad_id", "away_squad_name", "player_stats_source", "stats_source")
    required_participation_fields <- c("player_id", "match_id", "squad_id", "season", "minutes_played", "quarters_played")
    if (!all(required_international_fields %in% DBI::dbListFields(conn, "international_matches")) ||
        !DBI::dbExistsTable(conn, "international_player_match_participation") ||
        !all(required_participation_fields %in% DBI::dbListFields(conn, "international_player_match_participation")) ||
        !international_scope_ready(conn)) {
      api_log("WARN", "db_international_scope_unavailable")
      return(list(ok = FALSE, error = "The international archive scope is unavailable."))
    }
  }
  versions <- tryCatch(query_rows(conn, "SELECT domain, token FROM ask_stats_versions"), error = function(error) error)
  if (inherits(versions, "error") || nrow(versions) != 2L ||
      !setequal(as.character(versions$domain), c("domestic", "international")) ||
      !all(vapply(as.character(versions$token), ask_stats_valid_version, logical(1)))) {
    api_log("WARN", "db_ask_versions_unavailable")
    return(list(ok = FALSE, error = "The statistics database is missing valid Ask the Stats generations."))
  }
  points_rows <- tryCatch(
    query_rows(conn, "SELECT 1 AS ok FROM player_match_stats WHERE stat = 'points' LIMIT 1"),
    error = function(error) error
  )
  if (inherits(points_rows, "error") || !nrow(points_rows)) {
    api_log("WARN", "db_points_missing")
    return(list(ok = FALSE, error = "The statistics database is missing materialized player points."))
  }

  metadata <- tryCatch(
    query_rows(
      conn,
      "SELECT key, value FROM metadata WHERE key IN ('refreshed_at', 'build_mode')"
    ),
    error = function(error) error
  )
  if (inherits(metadata, "error")) {
    api_log("ERROR", "db_health_metadata_failed", error_class = class(metadata)[[1]] %||% "unknown")
    return(list(ok = FALSE, error = "The statistics database is currently unavailable."))
  }

  list(ok = TRUE, metadata = metadata)
}

# /health and /ready are public and probed often; reuse a passing result for 10s.
.health_cache <- new.env(parent = emptyenv())
cached_health_check <- function() {
  cached <- .health_cache$result
  if (!is.null(cached) && as.numeric(difftime(Sys.time(), .health_cache$ts, units = "secs")) < 10) {
    return(cached)
  }
  result <- database_health_check(include_metadata = TRUE)
  if (isTRUE(result$ok)) {
    .health_cache$result <- result
    .health_cache$ts <- Sys.time()
  } else {
    .health_cache$result <- NULL
  }
  result
}

handle_request_error <- function(error, res, timeout_message = "The query took too long. Try narrowing to a specific season or player.") {
  msg <- conditionMessage(error)
  timeout <- grepl("statement timeout|canceling statement|query_canceled", msg, ignore.case = TRUE)
  # Connection-level database failures (no SQLSTATE, or class 08/53/57P/58/XX) are ours, not the client's.
  state <- sub("^RPostgres_error_", "", grep("^RPostgres_error_", class(error), value = TRUE)[1L])
  db_down <- inherits(error, "RPostgres_error") && !timeout &&
    (is.na(state) || grepl("^(08|53|57P|58|XX)", state))
  api_log(
    if (db_down) "ERROR" else if (timeout || is.null(conditionCall(error))) "WARN" else "ERROR",
    if (db_down) "request_db_failed" else if (timeout) "request_timeout" else "request_rejected",
    error_class = class(error)[[1]] %||% "unknown",
    error_message = substr(msg, 1L, 200L)
  )
  if (db_down) {
    if (is.na(state)) reset_db_conn()
    json_error(res, 503, "The statistics API is currently unavailable. Please try again shortly.")
  } else if (timeout) {
    json_error(res, 503, timeout_message)
  } else {
    json_error(res, 400, "Invalid request parameters.")
  }
}

api_log <- function(level, event, ...) {
  details <- list(...)
  detail_parts <- unlist(lapply(names(details), function(name) {
    value <- details[[name]]
    if (is.null(value) || length(value) == 0 || all(is.na(value))) {
      return(NULL)
    }
    scalar <- gsub("[[:space:]]+", " ", as.character(value[[1]]))
    paste0(name, "=", scalar)
  }))
  message("[API] ", paste(c(paste0("level=", level), paste0("event=", event), detail_parts), collapse = " "))
}

database_unavailable <- function(res, error) {
  api_log("ERROR", "db_connection_failed", error_class = class(error)[[1]] %||% "unknown")
  json_error(res, 503, "The statistics API is currently unavailable. Please try again shortly.")
}

build_supported_query_response <- function(conn, intent) {
  all_rows <- fetch_query_result_rows(conn, intent)
  total_matches <- attr(all_rows, "total_matches")
  if (is.null(total_matches)) {
    total_matches <- nrow(all_rows)
  }
  row_limit <- if (identical(intent$intent_type, "count")) {
    min(intent$limit, 12L)
  } else if (identical(intent$intent_type, "list")) {
    intent$limit
  } else {
    1L
  }
  rows <- if (nrow(all_rows)) {
    all_rows[seq_len(min(nrow(all_rows), row_limit)), , drop = FALSE]
  } else {
    all_rows
  }

  list(
    status = jsonlite::unbox("supported"),
    question = jsonlite::unbox(intent$question),
    answer = jsonlite::unbox(build_query_answer(intent, rows, total_matches)),
    parsed = record_to_scalars(list(
      intent_type = intent$intent_type,
      subject_type = intent$subject_type,
      player_name = intent$player_name,
      team_name = intent$team_name,
      stat = intent$stat,
      stat_label = intent$stat_label,
      comparison = intent$comparison,
      comparison_label = intent$comparison_label,
      threshold = intent$threshold,
      opponent_name = intent$opponent_name,
      seasons = intent$seasons,
      season = intent$season,
      limit = intent$limit
    )),
    summary = record_to_scalars(list(
      question_type = intent$intent_type,
      match_count = total_matches,
      row_count = nrow(rows),
      stat_label = intent$stat_label
    )),
    rows = rows_to_records(rows)
  )
}

scoreflow_table_unavailable <- function(res) {
  api_log("WARN", "scoreflow_table_missing",
          error_message = "match_scoreflow_summary not found; database may need rebuilding.")
  json_error(res, 503, "Scoreflow analytics are not yet available. The database requires a current build.")
}

build_meta_payload <- function(conn) {
  metadata <- query_rows(conn, "SELECT key, value FROM metadata")
  metadata_map <- setNames(metadata$value, metadata$key)
  season_rows <- query_rows(conn, paste(
    "SELECT season, MAX(CASE WHEN home_score IS NOT NULL AND away_score IS NOT NULL",
    "AND (to_jsonb(m)->>'match_status' = 'complete' OR NOT", ask_stats_domestic_status_available, ") THEN 1 ELSE 0 END) AS completed,",
    "(SELECT COALESCE(json_agg(DISTINCT stat ORDER BY stat), '[]'::json)::text FROM player_match_stats WHERE match_value IS NOT NULL AND stat IS NOT NULL) AS observed_player_stats",
    "FROM matches m GROUP BY season ORDER BY season DESC"
  ))
  seasons <- season_rows$season
  completed_seasons <- seasons[season_rows$completed == 1L]
  observed_player_stats <- if (nrow(season_rows)) jsonlite::fromJSON(season_rows$observed_player_stats[[1]]) else character()
  observed_player_stats <- observed_player_stats[!query_contract_is_percentage_stat(observed_player_stats)]
  team_stats <- metadata_stat_catalog(metadata_map, "team_stats_json", DEFAULT_TEAM_STATS)
  team_stats <- team_stats[!query_contract_is_percentage_stat(team_stats)]
  player_stats <- metadata_stat_catalog(metadata_map, "player_stats_json", DEFAULT_PLAYER_STATS)
  player_stats <- player_stats[!query_contract_is_percentage_stat(player_stats)]
  teams <- query_rows(
    conn,
    "SELECT squad_id, squad_name, squad_code, squad_colour FROM teams ORDER BY squad_name"
  )

  list(
    default_season = if (length(seasons)) seasons[[1]] else NA_integer_,
    seasons = seasons,
    completed_seasons = completed_seasons,
    builder_player_stats = observed_player_stats,
    teams = teams,
    team_stats = team_stats,
    player_stats = player_stats,
    build_mode = meta_json_scalar(metadata_map[["build_mode"]], default = "production"),
    refreshed_at = meta_json_scalar(metadata_map[["refreshed_at"]]),
    telemetry = list(
      provider = meta_json_scalar(telemetry_sink_mode()),
      browser_enabled = meta_json_scalar(browser_telemetry_enabled())
    )
  )
}

meta_statement_timeout_ms <- function() {
  parse_nonnegative_env_int("NETBALL_STATS_DB_META_STATEMENT_TIMEOUT_MS", 25000L)
}

home_venue_statement_timeout_ms <- function() {
  parse_nonnegative_env_int("NETBALL_STATS_DB_HOME_VENUE_STATEMENT_TIMEOUT_MS", 25000L)
}

home_venue_breakdown_statement_timeout_ms <- function() {
  parse_nonnegative_env_int("NETBALL_STATS_DB_HOME_VENUE_BREAKDOWN_STATEMENT_TIMEOUT_MS", 45000L)
}

json_scalar <- function(value) {
  if (is.null(value) || length(value) == 0L) {
    return(NULL)
  }

  if (!is.list(value) && length(value) == 1L) {
    return(jsonlite::unbox(unname(value[[1L]])))
  }

  value
}

serializer_unboxed_json_null_na <- function(...) {
  plumber::serializer_unboxed_json(na = "null", null = "null", ...)
}

plumber::register_serializer("unboxedJSONNullNA", serializer_unboxed_json_null_na)
plumber::register_serializer("boxedJSONNullNA", function(...) plumber::serializer_json(na = "null", null = "null", ...))

record_to_scalars <- function(values) {
  lapply(values, json_scalar)
}

rows_to_records <- function(rows) {
  if (!nrow(rows)) {
    return(list())
  }

  unname(lapply(seq_len(nrow(rows)), function(index) {
    record_to_scalars(as.list(rows[index, , drop = FALSE]))
  }))
}

execute_query_contract <- function(conn, contract, question = "") {
  if (inherits(contract, "query_contract_error")) {
    return(list(status = jsonlite::unbox("unsupported"), reason = jsonlite::unbox(contract$reason)))
  }
  validate_query_contract(contract)

  is_simple_contract <- contract$shape %in% c("count", "list") ||
    (identical(contract$shape, "record") && identical(contract$scope, "match"))
  if (is_simple_contract && identical(contract$subject_type, "entity")) {
    contract <- resolve_query_contract_subject(conn, contract)
    if (inherits(contract, "query_contract_error")) {
      return(list(status = jsonlite::unbox("unsupported"), reason = jsonlite::unbox(contract$reason)))
    }
  }

  if (!identical(contract$domain, "domestic")) {
    stop("The domestic query executor received an international contract.", call. = FALSE)
  }

  if (contract$shape %in% c("count", "list") ||
      (identical(contract$shape, "record") && identical(contract$scope, "match"))) {
    return(build_supported_query_response(conn, query_contract_to_simple_intent(contract, question)))
  }

  if (identical(contract$shape, "comparison")) {
    return(build_comparison_query(contract$subjects, contract$stat, contract$seasons[[1]], conn))
  }
  if (identical(contract$shape, "trend")) {
    return(build_trend_query(contract$subjects[[1]], contract$stat, if (length(contract$seasons)) contract$seasons else NULL, conn))
  }
  if (identical(contract$shape, "record")) {
    if (identical(contract$ranking, "lowest")) {
      return(list(
        status = jsonlite::unbox("unsupported"),
        intent_type = jsonlite::unbox("record"),
        reason = jsonlite::unbox("All-time lowest records are not supported yet. Ask for a player's or team's lowest match instead.")
      ))
    }
    return(build_record_query(
      stat = contract$stat,
      subject_type = if (identical(contract$subject_type, "team")) "team" else "player",
      season = if (length(contract$seasons) == 1L) contract$seasons[[1]] else NULL,
      conn = conn
    ))
  }
  if (identical(contract$shape, "combination")) {
    return(build_combination_query(
      filters = contract$filters,
      logical_operator = contract$logical_operator,
      season = if (length(contract$seasons)) contract$seasons[[1]] else NULL,
      conn = conn
    ))
  }

  list(status = jsonlite::unbox("unsupported"), reason = jsonlite::unbox("That query shape is not supported yet."))
}

build_stat_summary <- function(rows, stats_order = NULL) {
  if (!nrow(rows)) {
    return(data.frame(
      stat = character(),
      total_value = numeric(),
      average_value = numeric(),
      matches_played = integer()
    ))
  }

  stats <- unique(as.character(rows$stat))
  if (is.null(stats_order)) {
    stats <- sort(stats)
  } else {
    stats <- stats_order[stats_order %in% stats]
  }

  summary_rows <- lapply(stats, function(stat_name) {
    stat_rows <- rows[rows$stat == stat_name, , drop = FALSE]
    matches_played <- length(unique(stat_rows$match_id))
    total_value <- round(sum(stat_rows$value_number, na.rm = TRUE), 2)
    average_value <- if (matches_played > 0) {
      round(total_value / matches_played, 2)
    } else {
      NA_real_
    }

    data.frame(
      stat = stat_name,
      total_value = total_value,
      average_value = average_value,
      matches_played = as.integer(matches_played),
      stringsAsFactors = FALSE
    )
  })

  do.call(rbind, summary_rows)
}

build_player_profile_payload <- function(player_row, stats_rows, identity_row = NULL, profile_stats = NULL) {
  if (!is.null(profile_stats) && identical(profile_stats$mode, "aggregated")) {
    career_stats <- profile_stats$career_stats
    season_stats <- profile_stats$season_stats
    season_squads <- profile_stats$season_squads
    available_stats <- if (nrow(career_stats)) sort(as.character(career_stats$stat)) else character()
    games_played <- profile_stats$games_played %||% 0L
    season_values <- if (nrow(season_stats)) {
      sort(unique(season_stats$season), decreasing = TRUE)
    } else {
      integer()
    }
    squad_names <- if (nrow(season_squads)) {
      sort(unique(as.character(season_squads$squad_name)))
    } else {
      character()
    }

    season_summaries <- unname(lapply(season_values, function(season_value) {
      season_stat_rows <- season_stats[season_stats$season == season_value, , drop = FALSE]
      season_squad_rows <- season_squads[season_squads$season == season_value, , drop = FALSE]
      list(
        season = jsonlite::unbox(as.integer(season_value)),
        matches_played = jsonlite::unbox(as.integer(
          if (nrow(season_stat_rows)) {
            suppressWarnings(max(season_stat_rows$matches_played, na.rm = TRUE))
          } else {
            0L
          }
        )),
        squad_names = sort(unique(as.character(season_squad_rows$squad_name))),
        stats = rows_to_records(season_stat_rows[, c("stat", "total_value", "average_value", "matches_played"), drop = FALSE])
      )
    }))

    career_payload <- if (nrow(career_stats)) {
      rows_to_records(career_stats[, c("stat", "total_value", "average_value", "matches_played"), drop = FALSE])
    } else {
      list()
    }
  } else {
    available_stats <- if (nrow(stats_rows)) {
      sort(unique(as.character(stats_rows$stat)))
    } else {
      character()
    }

    games_played <- if (nrow(stats_rows)) {
      length(unique(stats_rows$match_id))
    } else {
      0L
    }
    season_values <- if (nrow(stats_rows)) {
      sort(unique(stats_rows$season), decreasing = TRUE)
    } else {
      integer()
    }
    squad_names <- if (nrow(stats_rows)) {
      sort(unique(as.character(stats_rows$squad_name)))
    } else {
      character()
    }

    season_summaries <- unname(lapply(season_values, function(season_value) {
      season_rows <- stats_rows[stats_rows$season == season_value, , drop = FALSE]
      list(
        season = jsonlite::unbox(as.integer(season_value)),
        matches_played = jsonlite::unbox(as.integer(length(unique(season_rows$match_id)))),
        squad_names = sort(unique(as.character(season_rows$squad_name))),
        stats = rows_to_records(build_stat_summary(season_rows, available_stats))
      )
    }))

    career_payload <- rows_to_records(build_stat_summary(stats_rows, available_stats))
  }

  # Build the identity block from the optional player_reference/demographics row.
  # Helpers to safely extract a typed field value from the identity row.
  ir <- if (!is.null(identity_row) && nrow(identity_row) > 0L) {
    identity_row[1L, , drop = FALSE]
  } else {
    NULL
  }
  ir_str <- function(col) {
    if (is.null(ir)) return(json_scalar(NA_character_))
    val <- ir[[col]]
    if (is.null(val) || length(val) == 0L || all(is.na(val))) return(json_scalar(NA_character_))
    json_scalar(as.character(val[[1L]]))
  }
  ir_int <- function(col) {
    if (is.null(ir)) return(json_scalar(NA_integer_))
    val <- ir[[col]]
    if (is.null(val) || length(val) == 0L || all(is.na(val))) return(json_scalar(NA_integer_))
    json_scalar(as.integer(val[[1L]]))
  }
  ir_date <- function(col) {
    if (is.null(ir)) return(json_scalar(NA_character_))
    val <- ir[[col]]
    if (is.null(val) || length(val) == 0L || all(is.na(val))) return(json_scalar(NA_character_))
    json_scalar(format(as.Date(val[[1L]]), "%Y-%m-%d"))
  }
  # reference_status: "maintained" when the player_reference row exists and has
  # import_status populated; "missing" otherwise.
  has_maintained_reference <- !is.null(ir) && {
    s <- ir[["import_status"]]
    !is.null(s) && length(s) > 0L && !all(is.na(s))
  }

  identity <- list(
    date_of_birth      = ir_date("date_of_birth"),
    nationality        = ir_str("nationality"),
    import_status      = ir_str("import_status"),
    source_label       = ir_str("source_label"),
    source_url         = ir_str("source_url"),
    verified_at        = ir_date("verified_at"),
    debut_season       = ir_int("debut_season"),
    experience_seasons = ir_int("experience_seasons"),
    reference_status   = jsonlite::unbox(if (has_maintained_reference) "maintained" else "missing")
  )

  list(
    player = record_to_scalars(as.list(player_row[1, , drop = FALSE])),
    identity = identity,
    overview = list(
      games_played = jsonlite::unbox(as.integer(games_played)),
      seasons_played = jsonlite::unbox(as.integer(length(season_values))),
      teams_played = jsonlite::unbox(as.integer(length(squad_names))),
      first_season = json_scalar(if (length(season_values)) min(season_values) else NA_integer_),
      last_season = json_scalar(if (length(season_values)) max(season_values) else NA_integer_),
      squad_names = squad_names
    ),
    available_stats = available_stats,
    career_stats = career_payload,
    season_summaries = season_summaries
  )
}

#* @get /live
#* @get /api/live
function() {
  list(status = jsonlite::unbox("ok"))
}

#* @get /ready
#* @get /api/ready
function(res) {
  readiness <- cached_health_check()
  if (!readiness$ok) {
    return(json_error(res, 503, readiness$error))
  }

  list(
    status = jsonlite::unbox("ok"),
    database = jsonlite::unbox("ok")
  )
}

#* @get /health
#* @get /api/health
function(res) {
  health <- cached_health_check()
  if (!health$ok) {
    return(json_error(res, 503, health$error))
  }

  metadata <- health$metadata

  list(
    status = "ok",
    database = "ok",
    refreshed_at = meta_json_scalar(metadata$value[metadata$key == "refreshed_at"]),
    build_mode = meta_json_scalar(metadata$value[metadata$key == "build_mode"])
  )
}

#* Serve application metadata: seasons, API version, DB refresh timestamp, and telemetry availability
#* Cached in-process for 30 minutes (refreshed on DB rebuild)
#* Used to enable browser telemetry when the private PostgreSQL sink is configured
#* Returns 503 if database unavailable (with stale cache fallback if available)
#* @get /meta
#* @get /api/meta
function(res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  set_public_cache_headers(res, 1800L)

  # Serve from in-process cache — /meta is called on every page load and the
  # data changes only after a DB rebuild (roughly weekly).
  cached <- .meta_cache[["meta"]]
  if (!is.null(cached) &&
      as.numeric(difftime(Sys.time(), cached$ts, units = "secs")) < 1800L) {
    return(cached$payload)
  }

  tryCatch({
    payload <- with_statement_timeout(conn, meta_statement_timeout_ms(), build_meta_payload(conn))
    .meta_cache[["meta"]] <- list(payload = payload, ts = Sys.time())
    payload
  }, error = function(error) {
    api_log(
      "WARN",
      "meta_fetch_failed",
      error_class = class(error)[[1]] %||% "unknown",
      error_message = substr(conditionMessage(error), 1L, 200L),
      served_stale_cache = !is.null(cached)
    )
    if (!is.null(cached)) {
      # Back off so every request does not re-run the slow build: retry in ~60s.
      .meta_cache[["meta"]] <- list(payload = cached$payload, ts = Sys.time() - 1740)
      return(cached$payload)
    }
    json_error(res, 503, "Metadata is temporarily unavailable. Try again shortly.")
  })
}

#* Receive browser telemetry and write to the configured sink
#* Parses and validates browser payload (name, uri, context, properties, custom metrics)
#* Sanitizes all strings to prevent high-cardinality telemetry and privacy leaks
#* Returns 202 Accepted on success, 204 No Content if telemetry is disabled (via env var)
#* Returns 400 Bad Request if payload fails validation
#* @post /telemetry
#* @post /api/telemetry
function(req, res) {
  if (cross_site_post_rejected(req)) {
    return(json_error(res, 403L, "Cross-site requests are not allowed."))
  }
  if (!browser_telemetry_enabled()) {
    res$status <- 204
    return(list())
  }
  if (nchar(req$postBody %||% "", type = "bytes") > TELEMETRY_MAX_BODY_BYTES) {
    return(json_error(res, 413L, "Telemetry body must be 8 KB or smaller."))
  }

  result <- tryCatch({
    telemetry_request <- parse_browser_telemetry_request(req)
    store_browser_telemetry(build_stored_telemetry_record(telemetry_request$kind, telemetry_request$payload, req))
    api_log(
      "INFO",
      "browser_telemetry_forwarded",
      kind = telemetry_request$kind,
      name = telemetry_request$payload$name
    )
    res$status <- 202
    list(ok = jsonlite::unbox(TRUE))
  }, error = function(error) {
    msg <- conditionMessage(error)
    # Re-raise internal forwarding errors (httr/ingestion failures) as opaque 400s
    # to avoid leaking infrastructure details (ingestion URLs, internal error text).
    # Only validation errors from parse_browser_telemetry_request() carry safe,
    # user-readable messages — everything else gets a generic response.
    is_validation_error <- grepl(
      "Telemetry (body|kind|name|page type|event name|payload|uri) (is|must)",
      msg, perl = TRUE
    )
    api_log(
      "WARN",
      "browser_telemetry_rejected",
      error_class = class(error)[[1]] %||% "unknown",
      error_message = substr(msg, 1L, 200L)
    )
    if (is_validation_error) {
      json_error(res, 400, msg)
    } else {
      json_error(res, 503, "Telemetry could not be stored. Try again shortly.")
    }
  })

  result
}

#* Receive user feedback and write to the configured sink
#* Returns 202 Accepted on success; silently accepts suspected spam with 202
#* Returns 400 Bad Request when validation fails
#* Returns 429 Too Many Requests when the feedback rate limit is exceeded
#* @post /feedback
#* @post /api/feedback
function(req, res) {
  if (cross_site_post_rejected(req)) {
    return(json_error(res, 403L, "Cross-site requests are not allowed."))
  }
  if (!enforce_feedback_rate_limit(req, res)) {
    return(list(error = "Feedback rate limit exceeded. Try again later."))
  }
  if (nchar(req$postBody %||% "", type = "bytes") > FEEDBACK_MAX_BODY_BYTES) {
    return(json_error(res, 413L, "Request body must be 4 KB or smaller."))
  }

  result <- tryCatch({
    parsed <- parse_feedback_request_body(req$postBody %||% "")
    validated <- validate_feedback_submission(parsed)

    if (isTRUE(validated$spam)) {
      api_log("INFO", "feedback_spam_rejected")
      res$status <- 202
      return(list(ok = jsonlite::unbox(TRUE)))
    }

    forwarded <- FALSE
    if (browser_telemetry_enabled()) {
      forwarded <- tryCatch({
        store_feedback_submission(validated$category, validated$message, req)
        TRUE
      }, error = function(error) {
        api_log(
          "WARN",
          "feedback_forward_failed",
          error_class = class(error)[[1]] %||% "unknown",
          error_message = substr(conditionMessage(error), 1L, 200L),
          category = validated$category,
          message_length = nchar(validated$message)
        )
        FALSE
      })
    }

    if (!forwarded && browser_telemetry_enabled()) {
      res$status <- 503
      return(list(error = "Feedback could not be saved. Try again shortly."))
    }

    if (!forwarded) {
      api_log(
        "INFO",
        "feedback_received",
        category = validated$category,
        message_length = nchar(validated$message)
      )
    } else {
      api_log(
        "INFO",
        "feedback_forwarded",
        category = validated$category,
        message_length = nchar(validated$message)
      )
    }

    res$status <- 202
    list(ok = jsonlite::unbox(TRUE))
  }, error = function(error) {
    msg <- conditionMessage(error)
    api_log(
      "WARN",
      "feedback_rejected",
      error_class = class(error)[[1]] %||% "unknown",
      error_message = substr(msg, 1L, 200L)
    )
    json_error(res, 400, msg)
  })

  result
}

#* @get /players
#* @get /api/players
function(search = "", limit = "2000", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    limit <- parse_limit(limit, default = 2000L, maximum = 2000L)
    parsed_search <- parse_optional_text(search, name = "search", max_length = 80L)

    query <- paste(
      "WITH selected AS (",
      "SELECT players.player_id, players.canonical_name AS player_name, players.search_name,",
      "players.short_display_name FROM players WHERE 1 = 1"
    )
    params <- list()
    placeholder <- function(index) if (inherits(conn, "SQLiteConnection")) "?" else paste0("$", index)

    if (!is.null(parsed_search)) {
      normalized_search <- normalize_player_search_name(parsed_search)
      if (!nzchar(normalized_search)) stop("search must include a searchable letter or digit.", call. = FALSE)
      normalized_search <- paste0("%", normalized_search, "%")
      params <- list(normalized_search, normalized_search)
      query <- paste0(query,
        " AND (players.search_name LIKE ", placeholder(1L), " OR EXISTS (",
        "SELECT 1 FROM player_aliases WHERE player_aliases.player_id = players.player_id",
        " AND player_aliases.alias_search_name LIKE ", placeholder(2L), "))")
    }

    params <- c(params, list(limit))
    query <- paste0(query, " ORDER BY players.canonical_name ASC, players.player_id ASC LIMIT ", placeholder(length(params)), ")")
    # shortcut: at most 32 distinct aliases of 160 characters per player, increase if archive identities exceed this.
    alias_aggregate <- if (inherits(conn, "SQLiteConnection")) {
      "GROUP_CONCAT(alias_search_name, ' ')"
    } else {
      "STRING_AGG(alias_search_name, ' ')"
    }
    query <- paste(query,
      ", alias_values AS (",
      "SELECT DISTINCT player_aliases.player_id, SUBSTR(player_aliases.alias_search_name, 1, 160) AS alias_search_name",
      "FROM player_aliases JOIN selected ON selected.player_id = player_aliases.player_id",
      "WHERE player_aliases.alias_search_name IS NOT NULL AND player_aliases.alias_search_name <> ''",
      "), ranked_aliases AS (",
      "SELECT player_id, alias_search_name, ROW_NUMBER() OVER (PARTITION BY player_id ORDER BY alias_search_name) AS alias_rank",
      "FROM alias_values",
      "), aliases AS (",
      "SELECT player_id,", alias_aggregate, "AS alias_search_names FROM ranked_aliases",
      "WHERE alias_rank <= 32 GROUP BY player_id",
      ")")
    if (has_player_match_participation(conn)) {
      query <- paste(query,
        "SELECT selected.*, COALESCE(aliases.alias_search_names, '') AS alias_search_names,",
        "CAST(COUNT(DISTINCT participation.match_id) AS integer) AS games_played,",
        "MIN(participation.season) AS first_season, MAX(participation.season) AS last_season",
        "FROM selected LEFT JOIN aliases ON aliases.player_id = selected.player_id",
        "LEFT JOIN player_match_participation participation ON participation.player_id = selected.player_id",
        "GROUP BY selected.player_id, selected.player_name, selected.search_name, selected.short_display_name, aliases.alias_search_names",
        "ORDER BY selected.player_name ASC, selected.player_id ASC")
    } else {
      query <- paste(query,
        "SELECT selected.*, COALESCE(aliases.alias_search_names, '') AS alias_search_names,",
        "NULL AS games_played, NULL AS first_season, NULL AS last_season",
        "FROM selected LEFT JOIN aliases ON aliases.player_id = selected.player_id",
        "ORDER BY selected.player_name ASC, selected.player_id ASC")
    }

    list(data = DBI::dbGetQuery(conn, query, params = params))
  }, error = function(error) {
    # Database errors can contain the search; never log them here.
    timeout <- grepl("statement timeout|canceling statement|query_canceled", conditionMessage(error), ignore.case = TRUE)
    handle_request_error(simpleError(if (timeout) "statement timeout" else "directory request failed"), res)
  })
}

#* @get /player-profile
#* @get /api/player-profile
function(player_id = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    player_id <- parse_optional_int(player_id, "player_id", minimum = 1L)
    if (is.null(player_id)) {
      stop("player_id is required.", call. = FALSE)
    }

    player <- query_rows(
      conn,
      paste(
        "SELECT player_id, firstname, surname, short_display_name, player_name, canonical_name, search_name",
        "FROM players",
        "WHERE player_id = ?player_id",
        "LIMIT 1"
      ),
      list(player_id = player_id)
    )
    if (!nrow(player)) {
      return(json_error(res, 404, "Player not found."))
    }

    profile_stats <- fetch_player_profile_stats(conn, player_id)
    stats_rows <- if (identical(profile_stats$mode, "raw")) {
      profile_stats$stats_rows
    } else {
      data.frame()
    }

    # Fetch identity row via LEFT JOIN over player_reference (and optionally
    # player_season_demographics for experience_seasons). Both tables are optional;
    # when absent the identity block is returned with all-NA fields.
    identity_row <- if (has_player_reference(conn)) {
      experience_col <- if (has_player_season_demographics(conn)) {
        paste(
          "       (SELECT MAX(psd.experience_seasons)",
          "        FROM player_season_demographics psd",
          "        WHERE psd.player_id = p.player_id) AS experience_seasons"
        )
      } else {
        "       NULL AS experience_seasons"
      }
      query_rows(
        conn,
        paste(
          "SELECT pr.date_of_birth, pr.nationality, pr.import_status,",
          "       pr.source_label, pr.source_url, pr.verified_at, pr.debut_season,",
          experience_col,
          "FROM players p",
          "LEFT JOIN player_reference pr ON pr.player_id = p.player_id",
          "WHERE p.player_id = ?player_id",
          "LIMIT 1"
        ),
        list(player_id = player_id)
      )
    } else {
      NULL
    }

    build_player_profile_payload(player, stats_rows, identity_row, profile_stats)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /summary
#* @get /api/summary
function(season = "", seasons = "", team_id = "", round = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  result <- tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)

    match_query <- "SELECT COUNT(*) AS total_matches, COUNT(DISTINCT venue_id) AS total_venues FROM matches WHERE 1 = 1"
    match_filters <- apply_match_filters(match_query, list(), seasons, team_id, round, completed_only = TRUE)
    match_summary <- query_rows(conn, match_filters$query, match_filters$params)

    team_query <- "SELECT COUNT(DISTINCT squad_id) AS total_teams FROM team_period_stats WHERE 1 = 1"
    team_filters <- apply_stat_filters(team_query, list(), seasons, team_id, round)
    team_summary <- query_rows(conn, team_filters$query, team_filters$params)

    player_query <- "SELECT COUNT(DISTINCT player_id) AS total_players FROM player_period_stats WHERE 1 = 1"
    player_filters <- apply_stat_filters(player_query, list(), seasons, team_id, round)
    player_summary <- query_rows(conn, player_filters$query, player_filters$params)

    score_base <- build_match_result_team_query(
      stat = "points",
      seasons = seasons,
      team_id = team_id,
      source = if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
    )
    goals_query <- paste(
      "SELECT COALESCE(SUM(total_value), 0) AS total_goals",
      "FROM (", score_base$query, ") match_scores WHERE 1 = 1"
    )
    if (!is.null(round)) {
      goals_query <- paste0(goals_query, " AND round_number = ?round_number")
      score_base$params$round_number <- as.integer(round)
    }
    goals_summary <- query_rows(conn, goals_query, score_base$params)

    metadata <- query_rows(
      conn,
      "SELECT key, value FROM metadata WHERE key IN ('refreshed_at', 'build_mode')"
    )
    metadata_map <- setNames(metadata$value, metadata$key)

    list(
      total_matches = jsonlite::unbox(match_summary$total_matches[[1]]),
      total_venues = jsonlite::unbox(match_summary$total_venues[[1]]),
      total_teams = jsonlite::unbox(team_summary$total_teams[[1]]),
      total_players = jsonlite::unbox(player_summary$total_players[[1]]),
      total_goals = jsonlite::unbox(round(as.numeric(goals_summary$total_goals[[1]]), 0)),
      refreshed_at = jsonlite::unbox(metadata_map[["refreshed_at"]] %||% NA_character_),
      build_mode = jsonlite::unbox(metadata_map[["build_mode"]] %||% "production")
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })

  result
}

#* @get /matches
#* @get /api/matches
function(season = "", seasons = "", team_id = "", round = "", limit = "12", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 12L, maximum = 50L)

    base_query <- paste(
      "SELECT season, competition_phase, round_number, game_number, home_squad_name, away_squad_name,",
      "home_score, away_score, venue_name, local_start_time",
      "FROM matches WHERE 1 = 1"
    )
    filters <- apply_match_filters(base_query, list(), seasons, team_id, round, completed_only = TRUE)
    filters$query <- paste0(
      filters$query,
      " ORDER BY season DESC, local_start_time DESC, round_number DESC, game_number DESC LIMIT ?limit"
    )
    filters$params$limit <- limit

    list(data = query_rows(conn, filters$query, filters$params))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /round-summary
#* @get /api/round-summary
function(season = "", round = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    season <- parse_optional_int(season, "season", minimum = 2017L, maximum = 2100L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)

    if (!is.null(round) && is.null(season)) {
      stop("season is required when round is provided.", call. = FALSE)
    }

    set_public_cache_headers(res, 300L)

    timeout_ms <- parse_nonnegative_env_int("NETBALL_STATS_ROUND_SUMMARY_TIMEOUT_MS", 15000L)
    payload <- with_statement_timeout(
      conn,
      timeout_ms,
      build_round_summary_payload(conn, season = season, round = round)
    )
    if (is.null(payload)) {
      return(json_error(res, 404, "No completed round is available for that selection."))
    }

    payload
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /round-preview-summary
#* @get /api/round-preview-summary
function(season = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    season <- parse_optional_int(season, "season", minimum = 2017L, maximum = 2100L)

    set_public_cache_headers(res, 300L)

    payload <- tryCatch({
      timeout_ms <- parse_nonnegative_env_int("NETBALL_STATS_ROUND_PREVIEW_TIMEOUT_MS", 15000L)
      with_statement_timeout(
        conn,
        timeout_ms,
        build_round_preview_payload(conn, season = season)
      )
    }, error = function(e) {
      api_log("ERROR", "round_preview_build_failed", error_class = class(e)[[1]] %||% "unknown")
      stop(e)
    })
    
    if (is.null(payload)) {
      return(json_error(res, 404, "No upcoming round is available for that selection."))
    }

    payload
  }, error = function(error) {
    handle_request_error(error, res, timeout_message = "Round preview took too long to load. Try again shortly.")
  })
}

#* @get /team-leaders
#* @get /api/team-leaders
function(season = "", seasons = "", team_id = "", round = "", stat = "points", metric = "total", ranking = "highest", limit = "8", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 8L, maximum = 25L)
    stat <- validate_stat(conn, "team_period_stats", stat, default_stat = "points")
    source_stat <- canonical_team_query_stat(stat)
    metric <- parse_metric(metric)
    ranking <- parse_ranking_mode(ranking)
    order_column <- if (identical(metric, "average")) "average_value" else "total_value"
    order_direction <- ranking_order_sql(ranking)

    query <- paste(
      "SELECT squad_id, squad_name, ?display_stat AS stat, ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value,",
      "COUNT(DISTINCT match_id) AS matches_played,",
      "ROUND(CAST(SUM(value_number) AS numeric) / NULLIF(COUNT(DISTINCT match_id), 0), 2) AS average_value",
      "FROM team_period_stats WHERE stat = ?source_stat"
    )
    filters <- apply_stat_filters(query, list(display_stat = stat, source_stat = source_stat), seasons, team_id, round)
    filters$query <- paste0(
      filters$query,
      " GROUP BY squad_id, squad_name ORDER BY ", order_column, " ", order_direction, ", squad_name ASC LIMIT ?limit"
    )
    filters$params$limit <- limit

    rows <- query_rows(conn, filters$query, filters$params)
    list(data = apply_metric_value(rows, metric))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /player-leaders
#* @get /api/player-leaders
function(season = "", seasons = "", team_id = "", round = "", stat = "points", search = "", metric = "total", ranking = "highest", limit = "12", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 12L, maximum = 50L)
    stat <- validate_stat(conn, "player_period_stats", stat, default_stat = "points")
    metric <- parse_metric(metric)
    ranking <- parse_ranking_mode(ranking)
    rows <- fetch_player_leader_rows(
      conn,
      seasons = seasons,
      team_id = team_id,
      round = round,
      stat = stat,
      search = search,
      metric = metric,
      ranking = ranking,
      limit = limit
    )

    list(data = apply_metric_value(rows, metric))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /competition-season-series
#* @get /api/competition-season-series
function(season = "", seasons = "", round = "", stat = "points", metric = "total", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    stat <- validate_stat(conn, "team_period_stats", stat, default_stat = "points")
    source_stat <- canonical_team_query_stat(stat)
    metric <- parse_metric(metric)

    query <- paste(
      "SELECT season, ?display_stat AS stat, ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value,",
      "COUNT(DISTINCT match_id) AS matches_played,",
      "ROUND(CAST(SUM(value_number) AS numeric) / NULLIF(COUNT(DISTINCT match_id), 0), 2) AS average_value",
      "FROM team_period_stats WHERE stat = ?source_stat"
    )
    filters <- apply_stat_filters(query, list(display_stat = stat, source_stat = source_stat), seasons, NULL, round)
    filters$query <- paste0(
      filters$query,
      " GROUP BY season ORDER BY season ASC"
    )

    rows <- query_rows(conn, filters$query, filters$params)
    list(data = apply_metric_value(rows, metric))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /team-season-series
#* @get /api/team-season-series
function(season = "", seasons = "", team_id = "", round = "", stat = "points", metric = "total", ranking = "highest", limit = "10", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 10L, maximum = 10L)
    stat <- validate_stat(conn, "team_period_stats", stat, default_stat = "points")
    source_stat <- canonical_team_query_stat(stat)
    metric <- parse_metric(metric)
    ranking <- parse_ranking_mode(ranking)
    ranked_order_column <- if (identical(metric, "average")) "average_value" else "grand_total"
    series_order_column <- if (identical(metric, "average")) "average_value" else "total_value"
    ranked_order_direction <- ranking_order_sql(ranking)
    series_order_direction <- ranking_order_sql(ranking)

    ranked_query <- paste(
      "SELECT squad_id, ROUND(CAST(SUM(value_number) AS numeric), 2) AS grand_total,",
      "COUNT(DISTINCT match_id) AS matches_played,",
      "ROUND(CAST(SUM(value_number) AS numeric) / NULLIF(COUNT(DISTINCT match_id), 0), 2) AS average_value",
      "FROM team_period_stats WHERE stat = ?source_stat"
    )
    ranked_filters <- apply_stat_filters(ranked_query, list(source_stat = source_stat), seasons, team_id, round)
    ranked_filters$query <- paste0(
      ranked_filters$query,
      " GROUP BY squad_id ORDER BY ", ranked_order_column, " ", ranked_order_direction, ", squad_id ASC"
    )
    if (is.null(team_id)) {
      ranked_filters$query <- paste0(ranked_filters$query, " LIMIT ?limit")
      ranked_filters$params$limit <- limit
    }
    ranked_ids <- query_rows(conn, ranked_filters$query, ranked_filters$params)$squad_id

    query <- paste(
      "SELECT stats.squad_id, stats.squad_name, teams.squad_colour, stats.season, ?display_stat AS stat,",
      "ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value,",
      "COUNT(DISTINCT stats.match_id) AS matches_played,",
      "ROUND(CAST(SUM(stats.value_number) AS numeric) / NULLIF(COUNT(DISTINCT stats.match_id), 0), 2) AS average_value",
      "FROM team_period_stats AS stats",
      "LEFT JOIN teams ON teams.squad_id = stats.squad_id",
      "WHERE stats.stat = ?source_stat"
    )
    filters <- apply_stat_filters(query, list(display_stat = stat, source_stat = source_stat), seasons, team_id, round, table_alias = "stats")
    if (is.null(team_id)) {
      ranked_series_filters <- append_integer_in_filter(
        filters$query,
        filters$params,
        "stats.squad_id",
        ranked_ids,
        "series_team"
      )
      filters$query <- ranked_series_filters$query
      filters$params <- ranked_series_filters$params
    }
    filters$query <- paste0(
      filters$query,
      " GROUP BY stats.squad_id, stats.squad_name, teams.squad_colour, stats.season",
      " ORDER BY stats.season ASC, ", series_order_column, " ", series_order_direction, ", stats.squad_name ASC"
    )

    rows <- query_rows(conn, filters$query, filters$params)
    list(data = apply_metric_value(rows, metric))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /player-season-series
#* @get /api/player-season-series
function(season = "", seasons = "", team_id = "", round = "", stat = "points", search = "", metric = "total", ranking = "highest", limit = "10", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 10L, maximum = 10L)
    stat <- validate_stat(conn, "player_period_stats", stat, default_stat = "points")
    metric <- parse_metric(metric)
    ranking <- parse_ranking_mode(ranking)
    rows <- fetch_player_season_metric_rows(
      conn,
      seasons = seasons,
      team_id = team_id,
      round = round,
      stat = stat,
      search = search
    )
    ranked_ids <- top_player_ids_from_series_rows(rows, metric, ranking = ranking, limit = limit)
    if (length(ranked_ids)) {
      rows <- rows[rows$player_id %in% ranked_ids, , drop = FALSE]
    } else {
      rows <- rows[0, , drop = FALSE]
    }
    rows <- sort_player_series_rows(rows, metric, ranking = ranking)

    list(data = apply_metric_value(rows, metric))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /team-game-highs
#* @get /api/team-game-highs
function(season = "", seasons = "", team_id = "", round = "", stat = "points", ranking = "highest", limit = "10", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 10L, maximum = 50L)
    stat <- validate_stat(conn, "team_period_stats", stat, default_stat = "points")
    ranking <- parse_ranking_mode(ranking)
    list(data = fetch_team_game_high_rows(
      conn,
      seasons = seasons,
      team_id = team_id,
      round = round,
      stat = stat,
      ranking = ranking,
      limit = limit
    ))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /player-game-highs
#* @get /api/player-game-highs
function(season = "", seasons = "", team_id = "", round = "", stat = "points", search = "", ranking = "highest", limit = "10", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    round <- parse_optional_int(round, "round", minimum = 1L, maximum = 30L)
    limit <- parse_limit(limit, default = 10L, maximum = 50L)
    stat <- validate_stat(conn, "player_period_stats", stat, default_stat = "points")
    ranking <- parse_ranking_mode(ranking)
    list(data = fetch_player_game_high_rows(
      conn,
      seasons = seasons,
      team_id = team_id,
      round = round,
      stat = stat,
      search = search,
      ranking = ranking,
      limit = limit
    ))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

ask_stats_handoff_prefill <- function(values, domain, question) {
  values <- values %||% list()
  values$domain <- domain
  if (!is.null(values$seasons)) values$seasons <- as.list(values$seasons)

  entities <- values$entities %||% if (!is.null(values$entity$name)) list(values$entity) else list()
  subjects <- lapply(entities, function(entity) entity$name)
  subjects <- Filter(Negate(is.null), subjects)
  subject_type <- values$entity$type %||% values$group_type %||% NULL
  shape <- values$shape %||% NULL
  if (identical(shape, "match_record")) {
    shape <- if (isTRUE(values$ranking %in% c("highest", "lowest"))) values$ranking else NULL
  } else if (identical(shape, "team_wins")) {
    shape <- "wins"
  } else if (identical(shape, "threshold_count")) {
    shape <- if (isTRUE(subject_type %in% c("players", "teams"))) "list" else if (length(subjects)) "count" else NULL
  } else if (!is.null(shape) && !shape %in% c("count", "list", "highest", "lowest", "record", "comparison", "trend", "combination")) {
    shape <- NULL
  }
  stat <- values$measure %||% NULL
  if (identical(stat, "team_match_score")) stat <- "points"
  conditions <- values$conditions %||% list()
  if (!length(conditions) && is.list(values$threshold)) {
    conditions <- list(c(list(measure = values$measure), values$threshold))
  } else if (!length(conditions) && !is.null(values$threshold) && !is.null(values$comparator)) {
    conditions <- list(list(measure = values$measure, comparator = values$comparator, threshold = values$threshold))
  }
  filters <- lapply(conditions, function(condition) {
    list(stat = if (identical(condition$measure, "team_match_score")) "points" else condition$measure,
         operator = condition$comparator, threshold = condition$threshold)
  })
  list(
    domain = domain, shape = shape, subject_type = subject_type,
    subjects = subjects, subject = if (length(subjects)) subjects[[1]] else NULL,
    stat = stat, seasons = values$seasons, season_window = values$season_window,
    ranking = values$ranking, scope = values$scope,
    team_filter = values$team_filter$name, opponent = values$opponent,
    competition = values$competition, filters = filters,
    logical_operator = values$logical_operator %||% values$logic,
    question = question, interpreted = values
  )
}

#* Compile a question or standalone typed draft into a bounded, archive-backed answer.
#* @post /ask
#* @post /api/ask
#* @serializer unboxedJSONNullNA
function(req, res) {
  raw_body <- req$postBody %||% ""
  if (!nzchar(raw_body)) return(json_error(res, 400L, "Request body is required."))
  if (nchar(raw_body, type = "bytes") > 4096L) return(json_error(res, 413L, "Request body must be 4 KB or smaller."))

  body <- tryCatch(jsonlite::fromJSON(raw_body, simplifyVector = FALSE), error = function(error) NULL)
  if (!is.list(body) || is.null(names(body)) || anyDuplicated(names(body))) {
    return(json_error(res, 400L, "Request body must be a JSON object with unique fields."))
  }
  domain <- body[["domain", exact = TRUE]] %||% ""
  typed <- "draft" %in% names(body)
  if (typed == ("question" %in% names(body))) {
    return(json_error(res, 400L, "Provide exactly one of question or draft."))
  }
  if (typed && length(setdiff(names(body), c("domain", "draft", "clarification_used", "continuation")))) {
    return(json_error(res, 400L, "Unexpected draft request field."))
  }
  question <- if (typed) NULL else body[["question", exact = TRUE]]
  if (!is.character(domain) || length(domain) != 1L || is.na(domain) || !domain %in% c("domestic", "international")) {
    return(json_error(res, 400L, "domain must be domestic or international."))
  }
  if (typed && is.list(body[["draft", exact = TRUE]]) && "clarification_used" %in% names(body)) {
    draft <- body[["draft", exact = TRUE]]
    if (identical(draft[["shape", exact = TRUE]], "leaderboard") ||
        identical(draft[["shape", exact = TRUE]], "combination") ||
        identical(draft[["shape", exact = TRUE]], "team_wins") ||
        (identical(domain, "international") && identical(draft[["shape", exact = TRUE]], "comparison")) ||
        (identical(draft[["shape", exact = TRUE]], "threshold_count") && is.list(draft[["entity", exact = TRUE]]) &&
         identical(draft[["entity", exact = TRUE]][["type", exact = TRUE]], "players"))) {
      return(json_error(res, 400L, "Unexpected draft request field."))
    }
  }
  clarification_used <- body[["clarification_used", exact = TRUE]]
  if ("clarification_used" %in% names(body) && (!is.logical(clarification_used) || length(clarification_used) != 1L || is.na(clarification_used))) {
    return(json_error(res, 400L, "clarification_used must be a boolean."))
  }
  clarification_used <- isTRUE(clarification_used)
  if (typed && clarification_used) return(json_error(res, 400L, "Draft requests cannot continue a clarification."))
  has_continuation <- "continuation" %in% names(body)
  token <- body[["continuation", exact = TRUE]]
  if (has_continuation && (!is.character(token) || length(token) != 1L || is.na(token) || !grepl("^[0-9a-f]{64}$", token))) {
    return(json_error(res, 400L, "Invalid continuation. Please start again."))
  }
  if (clarification_used && !has_continuation) return(json_error(res, 400L, "Clarification expired or unavailable. Please start again."))
  if (!typed) {
    if (!is.character(question) || length(question) != 1L || is.na(question) || !nzchar(trimws(question))) {
      return(json_error(res, 400L, "question must be a non-empty string."))
    }
    if (nchar(question) > 500L) return(json_error(res, 413L, "question must be 500 characters or fewer."))
  }

  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) return(database_unavailable(res, conn))

  tryCatch({
    ask_stats_bind_connection(conn)
    previous <- if (has_continuation) ask_stats_take_continuation(token, domain) else NULL
    if (has_continuation && is.null(previous)) return(json_error(res, 400L, "Invalid or expired continuation. Please start again."))
    if (!is.null(previous) && !typed && (!clarification_used || !previous$state %in% c("clarify", "builder"))) {
      return(json_error(res, 400L, "Invalid continuation state. Please start again."))
    }
    context <- new.env(parent = emptyenv())
    context$domain <- domain
    context$client <- if (is.null(previous)) ask_stats_client_bucket(req) else previous$client
    context$used <- if (is.null(previous)) 0L else previous$used
    context$expires <- if (is.null(previous)) NULL else previous$expires
    if (is.null(previous)) {
      catalog <- load_ask_stats_catalog(conn, domain, context)
    } else {
      catalog <- previous$catalog
      context$version <- previous$version
    }
    context$catalog <- catalog
    finish <- function(response) {
      if (as.character(response$action %||% "") %in% c("clarify", "builder")) {
        if (!is.null(previous)) ask_stats_evidence_rows(conn, "SELECT 1 AS marker", list(), context)
        response$continuation <- jsonlite::unbox(ask_stats_issue_continuation(context, as.character(response$action)))
      }
      response$query_budget <- list(used = jsonlite::unbox(context$used), maximum = jsonlite::unbox(3L))
      response
    }
    if (typed) {
      compiled <- compile_ask_stats_builder(body[["draft", exact = TRUE]], domain, catalog)
      if (!identical(compiled$status, "ok")) {
        res$status <- 400L
        safe_fields <- c("draft", "domain", "shape", "entity", "entity.type", "entity.name", "entities",
          "entities.1", "entities.1.type", "entities.1.name", "entities.2", "entities.2.type", "entities.2.name", "measure", "aggregation",
          "ranking", "comparator", "threshold", "grain", "seasons", "seasons.kind", "season_window",
          "season_window.kind", "season_window.count", "opponent", "opponent.type", "opponent.name",
          "competition", "conditions", "conditions.1", "conditions.1.measure", "conditions.1.comparator", "conditions.1.threshold",
          "conditions.2", "conditions.2.measure", "conditions.2.comparator", "conditions.2.threshold",
          "conditions.3", "conditions.3.measure", "conditions.3.comparator", "conditions.3.threshold",
          "logic", "team_filter", "team_filter.type", "team_filter.name", "catalog", "catalog.players", "catalog.teams", "catalog.player_stats", "catalog.team_stats",
          "catalog.seasons", "catalog.competitions", "catalog.competition_seasons")
        field <- if (compiled$field %in% safe_fields) compiled$field else NULL
        message <- if (identical(compiled$code, "unavailable") && identical(field, "seasons")) {
          "That season is not available in the archive."
        } else if (compiled$code %in% c("unavailable", "invalid_value") && identical(field, "measure")) {
          "That stat is not available in the archive."
        } else "Invalid draft."
        if (!is.null(previous)) message <- "Invalid draft. It was checked against the saved archive snapshot; current archive availability has not been verified."
        response <- list(error = message, code = compiled$code, field = field,
          query_budget = list(used = jsonlite::unbox(context$used), maximum = jsonlite::unbox(3L)))
        if (!is.null(previous)) response$continuation <- jsonlite::unbox(ask_stats_issue_continuation(context, previous$state))
        return(response)
      }
      plan <- compiled$plan
      supported <- is.list(plan) && is.list(plan$entity) &&
        ((plan$shape %in% c("leaderboard", "combination") && ask_stats_typed_rankings_valid(domain, plan, catalog)) ||
         (identical(plan$shape, "team_wins") && (if (identical(domain, "international")) ask_stats_international_typed_wins_supported(plan, catalog) else ask_stats_team_count_plan(domain, plan, catalog))) ||
         (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "player")) ||
         (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "players") &&
          ask_stats_typed_group_threshold_valid(domain, plan, catalog)) ||
         (identical(plan$shape, "match_record") && plan$entity$type %in% c("player", "team")) ||
         (plan$shape %in% c("trend", "comparison") && !is.null(ask_stats_seasonal_plan(domain, plan))) ||
         (identical(domain, "international") && (ask_stats_international_typed_comparison_supported(plan, catalog) || ask_stats_international_typed_trend_supported(plan, catalog))))
      if (!isTRUE(supported)) return(json_error(res, 400L, "Unsupported draft plan."))
      interpretation <- list(action = "answer", plan = list(plan))
    } else {
      interpretation <- interpret_ask_stats_question(question, domain, catalog)
    }
    if (identical(interpretation$action, "clarify") && clarification_used) {
      return(finish(list(
        action = jsonlite::unbox("builder"),
        status = jsonlite::unbox("parse_help_needed"),
        reason = jsonlite::unbox("That still needs more detail, so I carried the parts I understood into the builder."),
        builder_prefill = ask_stats_handoff_prefill(interpretation$understood, domain, question),
        missing = as.list(interpretation$missing),
        candidates = interpretation$candidates %||% list(),
        query_budget = list(used = jsonlite::unbox(1L), maximum = jsonlite::unbox(3L)),
        rows = list()
      )))
    }
    if (identical(interpretation$action, "clarify")) {
      understood <- interpretation$understood %||% list()
      understood$domain <- domain
      if (!is.null(understood$seasons)) understood$seasons <- as.list(understood$seasons)
      return(finish(list(
        action = jsonlite::unbox("clarify"),
        status = jsonlite::unbox("parse_help_needed"),
        clarification = jsonlite::unbox(ask_stats_clarification_text(interpretation$missing)),
        missing = as.list(interpretation$missing),
        understood = understood,
        candidates = interpretation$candidates %||% list(),
        query_budget = list(used = jsonlite::unbox(1L), maximum = jsonlite::unbox(3L)),
        rows = list()
      )))
    }
    if (identical(interpretation$action, "builder")) {
      return(finish(list(
        action = jsonlite::unbox("builder"),
        status = jsonlite::unbox("parse_help_needed"),
        reason = jsonlite::unbox(interpretation$reason),
        builder_prefill = ask_stats_handoff_prefill(interpretation$prefill, domain, question),
        unresolved = as.list(interpretation$unresolved %||% list()),
        query_budget = list(used = jsonlite::unbox(1L), maximum = jsonlite::unbox(3L)),
        rows = list()
      )))
    }
    if (!identical(interpretation$action, "answer")) {
      return(finish(list(
        action = jsonlite::unbox("unsupported"),
        status = jsonlite::unbox("unsupported"),
        reason = jsonlite::unbox(interpretation$reason %||% "That question is outside the available archive."),
        query_budget = list(used = jsonlite::unbox(1L), maximum = jsonlite::unbox(3L)),
        rows = list()
      )))
    }

    if (!is.list(interpretation$plan) || !length(interpretation$plan) || !all(vapply(interpretation$plan, is.list, logical(1)))) {
      stop("Interpreter returned an invalid query plan.", call. = FALSE)
    }
    plan <- interpretation$plan[[1]]
    # Expose only typed execution semantics, never the question or SQL parameters.
    public_plan <- function(step) {
      entity <- function(value) {
        if (is.null(value)) return(NULL)
        result <- list(type = value$type)
        if (!is.null(value$name)) result$name <- value$name
        result
      }
      shape <- step$shape
      subject <- entity(step$entity)
      if (identical(shape, "match_record") && identical(subject$type, "players")) {
        subject <- list(type = "player", name = NULL)
      }
      if (!is.null(step$team_filter)) subject$team <- entity(step$team_filter)
      result <- list(shape = shape)
      known <- c("shape", "entity", "entities", "group_type", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent", "aggregation", "scope")
      if (length(setdiff(names(step), known))) result$unexpected_fields <- TRUE
      if (!is.null(step$group_type)) result$group_type <- step$group_type
      if (identical(shape, "comparison")) {
        result$entities <- lapply(step$entities, entity)
        if (!is.null(subject) && length(result$entities) && !identical(subject, result$entities[[1]])) result$entity <- subject
      } else result$entity <- subject
      if (!identical(shape, "combination")) result$measure <- step$measure
      if (shape %in% c("match_record", "leaderboard")) result$ranking <- step$ranking
      if (shape %in% c("comparison", "trend")) {
        result$grain <- step$grain
      } else if (shape %in% c("threshold_count", "combination")) {
        result$grain <- if (identical(step$grain, "match") && identical(step$entity$type, "players")) "player_match" else step$grain
      } else if (!is.null(step$grain) && !(identical(shape, "match_record") && identical(step$grain, "match"))) result$grain <- step$grain
      if (!is.null(step$aggregation)) result$aggregation <- if (step$aggregation %in% c("average", "total")) step$aggregation else "unrecognized"
      if (!is.null(step$scope) && !identical(step$scope, "all_available")) result$scope <- if (step$scope %in% c("match", "season", "career")) step$scope else "unrecognized"
      if (!identical(shape, "comparison") && length(step$entities)) result$entities <- lapply(step$entities, entity)
      if (length(step$conditions)) {
        result$conditions <- lapply(step$conditions, function(condition) {
          value <- list(measure = condition$measure, comparator = condition$comparator, threshold = condition$threshold)
          if (length(setdiff(names(condition), c("measure", "comparator", "threshold", "position")))) value$unexpected_fields <- TRUE
          value
        })
      }
      if (identical(shape, "combination")) {
        # The rankings executor combines these predicates with AND.
        result$logic <- "AND"
        if (length(step$conditions)) {
          first <- step$conditions[[1]]
          if (!step$measure %in% vapply(step$conditions, `[[`, character(1), "measure")) result$measure <- step$measure
          if (!identical(step$comparator, first$comparator)) result$comparator <- step$comparator
          if (!identical(as.numeric(step$threshold), as.numeric(first$threshold))) result$threshold <- step$threshold
        }
      } else {
        if (!is.null(step$comparator)) result$comparator <- step$comparator
        if (!is.null(step$threshold)) result$threshold <- step$threshold
      }
      if (!is.null(step$opponent)) result$opponent <- entity(step$opponent)
      if (!is.null(step$competition)) result$competition <- step$competition
      if (!is.null(step$season_window)) {
        window <- step$season_window
        result$season_window <- window[intersect(c("kind", "count", "from", "to"), names(window))]
        if (length(setdiff(names(window), c("kind", "count", "from", "to")))) result$season_window$unexpected_fields <- TRUE
      } else if (identical(step$scope, "all_available")) result$seasons <- list(kind = "all_available")
      else if (length(step$seasons)) result$seasons <- as.list(step$seasons)
      else result$seasons <- list(kind = "all_available")
      result
    }
    with_public_plan <- function(response) {
      if (!is.null(response) && identical(as.character(response$action), "answer")) {
        response$plan <- lapply(interpretation$plan, public_plan)
      }
      if (typed && !is.null(response)) {
        response["question"] <- list(NULL)
        if (identical(plan$shape, "threshold_count") && !is.null(response$parsed)) {
          response$parsed["ranking"] <- list(NULL)
        }
      }
      finish(response)
    }
    if (length(interpretation$plan) == 1L) {
      group_shape <- plan$shape %in% c("leaderboard", "combination") ||
        (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "players"))
      if (group_shape && (if (typed) {
        if (plan$shape %in% c("leaderboard", "combination")) ask_stats_typed_rankings_valid(domain, plan, catalog)
        else ask_stats_typed_group_threshold_valid(domain, plan, catalog)
      } else ask_stats_rankings_supported(domain, plan, question, catalog))) {
        return(with_public_plan(ask_stats_rankings_response(conn, domain, plan, catalog, context, typed = typed)))
      }
      if (identical(domain, "international") && plan$shape %in% c("comparison", "trend") &&
          (if (typed) ask_stats_international_typed_comparison_supported(plan, catalog) || ask_stats_international_typed_trend_supported(plan, catalog)
           else ask_stats_international_seasonal_supported(plan, question, catalog))) {
        return(with_public_plan(ask_stats_international_seasonal_response(conn, plan, catalog, context)))
      }
    }
    seasonal_entities <- if (plan$shape %in% c("comparison", "trend")) ask_stats_seasonal_plan(domain, plan) else NULL
    team_count <- identical(plan$shape, "team_wins") ||
      (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "team"))
    can_execute <- length(interpretation$plan) == 1L &&
      (!plan$shape %in% c("comparison", "trend") ||
       (!is.null(seasonal_entities) && (typed || ask_stats_seasonal_question_supported(question, plan, seasonal_entities)))) &&
      (!team_count || (ask_stats_team_count_plan(domain, plan, catalog) &&
       (typed || ask_stats_team_count_question_supported(question, plan, catalog$teams))))
    execution <- if (can_execute) ask_stats_execute_plan(conn, domain, plan, catalog, context) else NULL
    if (is.null(execution)) {
      if (typed) return(json_error(res, 400L, "Unsupported draft plan."))
      prefill <- ask_stats_handoff_prefill(plan, domain, question)
      if (length(interpretation$plan) > 1L) {
        prefill$interpreted_plan <- lapply(interpretation$plan, function(step) {
          if (!is.null(step$seasons)) step$seasons <- as.list(step$seasons)
          step
        })
      }
      return(finish(list(
        action = jsonlite::unbox("builder"),
        status = jsonlite::unbox("parse_help_needed"),
        reason = jsonlite::unbox("That archive question needs a query shape that is not enabled yet."),
        builder_prefill = prefill,
        query_budget = list(used = jsonlite::unbox(1L), maximum = jsonlite::unbox(3L)),
        rows = list()
      )))
    }
    with_public_plan(ask_stats_query_response(question, domain, plan, execution, catalog$seasons, typed = typed))
  }, error = function(error) {
    if (inherits(error, "ask_stats_stale")) {
      res$status <- 409L
      return(list(error = jsonlite::unbox("The archive changed. Please start again."),
        code = jsonlite::unbox("archive_changed"), retryable = jsonlite::unbox(TRUE)))
    }
    if (inherits(error, "ask_stats_budget")) return(json_error(res, 409L, "The query budget is exhausted. Please start again."))
    if (inherits(error, "ask_stats_capacity")) {
      api_log("WARN", "ask_stats_continuation_full")
      return(json_error(res, 503L, "Ask the Stats is busy. Please try again in a minute."))
    }
    api_log("ERROR", "ask_stats_request_failed", error_class = class(error)[[1]] %||% "unknown")
    json_error(res, 503L, "The statistics API is currently unavailable. Please try again shortly.")
  })
}

#* @get /query
#* @get /api/query
#* @post /query
#* @post /api/query
#* @param question Character query string (GET and POST)
#* @param limit Character limit for results (GET only)
#* @param builder_source Logical (POST only) - true if from builder form submission
#* @param shape Character (POST only) - "comparison" | "combination" | "trend" | "record"
#* @param subjects Character array (POST only) - for comparison
#* @param subject Character (POST only) - for trend/record
#* @param stat Character (POST only) - stat key
#* @param seasons Integer array (POST only) - season list
#* @param filters List (POST only) - for combination
#* @param logical_operator Character (POST only) - "AND" | "OR"
#* @serializer unboxedJSONNullNA
function(req, res, question = "", limit = "12", builder_source = FALSE, shape = NA,
         subjects = NA, subject = NA, stat = NA, seasons = NA, filters = NA,
         logical_operator = NA) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    # Handle POST builder submissions
    if (identical(tolower(req$REQUEST_METHOD), "post")) {
      # Parse JSON body if present
      raw_body <- req$postBody %||% ""
      if (nchar(raw_body, type = "bytes") > 4096L) {
        stop("Request body must be 4 KB or smaller.", call. = FALSE)
      }
      if (nzchar(raw_body)) {
        body_data <- tryCatch({
          jsonlite::fromJSON(raw_body, simplifyVector = FALSE)
        }, error = function(e) {
          return(list(
            status = jsonlite::unbox("error"),
            error = jsonlite::unbox("Invalid JSON in request body")
          ))
        })
        if (is.list(body_data) && !is.null(body_data$status) &&
            identical(body_data$status, "error")) {
          return(body_data)
        }
        # Merge body data with parameters
        if (!is.list(body_data)) {
          stop("Request body must be a JSON object.", call. = FALSE)
        }
        if (is.list(body_data)) {
          builder_source <- body_data$builder_source %||% builder_source
          shape <- body_data$shape %||% shape
          subjects <- body_data$subjects %||% subjects
          subject <- body_data$subject %||% subject
          stat <- body_data$stat %||% stat
          seasons <- body_data$seasons %||% seasons
          filters <- body_data$filters %||% filters
          logical_operator <- body_data$logical_operator %||% logical_operator
          question <- body_data$question %||% question
        }
      }
    }

    if (query_contract_is_percentage_question(question)) {
      return(list(status = jsonlite::unbox("unsupported"), reason = jsonlite::unbox("Percentage questions are not supported here."), rows = list()))
    }

    if (isTRUE(builder_source)) {
      contract <- query_contract_from_domestic_builder(list(
        shape = shape,
        subjects = subjects,
        subject = subject,
        stat = stat,
        seasons = seasons,
        filters = filters,
        logical_operator = logical_operator,
        limit = 12L
      ))
      if (inherits(contract, "query_contract_error")) {
        res$status <- 400L
        return(list(
          status = jsonlite::unbox("error"),
          error = jsonlite::unbox(contract$reason),
          code = jsonlite::unbox("VALIDATION_ERROR")
        ))
      }
      return(execute_query_contract(conn, contract))
    }

    # Attempt complex/simple preview parse for question-based queries
    if (nzchar(question)) {
      preview_result <- preview_ask_the_stats_parse(question)
      preview_shape <- preview_result$shape %||% NA_character_
      recognized_shape <- is.character(preview_shape) &&
        length(preview_shape) == 1L &&
        !is.na(preview_shape) &&
        nzchar(preview_shape)

      if (isTRUE(preview_result$success) && identical(preview_result$status, "supported")) {
        limit <- parse_limit(limit, default = 12L, maximum = 25L)
        contract <- query_contract_from_domestic_preview(preview_result, limit = limit)
        if (inherits(contract, "query_contract_error")) {
          return(list(status = jsonlite::unbox("unsupported"), reason = jsonlite::unbox(contract$reason)))
        }

        if (contract$shape %in% c("count", "list") ||
            (identical(contract$shape, "record") && identical(contract$scope, "match"))) {
          intent <- parse_query_intent(conn, question, limit = limit)
          if (!identical(intent$status, "supported")) return(intent)
          resolved_contract <- query_contract_from_simple_intent(intent, limit = limit)
          return(execute_query_contract(conn, resolved_contract, question))
        }

        return(execute_query_contract(conn, contract, question))
      }

      if (recognized_shape && identical(preview_result$status, "parse_help_needed")) {
        guidance <- build_complex_parse_guidance(preview_result)
        return(list(
          status = jsonlite::unbox("parse_help_needed"),
          query_type = jsonlite::unbox("parse_help_needed"),
          confidence = jsonlite::unbox(guidance$confidence %||% "LOW"),
          confidence_score = jsonlite::unbox(guidance$confidence_score %||% 0),
          builder_prefill = guidance$builder_prefill,
          error_message = jsonlite::unbox(guidance$error_message %||% "Use the builder to refine this question."),
          parsed_hints = record_to_scalars(guidance$parsed_hints %||% list()),
          shape = if (is.null(guidance$shape)) NULL else jsonlite::unbox(guidance$shape)
        ))
      }
    }

    # Fall back to simple query logic
    limit <- parse_limit(limit, default = 12L, maximum = 25L)
    intent <- parse_query_intent(conn, question, limit = limit)
    if (!identical(intent$status, "supported")) {
      return(intent)
    }
    execute_query_contract(conn, query_contract_from_simple_intent(intent, limit = limit), question)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @post /query/parse
#* @post /api/query/parse
#* @summary Parse a freeform natural language question
#* @param question Character question text (POST body JSON: { "question": "..." })
#* @serializer unboxedJSONNullNA
function(req, res) {
  tryCatch({
    # Parse JSON body
    raw_body <- req$postBody %||% ""
    if (!nzchar(raw_body)) {
      res$status <- 400L
      return(list(
        success = jsonlite::unbox(FALSE),
        error = jsonlite::unbox("Request body is empty. Expected JSON with 'question' field.")
      ))
    }
    if (nchar(raw_body, type = "bytes") > 4096L) {
      res$status <- 413L
      return(list(success = jsonlite::unbox(FALSE), error = jsonlite::unbox("Request body must be 4 KB or smaller.")))
    }

    body_data <- tryCatch({
      jsonlite::fromJSON(raw_body, simplifyVector = FALSE)
    }, error = function(e) {
      NULL
    })

    if (is.null(body_data)) {
      res$status <- 400L
      return(list(
        success = jsonlite::unbox(FALSE),
        error = jsonlite::unbox("Invalid JSON in request body.")
      ))
    }

    question_text <- body_data$question %||% ""
    if (!is.character(question_text) || !nzchar(trimws(question_text))) {
      res$status <- 400L
      return(list(
        success = jsonlite::unbox(FALSE),
        error = jsonlite::unbox("'question' field must be a non-empty string.")
      ))
    }

    if (query_contract_is_percentage_question(question_text)) {
      return(list(success = jsonlite::unbox(FALSE), status = jsonlite::unbox("unsupported"),
                  error_message = jsonlite::unbox("Percentage questions are not supported here.")))
    }

    parse_result <- preview_ask_the_stats_parse(question_text)
    parsed_contract <- if (isTRUE(parse_result$success) && identical(parse_result$status, "supported")) {
      query_contract_from_domestic_preview(parse_result)
    } else {
      NULL
    }
    response <- list(
      success = jsonlite::unbox(isTRUE(parse_result$success) && !inherits(parsed_contract, "query_contract_error")),
      status = if (inherits(parsed_contract, "query_contract_error")) jsonlite::unbox("unsupported") else if (is.null(parse_result$status)) NULL else jsonlite::unbox(parse_result$status),
      shape = if (is.null(parse_result$shape)) NULL else jsonlite::unbox(parse_result$shape),
      confidence = jsonlite::unbox(parse_result$confidence %||% "LOW"),
      confidence_score = jsonlite::unbox(parse_result$confidence_score %||% 0),
      contract_shape = if (is.null(parsed_contract) || inherits(parsed_contract, "query_contract_error")) NULL else jsonlite::unbox(parsed_contract$shape),
      parsed = if (is.null(parse_result$parsed)) NULL else record_to_scalars(parse_result$parsed),
      parsed_hints = if (is.null(parse_result$parsed_hints)) NULL else record_to_scalars(parse_result$parsed_hints),
      builder_prefill = if (is.null(parse_result$builder_prefill)) NULL else record_to_scalars(parse_result$builder_prefill),
      error_message = if (is.null(parse_result$error_message)) NULL else jsonlite::unbox(parse_result$error_message),
      error = if (is.null(parse_result$error_message)) NULL else jsonlite::unbox(parse_result$error_message)
    )
    return(response)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /home-venue-impact
#* @get /api/home-venue-impact
#* @serializer unboxedJSONNullNA
#* @summary Home venue impact summary
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
#* @param team_id Optional integer squad/team ID to filter team-perspective rows.
#* @param venue_name Optional exact venue name filter.
#* @param min_matches Minimum grouped matches required for inclusion (default 5, max 100).
#* @param limit Maximum grouped rows to return per table section (default 50, max 50).
function(season = "", seasons = "", team_id = "", venue_name = "", min_matches = "5", limit = "50", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    effective_seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    venue_name <- parse_optional_text(venue_name, "venue_name", max_length = 120L)
    min_matches <- parse_optional_int(min_matches, "min_matches", minimum = 1L, maximum = 100L) %||% 5L
    limit <- parse_limit(limit, default = 50L, maximum = 50L)

    summary <- with_statement_timeout(
      conn,
      home_venue_statement_timeout_ms(),
      fetch_home_venue_impact_summary(
        conn,
        seasons = effective_seasons,
        team_id = team_id,
        venue_name = venue_name,
        min_matches = min_matches,
        limit = limit
      )
    )

    list(
      filters = list(
        seasons = if (is.null(effective_seasons)) list() else as.list(as.integer(effective_seasons)),
        team_id = team_id,
        venue_name = venue_name %||% "",
        min_matches = min_matches,
        limit = limit
      ),
      league_summary = summary$league_summary,
      team_summary = rows_to_records(summary$team_summary),
      venue_summary = rows_to_records(summary$venue_summary),
      team_venue_summary = rows_to_records(summary$team_venue_summary)
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /home-venue-breakdown
#* @get /api/home-venue-breakdown
#* @serializer unboxedJSONNullNA
#* @summary Home venue stat breakdown
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
#* @param team_id Optional integer squad/team ID to filter team-perspective rows.
#* @param venue_name Optional exact venue name filter.
#* @param stat_groups Optional comma-separated stat groups. Supported groups: generalPlayTurnovers, contactPenalties, obstructionPenalties, penalties, heldBalls.
#* @param min_matches Minimum grouped matches required for inclusion (default 5, max 100).
#* @param limit Maximum grouped rows to return per table section (default 50, max 50).
function(season = "", seasons = "", team_id = "", venue_name = "", stat_groups = "", min_matches = "5", limit = "50", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    effective_seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    venue_name <- parse_optional_text(venue_name, "venue_name", max_length = 120L)
    stat_groups <- parse_optional_text(stat_groups, "stat_groups", max_length = 180L)
    min_matches <- parse_optional_int(min_matches, "min_matches", minimum = 1L, maximum = 100L) %||% 5L
    limit <- parse_limit(limit, default = 50L, maximum = 50L)

    summary <- with_statement_timeout(
      conn,
      home_venue_breakdown_statement_timeout_ms(),
      fetch_home_venue_breakdown(
        conn,
        seasons = effective_seasons,
        team_id = team_id,
        venue_name = venue_name,
        stat_groups = stat_groups,
        min_matches = min_matches,
        limit = limit
      )
    )

    list(
      filters = summary$filters,
      stat_summary = rows_to_records(summary$stat_summary),
      opposition_summary_overall = rows_to_records(summary$opposition_summary_overall),
      opposition_summary_by_stat = rows_to_records(summary$opposition_summary_by_stat),
      team_venue_stat_summary = rows_to_records(summary$team_venue_stat_summary)
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /nwar
#* @get /api/nwar
#* @summary Netball Wins Above Replacement leaderboard
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
#* @param team_id Optional integer squad/team ID to filter players.
#* @param era Optional era bucket: anzc (2008-2016) or ssn (2017+).
#* @param position_group Optional dominant position group: shooter, midcourt, or defender.
#* @param min_games Minimum qualifying matches for inclusion (default 5, max 100).
#* @param limit Maximum rows to return (default 50, max 100).
function(season = "", seasons = "", team_id = "", era = "", position_group = "", min_games = "5", limit = "50", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    explicit_seasons <- parse_season_filter(season, seasons)
    era <- parse_nwar_era(era)
    position_group <- parse_nwar_position_group(position_group)
    effective_seasons <- explicit_seasons %||% seasons_from_nwar_era(era)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    min_games <- parse_limit(min_games, default = 5L, maximum = 100L)
    limit <- parse_limit(limit, default = 50L, maximum = 100L)

    rows <- fetch_nwar_rows(
      conn,
      seasons = effective_seasons,
      team_id = team_id,
      min_games = min_games,
      limit = limit,
      position_group = position_group
    )
    list(data = rows_to_records(rows))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /scoreflow-game-records
#* @get /api/scoreflow-game-records
#* @serializer unboxedJSONNullNA
#* @summary Scoreflow game records — team-match level scoreflow analytics
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
#* @param team_id Optional integer squad ID to filter to that team's perspective rows.
#* @param opponent_id Optional integer squad ID to filter by the opposing team.
#* @param metric Metric to rank by. One of: comeback_deficit_points (default), largest_lead_points, deepest_deficit_points, seconds_leading, seconds_trailing, trailing_share.
#* @param scenario Optional scenario filter. One of: all (default), comeback_wins, won_trailing_most, trailed_most, wins.
#* @param limit Maximum rows to return (default 25, max 100).
function(season = "", seasons = "", team_id = "", opponent_id = "", metric = "", scenario = "", limit = "25", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }
  if (!has_match_scoreflow_summary(conn)) {
    return(scoreflow_table_unavailable(res))
  }

  tryCatch({
    effective_seasons <- parse_season_filter(season, seasons)
    team_id           <- parse_optional_int(team_id, "team_id", minimum = 1L)
    opponent_id       <- parse_optional_int(opponent_id, "opponent_id", minimum = 1L)
    metric            <- parse_scoreflow_metric(metric)
    scenario          <- parse_scoreflow_scenario(scenario)
    limit             <- parse_limit(limit, default = 25L, maximum = 100L)

    rows <- with_statement_timeout(
      conn,
      scoreflow_statement_timeout_ms(),
      fetch_scoreflow_game_records(
        conn,
        metric      = metric,
        scenario    = scenario,
        seasons     = effective_seasons,
        team_id     = team_id,
        opponent_id = opponent_id,
        limit       = limit
      )
    )

    list(
      filters = list(
        seasons     = if (is.null(effective_seasons)) list() else as.list(as.integer(effective_seasons)),
        team_id     = team_id,
        opponent_id = opponent_id,
        metric      = jsonlite::unbox(metric),
        scenario    = jsonlite::unbox(scenario),
        limit       = limit
      ),
      data = rows_to_records(rows)
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /scoreflow-team-summary
#* @get /api/scoreflow-team-summary
#* @serializer unboxedJSONNullNA
#* @summary Scoreflow team summary — per-team aggregates from match_scoreflow_summary
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
#* @param team_id Optional integer squad ID to restrict to a single team.
#* @param min_matches Minimum matches with scoreflow data for inclusion (default 1, max 200).
#* @param sort_by Aggregate column to rank by. One of: total_seconds_leading (default), total_seconds_trailing, games_led_most, games_trailed_most, comeback_wins, won_trailing_most, largest_comeback_win_points.
#* @param limit Maximum rows to return (default 20, max 50).
function(season = "", seasons = "", team_id = "", min_matches = "1", sort_by = "", limit = "20", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }
  if (!has_match_scoreflow_summary(conn)) {
    return(scoreflow_table_unavailable(res))
  }

  tryCatch({
    effective_seasons <- parse_season_filter(season, seasons)
    team_id     <- parse_optional_int(team_id, "team_id", minimum = 1L)
    min_matches <- parse_optional_int(min_matches, "min_matches", minimum = 1L, maximum = 200L) %||% 1L
    sort_by     <- parse_scoreflow_team_sort(sort_by)
    limit       <- parse_limit(limit, default = 20L, maximum = 50L)

    rows <- with_statement_timeout(
      conn,
      scoreflow_statement_timeout_ms(),
      fetch_scoreflow_team_summary(
        conn,
        seasons     = effective_seasons,
        team_id     = team_id,
        min_matches = min_matches,
        sort_by     = sort_by,
        limit       = limit
      )
    )

    list(
      filters = list(
        seasons     = if (is.null(effective_seasons)) list() else as.list(as.integer(effective_seasons)),
        team_id     = team_id,
        min_matches = min_matches,
        sort_by     = jsonlite::unbox(sort_by),
        limit       = limit
      ),
      data = rows_to_records(rows)
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /scoreflow-featured-records
#* @get /api/scoreflow-featured-records
#* @serializer unboxedJSONNullNA
#* @summary Scoreflow featured records — three curated cards for the archive homepage
#* @param season Optional single season year (overridden by seasons).
#* @param seasons Optional comma-separated season years.
#* @param team_id Optional integer squad ID to focus the featured cards on one club.
function(season = "", seasons = "", team_id = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }
  if (!has_match_scoreflow_summary(conn)) {
    return(scoreflow_table_unavailable(res))
  }

  tryCatch({
    effective_seasons <- parse_season_filter(season, seasons)
    team_id <- parse_optional_int(team_id, "team_id", minimum = 1L)
    list(
      filters = list(
        seasons = if (is.null(effective_seasons)) list() else as.list(as.integer(effective_seasons)),
        team_id = team_id
      ),
      data = with_statement_timeout(
        conn,
        scoreflow_statement_timeout_ms(),
        fetch_scoreflow_featured_records(conn, seasons = effective_seasons, team_id = team_id)
      )
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /league-composition-summary
#* @get /api/league-composition-summary
#* @serializer unboxedJSONNullNA
#* @summary League composition summary — per-season player count and demographic aggregates
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
function(season = "", seasons = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    effective_seasons <- parse_composition_seasons(season, seasons)
    if (!has_league_composition_summary(conn)) {
      return(json_error(res, 503, "League composition data is not yet available. The database requires a current build."))
    }
    query_league_composition_summary(conn, seasons = effective_seasons)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /league-composition-debut-bands
#* @get /api/league-composition-debut-bands
#* @serializer unboxedJSONNullNA
#* @summary League debut age bands — per-season debut age distribution for debutants
#* @param season Optional single season year (e.g. 2023). Overridden by seasons.
#* @param seasons Optional comma-separated season years (e.g. 2022,2023).
function(season = "", seasons = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    effective_seasons <- parse_composition_seasons(season, seasons)
    if (!has_league_composition_debut_bands(conn)) {
      return(json_error(res, 503, "League composition debut band data is not yet available. The database requires a current build."))
    }
    list(data = query_league_composition_debut_bands(conn, seasons = effective_seasons))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @post /ask-the-stats
#* @post /api/ask-the-stats
#* @serializer unboxedJSONNullNA
#* @summary Parse natural language netball question
#* @param question Natural language question (e.g. "How many goals did Vixens score in 2025?")
function(question = "", res) {
  if (!nzchar(question)) {
    return(json_error(res, 400, "Question text is required."))
  }
  if (nchar(question) > 500L) {
    return(json_error(res, 413L, "question must be 500 characters or fewer."))
  }
  
  tryCatch({
    result <- ask_the_stats_parse(question)
    
    if (!result$success) {
      return(list(
        success = FALSE,
        error = result$error,
        confidence = NULL
      ))
    }
    
    list(
      success = TRUE,
      error = NULL,
      confidence = result$confidence,
      parsed = result$parsed
    )
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/meta
#* @get /api/international/meta
function(res) {
  # Classification can change independently of the archive refresh.
  set_response_header(res, "Cache-Control", "no-store")
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International data not available."))
    }
    if (!international_scope_ready(conn)) {
      api_log("WARN", "db_international_scope_unavailable")
      return(json_error(res, 503, "The international archive scope is unavailable."))
    }

    read_version <- function() {
      rows <- tryCatch(query_rows(conn, "SELECT token FROM ask_stats_versions WHERE domain = 'international'", list()), error = function(error) error)
      if (inherits(rows, "error") || nrow(rows) != 1L || !ask_stats_valid_version(rows$token[[1L]])) return(NULL)
      rows$token[[1L]]
    }
    version <- read_version()
    if (is.null(version)) {
      api_log("WARN", "db_international_version_unavailable")
      return(json_error(res, 503, "The international archive generation is unavailable."))
    }
    cached <- .international_meta_cache[["meta"]]
    if (!is.null(cached) && identical(cached$conn, conn) && identical(cached$version, version) &&
        as.numeric(difftime(Sys.time(), cached$ts, units = "secs")) < 1800) {
      return(json_success(res, cached$payload))
    }
    payload <- with_statement_timeout(conn, meta_statement_timeout_ms(), fetch_international_meta(conn))
    if (!identical(version, read_version())) {
      return(json_error(res, 503, "The international archive changed. Please try again."))
    }
    .international_meta_cache[["meta"]] <- list(conn = conn, version = version, payload = payload, ts = Sys.time())
    json_success(res, payload)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* Answer supported questions from the international archive.
#* Returns unsupported instead of guessing when the question shape is not implemented.
#* @post /international/query
#* @post /api/international/query
#* @serializer boxedJSONNullNA
function(req, res) {
  if (!identical(tolower(req$REQUEST_METHOD %||% "POST"), "post")) {
    return(json_error(res, 405L, "Use POST with a JSON body."))
  }
  raw_body <- req$postBody %||% ""
  if (!nzchar(raw_body)) return(json_error(res, 400L, "Request body is required."))
  if (nchar(raw_body, type = "bytes") > 4096L) return(json_error(res, 413L, "Request body must be 4 KB or smaller."))
  body <- tryCatch(jsonlite::fromJSON(raw_body, simplifyVector = FALSE), error = function(error) NULL)
  if (!is.list(body) || is.null(names(body)) || anyDuplicated(names(body))) {
    return(json_error(res, 400L, "Request body must be a JSON object."))
  }
  question <- body$question %||% ""
  if (!is.character(question) || length(question) != 1L || is.na(question) || !nzchar(trimws(question))) {
    return(json_error(res, 400L, "question must be a non-empty string."))
  }
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    json_success(res, answer_international_query(conn, question))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/players
#* @get /api/international/players
function(search = "", limit = "2000", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_players(conn)) {
      return(json_error(res, 503, "International player data not available."))
    }
    
    limit <- parse_limit(limit, default = 2000L, maximum = 2000L)
    parsed_search <- parse_search(search, name = "search")

    has_participation <- has_international_player_match_participation(conn) && has_international_matches(conn)

    if (has_participation) {
      query <- paste(
        "SELECT p.player_id, p.player_name,",
        "  (SELECT CASE WHEN COUNT(DISTINCT s2.canonical_id) > 1 THEN 'Multiple nations'",
        "               ELSE COALESCE(MAX(t.squad_name), MIN(s2.nation)) END",
        "   FROM", international_participation_source(conn, "s2"),
        "   LEFT JOIN", international_public_teams_sql(), "ON t.squad_id = s2.canonical_id",
        "   WHERE s2.player_id = p.player_id) AS squad_name,",
        "  COUNT(DISTINCT s.match_id) AS matches_played",
        "FROM", international_public_players_sql("p"),
        "LEFT JOIN", international_participation_source(conn, "s"), "ON s.player_id = p.player_id",
        "WHERE 1 = 1"
      )
    } else {
      query <- paste(
        "SELECT player_id, player_name,",
        "  NULL AS squad_name,",
        "  0 AS matches_played",
        "FROM", international_public_players_sql("p"),
        "WHERE 1 = 1"
      )
    }
    params <- list()

    if (!is.null(parsed_search)) {
      # search_name is stored normalised (lowercase, letters and digits only).
      normalized_search <- normalize_player_search_name(parsed_search)
      if (!nzchar(normalized_search)) stop("search must include a searchable letter or digit.", call. = FALSE)
      params$search_pattern <- paste0("%", normalized_search, "%")
      query <- paste(query, if (has_participation) "AND p.search_name LIKE ?search_pattern"
                             else "AND search_name LIKE ?search_pattern")
    }

    if (has_participation) {
      query <- paste(query, "GROUP BY p.player_id, p.player_name")
    }

    order_col <- if (has_participation) "p.player_name" else "player_name"
    query <- paste(query, sprintf("ORDER BY %s LIMIT ?limit", order_col))
    params$limit <- limit

    json_success(res, list(players = query_rows(conn, query, params), coverage_note = jsonlite::unbox(international_player_coverage_note)))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/player-profile
#* @get /api/international/player-profile
function(player_id = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_players(conn)) {
      return(json_error(res, 503, "International player data not available."))
    }
    
    player_id <- parse_optional_int(player_id, "player_id", minimum = 1L)
    if (is.null(player_id)) {
      stop("player_id is required.", call. = FALSE)
    }

    player <- fetch_international_player_profile(conn, player_id)
    if (is.null(player) || nrow(player) == 0) {
      return(json_error(res, 404, "Player not found."))
    }

    stats_rows <- fetch_international_player_stats(conn, player_id)
    identity_row <- tryCatch(
      fetch_international_player_identity(conn, player_id),
      error = function(e) NULL
    )

    payload <- build_international_player_profile_payload(player, stats_rows, identity_row)
    json_success(res, payload)
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/leaders
#* @get /api/international/leaders
#* @serializer boxedJSONNullNA
function(type = "player", stat = "points", seasons = "", competitions = "", stat_mode = "total", ranking = "highest", limit = "12", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International data not available."))
    }
    
    limit <- parse_limit(limit, default = 12L, maximum = 100L)
    parsed_seasons <- parse_season_filter("", seasons)
    stat <- trimws(stat)
    parsed_stat_mode <- parse_metric(stat_mode, "stat_mode")
    parsed_ranking <- parse_ranking_mode(ranking, "ranking")
    parsed_competitions <- if (nzchar(trimws(competitions))) {
      Filter(nzchar, trimws(strsplit(competitions, ",", fixed = TRUE)[[1]]))
    } else {
      NULL
    }
    
    if (!nzchar(stat)) {
      stop("stat is required.", call. = FALSE)
    }

    if (identical(type, "player")) {
      leaders <- fetch_international_player_leaders(
        conn, seasons = parsed_seasons, stat = stat, limit = limit,
        stat_mode = parsed_stat_mode, ranking = parsed_ranking,
        competition_names = parsed_competitions
      )
      json_success(res, list(type = "player", stat = stat, stat_mode = parsed_stat_mode, ranking = parsed_ranking, leaders = leaders, coverage_note = jsonlite::unbox(international_player_coverage_note)))
    } else if (identical(type, "team")) {
      leaders <- fetch_international_team_leaders(
        conn, seasons = parsed_seasons, stat = stat, limit = limit,
        stat_mode = parsed_stat_mode, ranking = parsed_ranking,
        competition_names = parsed_competitions
      )
      result_mode <- if (identical(stat, international_pooled_team_stat)) "pooled" else parsed_stat_mode
      json_success(res, list(type = "team", stat = stat, stat_mode = result_mode, ranking = parsed_ranking, leaders = leaders, coverage_note = jsonlite::unbox(international_team_note(stat))))
    } else {
      stop("type must be 'player' or 'team'.", call. = FALSE)
    }
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

parse_international_competitions <- function(competitions = "") {
  if (nzchar(trimws(competitions))) {
    Filter(nzchar, trimws(strsplit(competitions, ",", fixed = TRUE)[[1]]))
  } else {
    NULL
  }
}

#* @get /international/season-totals-series
#* @get /api/international/season-totals-series
function(seasons = "", stat = "points", stat_mode = "total", competitions = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International data not available."))
    }

    parsed_seasons <- parse_season_filter("", seasons)
    parsed_stat_mode <- parse_metric(stat_mode, "stat_mode")
    parsed_competitions <- parse_international_competitions(competitions)
    stat <- trimws(stat)
    if (!nzchar(stat)) {
      stop("stat is required.", call. = FALSE)
    }

    rows <- fetch_international_season_totals_series(
      conn,
      seasons = parsed_seasons,
      stat = stat,
      competition_names = parsed_competitions
    )
    note <- if (identical(stat, international_pooled_team_stat)) international_team_shooting_season_note else if (identical(stat, "points")) international_team_points_coverage_note else international_team_season_coverage_note
    result_mode <- if (identical(stat, international_pooled_team_stat)) "pooled" else parsed_stat_mode
    json_success(res, list(data = apply_metric_value(rows, result_mode), coverage_note = jsonlite::unbox(note)))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/player-season-series
#* @get /api/international/player-season-series
#* @serializer boxedJSONNullNA
function(seasons = "", stat = "points", stat_mode = "total", ranking = "highest", limit = "10", competitions = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International data not available."))
    }

    parsed_seasons <- parse_season_filter("", seasons)
    parsed_stat_mode <- parse_metric(stat_mode, "stat_mode")
    parsed_ranking <- parse_ranking_mode(ranking, "ranking")
    parsed_competitions <- parse_international_competitions(competitions)
    limit <- parse_limit(limit, default = 10L, maximum = 10L)
    stat <- trimws(stat)
    if (!nzchar(stat)) {
      stop("stat is required.", call. = FALSE)
    }

    rows <- fetch_international_player_season_series(
      conn,
      seasons = parsed_seasons,
      stat = stat,
      stat_mode = parsed_stat_mode,
      ranking = parsed_ranking,
      limit = limit,
      competition_names = parsed_competitions
    )
    json_success(res, list(data = apply_metric_value(rows, parsed_stat_mode), coverage_note = jsonlite::unbox(international_player_coverage_note)))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/team-season-series
#* @get /api/international/team-season-series
function(seasons = "", stat = "points", stat_mode = "total", ranking = "highest", limit = "10", competitions = "", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International data not available."))
    }

    parsed_seasons <- parse_season_filter("", seasons)
    parsed_stat_mode <- parse_metric(stat_mode, "stat_mode")
    parsed_ranking <- parse_ranking_mode(ranking, "ranking")
    parsed_competitions <- parse_international_competitions(competitions)
    limit <- parse_limit(limit, default = 10L, maximum = 10L)
    stat <- trimws(stat)
    if (!nzchar(stat)) {
      stop("stat is required.", call. = FALSE)
    }

    rows <- fetch_international_team_season_series(
      conn,
      seasons = parsed_seasons,
      stat = stat,
      stat_mode = parsed_stat_mode,
      ranking = parsed_ranking,
      limit = limit,
      competition_names = parsed_competitions
    )
    result_mode <- if (identical(stat, international_pooled_team_stat)) "pooled" else parsed_stat_mode
    json_success(res, list(data = apply_metric_value(rows, result_mode), coverage_note = jsonlite::unbox(international_team_note(stat))))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @get /international/matches
#* @get /api/international/matches
function(season = "", seasons = "", limit = "20", res) {
  conn <- tryCatch(get_db_conn(), error = function(error) error)
  if (inherits(conn, "error")) {
    return(database_unavailable(res, conn))
  }

  tryCatch({
    if (!has_international_matches(conn)) {
      return(json_error(res, 503, "International match data not available."))
    }
    
    limit <- parse_limit(limit, default = 20L, maximum = 200L)

    # seasons= (comma-separated, plural) takes priority; fall back to season= (singular, legacy)
    seasons_param <- if (nzchar(trimws(seasons))) seasons else season
    parsed_seasons <- parse_season_filter("", seasons_param)

    if (!is.null(parsed_seasons) && length(parsed_seasons) > 0) {
      matches <- fetch_international_matches_filtered(conn, seasons = parsed_seasons, limit = limit)
    } else {
      matches <- fetch_recent_international_matches(conn, limit = limit)
    }
    
    json_success(res, list(matches = matches))
  }, error = function(error) {
    handle_request_error(error, res)
  })
}

#* @plumber
function(pr) {
  # plumber parses JSON bodies before the handlers run; report malformed ones as 400, not 500.
  pr$setErrorHandler(function(req, res, err) {
    print(err)
    res$serializer <- plumber::serializer_unboxed_json()
    if (grepl("lexical error|parse error|premature EOF|trailing garbage|invalid char in json", conditionMessage(err))) {
      res$status <- 400L
      return(list(error = "Request body must be valid JSON."))
    }
    res$status <- 500L
    list(error = "500 - Internal server error")
  })

  # Startup warmup: populate in-process caches before the first request arrives.
  # Runs synchronously during process startup. Adds ~2-4s to cold-start time
  # but eliminates the first-hit DB penalty for the most common endpoints.
  tryCatch({
    conn <- get_db_conn()

    available_stats(conn, "player_period_stats")
    available_stats(conn, "team_period_stats")
    team_alias_lookup(conn)
    has_player_match_stats(conn)

    # Pre-warm /meta cache (called on every page load)
    meta_ok <- tryCatch({
      payload <- with_statement_timeout(conn, meta_statement_timeout_ms(), build_meta_payload(conn))
      .meta_cache[["meta"]] <- list(payload = payload, ts = Sys.time())
      TRUE
    }, error = function(e) FALSE)

    # Pre-warm the latest round summary (most-visited page after home)
    build_round_summary_payload(conn, season = NULL, round = NULL)

    # Pre-warm round preview for the upcoming round page
    build_round_preview_payload(conn, season = NULL)

    api_log("INFO", "startup_warmup_complete", meta_ok = meta_ok)
  }, error = function(e) {
    api_log("WARN", "startup_warmup_failed",
            error_class = class(e)[[1]], error_message = substr(conditionMessage(e), 1L, 200L))
  })
}
