repo_root <- function() {
  getOption(
    "netballstats.repo_root",
    normalizePath(file.path(getwd()), mustWork = FALSE)
  )
}

if (!exists("STAT_ALIAS_DEFINITIONS", inherits = TRUE)) {
  source(file.path(repo_root(), "R", "stat_aliases.R"), local = TRUE)
}
if (!exists("validate_query_contract", mode = "function")) {
  source(file.path(repo_root(), "R", "query_contract.R"), local = TRUE)
}
if (!exists("calculate_player_fantasy_scoring_points", mode = "function")) {
  source(file.path(repo_root(), "R", "scoring.R"), local = TRUE)
}

resolve_request_client_key <- function(raw_forwarded, remote_addr) {
  if (is.null(raw_forwarded) || length(raw_forwarded) == 0L || all(is.na(raw_forwarded))) {
    raw_forwarded <- ""
  }

  if (is.null(remote_addr) || length(remote_addr) == 0L || all(is.na(remote_addr))) {
    remote_addr <- "unknown"
  }

  raw_forwarded <- as.character(raw_forwarded)[[1]]
  remote_addr <- as.character(remote_addr)[[1]]
  if (!nzchar(trimws(remote_addr))) {
    remote_addr <- "unknown"
  }

  if (nzchar(raw_forwarded)) {
    forwarded_token <- trimws(strsplit(raw_forwarded, ",", fixed = TRUE)[[1]][[1]])
    if (nzchar(forwarded_token)) {
      return(forwarded_token)
    }
  }

  remote_addr
}

resolve_stats_request_client_ip <- function(req) {
  if (is.null(req) || !is.list(req)) {
    return("unknown")
  }

  remote_addr <- trimws(as.character(req$REMOTE_ADDR %||% "unknown")[[1]])
  if (!nzchar(remote_addr)) remote_addr <- "unknown"

  trusted_proxies <- trimws(strsplit(Sys.getenv("NETBALL_STATS_TRUSTED_PROXY_IPS", ""), ",", fixed = TRUE)[[1]])
  trusted_proxies <- trusted_proxies[nzchar(trusted_proxies)]
  if (remote_addr %in% trusted_proxies) {
    return(resolve_request_client_key(req$HTTP_X_FORWARDED_FOR, remote_addr))
  }

  remote_addr
}

anonymize_client_ip <- function(raw_ip) {
  ip <- trimws(as.character(raw_ip %||% "")[[1]])
  if (!nzchar(ip) || identical(ip, "unknown") || identical(ip, "0.0.0.0")) {
    return("")
  }

  if (grepl("^\\d+\\.\\d+\\.\\d+\\.\\d+$", ip)) {
    return(sub("(\\d+\\.\\d+\\.\\d+\\.)\\d+", "\\10", ip))
  }

  if (grepl(":", ip)) {
    ip <- sub("%[^%]*$", "", ip)
    ip <- sub("^\\[", "", sub("\\]$", "", ip))
    if (grepl("^::ffff:\\d+\\.\\d+\\.\\d+\\.\\d+$", ip, ignore.case = TRUE)) {
      ipv4 <- sub("^::ffff:", "", ip, ignore.case = TRUE)
      return(paste0("::ffff:", anonymize_client_ip(ipv4)))
    }

    if (grepl("\\.", ip)) {
      ipv4_match <- regexec("(\\d+\\.\\d+\\.\\d+\\.\\d+)$", ip, perl = TRUE)
      ipv4_match <- regmatches(ip, ipv4_match)[[1]]
      if (length(ipv4_match) == 2L) {
        octets <- suppressWarnings(as.integer(strsplit(ipv4_match[[2]], "\\.", fixed = FALSE)[[1]]))
        if (length(octets) == 4L && all(!is.na(octets) & octets >= 0L & octets <= 255L)) {
          ip <- paste0(
            sub("\\d+\\.\\d+\\.\\d+\\.\\d+$", "", ip),
            sprintf("%x:%x", octets[[1]] * 256L + octets[[2]], octets[[3]] * 256L + octets[[4]])
          )
        } else {
          return("")
        }
      }
    }

    has_double_colon <- grepl("::", ip, fixed = TRUE)
    if (has_double_colon) {
      pieces <- strsplit(ip, "::", fixed = TRUE)[[1]]
      left <- if (startsWith(ip, "::")) character() else strsplit(pieces[[1]], ":", fixed = TRUE)[[1]]
      right <- if (endsWith(ip, "::")) character() else {
        right_text <- if (length(pieces) >= 2L) pieces[[2]] else ""
        if (nzchar(right_text)) strsplit(right_text, ":", fixed = TRUE)[[1]] else character()
      }
      missing <- 8L - length(left) - length(right)
      if (missing < 1L) {
        return("")
      }
      groups <- c(left, rep("0", missing), right)
    } else {
      groups <- strsplit(ip, ":", fixed = TRUE)[[1]]
    }

    if (length(groups) != 8L || any(!grepl("^[0-9A-Fa-f]{1,4}$", groups))) {
      return("")
    }

    return(paste0(c(head(groups, 3L), rep("0", 5L)), collapse = ":"))
  }

  ip
}

resolve_telemetry_client_ip <- function(req) {
  anonymize_client_ip(resolve_stats_request_client_ip(req))
}

DEFAULT_TEAM_STATS <- c(
  "attempt_from_zone1", "attempt_from_zone2", "attempts1", "attempts2",
  "badHands", "badPasses", "blocked", "blocks", "breaks",
  "centrePassReceives", "contactPenalties",
  "deflections", "deflectionWithGain", "deflectionWithNoGain",
  "disposals", "feedWithAttempt", "feeds", "gain", "generalPlayTurnovers",
  "goal1", "goal2", "goal_from_zone1", "goal_from_zone2",
  "goalAssists", "goalAttempts", "goalMisses", "goals",
  "goalsFromCentrePass", "goalsFromGain", "goalsFromTurnovers",
  "intercepts", "interceptPassThrown", "missedGoalTurnover",
  "netPoints", "obstructionPenalties", "offsides", "passes", "penalties",
  "pickups", "points", "possessionChanges", "possessions", "rebounds",
  "secondPhaseReceive", "timeInPossession", "tossUpWin",
  "turnoverHeld", "unforcedTurnovers"
)

DEFAULT_PLAYER_STATS <- c(
  "attempt_from_zone1", "attempt_from_zone2", "attempts1", "attempts2",
  "badHands", "badPasses", "blocked", "blocks", "breaks",
  "centrePassReceives", "contactPenalties",
  "defensiveRebounds", "deflections", "deflectionWithGain", "deflectionWithNoGain",
  "disposals", "feedWithAttempt", "feeds", "gain", "gamesPlayed",
  "generalPlayTurnovers", "goal1", "goal2",
  "goal_from_zone1", "goal_from_zone2",
  "goalAssists", "goalAttempts", "goalMisses", "goals", "intercepts",
  "interceptPassThrown", "minutesPlayed", "missedGoalTurnover", "netPoints",
  "obstructionPenalties", "offsides", "offensiveRebounds", "passes", "penalties",
  "pickups", "points", "possessionChanges", "possessions", "quartersPlayed", "rebounds",
  "secondPhaseReceive", "tossUpWin", "turnoverHeld", "unforcedTurnovers"
)

TEAM_STAT_QUERY_ALIASES <- c(
  goal1 = "goal_from_zone1",
  goal2 = "goal_from_zone2"
)

canonical_team_query_stat <- function(stat) {
  if (is.null(stat) || !length(stat)) {
    return(stat)
  }

  mapped <- unname(TEAM_STAT_QUERY_ALIASES[as.character(stat)[[1]]])
  if (is.null(mapped) || !length(mapped) || is.na(mapped) || !nzchar(mapped)) {
    return(stat)
  }

  mapped
}

QUERY_STAT_DEFINITIONS <- lapply(STAT_ALIAS_DEFINITIONS, function(definition) {
  out <- list(label = definition$label, aliases = definition$aliases)
  if (isTRUE(definition$team_only)) out$team_only <- TRUE
  out
})

# Match-derived team stats from scores (not Champion Data period stats).
MATCH_DERIVED_TEAM_STATS <- c("wins", "losses", "draws", "pointsAgainst", "ladderPosition")
TEAM_OUTCOME_STATS <- c("wins", "losses", "draws")

is_match_derived_team_stat <- function(stat) {
  !is.null(stat) && length(stat) && as.character(stat)[[1]] %in% MATCH_DERIVED_TEAM_STATS
}

is_team_points_stat <- function(stat) {
  !is.null(stat) && length(stat) && identical(as.character(stat)[[1]], "points")
}

is_match_result_team_stat <- function(stat) {
  is_match_derived_team_stat(stat) || is_team_points_stat(stat)
}

is_team_outcome_stat <- function(stat) {
  !is.null(stat) && length(stat) && as.character(stat)[[1]] %in% TEAM_OUTCOME_STATS
}

is_ladder_position_stat <- function(stat) {
  identical(as.character(stat %||% "")[[1]], "ladderPosition")
}

QUERY_COMPARISON_DEFINITIONS <- list(
  gte = list(label = "at least", sql = ">="),
  gt = list(label = "more than", sql = ">"),
  lte = list(label = "at most", sql = "<="),
  lt = list(label = "fewer than", sql = "<"),
  eq = list(label = "exactly", sql = "=")
)

QUERY_SUPPORTED_EXAMPLES <- c(
  "How many times has Fowler scored 50 goals or more against the Vixens?",
  "What is Fowler's highest goals total against the Swifts?",
  "Which players scored 40+ goals in 2025?",
  "How many times have the Swifts scored 70 goals or more against the Vixens?",
  "Which teams scored 70+ goals in 2025?"
)

open_db <- function() {
  open_database_connection()
}

# Persistent connection reused across requests (R Plumber is single-threaded,
# so a single connection is safe).  Falls back to a fresh connect if the
# existing connection has been closed by an idle timeout or DB failover.
.persistent_conn <- NULL

# Get or re-establish persistent database connection
# Maintains a single persistent connection object (.persistent_conn) to avoid connection overhead
# Validates connection is still valid before returning; reconnects if needed (handles DB failover/idle timeout)
# @return Valid DBI database connection object
# @note Uses global .persistent_conn variable for connection pooling
get_db_conn <- function() {
  # dbIsValid() only checks the local handle, so probe the server to notice a
  # restarted or failed-over database.
  if (!is.null(.persistent_conn) && DBI::dbIsValid(.persistent_conn) &&
      !inherits(tryCatch(DBI::dbGetQuery(.persistent_conn, "SELECT 1"), error = function(e) e), "error")) {
    return(.persistent_conn)
  }
  reset_db_conn()
  .persistent_conn <<- open_database_connection()
  .persistent_conn
}

# Drop the shared connection so the next get_db_conn() reconnects.
reset_db_conn <- function() {
  if (!is.null(.persistent_conn)) {
    tryCatch(DBI::dbDisconnect(.persistent_conn), error = function(e) NULL)
    .persistent_conn <<- NULL
  }
  invisible(NULL)
}

# plumber's res$setHeader() appends; overwrite so one header name has one value.
set_response_header <- function(res, name, value) {
  res$headers[[name]] <- value
  invisible(res)
}

json_success <- function(res, data) {
  res$status <- 200L
  data
}

json_error <- function(res, status, message) {
  res$status <- status
  set_response_header(res, "Cache-Control", "no-store")
  list(error = jsonlite::unbox(as.character(message)[[1]]))
}

parse_optional_int <- function(value, name, minimum = NULL, maximum = NULL) {
  if (is.null(value) || length(value) == 0L || all(is.na(value))) {
    return(NULL)
  }

  value <- trimws(as.character(value[[1]]))
  if (!nzchar(value)) {
    return(NULL)
  }

  if (!grepl("^[0-9]+$", value)) {
    stop(name, " must contain digits only.", call. = FALSE)
  }

  parsed <- as.integer(value)
  if (!is.null(minimum) && parsed < minimum) {
    stop(name, " must be at least ", minimum, ".", call. = FALSE)
  }
  if (!is.null(maximum) && parsed > maximum) {
    stop(name, " must be at most ", maximum, ".", call. = FALSE)
  }

  parsed
}

parse_optional_int_vector <- function(value, name, minimum = NULL, maximum = NULL, max_items = 20L) {
  if (is.null(value) || length(value) == 0L || all(is.na(value))) {
    return(NULL)
  }

  value <- trimws(as.character(value))
  if (!length(value) || !any(nzchar(value))) {
    return(NULL)
  }

  parts <- trimws(strsplit(value, ",", fixed = TRUE)[[1]])
  parts <- parts[nzchar(parts)]
  if (!length(parts)) {
    return(NULL)
  }
  if (length(parts) > max_items) {
    stop(name, " must contain ", max_items, " values or fewer.", call. = FALSE)
  }

  parsed <- vapply(
    parts,
    parse_optional_int,
    integer(1),
    name = name,
    minimum = minimum,
    maximum = maximum
  )
  unique(parsed)
}

parse_season_filter <- function(season = "", seasons = "") {
  parsed_seasons <- parse_optional_int_vector(
    seasons,
    "seasons",
    minimum = 2008L,
    maximum = 2100L,
    max_items = 20L
  )
  if (!is.null(parsed_seasons)) {
    return(parsed_seasons)
  }

  parsed_season <- parse_optional_int(season, "season", minimum = 2008L, maximum = 2100L)
  if (is.null(parsed_season)) {
    return(NULL)
  }

  c(parsed_season)
}

parse_nwar_era <- function(value = "", name = "era") {
  if (is.null(value) || !nzchar(trimws(value))) {
    return(NULL)
  }

  parsed <- tolower(trimws(value))
  if (!parsed %in% c("anzc", "ssn")) {
    stop(name, " must be one of anzc or ssn.", call. = FALSE)
  }

  parsed
}

# Safely coerce season parameter(s) to integer, handling empty vectors and NA values
# Prevents crashes from accessing [[1]] on empty vectors
# @param seasons Vector of season values (or NULL)
# @param multiple If TRUE, return full vector as integer; if FALSE, return first element as integer
# @return Integer or integer vector, or NULL if seasons is invalid
# @examples
#  coerce_seasons(c()) # Returns NULL (safe, doesn't crash)
#  coerce_seasons(NA) # Returns NULL
#  coerce_seasons(2023, multiple = FALSE) # Returns 2023L
#  coerce_seasons(c(2022, 2023), multiple = TRUE) # Returns c(2022L, 2023L)
coerce_seasons <- function(seasons, multiple = FALSE) {
  # Check for NULL or empty vector first (no [[1]] access)
  if (is.null(seasons) || length(seasons) == 0L) {
    return(NULL)
  }
  
  # Check if first element is NA
  if (is.na(seasons[[1]])) {
    return(NULL)
  }
  
  # Convert to integer based on multiple parameter
  if (isTRUE(multiple)) {
    as.integer(seasons)
  } else {
    as.integer(seasons[[1]])
  }
}

# Build SQL expression for goals stat (goal1 + 2 * goal2)
# Centralizes goals logic to avoid duplication across multiple builder functions
# @param pms1_alias Table alias for goal1 values (default: "pms1")
# @param pms2_alias Table alias for goal2 values (default: "pms2")
# @return SQL expression string for goals calculation
# @examples
#  build_goals_stat_expression("pms1", "pms2")
#  # Returns: "(pms1.match_value + 2 * COALESCE(pms2.match_value, 0))"
build_goals_stat_expression <- function(pms1_alias = "pms1", pms2_alias = "pms2") {
  sprintf(
    "(%s.match_value + 2 * COALESCE(%s.match_value, 0))",
    pms1_alias,
    pms2_alias
  )
}

parse_nwar_position_group <- function(value = "", name = "position_group") {
  if (is.null(value) || !nzchar(trimws(value))) {
    return(NULL)
  }

  parsed <- tolower(trimws(value))
  choices <- c(
    shooter = "Shooter",
    midcourt = "Midcourt",
    defender = "Defender"
  )
  if (!parsed %in% names(choices)) {
    stop(name, " must be one of shooter, midcourt, or defender.", call. = FALSE)
  }

  unname(choices[[parsed]])
}

seasons_from_nwar_era <- function(era) {
  if (is.null(era)) {
    return(NULL)
  }
  if (identical(era, "anzc")) {
    return(2008L:2016L)
  }
  if (identical(era, "ssn")) {
    return(2017L:2100L)
  }

  stop("Unsupported nWAR era.", call. = FALSE)
}

parse_limit <- function(value, default = 20L, maximum = 100L) {
  if (is.null(value) || !nzchar(value)) {
    return(default)
  }

  parsed <- parse_optional_int(value, "limit", minimum = 1L, maximum = maximum)
  parsed %||% default
}

parse_metric <- function(value = "", name = "metric") {
  if (is.null(value) || !nzchar(trimws(value))) {
    return("total")
  }

  parsed <- tolower(trimws(value))
  if (!parsed %in% c("total", "average")) {
    stop(name, " must be either total or average.", call. = FALSE)
  }

  parsed
}

parse_ranking_mode <- function(value = "", name = "ranking") {
  if (is.null(value) || !nzchar(trimws(value))) {
    return("highest")
  }

  parsed <- tolower(trimws(value))
  if (parsed %in% c("highest", "desc", "descending", "top")) {
    return("highest")
  }
  if (parsed %in% c("lowest", "asc", "ascending", "bottom")) {
    return("lowest")
  }

  stop(name, " must be either highest or lowest.", call. = FALSE)
}

ranking_order_sql <- function(ranking_mode = "highest") {
  if (identical(ranking_mode, "lowest")) "ASC" else "DESC"
}

parse_search <- function(value, name = "search", max_length = 80L) {
  if (is.null(value) || !nzchar(trimws(value))) {
    return(NULL)
  }

  trimmed <- trimws(value)
  if (nchar(trimmed) > max_length) {
    stop(name, " must be ", max_length, " characters or fewer.", call. = FALSE)
  }

  if (grepl("[^A-Za-z0-9 .'-]", trimmed)) {
    stop(name, " contains unsupported characters.", call. = FALSE)
  }
  if (!grepl("[A-Za-z0-9]", trimmed)) {
    stop(name, " must include at least one letter or digit.", call. = FALSE)
  }

  trimmed
}

parse_optional_text <- function(value, name, max_length = 120L) {
  if (is.null(value) || length(value) == 0L || all(is.na(value))) {
    return(NULL)
  }

  trimmed <- trimws(as.character(value[[1]]))
  if (!nzchar(trimmed)) {
    return(NULL)
  }
  if (nchar(trimmed) > max_length) {
    stop(name, " must be ", max_length, " characters or fewer.", call. = FALSE)
  }
  if (grepl("[[:cntrl:]]", trimmed)) {
    stop(name, " contains unsupported characters.", call. = FALSE)
  }

  trimmed
}

normalize_stat_catalog <- function(values) {
  normalized <- as.character(values %||% character())
  normalized <- normalized[!is.na(normalized)]
  normalized <- trimws(normalized)
  sort(unique(normalized[nzchar(normalized)]))
}

stat_catalog_metadata_entries <- function(team_stats, player_stats) {
  data.frame(
    key = c("team_stats_json", "player_stats_json"),
    value = c(
      jsonlite::toJSON(normalize_stat_catalog(team_stats), auto_unbox = TRUE),
      jsonlite::toJSON(normalize_stat_catalog(player_stats), auto_unbox = TRUE)
    ),
    stringsAsFactors = FALSE
  )
}

metadata_stat_catalog <- function(metadata_map, key, fallback) {
  raw_value <- if (key %in% names(metadata_map)) metadata_map[[key]] else ""
  if (!nzchar(raw_value)) {
    return(normalize_stat_catalog(fallback))
  }

  parsed <- tryCatch(
    jsonlite::fromJSON(raw_value, simplifyVector = TRUE),
    error = function(error) NULL
  )
  normalized <- normalize_stat_catalog(parsed)
  if (length(normalized)) {
    return(normalized)
  }

  normalize_stat_catalog(fallback)
}

normalize_player_search_name <- function(value) {
  if (is.null(value)) {
    return(NULL)
  }

  normalized <- iconv(as.character(value), to = "ASCII//TRANSLIT")
  normalized[is.na(normalized)] <- as.character(value)[is.na(normalized)]
  normalized <- tolower(normalized)
  normalized <- gsub("[^a-z0-9]+", "", normalized)
  normalized
}

# Safe SQL interpolation helper using DBI::sqlInterpolate for parameterized queries
# This prevents SQL injection by separating SQL structure from parameters
# @param conn Database connection object
# @param query SQL query template with ? placeholders for parameters
# @param params Named list of parameter values (default: empty list)
# @return Interpolated SQL string with parameters safely embedded
sql_interpolate_safe <- function(conn, query, params = list()) {
  do.call(DBI::sqlInterpolate, c(list(conn, query), params))
}

# Execute a SQL query and return results as a data.frame
# Always uses parameterized queries via sql_interpolate_safe() to prevent SQL injection
# @param conn Database connection object
# @param query SQL query template with ? placeholders
# @param params Named list of parameter values (default: empty list)
# @return Data frame with query results (empty data.frame if no rows)
query_rows <- function(conn, query, params = list()) {
  DBI::dbGetQuery(conn, sql_interpolate_safe(conn, query, params))
}

normalize_record_value <- function(value) {
  if (is.null(value) || length(value) == 0L || (length(value) == 1L && is.na(value))) {
    return(NULL)
  }

  if (inherits(value, "POSIXt")) {
    return(format(value, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  }

  if (inherits(value, "Date")) {
    return(format(value, "%Y-%m-%d"))
  }

  if (is.factor(value)) {
    return(as.character(value))
  }

  unname(value)
}

row_to_record <- function(rows, index) {
  setNames(
    lapply(rows, function(column) normalize_record_value(column[[index]])),
    names(rows)
  )
}

# NOTE: rows_to_records is defined in plumber.R (with jsonlite::unbox support)
# and overrides this file at runtime. Do not add a second definition here.

# Build parameterized IN clause safely for integer values
# Generates placeholders for a list of integer values and adds them to the params list
# This ensures SQL safety for dynamic IN clauses without string concatenation
# Example: column_name="season", values=c(2022, 2023, 2024) generates "season IN (?season_1, ?season_2, ?season_3)"
# @param query Current SQL query string to append to
# @param params Current params list (will be updated with new values)
# @param column_name Database column name for the IN clause
# @param values Integer vector of values to filter on (NULL/empty returns unchanged query)
# @param prefix String prefix for parameter names (e.g., "season" → "season_1", "season_2", etc)
# @return List with updated query and params
append_integer_in_filter <- function(query, params, column_name, values, prefix) {
  # NULL means "no filter". An empty vector means "no value is allowed", so it must
  # match nothing rather than silently widening the query to every row.
  if (is.null(values)) {
    return(list(query = query, params = params))
  }
  if (!length(values)) {
    return(list(query = paste0(query, " AND 1 = 0"), params = params))
  }

  placeholders <- character(length(values))
  for (index in seq_along(values)) {
    key <- sprintf("%s_%s", prefix, index)
    placeholders[[index]] <- paste0("?", key)
    params[[key]] <- values[[index]]
  }

  list(
    query = paste0(query, " AND ", column_name, " IN (", paste(placeholders, collapse = ", "), ")"),
    params = params
  )
}

apply_match_filters <- function(query, params, seasons = NULL, team_id = NULL, round_number = NULL, completed_only = FALSE) {
  season_filter <- append_integer_in_filter(query, params, "season", seasons, "season")
  query <- season_filter$query
  params <- season_filter$params

  if (isTRUE(completed_only)) {
    query <- paste0(query, " AND home_score IS NOT NULL AND away_score IS NOT NULL")
  }

  if (!is.null(team_id)) {
    query <- paste0(query, " AND (home_squad_id = ?team_id OR away_squad_id = ?team_id)")
    params$team_id <- team_id
  }
  if (!is.null(round_number)) {
    query <- paste0(query, " AND round_number = ?round_number")
    params$round_number <- round_number
  }

  list(query = query, params = params)
}

apply_stat_filters <- function(query, params, seasons = NULL, team_id = NULL, round_number = NULL, table_alias = NULL) {
  qualify_column <- function(column_name) {
    if (is.null(table_alias) || !nzchar(table_alias)) {
      return(column_name)
    }

    paste0(table_alias, ".", column_name)
  }

  season_filter <- append_integer_in_filter(query, params, qualify_column("season"), seasons, "season")
  query <- season_filter$query
  params <- season_filter$params

  if (!is.null(team_id)) {
    query <- paste0(query, " AND ", qualify_column("squad_id"), " = ?team_id")
    params$team_id <- team_id
  }
  if (!is.null(round_number)) {
    query <- paste0(query, " AND ", qualify_column("round_number"), " = ?round_number")
    params$round_number <- round_number
  }

  list(query = query, params = params)
}

opponent_name_sql <- function(subject_squad_column, aggregate = FALSE) {
  expr <- paste0(
    "CASE WHEN matches.home_squad_id = ", subject_squad_column,
    " THEN matches.away_squad_name ELSE matches.home_squad_name END"
  )

  if (isTRUE(aggregate)) {
    return(paste0("MAX(", expr, ")"))
  }

  expr
}

opponent_id_sql <- function(subject_squad_column) {
  paste0(
    "CASE WHEN matches.home_squad_id = ", subject_squad_column,
    " THEN matches.away_squad_id ELSE matches.home_squad_id END"
  )
}

validate_sql_identifier <- function(value, name = "identifier") {
  if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", value)) {
    stop(name, " must start with a letter and contain only letters, digits, and underscores.", call. = FALSE)
  }
}

.stat_catalog_cache <- new.env(parent = emptyenv())

available_stats <- function(conn, table_name) {
  validate_sql_identifier(table_name, "table_name")
  revision <- archive_data_revision(conn)
  cached <- .stat_catalog_cache[[table_name]]
  if (!is.null(cached) && identical(cached$revision, revision)) {
    return(cached$values)
  }

  result <- query_rows(
    conn,
    sprintf(
      "SELECT DISTINCT stat FROM %s WHERE value_number IS NOT NULL ORDER BY stat",
      table_name
    )
  )$stat
  .stat_catalog_cache[[table_name]] <- list(revision = revision, values = result)
  result
}

validate_stat <- function(conn, table_name, stat, default_stat = "points") {
  chosen <- stat %||% default_stat
  if (any(query_contract_is_percentage_stat(chosen))) {
    stop("Percentage statistics need a verified aggregation.", call. = FALSE)
  }
  # Fast path: validate against compile-time constants to avoid a DB round-trip
  # for all common stats (covers >95% of requests without touching the DB).
  known <- if (grepl("player", table_name, fixed = TRUE)) DEFAULT_PLAYER_STATS else DEFAULT_TEAM_STATS
  if (chosen %in% known) return(chosen)

  # Slow path: full DB lookup for any stat not in the compile-time list.
  stats <- available_stats(conn, table_name)
  if (!length(stats)) {
    stop("No numeric stats are available in ", table_name, ".", call. = FALSE)
  }
  if (!chosen %in% stats) {
    stop("Unsupported stat: ", chosen, ".", call. = FALSE)
  }
  chosen
}

apply_metric_value <- function(rows, metric) {
  rows$metric <- rep(metric, nrow(rows))
  if (!nrow(rows)) {
    rows$value <- numeric(0)
    return(rows)
  }

  rows$value <- if (identical(metric, "average")) rows$average_value else rows$total_value
  rows
}

apply_player_search_filter <- function(query, params, search, player_id_expr = "stats.player_id") {
  parsed_search <- parse_search(search, name = "search")
  if (is.null(parsed_search)) {
    return(list(query = query, params = params))
  }

  normalized_search <- normalize_player_search_name(parsed_search)
  params$search <- paste0("%", normalized_search, "%")

  list(
    query = paste0(
      query,
      " AND EXISTS (",
      "SELECT 1 FROM player_aliases",
      " WHERE player_aliases.player_id = ", player_id_expr,
      " AND player_aliases.alias_search_name LIKE ?search",
      ")"
    ),
    params = params
  )
}

allowed_origins <- function() {
  value <- Sys.getenv(
    "NETBALL_STATS_ALLOWED_ORIGINS",
    "http://127.0.0.1:4173,http://localhost:4173"
  )
  unique(trimws(strsplit(value, ",", fixed = TRUE)[[1]]))
}

query_examples <- function() {
  QUERY_SUPPORTED_EXAMPLES
}

query_error_payload <- function(status, question, reason, candidates = NULL) {
  payload <- list(
    status = jsonlite::unbox(status),
    question = jsonlite::unbox(question),
    reason = jsonlite::unbox(reason),
    examples = query_examples()
  )

  if (!is.null(candidates) && length(candidates)) {
    payload$candidates <- candidates
  }

  payload
}

pretty_stat_label <- function(stat) {
  if (is.null(stat) || !nzchar(stat)) {
    return("")
  }

  label <- QUERY_STAT_DEFINITIONS[[stat]]$label %||% ""
  if (nzchar(label)) {
    return(label)
  }

  label <- gsub("([a-z0-9])([A-Z])", "\\1 \\2", stat, perl = TRUE)
  label <- gsub("_", " ", label, fixed = TRUE)
  tools::toTitleCase(label)
}

query_stat_label <- function(stat) {
  pretty_stat_label(stat)
}

query_comparison_label <- function(comparison) {
  QUERY_COMPARISON_DEFINITIONS[[comparison]]$label %||% comparison
}

query_comparison_sql <- function(comparison) {
  QUERY_COMPARISON_DEFINITIONS[[comparison]]$sql %||% "="
}

escape_regex <- function(value) {
  gsub("([][{}()+*^$|\\\\?.])", "\\\\\\1", value)
}

normalize_query_phrase <- function(value, keep_spaces = TRUE) {
  if (is.null(value)) {
    return("")
  }

  normalized <- iconv(as.character(value), to = "ASCII//TRANSLIT")
  normalized[is.na(normalized)] <- as.character(value)[is.na(normalized)]
  normalized <- tolower(normalized)
  normalized <- gsub("&", " and ", normalized, fixed = TRUE)
  normalized <- gsub("[^a-z0-9+ ]+", " ", normalized)
  normalized <- gsub("\\s+", " ", trimws(normalized))

  if (!keep_spaces) {
    normalized <- gsub(" ", "", normalized, fixed = TRUE)
  }

  normalized
}

parse_query_question <- function(value, max_length = 220L) {
  if (is.null(value) || !nzchar(trimws(value))) {
    stop("question is required.", call. = FALSE)
  }

  trimmed <- trimws(value)
  if (nchar(trimmed) > max_length) {
    stop("question must be 220 characters or fewer.", call. = FALSE)
  }
  if (!grepl("[A-Za-z0-9]", trimmed)) {
    stop("question must include at least one letter or digit.", call. = FALSE)
  }

  trimmed
}

extract_first_capture <- function(value, pattern) {
  matched <- regexec(pattern, value, perl = TRUE)
  groups <- regmatches(value, matched)[[1]]
  if (length(groups) < 2L) {
    return(NULL)
  }

  capture <- trimws(groups[[2]])
  if (!nzchar(capture)) {
    return(NULL)
  }

  capture
}

detect_query_intent_type <- function(text) {
  if (grepl("^(how many times|how many matches)\\b", text)) {
    return("count")
  }
  if (
    grepl("^how many\\b", text) &&
    grepl("\\b(wins?|losses|draws?|victories|defeats)\\b", text)
  ) {
    return("count")
  }
  if (grepl("\\b(top of the ladder|finished first|finished top|premiers?)\\b", text)) {
    return("lowest")
  }
  if (grepl("\\b(bottom of the ladder|finished last)\\b", text)) {
    return("highest")
  }
  if (grepl("\\b(where did|ladder position)\\b", text)) {
    return("highest")
  }
  if (grepl("\\bhighest\\b", text)) {
    return("highest")
  }
  if (grepl("\\blowest\\b", text)) {
    return("lowest")
  }
  if (grepl("^(which players|which teams?|list players|list teams|show players|show teams|who)\\b", text)) {
    return("list")
  }
  if (grepl("^(show|list)\\b", text)) {
    return("list")
  }

  NULL
}

parse_query_threshold <- function(text) {
  patterns <- list(
    list(pattern = "\\b(\\d+(?:\\.\\d+)?)\\s*\\+", comparison = "gte"),
    list(pattern = "\\b(\\d+(?:\\.\\d+)?)\\s+[a-z]+(?:\\s+[a-z]+){0,4}\\s+or more\\b", comparison = "gte"),
    list(pattern = "\\b(\\d+(?:\\.\\d+)?)\\s+or more\\b", comparison = "gte"),
    list(pattern = "\\bat least\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "gte"),
    list(pattern = "\\bat most\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "lte"),
    list(pattern = "\\bmore than\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "gt"),
    list(pattern = "\\bfewer than\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "lt"),
    list(pattern = "\\bless than\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "lt"),
    list(pattern = "\\bexactly\\s+(\\d+(?:\\.\\d+)?)\\b", comparison = "eq")
  )

  for (entry in patterns) {
    raw_value <- extract_first_capture(text, entry$pattern)
    if (!is.null(raw_value)) {
      return(list(
        comparison = entry$comparison,
        threshold = as.numeric(raw_value)
      ))
    }
  }

  NULL
}

extract_query_seasons <- function(text) {
  matched <- gregexpr("\\b20[0-9]{2}\\b", text, perl = TRUE)
  seasons <- regmatches(text, matched)[[1]]
  if (!length(seasons)) {
    return(NULL)
  }

  unique(as.integer(seasons))
}

build_query_stat_alias_rows <- function() {
  rows <- lapply(names(QUERY_STAT_DEFINITIONS), function(stat_name) {
    aliases <- QUERY_STAT_DEFINITIONS[[stat_name]]$aliases %||% character()
    data.frame(
      stat = stat_name,
      alias = aliases,
      alias_length = nchar(aliases),
      stringsAsFactors = FALSE
    )
  })
  alias_rows <- do.call(rbind, rows)
  alias_rows <- alias_rows[order(alias_rows$alias_length, decreasing = TRUE), , drop = FALSE]
  rownames(alias_rows) <- NULL
  # Pre-compile regex patterns once at load time so resolve_query_stat() is
  # pure vectorised matching with no per-call regex construction. Multi-word
  # aliases need token-wise escaping before being joined with \s+ separators.
  alias_rows$pattern <- vapply(alias_rows$alias, function(alias) {
    alias_tokens <- strsplit(trimws(alias), "\\s+")[[1]]
    escaped_tokens <- vapply(alias_tokens, escape_regex, character(1), USE.NAMES = FALSE)
    paste0("\\b", paste(escaped_tokens, collapse = "\\s+"), "\\b")
  }, character(1), USE.NAMES = FALSE)
  alias_rows
}

QUERY_STAT_ALIASES <- build_query_stat_alias_rows()

resolve_query_stat_fallback <- function(text) {
  fallback_patterns <- list(
    goalAssists = c("\\bgoal\\s+assists?\\b", "\\bassists?\\b"),
    goalAttempts = c("\\bgoal\\s+attempts?\\b", "\\bshot\\s+attempts?\\b", "\\bshots\\b", "\\battempts\\b"),
    goal1 = c("\\b(?:1|one)\\s+point\\s+goals?\\b"),
    goal2 = c("\\b(?:2|two)\\s+point\\s+goals?\\b"),
    goals = c("\\bgoal\\s+totals?\\b", "\\bgoals\\b")
  )

  for (stat_name in names(fallback_patterns)) {
    patterns <- fallback_patterns[[stat_name]]
    if (any(vapply(patterns, function(pattern) grepl(pattern, text, perl = TRUE), logical(1)))) {
      return(stat_name)
    }
  }

  NULL
}

resolve_query_stat <- function(text) {
  matched <- vapply(
    QUERY_STAT_ALIASES$pattern,
    function(pattern) grepl(pattern, text, perl = TRUE),
    logical(1)
  )
  candidates <- QUERY_STAT_ALIASES[matched, , drop = FALSE]
  if (!nrow(candidates)) {
    return(resolve_query_stat_fallback(text))
  }
  unique(as.character(candidates$stat))[[1]]
}

.team_alias_cache <- NULL

team_alias_lookup <- function(conn) {
  revision <- archive_data_revision(conn)
  if (!is.null(.team_alias_cache) && identical(.team_alias_cache$revision, revision)) {
    return(.team_alias_cache$rows)
  }

  teams <- query_rows(
    conn,
    "SELECT squad_id, squad_name, squad_code FROM teams ORDER BY squad_name"
  )
  if (!nrow(teams)) {
    return(data.frame())
  }

  rows <- lapply(seq_len(nrow(teams)), function(index) {
    team <- teams[index, , drop = FALSE]
    tokens <- unlist(strsplit(as.character(team$squad_name), "[^A-Za-z0-9]+"))
    tokens <- tokens[nzchar(tokens)]
    first_token <- if (length(tokens)) tokens[[1]] else ""
    last_token <- if (length(tokens)) tokens[[length(tokens)]] else ""
    aliases <- unique(c(
      as.character(team$squad_name),
      as.character(team$squad_code),
      first_token,
      last_token
    ))
    aliases <- aliases[nzchar(aliases)]
    aliases <- aliases[nchar(normalize_player_search_name(aliases)) >= 3L]

    data.frame(
      squad_id = rep(team$squad_id[[1]], length(aliases)),
      squad_name = rep(as.character(team$squad_name[[1]]), length(aliases)),
      alias_name = aliases,
      alias_search_name = normalize_player_search_name(aliases),
      stringsAsFactors = FALSE
    )
  })

  alias_rows <- unique(do.call(rbind, rows))
  rownames(alias_rows) <- NULL
  .team_alias_cache <<- list(revision = revision, rows = alias_rows)
  alias_rows
}

resolve_query_team <- function(conn, phrase) {
  if (is.null(phrase) || !nzchar(trimws(phrase))) {
    return(NULL)
  }

  lookup <- team_alias_lookup(conn)
  if (!nrow(lookup)) {
    return(query_error_payload("unsupported", phrase, "No team lookup data is available."))
  }

  normalized <- normalize_player_search_name(gsub("^the\\s+", "", trimws(phrase), ignore.case = TRUE))
  if (!nzchar(normalized)) {
    return(NULL)
  }

  exact <- lookup[lookup$alias_search_name == normalized, , drop = FALSE]
  candidates <- if (nrow(exact)) {
    exact
  } else {
    matched <- lookup[
      vapply(
        lookup$alias_search_name,
        function(alias_search_name) {
          grepl(normalized, alias_search_name, fixed = TRUE) ||
            grepl(alias_search_name, normalized, fixed = TRUE)
        },
        logical(1)
      ),
      ,
      drop = FALSE
    ]
    matched
  }

  if (!nrow(candidates)) {
    return(query_error_payload(
      "unsupported",
      phrase,
      "I couldn't match the opponent name to a Super Netball team."
    ))
  }

  alias_lengths <- nchar(candidates$alias_search_name)
  longest <- max(alias_lengths)
  candidates <- candidates[alias_lengths == longest, , drop = FALSE]
  squad_ids <- unique(candidates$squad_id)
  if (length(squad_ids) > 1L) {
    return(query_error_payload(
      "ambiguous",
      phrase,
      "That opponent name matches multiple teams.",
      candidates = unique(as.character(candidates$squad_name))
    ))
  }

  list(
    status = "supported",
    squad_id = as.integer(squad_ids[[1]]),
    squad_name = as.character(candidates$squad_name[[1]])
  )
}

resolve_query_player <- function(conn, question) {
  normalized_phrase <- normalize_player_search_name(question)
  if (!nzchar(normalized_phrase)) {
    return(NULL)
  }

  direct_lookup <- query_rows(
    conn,
    paste(
      "SELECT player_id, alias_name, alias_search_name, canonical_name FROM (",
      "  SELECT p.player_id, p.canonical_name AS alias_name, p.search_name AS alias_search_name,",
      "    p.canonical_name FROM players p WHERE p.search_name LIKE ?search",
      "  UNION ALL",
      "  SELECT pa.player_id, pa.alias_name, pa.alias_search_name, p.canonical_name",
      "  FROM player_aliases pa",
      "  JOIN players p ON p.player_id = pa.player_id",
      "  WHERE pa.alias_search_name LIKE ?search",
      ") combined",
      "ORDER BY canonical_name ASC"
    ),
    list(search = paste0("%", normalized_phrase, "%"))
  )
  if (!nrow(direct_lookup)) {
    return(query_error_payload("unsupported", question, "No player lookup data is available."))
  }

  direct_lookup$canonical_name <- as.character(direct_lookup$canonical_name)
  direct_lookup$alias_search_name <- as.character(direct_lookup$alias_search_name)
  direct_lookup$match_score <- ifelse(
    direct_lookup$alias_search_name == normalized_phrase,
    3L,
    ifelse(
      normalize_player_search_name(direct_lookup$canonical_name) == normalized_phrase,
      3L,
      ifelse(
        grepl(normalized_phrase, direct_lookup$alias_search_name, fixed = TRUE) |
          grepl(normalized_phrase, normalize_player_search_name(direct_lookup$canonical_name), fixed = TRUE),
        2L,
        1L
      )
    )
  )

  best_score <- max(direct_lookup$match_score, na.rm = TRUE)
  matched <- direct_lookup[direct_lookup$match_score == best_score, , drop = FALSE]
  player_ids <- unique(matched$player_id[!is.na(matched$player_id)])
  matched <- matched[!is.na(matched$player_id), , drop = FALSE]
  if (!length(player_ids)) {
    return(query_error_payload(
      "unsupported",
      question,
      "I couldn't match a player name in that question."
    ))
  }
  if (length(player_ids) > 1L) {
    return(query_error_payload(
      "ambiguous",
      question,
      "That player reference matches multiple people.",
      candidates = unique(as.character(matched$canonical_name))
    ))
  }

  list(
    status = "supported",
    player_id = as.integer(player_ids[[1]]),
    player_name = as.character(matched$canonical_name[[1]])
  )
}

extract_query_player_phrase <- function(question, intent_type) {
  patterns <- switch(
    intent_type,
    count = c(
      "(?i)^how many (?:times|matches) (?:has|have)\\s+(.+?)\\s+(?:scored|recorded|made|had|posted|notched|registered)\\b",
      "(?i)^how many (?:times|matches) did\\s+(.+?)\\s+(?:score|record|make|have|post|notch|register)\\b",
      "(?i)^how many (?:wins|losses|draws|victories|defeats) did\\s+(.+?)\\s+have\\b",
      "(?i)^how many (?:wins|losses|draws|victories|defeats) (?:have|has)\\s+(.+?)\\s+had\\b"
    ),
    highest = c(
      "(?i)^what is\\s+(.+?)\\s+highest\\b",
      "(?i)^where did\\s+(.+?)\\s+finish\\b",
      "(?i)^what (?:was|is)\\s+(.+?)(?:'s|’s)?\\s+(?:ladder position|finish|finishing position|standing)\\b"
    ),
    lowest = c(
      "(?i)^what is\\s+(.+?)\\s+lowest\\b",
      "(?i)^where did\\s+(.+?)\\s+finish\\b"
    ),
    character()
  )

  for (pattern in patterns) {
    captured <- extract_first_capture(question, pattern)
    if (!is.null(captured)) {
      normalized <- trimws(captured)
      normalized <- sub("(?:'s|’s)$", "", normalized, perl = TRUE)
      normalized <- sub("([sS])['’]$", "\\1", normalized, perl = TRUE)
      if (nzchar(normalized)) {
        return(normalized)
      }
    }
  }

  NULL
}

extract_query_subject_phrase <- function(question, intent_type) {
  extract_query_player_phrase(question, intent_type)
}

detect_query_list_subject_type <- function(text) {
  if (grepl("^(which players|list players|show players)\\b", text)) {
    return("players")
  }
  if (grepl("^(which teams?|list teams|show teams)\\b", text)) {
    return("teams")
  }
  if (grepl("^who\\b", text)) {
    return("players")
  }

  NULL
}

default_query_plural_subject_type <- function(
  intent_type,
  normalized_text,
  subject_search_phrase = NULL,
  parsed_subject = NULL,
  stat = NULL
) {
  explicit_subject_type <- detect_query_list_subject_type(normalized_text)
  has_subject_phrase <- !is.null(subject_search_phrase) &&
    nzchar(trimws(as.character(subject_search_phrase)))

  # Match-derived outcome/ladder stats are team-only. Treat bare "who …"
  # (normally players) as teams for these stats.
  if (!is.null(stat) && is_match_derived_team_stat(stat)) {
    if (identical(explicit_subject_type, "players") && grepl("^who\\b", normalized_text)) {
      return("teams")
    }
    if (!is.null(explicit_subject_type)) {
      return(explicit_subject_type)
    }
    if (identical(parsed_subject, "players") || identical(parsed_subject, "teams")) {
      return(parsed_subject)
    }
    if (!has_subject_phrase) {
      return("teams")
    }
    return(NULL)
  }

  if (!is.null(explicit_subject_type)) {
    return(explicit_subject_type)
  }

  if (identical(parsed_subject, "players") || identical(parsed_subject, "teams")) {
    return(parsed_subject)
  }

  if (!has_subject_phrase && (identical(intent_type, "highest") || identical(intent_type, "lowest"))) {
    return("players")
  }

  NULL
}

resolve_query_subject <- function(conn, phrase) {
  team <- resolve_query_team(conn, phrase)
  if (is.list(team) && !is.null(team$status) && identical(team$status, "supported")) {
    return(list(
      status = "supported",
      subject_type = "team",
      team_id = team$squad_id,
      team_name = team$squad_name
    ))
  }

  player <- resolve_query_player(conn, phrase)
  if (is.list(player) && !is.null(player$status) && identical(player$status, "supported")) {
    return(list(
      status = "supported",
      subject_type = "player",
      player_id = player$player_id,
      player_name = player$player_name
    ))
  }

  if (is.list(team) && !is.null(team$status) && identical(team$status, "ambiguous")) {
    return(team)
  }
  if (is.list(player) && !is.null(player$status) && identical(player$status, "ambiguous")) {
    return(player)
  }

  query_error_payload(
    "unsupported",
    phrase,
    "I couldn't match a player or team in that question."
  )
}

# Validate resolved query components and package them into the final intent list.
# Called by both parse_query_intent() and build_simple_query_intent_from_preview()
# after all resolution steps to avoid duplicating ~70 lines of guard logic.
# Returns a supported intent list or an unsupported error payload.
# @param parsed_question Character: cleaned question text
# @param intent_type Character: "count", "highest", "lowest", or "list"
# @param subject List: resolved subject (subject_type, player_id/name or team_id/name)
# @param stat Character: canonical stat key
# @param threshold List with $comparison and $threshold, or NULL
# @param opponent List with $squad_id/$squad_name, or NULL
# @param seasons Integer vector or NULL
# @param season Single integer or NULL
# @param limit Integer: max rows
package_query_intent <- function(
  parsed_question, intent_type, subject, stat, threshold, opponent, seasons, season, limit
) {
  subject_type <- subject$subject_type %||% NULL
  if (is.null(subject_type)) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "I couldn't identify whether the question is about a player or a team."
    ))
  }
  if (
    identical(subject_type, "player") &&
    (
      is.null(subject$player_id) ||
      is.null(subject$player_name) ||
      !nzchar(as.character(subject$player_name))
    )
  ) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "I couldn't confidently match a single player in that question."
    ))
  }
  if (
    identical(subject_type, "team") &&
    (
      is.null(subject$team_id) ||
      is.null(subject$team_name) ||
      !nzchar(as.character(subject$team_name))
    )
  ) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "I couldn't confidently match a single team in that question."
    ))
  }
  if (identical(intent_type, "count") && is.null(threshold)) {
    if (!is_team_outcome_stat(stat) && !is_ladder_position_stat(stat)) {
      return(query_error_payload(
        "unsupported",
        parsed_question,
        "Count questions need a threshold such as 50+, at least 40, or exactly 20."
      ))
    }
  }
  if (
    !is.null(stat) &&
    is_match_derived_team_stat(stat) &&
    !subject_type %in% c("team", "teams")
  ) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      paste0(query_stat_label(stat), " questions are team-only.")
    ))
  }
  if (identical(intent_type, "list") &&
      subject_type %in% c("players", "teams") &&
      is.null(threshold) && is.null(opponent) && is.null(seasons)) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "Broader list questions need at least one narrowing filter such as a threshold, opponent, or season."
    ))
  }
  list(
    status         = "supported",
    question       = parsed_question,
    intent_type    = intent_type,
    subject_type   = subject_type,
    player_id      = subject$player_id   %||% NULL,
    player_name    = subject$player_name %||% NULL,
    team_id        = subject$team_id     %||% NULL,
    team_name      = subject$team_name   %||% NULL,
    stat           = stat,
    stat_label     = query_stat_label(stat),
    comparison     = threshold$comparison %||% NULL,
    comparison_label = if (!is.null(threshold$comparison)) query_comparison_label(threshold$comparison) else NULL,
    threshold      = threshold$threshold %||% NULL,
    opponent_id    = opponent$squad_id   %||% NULL,
    opponent_name  = opponent$squad_name %||% NULL,
    seasons        = seasons,
    season         = season,
    limit          = limit
  )
}

# Parse and resolve a natural language stats question into structured query parameters
# Extracts intent type (count/highest/lowest/list), subject (player/team), stat, and filters
# Validates all parameters are present and consistent before returning
# @param conn Database connection for subject/opponent/team resolution
# @param question Raw question text (e.g., "Which players scored 50+ goals in 2023?")
# @param limit Maximum rows to return (default: 12)
# @return List with status="supported" or "unsupported", plus extracted parameters:
#   - intent_type: "count", "highest", "lowest", or "list"
#   - subject_type: "player" or "team"
#   - stat: Stat key (e.g., "goals", "intercepts")
#   - comparison: Threshold comparison operator (">=", "<=", "==", etc) or NULL
#   - threshold: Threshold value or NULL
#   - player_id, player_name, team_id, team_name: Subject resolution (one pair filled)
#   - opponent_id, opponent_name: Opponent if filtered
#   - seasons: Integer vector of seasons or NULL
parse_query_intent <- function(conn, question, limit = 12L) {
  parsed_question <- parse_query_question(question)
  normalized_text <- normalize_query_phrase(parsed_question, keep_spaces = TRUE)
  intent_type <- detect_query_intent_type(normalized_text)
  if (is.null(intent_type)) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "Try a count, highest/lowest, or list-style stats question."
    ))
  }

  stat <- resolve_query_stat(normalized_text)
  if (is.null(stat)) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "I couldn't identify which stat you want to query."
    ))
  }

  threshold <- parse_query_threshold(normalized_text)
  seasons <- extract_query_seasons(normalized_text)
  season <- if (!is.null(seasons) && length(seasons) == 1L) seasons[[1]] else NULL
  opponent_phrase <- extract_first_capture(
    normalized_text,
    "\\bagainst\\s+(.+?)(?:\\s+(?:in|during)\\s+20[0-9]{2}\\b|$)"
  )
  opponent <- resolve_query_team(conn, opponent_phrase)
  if (is.list(opponent) && !is.null(opponent$status) && !identical(opponent$status, "supported")) {
    opponent$question <- parsed_question
    return(opponent)
  }

  extracted_subject_phrase <- extract_query_subject_phrase(parsed_question, intent_type)
  plural_subject_type <- default_query_plural_subject_type(
    intent_type,
    normalized_text,
    subject_search_phrase = extracted_subject_phrase,
    stat = stat
  )

  subject_search_phrase <- if (!is.null(plural_subject_type)) {
    NULL
  } else {
    extracted_subject_phrase %||% parsed_question
  }
  subject <- if (!is.null(plural_subject_type)) {
    list(status = "supported", subject_type = plural_subject_type)
  } else {
    resolve_query_subject(conn, subject_search_phrase)
  }
  if (is.list(subject) && !is.null(subject$status) && !identical(subject$status, "supported")) {
    subject$question <- parsed_question
    return(subject)
  }

  package_query_intent(parsed_question, intent_type, subject, stat, threshold, opponent, seasons, season, limit)
}

build_simple_query_intent_from_preview <- function(conn, question, parsed, limit = 12L) {
  parsed_question <- parse_query_question(question)
  normalized_text <- normalize_query_phrase(parsed_question, keep_spaces = TRUE)
  intent_type <- detect_query_intent_type(normalized_text) %||% simple_parse_shape(parsed)
  if (is.null(intent_type) || identical(intent_type, "comparison")) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "Try a count, highest/lowest, or list-style stats question."
    ))
  }

  stat_input <- parsed$stat %||% NULL
  stat <- if (!is.null(stat_input) && nzchar(as.character(stat_input))) {
    resolve_stat_key(as.character(stat_input))
  } else {
    NULL
  }
  if (is.null(stat)) {
    return(query_error_payload(
      "unsupported",
      parsed_question,
      "I couldn't identify which stat you want to query."
    ))
  }

  threshold <- parse_query_threshold(normalized_text)
  seasons <- extract_query_seasons(normalized_text)
  if (is.null(seasons) && !is.null(parsed$season) && !all(is.na(parsed$season))) {
    seasons <- as.integer(parsed$season)
  }
  season <- if (!is.null(seasons) && length(seasons) == 1L) seasons[[1]] else NULL

  opponent_phrase <- parsed$opponent_name %||% extract_first_capture(
    normalized_text,
    "\\bagainst\\s+(.+?)(?:\\s+(?:in|during)\\s+20[0-9]{2}\\b|$)"
  )
  opponent <- if (!is.null(opponent_phrase) && nzchar(trimws(as.character(opponent_phrase)))) {
    resolve_query_team(conn, opponent_phrase)
  } else {
    NULL
  }
  if (is.list(opponent) && !is.null(opponent$status) && !identical(opponent$status, "supported")) {
    opponent$question <- parsed_question
    return(opponent)
  }

  subject_value <- parsed$subject %||% NULL
  extracted_subject_phrase <- if (
    !is.null(subject_value) &&
      !is.na(subject_value) &&
      !identical(subject_value, "players") &&
      !identical(subject_value, "teams") &&
      nzchar(trimws(as.character(subject_value)))
  ) {
    as.character(subject_value)
  } else {
    extract_query_subject_phrase(parsed_question, intent_type)
  }
  plural_subject_type <- default_query_plural_subject_type(
    intent_type,
    normalized_text,
    subject_search_phrase = extracted_subject_phrase,
    parsed_subject = subject_value,
    stat = stat
  )

  subject_search_phrase <- if (!is.null(plural_subject_type)) {
    NULL
  } else {
    extracted_subject_phrase %||% parsed_question
  }
  subject <- if (!is.null(plural_subject_type)) {
    list(status = "supported", subject_type = plural_subject_type)
  } else {
    resolve_query_subject(conn, subject_search_phrase)
  }
  if (is.list(subject) && !is.null(subject$status) && !identical(subject$status, "supported")) {
    subject$question <- parsed_question
    return(subject)
  }

  package_query_intent(parsed_question, intent_type, subject, stat, threshold, opponent, seasons, season, limit)
}

build_player_match_query <- function(stat, seasons = NULL, player_id = NULL, opponent_id = NULL, comparison = NULL, threshold = NULL) {
  query <- paste(
    "SELECT stats.player_id, players.canonical_name AS player_name, stats.squad_name,",
    paste0(opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,"),
    "stats.season AS season, stats.round_number AS round_number, stats.match_id AS match_id, matches.local_start_time AS local_start_time,",
    "?stat AS stat, ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
    "FROM player_period_stats AS stats",
    "INNER JOIN players ON players.player_id = stats.player_id",
    "INNER JOIN matches ON matches.match_id = stats.match_id",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  filters <- apply_stat_filters(query, params, seasons = seasons, team_id = NULL, round_number = NULL, table_alias = "stats")
  query <- filters$query
  params <- filters$params

  if (!is.null(player_id)) {
    query <- paste0(query, " AND stats.player_id = ?player_id")
    params$player_id <- player_id
  }
  if (!is.null(opponent_id)) {
    query <- paste0(
      query,
      " AND (", opponent_id_sql("stats.squad_id"), ") = ?opponent_id"
    )
    params$opponent_id <- opponent_id
  }

  query <- paste0(
    query,
    " GROUP BY stats.player_id, players.canonical_name, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time"
  )

  if (!is.null(comparison) && !is.null(threshold)) {
    query <- paste0(query, " HAVING SUM(stats.value_number) ", query_comparison_sql(comparison), " ?threshold")
    params$threshold <- threshold
  }

  list(query = query, params = params)
}

# Variant of cache_table_exists that only caches a TRUE result.
# Use for tables that may not exist during a rolling deploy but will not
# disappear once confirmed present (FALSE is never cached so re-checking is
# safe and cheap).
cache_table_exists_once <- function(conn, table_name, option_key) {
  if (isTRUE(getOption(option_key))) return(TRUE)
  result <- isTRUE(tryCatch(
    DBI::dbExistsTable(conn, table_name),
    error = function(e) FALSE
  ))
  if (result) options(setNames(list(TRUE), option_key))
  result
}

# Returns TRUE when player_match_stats is available in the connected database.
# The table is created by build_database.R; older DB builds won't have it.
has_player_match_stats        <- function(conn) cache_table_exists_once(conn, "player_match_stats",        "netballstats.pms_available")

# TRUE once player_match_stats contains synthesised 'points' rows from build_database.R.
.pms_points_stat_cache <- NULL
has_player_points_stat <- function(conn) {
  revision <- archive_data_revision(conn)
  if (!is.null(.pms_points_stat_cache) && identical(.pms_points_stat_cache$revision, revision)) {
    return(.pms_points_stat_cache$value)
  }
  if (!has_player_match_stats(conn)) {
    return(FALSE)
  }
  result <- nrow(tryCatch(
    query_rows(conn, "SELECT 1 AS ok FROM player_match_stats WHERE stat = 'points' LIMIT 1", list()),
    error = function(e) data.frame()
  )) > 0L
  if (nzchar(revision)) {
    .pms_points_stat_cache <<- list(revision = revision, value = result)
  }
  result
}
has_player_match_positions    <- function(conn) cache_table_exists_once(conn, "player_match_positions",    "netballstats.pmp_available")
has_player_match_participation <- function(conn) cache_table_exists_once(conn, "player_match_participation", "netballstats.pmpart_available")
# Returns TRUE when team_match_stats is available in the connected database.
# The table is created by build_database.R; older DB builds won't have it.
has_team_match_stats           <- function(conn) cache_table_exists_once(conn, "team_match_stats",           "netballstats.tms_available")
has_home_venue_impact_rows     <- function(conn) cache_table_exists_once(conn, "home_venue_impact_rows",     "netballstats.hvir_available")
has_home_venue_breakdown_rows  <- function(conn) cache_table_exists_once(conn, "home_venue_breakdown_rows",  "netballstats.hvbr_available")

# Maps a Champion Data startingPositionCode to a broad positional group.
# GS/GA are Shooters; WA/C/WD are Midcourt; GD/GK are Defenders.
# Interchange and unrecognised codes fall through to "Other".
.POSITION_GROUP_LOOKUP <- c(
  GS = "Shooter", GA = "Shooter",
  WA = "Midcourt", C  = "Midcourt", WD = "Midcourt",
  GD = "Defender", GK = "Defender"
)

position_group_from_code <- function(code) {
  result <- .POSITION_GROUP_LOOKUP[as.character(code)]
  result[is.na(result)] <- "Other"
  unname(result)
}

# Faster alternative to build_player_match_query that reads from the
# player_match_stats pre-aggregated table (one row per player per match per
# stat) instead of player_period_stats (one row per player per period per
# stat).  No GROUP BY required; threshold comparisons become WHERE clauses
# instead of HAVING, so the stat+value index can be used directly.
build_fast_player_match_query <- function(stat, seasons = NULL, player_id = NULL, opponent_id = NULL, comparison = NULL, threshold = NULL) {
  query <- paste(
    "SELECT pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
    paste0(opponent_name_sql("pms.squad_id"), " AS opponent,"),
    "pms.season AS season, pms.round_number AS round_number, pms.match_id AS match_id, matches.local_start_time AS local_start_time,",
    "?stat AS stat, pms.match_value AS total_value",
    "FROM player_match_stats AS pms",
    "INNER JOIN players ON players.player_id = pms.player_id",
    "INNER JOIN matches ON matches.match_id = pms.match_id",
    "WHERE pms.stat = ?stat"
  )
  params <- list(stat = stat)

  filters <- apply_stat_filters(query, params, seasons = seasons, team_id = NULL, round_number = NULL, table_alias = "pms")
  query <- filters$query
  params <- filters$params

  if (!is.null(player_id)) {
    query <- paste0(query, " AND pms.player_id = ?player_id")
    params$player_id <- player_id
  }
  if (!is.null(opponent_id)) {
    query <- paste0(
      query,
      " AND (", opponent_id_sql("pms.squad_id"), ") = ?opponent_id"
    )
    params$opponent_id <- opponent_id
  }
  if (!is.null(comparison) && !is.null(threshold)) {
    query <- paste0(query, " AND pms.match_value ", query_comparison_sql(comparison), " ?threshold")
    params$threshold <- threshold
  }

  list(query = query, params = params)
}

build_team_match_query <- function(stat, seasons = NULL, team_id = NULL, opponent_id = NULL, comparison = NULL, threshold = NULL) {
  source_stat <- canonical_team_query_stat(stat)
  query <- paste(
    "SELECT stats.squad_id AS team_id, stats.squad_name,",
    paste0(opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,"),
    "stats.season AS season, stats.round_number AS round_number, stats.match_id AS match_id, matches.local_start_time AS local_start_time,",
    "?display_stat AS stat, ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
    "FROM team_period_stats AS stats",
    "INNER JOIN matches ON matches.match_id = stats.match_id",
    "WHERE stats.stat = ?source_stat"
  )
  params <- list(display_stat = stat, source_stat = source_stat)

  filters <- apply_stat_filters(query, params, seasons = seasons, team_id = team_id, round_number = NULL, table_alias = "stats")
  query <- filters$query
  params <- filters$params

  if (!is.null(opponent_id)) {
    query <- paste0(
      query,
      " AND (", opponent_id_sql("stats.squad_id"), ") = ?opponent_id"
    )
    params$opponent_id <- opponent_id
  }

  query <- paste0(
    query,
    " GROUP BY stats.squad_id, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time"
  )

  if (!is.null(comparison) && !is.null(threshold)) {
    query <- paste0(query, " HAVING SUM(stats.value_number) ", query_comparison_sql(comparison), " ?threshold")
    params$threshold <- threshold
  }

  list(query = query, params = params)
}

# Faster alternative to build_team_match_query that reads from the
# team_match_stats pre-aggregated table (one row per team per match per
# stat) instead of team_period_stats (one row per team per period per
# stat).  No GROUP BY required; threshold comparisons become WHERE clauses
# instead of HAVING, so the stat+value index can be used directly.
build_fast_team_match_query <- function(stat, seasons = NULL, team_id = NULL, opponent_id = NULL, comparison = NULL, threshold = NULL) {
  source_stat <- canonical_team_query_stat(stat)
  query <- paste(
    "SELECT tms.squad_id AS team_id, tms.squad_name,",
    paste0(opponent_name_sql("tms.squad_id"), " AS opponent,"),
    "tms.season AS season, tms.round_number AS round_number, tms.match_id AS match_id, matches.local_start_time AS local_start_time,",
    "?display_stat AS stat, tms.match_value AS total_value",
    "FROM team_match_stats AS tms",
    "INNER JOIN matches ON matches.match_id = tms.match_id",
    "WHERE tms.stat = ?source_stat"
  )
  params <- list(display_stat = stat, source_stat = source_stat)

  filters <- apply_stat_filters(query, params, seasons = seasons, team_id = team_id, round_number = NULL, table_alias = "tms")
  query <- filters$query
  params <- filters$params

  if (!is.null(opponent_id)) {
    query <- paste0(
      query,
      " AND (", opponent_id_sql("tms.squad_id"), ") = ?opponent_id"
    )
    params$opponent_id <- opponent_id
  }
  if (!is.null(comparison) && !is.null(threshold)) {
    query <- paste0(query, " AND tms.match_value ", query_comparison_sql(comparison), " ?threshold")
    params$threshold <- threshold
  }

  list(query = query, params = params)
}

# Build query for all-time or seasonal record (highest value) for a stat
# Handles special case of synthetic "points" stat (goal1 + 2*goal2) for both player and team
# Returns structured response with status, record holder info, rank, and historical context
# Large function (343 lines) handles multiple stat types, subject types, and scoping
# @param stat Stat key (e.g., "goals", "intercepts", "points")
# @param subject_type "player" or "team"
# @param season Integer season year for seasonal record, NULL for all-time
# @param conn Database connection
# @return List with status "supported"/"unsupported" + record details (player_id, player_name, total_value, rank, etc)
build_record_query <- function(stat, subject_type = c("player", "team"), season = NULL, conn) {
  subject_type <- match.arg(subject_type)

  if (is.null(stat) || !nzchar(stat)) {
    return(list(
      status = jsonlite::unbox("unsupported"),
      intent_type = jsonlite::unbox("record"),
      error = jsonlite::unbox("Stat is required."),
      code = jsonlite::unbox("VALIDATION_ERROR")
    ))
  }

  if (!stat %in% DEFAULT_PLAYER_STATS && !stat %in% DEFAULT_TEAM_STATS) {
    return(list(
      status = jsonlite::unbox("unsupported"),
      intent_type = jsonlite::unbox("record"),
      error = jsonlite::unbox(paste("Stat", stat, "is not recognized.")),
      code = jsonlite::unbox("STAT_NOT_FOUND")
    ))
  }

  stat_label <- query_stat_label(stat)
  scope <- if (is.null(season)) "all_time" else "seasonal"

  if (identical(stat, "points")) {
    if (identical(subject_type, "player")) {
      record_row <- tryCatch(
        fetch_player_points_high(conn, seasons = season, ranking = "highest", limit = 1L),
        error = function(e) data.frame()
      )
    } else {
      record_row <- tryCatch({
        query_rows(
          conn,
          paste0(
            "SELECT match_id, home_squad_id AS squad_id, home_squad_name AS squad_name,",
            " away_squad_name AS opponent, season, round_number, local_start_time,",
            " CAST(home_score AS numeric) AS total_value FROM matches",
            " WHERE home_score IS NOT NULL",
            if (!is.null(season)) " AND season = ?season" else "",
            " UNION ALL",
            " SELECT match_id, away_squad_id AS squad_id, away_squad_name AS squad_name,",
            " home_squad_name AS opponent, season, round_number, local_start_time,",
            " CAST(away_score AS numeric) FROM matches",
            " WHERE away_score IS NOT NULL",
            if (!is.null(season)) " AND season = ?season" else "",
            " ORDER BY total_value DESC LIMIT 1"
          ),
          if (!is.null(season)) list(season = as.integer(season)) else list()
        )
      }, error = function(e) data.frame())
    }
  } else {
    if (identical(subject_type, "player")) {
      if (has_player_match_stats(conn)) {
        record_row <- tryCatch({
          query_rows(
            conn,
            paste0(
              "SELECT pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
              " ", opponent_name_sql("pms.squad_id"), " AS opponent,",
              " pms.season, pms.round_number, pms.match_id, matches.local_start_time,",
              " pms.match_value AS total_value FROM player_match_stats AS pms",
              " INNER JOIN players ON players.player_id = pms.player_id",
              " INNER JOIN matches ON matches.match_id = pms.match_id",
              " WHERE pms.stat = ?stat",
              if (!is.null(season)) " AND pms.season = ?season" else "",
              " ORDER BY pms.match_value DESC LIMIT 1"
            ),
            c(list(stat = stat), if (!is.null(season)) list(season = as.integer(season)) else list())
          )
        }, error = function(e) data.frame())
      } else {
        record_row <- tryCatch({
          query_rows(
            conn,
            paste0(
              "SELECT player_id, players.canonical_name AS player_name, stats.squad_name,",
              " ", opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,",
              " stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
              " ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
              " FROM player_period_stats AS stats",
              " INNER JOIN players ON players.player_id = stats.player_id",
              " INNER JOIN matches ON matches.match_id = stats.match_id",
              " WHERE stats.stat = ?stat",
              if (!is.null(season)) " AND stats.season = ?season" else "",
              " GROUP BY stats.player_id, players.canonical_name, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
              " ORDER BY total_value DESC LIMIT 1"
            ),
            c(list(stat = stat), if (!is.null(season)) list(season = as.integer(season)) else list())
          )
        }, error = function(e) data.frame())
      }
    } else {
      source_stat <- canonical_team_query_stat(stat)
      if (has_team_match_stats(conn)) {
        record_row <- tryCatch({
          query_rows(
            conn,
            paste0(
              "SELECT tms.squad_id, tms.squad_name,",
              " ", opponent_name_sql("tms.squad_id"), " AS opponent,",
              " tms.season, tms.round_number, tms.match_id, matches.local_start_time,",
              " tms.match_value AS total_value FROM team_match_stats AS tms",
              " INNER JOIN matches ON matches.match_id = tms.match_id",
              " WHERE tms.stat = ?source_stat",
              if (!is.null(season)) " AND tms.season = ?season" else "",
              " ORDER BY tms.match_value DESC LIMIT 1"
            ),
            c(list(source_stat = source_stat), if (!is.null(season)) list(season = as.integer(season)) else list())
          )
        }, error = function(e) data.frame())
      } else {
        record_row <- tryCatch({
          query_rows(
            conn,
            paste0(
              "SELECT squad_id, stats.squad_name,",
              " ", opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,",
              " stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
              " ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
              " FROM team_period_stats AS stats",
              " INNER JOIN matches ON matches.match_id = stats.match_id",
              " WHERE stats.stat = ?source_stat",
              if (!is.null(season)) " AND stats.season = ?season" else "",
              " GROUP BY stats.squad_id, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
              " ORDER BY total_value DESC LIMIT 1"
            ),
            c(list(source_stat = source_stat), if (!is.null(season)) list(season = as.integer(season)) else list())
          )
        }, error = function(e) data.frame())
      }
    }
  }

  if (!nrow(record_row)) {
    return(list(
      status = jsonlite::unbox("supported"),
      intent_type = jsonlite::unbox("record"),
      stat = jsonlite::unbox(stat),
      stat_label = jsonlite::unbox(stat_label),
      scope = jsonlite::unbox(scope),
      record = NULL,
      context = list()
    ))
  }

  record_value <- suppressWarnings(as.numeric(record_row$total_value[[1]]))
  record_all_time_rank <- tryCatch({
    compute_archive_rank(conn, subject_type, stat, ranking = "highest", total_value = record_value)
  }, error = function(e) NA_integer_)

  record_entry <- if (identical(subject_type, "player")) {
    list(
      player = jsonlite::unbox(normalize_record_value(record_row$player_name[[1]])),
      team = jsonlite::unbox(normalize_record_value(record_row$squad_name[[1]])),
      value = jsonlite::unbox(record_value),
      date = jsonlite::unbox(normalize_record_value(record_row$local_start_time[[1]])),
      opponent = jsonlite::unbox(normalize_record_value(record_row$opponent[[1]])),
      round = jsonlite::unbox(suppressWarnings(as.integer(record_row$round_number[[1]]))),
      season = jsonlite::unbox(suppressWarnings(as.integer(record_row$season[[1]]))),
      all_time_rank = jsonlite::unbox(record_all_time_rank)
    )
  } else {
    list(
      team = jsonlite::unbox(normalize_record_value(record_row$squad_name[[1]])),
      value = jsonlite::unbox(record_value),
      date = jsonlite::unbox(normalize_record_value(record_row$local_start_time[[1]])),
      opponent = jsonlite::unbox(normalize_record_value(record_row$opponent[[1]])),
      round = jsonlite::unbox(suppressWarnings(as.integer(record_row$round_number[[1]]))),
      season = jsonlite::unbox(suppressWarnings(as.integer(record_row$season[[1]]))),
      all_time_rank = jsonlite::unbox(record_all_time_rank)
    )
  }

  # Context rows: top-10 performances with all-time rank embedded via a window
  # function.  Each CTE computes RANK() OVER the full population (no season
  # filter) and the outer SELECT optionally narrows to a single season.  This
  # replaces the previous pattern of calling compute_archive_rank() once per
  # row (up to 10 extra DB round-trips) with a single query.
  season_params <- if (!is.null(season)) list(season = as.integer(season)) else list()
  season_filter <- if (!is.null(season)) " WHERE season = ?season" else ""

  context_rows <- if (identical(stat, "points")) {
    if (identical(subject_type, "player")) {
      tryCatch({
        if (has_player_points_stat(conn)) {
          query_rows(
            conn,
            paste0(
              "WITH all_scored AS (",
              " SELECT pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
              " pms.match_value AS total_value, pms.season, pms.round_number, pms.match_id, matches.local_start_time,",
              " RANK() OVER (ORDER BY pms.match_value DESC) AS rank",
              " FROM player_match_stats pms",
              " INNER JOIN players ON players.player_id = pms.player_id",
              " INNER JOIN matches ON matches.match_id = pms.match_id",
              " WHERE pms.stat = 'points'",
              ") SELECT * FROM all_scored", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            season_params
          )
        } else {
          query_rows(
            conn,
            paste0(
              "WITH all_scored AS (",
              " SELECT pms1.player_id, players.canonical_name AS player_name, pms1.squad_name,",
              " COALESCE(pms1.match_value, 0) + 2 * COALESCE(pms2.match_value, 0) AS total_value,",
              " pms1.season, pms1.round_number, pms1.match_id, matches.local_start_time,",
              " RANK() OVER (ORDER BY COALESCE(pms1.match_value, 0) + 2 * COALESCE(pms2.match_value, 0) DESC) AS rank",
              " FROM player_match_stats pms1",
              " LEFT JOIN player_match_stats pms2 ON pms1.player_id = pms2.player_id AND pms1.match_id = pms2.match_id AND pms2.stat = 'goal2'",
              " INNER JOIN players ON players.player_id = pms1.player_id",
              " INNER JOIN matches ON matches.match_id = pms1.match_id",
              " WHERE pms1.stat = 'goal1'",
              ") SELECT * FROM all_scored", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            season_params
          )
        }
      }, error = function(e) data.frame())
    } else {
      tryCatch({
        query_rows(
          conn,
          paste0(
            "WITH all_scores AS (",
            " SELECT match_id, home_squad_id AS squad_id, home_squad_name AS squad_name,",
            " season, round_number, local_start_time,",
            " CAST(home_score AS numeric) AS total_value",
            " FROM matches WHERE home_score IS NOT NULL",
            " UNION ALL",
            " SELECT match_id, away_squad_id AS squad_id, away_squad_name AS squad_name,",
            " season, round_number, local_start_time,",
            " CAST(away_score AS numeric) AS total_value",
            " FROM matches WHERE away_score IS NOT NULL",
            "), ranked AS (",
            " SELECT *, RANK() OVER (ORDER BY total_value DESC) AS rank FROM all_scores",
            ")",
            " SELECT * FROM ranked", season_filter,
            " ORDER BY total_value DESC LIMIT 10"
          ),
          season_params
        )
      }, error = function(e) data.frame())
    }
  } else {
    if (identical(subject_type, "player")) {
      if (has_player_match_stats(conn)) {
        tryCatch({
          query_rows(
            conn,
            paste0(
              "WITH all_rows AS (",
              " SELECT pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
              " pms.season, pms.round_number, pms.match_id, matches.local_start_time,",
              " pms.match_value AS total_value,",
              " RANK() OVER (ORDER BY pms.match_value DESC) AS rank",
              " FROM player_match_stats AS pms",
              " INNER JOIN players ON players.player_id = pms.player_id",
              " INNER JOIN matches ON matches.match_id = pms.match_id",
              " WHERE pms.stat = ?stat",
              ")",
              " SELECT * FROM all_rows", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            c(list(stat = stat), season_params)
          )
        }, error = function(e) data.frame())
      } else {
        tryCatch({
          query_rows(
            conn,
            paste0(
              "WITH agg AS (",
              " SELECT stats.player_id, players.canonical_name AS player_name, stats.squad_name,",
              " stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
              " ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
              " FROM player_period_stats AS stats",
              " INNER JOIN players ON players.player_id = stats.player_id",
              " INNER JOIN matches ON matches.match_id = stats.match_id",
              " WHERE stats.stat = ?stat",
              " GROUP BY stats.player_id, players.canonical_name, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
              "), ranked AS (",
              " SELECT *, RANK() OVER (ORDER BY total_value DESC) AS rank FROM agg",
              ")",
              " SELECT * FROM ranked", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            c(list(stat = stat), season_params)
          )
        }, error = function(e) data.frame())
      }
    } else {
      source_stat <- canonical_team_query_stat(stat)
      if (has_team_match_stats(conn)) {
        tryCatch({
          query_rows(
            conn,
            paste0(
              "WITH all_rows AS (",
              " SELECT tms.squad_id, tms.squad_name,",
              " tms.season, tms.round_number, tms.match_id, matches.local_start_time,",
              " tms.match_value AS total_value,",
              " RANK() OVER (ORDER BY tms.match_value DESC) AS rank",
              " FROM team_match_stats AS tms",
              " INNER JOIN matches ON matches.match_id = tms.match_id",
              " WHERE tms.stat = ?source_stat",
              ")",
              " SELECT * FROM all_rows", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            c(list(source_stat = source_stat), season_params)
          )
        }, error = function(e) data.frame())
      } else {
        tryCatch({
          query_rows(
            conn,
            paste0(
              "WITH agg AS (",
              " SELECT stats.squad_id, stats.squad_name,",
              " stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
              " ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
              " FROM team_period_stats AS stats",
              " INNER JOIN matches ON matches.match_id = stats.match_id",
              " WHERE stats.stat = ?source_stat",
              " GROUP BY stats.squad_id, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
              "), ranked AS (",
              " SELECT *, RANK() OVER (ORDER BY total_value DESC) AS rank FROM agg",
              ")",
              " SELECT * FROM ranked", season_filter,
              " ORDER BY total_value DESC LIMIT 10"
            ),
            c(list(source_stat = source_stat), season_params)
          )
        }, error = function(e) data.frame())
      }
    }
  }

  # Rank is now embedded in context_rows by the window function above;
  # no per-row compute_archive_rank() DB calls needed.
  context_list <- if (nrow(context_rows)) {
    lapply(seq_len(nrow(context_rows)), function(i) {
      row   <- context_rows[i, ]
      value <- suppressWarnings(as.numeric(row$total_value[[1]]))
      rank  <- suppressWarnings(as.integer(row$rank[[1]]))
      if (is.na(rank)) rank <- NA_integer_

      if (identical(subject_type, "player")) {
        list(
          rank   = rank,
          value  = value,
          date   = normalize_record_value(row$local_start_time[[1]]),
          season = suppressWarnings(as.integer(row$season[[1]])),
          player = normalize_record_value(row$player_name[[1]])
        )
      } else {
        list(
          rank   = rank,
          value  = value,
          date   = normalize_record_value(row$local_start_time[[1]]),
          season = suppressWarnings(as.integer(row$season[[1]])),
          team   = normalize_record_value(row$squad_name[[1]])
        )
      }
    })
  } else {
    list()
  }

  list(
    status = jsonlite::unbox("supported"),
    intent_type = jsonlite::unbox("record"),
    stat = jsonlite::unbox(stat),
    stat_label = jsonlite::unbox(stat_label),
    scope = jsonlite::unbox(scope),
    record = record_entry,
    context = context_list
  )
}

format_query_number <- function(value) {
  if (is.null(value) || !is.finite(as.numeric(value))) {
    return(as.character(value))
  }

  numeric <- as.numeric(value)
  format(
    round(numeric, if (numeric %% 1 == 0) 0 else 2),
    trim = TRUE,
    scientific = FALSE
  )
}

format_query_season_label <- function(seasons) {
  seasons <- as.integer(seasons %||% integer())
  seasons <- seasons[!is.na(seasons)]
  if (!length(seasons)) {
    return(NULL)
  }

  seasons <- sort(unique(seasons))
  season_labels <- as.character(seasons)
  if (length(season_labels) == 1L) {
    return(season_labels[[1]])
  }
  if (length(season_labels) == 2L) {
    return(paste(season_labels, collapse = " or "))
  }

  paste0(
    paste(season_labels[seq_len(length(season_labels) - 1L)], collapse = ", "),
    ", or ",
    season_labels[[length(season_labels)]]
  )
}

query_filter_suffix <- function(intent) {
  suffix <- character()
  if (!is.null(intent$opponent_name)) {
    suffix <- c(suffix, paste("against", intent$opponent_name))
  }
  season_label <- format_query_season_label(intent$seasons %||% intent$season)
  if (!is.null(season_label)) {
    suffix <- c(suffix, paste("in", season_label))
  }

  if (!length(suffix)) {
    return("")
  }

  paste0(" ", paste(suffix, collapse = " "))
}

query_possessive_label <- function(value) {
  if (is.null(value) || !nzchar(value)) {
    return("")
  }

  trimmed <- trimws(as.character(value))
  if (!nzchar(trimmed)) {
    return("")
  }

  paste0(trimmed, if (grepl("s$", trimmed, ignore.case = TRUE)) "'" else "'s")
}

build_query_answer <- function(intent, rows, total_matches) {
  stat_label <- tolower(query_stat_label(intent$stat))
  subject <- intent$player_name %||% intent$team_name %||%
    if (identical(intent$subject_type, "teams")) "Teams" else "Players"
  possessive_subject <- query_possessive_label(subject)
  filter_suffix <- query_filter_suffix(intent)
  threshold_phrase <- if (!is.null(intent$comparison) && !is.null(intent$threshold)) {
    paste(query_comparison_label(intent$comparison), format_query_number(intent$threshold), stat_label)
  } else {
    stat_label
  }

  # Outcome totals: "Vixens recorded 12 wins in 2024."
  if (
    identical(intent$intent_type, "count") &&
    is_team_outcome_stat(intent$stat) &&
    is.null(intent$threshold)
  ) {
    count_label <- if (identical(as.integer(total_matches), 1L)) {
      paste(format_query_number(total_matches), sub("s$", "", stat_label))
    } else {
      paste(format_query_number(total_matches), stat_label)
    }
    return(sprintf("%s recorded %s%s.", subject, count_label, filter_suffix))
  }

  # Ladder position answers use ordinals ("finished 3rd").
  if (is_ladder_position_stat(intent$stat)) {
    if (identical(intent$intent_type, "count") && !is.null(intent$team_id)) {
      return(sprintf(
        "%s finished %s%s.",
        subject,
        format_ordinal_number(total_matches),
        filter_suffix
      ))
    }
    if (!nrow(rows)) {
      return(sprintf("No ladder position was found%s.", filter_suffix))
    }
    first_row <- rows[1, , drop = FALSE]
    position_label <- format_ordinal_number(first_row$total_value[[1]])
    season_label <- first_row$season[[1]]
    if (identical(intent$subject_type, "teams") || is.null(intent$team_id)) {
      return(sprintf(
        "%s finished %s in %s.",
        first_row$squad_name[[1]],
        position_label,
        season_label
      ))
    }
    return(sprintf(
      "%s finished %s%s.",
      subject,
      position_label,
      if (!is.null(season_label) && !is.na(season_label)) paste0(" in ", season_label) else filter_suffix
    ))
  }

  if (identical(intent$intent_type, "count")) {
    times_label <- if (identical(total_matches, 1L)) "time" else "times"
    return(sprintf(
      "%s recorded %s%s %s.",
      subject,
      threshold_phrase,
      filter_suffix,
      paste(total_matches, times_label)
    ))
  }

  if (!nrow(rows)) {
    return(sprintf("No matching %s performances were found%s.", stat_label, filter_suffix))
  }

  first_row <- rows[1, , drop = FALSE]
  has_round <- !is.null(first_row$round_number[[1]]) && !is.na(first_row$round_number[[1]])
  performance_suffix <- if (has_round) {
    sprintf(
      " in %s Round %s.",
      first_row$season[[1]],
      first_row$round_number[[1]]
    )
  } else if (!is.null(first_row$season[[1]]) && !is.na(first_row$season[[1]])) {
    sprintf(" in %s.", first_row$season[[1]])
  } else {
    "."
  }

  if (identical(intent$intent_type, "highest")) {
    return(sprintf(
      "%s highest %s%s was %s%s",
      possessive_subject,
      stat_label,
      filter_suffix,
      format_query_number(first_row$total_value[[1]]),
      performance_suffix
    ))
  }

  if (identical(intent$intent_type, "lowest")) {
    return(sprintf(
      "%s lowest %s%s was %s%s",
      possessive_subject,
      stat_label,
      filter_suffix,
      format_query_number(first_row$total_value[[1]]),
      performance_suffix
    ))
  }

  if (identical(intent$subject_type, "players")) {
    return(sprintf(
      "Found %s matching player performances for %s%s.",
      format_query_number(total_matches),
      threshold_phrase,
      filter_suffix
    ))
  }
  if (identical(intent$subject_type, "teams")) {
    return(sprintf(
      "Found %s matching team performances for %s%s.",
      format_query_number(total_matches),
      threshold_phrase,
      filter_suffix
    ))
  }

  sprintf(
    "Found %s matching %s performances for %s%s.",
    format_query_number(total_matches),
    stat_label,
    subject,
    filter_suffix
  )
}

format_ordinal_number <- function(n) {
  value <- suppressWarnings(as.integer(n))
  if (is.na(value)) {
    return(as.character(n))
  }
  mod100 <- abs(value) %% 100L
  mod10 <- abs(value) %% 10L
  suffix <- if (mod100 >= 11L && mod100 <= 13L) {
    "th"
  } else if (identical(mod10, 1L)) {
    "st"
  } else if (identical(mod10, 2L)) {
    "nd"
  } else if (identical(mod10, 3L)) {
    "rd"
  } else {
    "th"
  }
  paste0(value, suffix)
}

available_match_seasons <- function(conn) {
  query_rows(conn, "SELECT DISTINCT season FROM matches ORDER BY season DESC")$season
}

requested_or_available_seasons <- function(conn, seasons = NULL) {
  if (!is.null(seasons) && length(seasons)) {
    return(unique(as.integer(seasons)))
  }

  available_match_seasons(conn)
}

sort_query_result_rows <- function(rows, intent_type = "list") {
  if (!nrow(rows)) {
    return(rows)
  }

  rows$season <- suppressWarnings(as.integer(rows$season))
  rows$round_number <- suppressWarnings(as.integer(rows$round_number))
  rows$total_value <- suppressWarnings(as.numeric(rows$total_value))
  label_column <- if ("player_name" %in% names(rows)) {
    "player_name"
  } else if ("squad_name" %in% names(rows)) {
    "squad_name"
  } else {
    NULL
  }
  rows$sort_label <- if (is.null(label_column)) {
    rep("", nrow(rows))
  } else {
    as.character(rows[[label_column]])
  }

  order_index <- if (identical(intent_type, "lowest")) {
    order(
      rows$total_value,
      -rows$season,
      -rows$round_number,
      rows$sort_label,
      na.last = TRUE
    )
  } else {
    order(
      -rows$total_value,
      -rows$season,
      -rows$round_number,
      rows$sort_label,
      na.last = TRUE
    )
  }

  ordered <- rows[order_index, , drop = FALSE]
  ordered$sort_label <- NULL
  ordered
}

# Fetches player leaderboard rows aggregated across all requested seasons in SQL.
# Returns one row per player with cross-season totals. ORDER BY and LIMIT are
# pushed to the database so only the top-N rows are transferred.
fetch_player_leader_rows <- function(conn, seasons = NULL, team_id = NULL, round = NULL, stat = "points", search = "", metric = "total", ranking = "highest", limit = 12L) {
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  stats_table <- if (has_player_match_stats(conn)) "player_match_stats" else "player_period_stats"
  value_col   <- if (identical(stats_table, "player_match_stats")) "match_value" else "value_number"
  order_column <- if (identical(metric, "average")) "average_value" else "total_value"
  order_direction <- ranking_order_sql(ranking)
  has_participation <- has_player_match_stats(conn) && has_player_match_participation(conn)
  participation_join <- if (has_participation) {
    "INNER JOIN player_match_participation pmpart ON pmpart.player_id = stats.player_id AND pmpart.match_id = stats.match_id"
  } else ""
  matches_played_expr <- if (has_participation) "pmpart.match_id" else "stats.match_id"

  query <- paste(
    "SELECT stats.player_id, players.canonical_name AS player_name, MAX(stats.squad_name) AS squad_name,",
    paste0("?stat AS stat, ROUND(CAST(SUM(stats.", value_col, ") AS numeric), 2) AS total_value,"),
    paste0("COUNT(DISTINCT ", matches_played_expr, ") AS matches_played,"),
    paste0("ROUND(CAST(SUM(stats.", value_col, ") AS numeric) / NULLIF(COUNT(DISTINCT ", matches_played_expr, "), 0), 2) AS average_value"),
    paste0("FROM ", stats_table, " AS stats"),
    "INNER JOIN players ON players.player_id = stats.player_id",
    participation_join,
    "WHERE stats.stat = ?stat"
  )
  filters <- apply_stat_filters(
    query,
    list(stat = stat),
    seasons = seasons_filter,
    team_id = team_id,
    round_number = round,
    table_alias = "stats"
  )
  search_filters <- apply_player_search_filter(filters$query, filters$params, search, "stats.player_id")
  filters$query <- paste0(
    search_filters$query,
    " GROUP BY stats.player_id, players.canonical_name",
    " ORDER BY ", order_column, " ", order_direction, ", players.canonical_name ASC",
    " LIMIT ?limit"
  )
  filters$params <- search_filters$params
  filters$params$limit <- as.integer(limit)

  query_rows(conn, filters$query, filters$params)
}

# Load player profile stat data using SQL-side aggregation when match-level stats exist.
fetch_player_profile_stats <- function(conn, player_id) {
  has_participation <- has_player_match_stats(conn) && has_player_match_participation(conn)
  participation_join <- if (has_participation) {
    "INNER JOIN player_match_participation pmpart ON pmpart.player_id = stats.player_id AND pmpart.match_id = stats.match_id"
  } else {
    ""
  }

  if (has_player_match_stats(conn)) {
    career_stats <- query_rows(
      conn,
      paste(
        "SELECT stats.stat,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric), 2) AS total_value,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric) / NULLIF(COUNT(DISTINCT stats.match_id), 0), 2) AS average_value,",
        " CAST(COUNT(DISTINCT stats.match_id) AS integer) AS matches_played",
        "FROM player_match_stats stats",
        participation_join,
        "WHERE stats.player_id = ?player_id AND stats.match_value IS NOT NULL",
        "GROUP BY stats.stat",
        "ORDER BY stats.stat"
      ),
      list(player_id = player_id)
    )

    season_stats <- query_rows(
      conn,
      paste(
        "SELECT stats.season, stats.stat,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric), 2) AS total_value,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric) / NULLIF(COUNT(DISTINCT stats.match_id), 0), 2) AS average_value,",
        " CAST(COUNT(DISTINCT stats.match_id) AS integer) AS matches_played",
        "FROM player_match_stats stats",
        participation_join,
        "WHERE stats.player_id = ?player_id AND stats.match_value IS NOT NULL",
        "GROUP BY stats.season, stats.stat",
        "ORDER BY stats.season DESC, stats.stat"
      ),
      list(player_id = player_id)
    )

    career_stats <- career_stats[!query_contract_is_percentage_stat(career_stats$stat), , drop = FALSE]
    season_stats <- season_stats[!query_contract_is_percentage_stat(season_stats$stat), , drop = FALSE]

    season_squads <- query_rows(
      conn,
      paste(
        "SELECT stats.season, stats.squad_name",
        "FROM player_match_stats stats",
        participation_join,
        "WHERE stats.player_id = ?player_id AND stats.squad_name IS NOT NULL",
        "GROUP BY stats.season, stats.squad_name",
        "ORDER BY stats.season DESC, stats.squad_name"
      ),
      list(player_id = player_id)
    )

    games_played <- if (has_participation) {
      as.integer(query_rows(
        conn,
        "SELECT COUNT(DISTINCT match_id) AS games_played FROM player_match_participation WHERE player_id = ?player_id",
        list(player_id = player_id)
      )$games_played[[1]] %||% 0L)
    } else if (nrow(career_stats) && "gamesPlayed" %in% career_stats$stat) {
      as.integer(career_stats$total_value[career_stats$stat == "gamesPlayed"][[1]] %||% 0L)
    } else {
      0L
    }

    return(list(
      mode = "aggregated",
      career_stats = career_stats,
      season_stats = season_stats,
      season_squads = season_squads,
      games_played = games_played
    ))
  }

  stats_rows <- query_rows(
    conn,
    paste(
      "SELECT match_id, season, squad_name, stat, value_number",
      "FROM player_period_stats",
      "WHERE player_id = ?player_id AND value_number IS NOT NULL"
    ),
    list(player_id = player_id)
  )
  list(mode = "raw", stats_rows = stats_rows[!query_contract_is_percentage_stat(stats_rows$stat), , drop = FALSE])
}

fetch_player_season_metric_rows <- function(conn, seasons = NULL, team_id = NULL, round = NULL, stat = "points", search = "") {
  # Single query over all requested seasons; avoids one round-trip per season.
  # When seasons is NULL (no filter), omit the IN clause so the planner can do
  # a straight index scan on stat without a large IN list covering every season.
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL

  # Use the pre-aggregated player_match_stats table when available — it has
  # one row per player per match instead of one per period, so GROUP BY at the
  # season level scans ~4x fewer rows.
  stats_table <- if (has_player_match_stats(conn)) "player_match_stats" else "player_period_stats"
  value_col   <- if (identical(stats_table, "player_match_stats")) "match_value" else "value_number"
  has_participation <- has_player_match_stats(conn) && has_player_match_participation(conn)
  participation_join <- if (has_participation) {
    "INNER JOIN player_match_participation pmpart ON pmpart.player_id = stats.player_id AND pmpart.match_id = stats.match_id"
  } else ""
  matches_played_expr <- if (has_participation) "pmpart.match_id" else "stats.match_id"

  query <- paste(
    "SELECT stats.player_id, players.canonical_name AS player_name, MAX(stats.squad_name) AS squad_name,",
    paste0("stats.season, ?stat AS stat, ROUND(CAST(SUM(stats.", value_col, ") AS numeric), 2) AS total_value,"),
    paste0("COUNT(DISTINCT ", matches_played_expr, ") AS matches_played,"),
    paste0("ROUND(CAST(SUM(stats.", value_col, ") AS numeric) / NULLIF(COUNT(DISTINCT ", matches_played_expr, "), 0), 2) AS average_value"),
    paste0("FROM ", stats_table, " AS stats"),
    "INNER JOIN players ON players.player_id = stats.player_id",
    participation_join,
    "WHERE stats.stat = ?stat"
  )
  filters <- apply_stat_filters(
    query,
    list(stat = stat),
    seasons = seasons_filter,
    team_id = team_id,
    round_number = round,
    table_alias = "stats"
  )
  search_filters <- apply_player_search_filter(filters$query, filters$params, search, "stats.player_id")
  filters$query <- paste0(
    search_filters$query,
    " GROUP BY stats.player_id, players.canonical_name, stats.season"
  )
  filters$params <- search_filters$params

  query_rows(conn, filters$query, filters$params)
}

summarize_player_metric_rows <- function(rows) {
  if (!nrow(rows)) {
    return(rows)
  }

  rows$player_id <- suppressWarnings(as.integer(rows$player_id))
  rows$player_name <- as.character(rows$player_name)
  rows$squad_name <- as.character(rows$squad_name)
  rows$season <- suppressWarnings(as.integer(rows$season))
  rows$total_value <- suppressWarnings(as.numeric(rows$total_value))
  rows$matches_played <- suppressWarnings(as.integer(rows$matches_played))

  group_keys <- interaction(
    as.character(rows$player_id),
    rows$player_name,
    drop = TRUE,
    lex.order = TRUE
  )

  combined_rows <- lapply(split(seq_len(nrow(rows)), group_keys), function(indices) {
    part <- rows[indices, , drop = FALSE]
    latest_index <- order(-part$season, part$squad_name, na.last = TRUE)[[1]]
    total_value <- round(sum(part$total_value, na.rm = TRUE), 2)
    matches_played <- sum(part$matches_played, na.rm = TRUE)

    data.frame(
      player_id = part$player_id[[1]],
      player_name = part$player_name[[1]],
      squad_name = part$squad_name[[latest_index]],
      stat = part$stat[[1]],
      total_value = total_value,
      matches_played = matches_played,
      average_value = round(total_value / ifelse(matches_played == 0, NA_real_, matches_played), 2),
      stringsAsFactors = FALSE
    )
  })

  combined <- do.call(rbind, combined_rows)
  rownames(combined) <- NULL
  combined
}

sort_player_leader_rows <- function(rows, metric = "total", ranking = "highest") {
  if (!nrow(rows)) {
    return(rows)
  }

  order_column <- if (identical(metric, "average")) "average_value" else "total_value"
  rows$total_value <- suppressWarnings(as.numeric(rows$total_value))
  rows$average_value <- suppressWarnings(as.numeric(rows$average_value))
  rows$player_name <- as.character(rows$player_name)

  if (identical(ranking, "lowest")) {
    return(rows[order(rows[[order_column]], rows$player_name, na.last = TRUE), , drop = FALSE])
  }

  rows[order(-rows[[order_column]], rows$player_name, na.last = TRUE), , drop = FALSE]
}

top_player_ids_from_series_rows <- function(rows, metric = "total", ranking = "highest", limit = 10L) {
  if (!nrow(rows)) {
    return(integer())
  }

  summarized <- summarize_player_metric_rows(rows)
  ranked <- sort_player_leader_rows(summarized, metric, ranking = ranking)
  head(as.integer(ranked$player_id), limit)
}

sort_player_series_rows <- function(rows, metric = "total", ranking = "highest") {
  if (!nrow(rows)) {
    return(rows)
  }

  order_column <- if (identical(metric, "average")) "average_value" else "total_value"
  rows$season <- suppressWarnings(as.integer(rows$season))
  rows$total_value <- suppressWarnings(as.numeric(rows$total_value))
  rows$average_value <- suppressWarnings(as.numeric(rows$average_value))
  rows$player_name <- as.character(rows$player_name)

  if (identical(ranking, "lowest")) {
    return(rows[order(rows$season, rows[[order_column]], rows$player_name, na.last = TRUE), , drop = FALSE])
  }

  rows[order(rows$season, -rows[[order_column]], rows$player_name, na.last = TRUE), , drop = FALSE]
}

# Fetch highest/lowest game-level player stats with optimized query path
# Uses fast path (player_match_stats) when available; falls back to match_player_aggregation
# Efficiently filters by stat, seasons, team, round, phase via parameterized queries
# Respects ranking direction for sort order (highest/lowest)
# @param conn Database connection
# @param seasons Integer vector of seasons to filter or NULL (all seasons)
# @param team_id Squad ID to filter by or NULL (all teams)
# @param round Round number to filter or NULL (all rounds)
# @param competition_phase Phase name to filter or NULL (all phases)
# @param stat Stat key (default: "points"); cannot be synthetic "points" if using match aggregation fallback
# @param search Player name search filter (partial match on canonical_name, default: "")
# @param ranking "highest" or "lowest" (affects ORDER BY direction)
# @param limit Max rows (default: 10, hard cap: 1000)
# @return Data frame with player_id, player_name, squad_name, opponent, season, round_number, match_id, local_start_time, stat, total_value
fetch_player_game_high_rows <- function(conn, seasons = NULL, team_id = NULL, round = NULL, competition_phase = NULL, stat = "points", search = "", ranking = "highest", limit = 10L) {
  # Single query over all requested seasons; avoids one round-trip per season.
  # When seasons is NULL (no filter), omit the IN clause so the planner can do
  # a straight index scan on stat without a large IN list covering every season.
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  order_direction <- ranking_order_sql(ranking)

  if (has_player_match_stats(conn)) {
    # Fast path: player_match_stats is pre-aggregated at match level — no
    # GROUP BY needed. ORDER BY + LIMIT uses idx_pms_stat_value directly.
    query <- paste(
      "SELECT pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
      paste0(opponent_name_sql("pms.squad_id"), " AS opponent,"),
      "pms.season, pms.round_number, pms.match_id, matches.local_start_time,",
      "?stat AS stat, pms.match_value AS total_value",
      "FROM player_match_stats AS pms",
      "INNER JOIN players ON players.player_id = pms.player_id",
      "INNER JOIN matches ON matches.match_id = pms.match_id",
      "WHERE pms.stat = ?stat"
    )
    filters <- apply_stat_filters(
      query, list(stat = stat), seasons = seasons_filter, team_id = team_id,
      round_number = round, table_alias = "pms"
    )
    if (!is.null(competition_phase)) {
      filters$query <- paste0(filters$query, " AND COALESCE(matches.competition_phase, '') = ?competition_phase")
      filters$params$competition_phase <- as.character(competition_phase)
    }
    search_filters <- apply_player_search_filter(filters$query, filters$params, search, "pms.player_id")
    filters$query  <- paste0(
      search_filters$query,
      " ORDER BY pms.match_value ", order_direction, ", pms.season DESC, pms.round_number DESC, players.canonical_name ASC LIMIT ?limit"
    )
    filters$params <- search_filters$params
    filters$params$limit <- limit
    return(query_rows(conn, filters$query, filters$params))
  }

  # Fallback: aggregate period rows at query time (slower on B1ms)
  query <- paste(
    "SELECT stats.player_id, players.canonical_name AS player_name, stats.squad_name,",
    paste0(opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,"),
    "stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
    "?stat AS stat, ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
    "FROM player_period_stats AS stats",
    "INNER JOIN players ON players.player_id = stats.player_id",
    "INNER JOIN matches ON matches.match_id = stats.match_id",
    "WHERE stats.stat = ?stat"
  )
  filters <- apply_stat_filters(
    query,
    list(stat = stat),
    seasons = seasons_filter,
    team_id = team_id,
    round_number = round,
    table_alias = "stats"
  )
  if (!is.null(competition_phase)) {
    filters$query <- paste0(filters$query, " AND COALESCE(matches.competition_phase, '') = ?competition_phase")
    filters$params$competition_phase <- as.character(competition_phase)
  }
  search_filters <- apply_player_search_filter(filters$query, filters$params, search, "stats.player_id")
  filters$query <- paste0(
    search_filters$query,
    " GROUP BY stats.player_id, players.canonical_name, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
    " ORDER BY total_value ", order_direction, ", stats.season DESC, stats.round_number DESC, players.canonical_name ASC LIMIT ?limit"
  )
  filters$params <- search_filters$params
  filters$params$limit <- limit

  sort_query_result_rows(
    query_rows(conn, filters$query, filters$params),
    if (identical(ranking, "lowest")) "lowest" else "highest"
  )
}

fetch_team_game_high_rows <- function(conn, seasons = NULL, team_id = NULL, round = NULL, competition_phase = NULL, stat = "points", ranking = "highest", limit = 10L) {
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  order_direction <- ranking_order_sql(ranking)
  source_stat <- canonical_team_query_stat(stat)

  if (has_team_match_stats(conn)) {
    # Fast path: team_match_stats is pre-aggregated at match level — no
    # GROUP BY needed. ORDER BY + LIMIT uses idx_tms_stat_value directly.
    query <- paste(
      "SELECT tms.squad_id, tms.squad_name,",
      paste0(opponent_name_sql("tms.squad_id"), " AS opponent,"),
      "tms.season, tms.round_number, tms.match_id, matches.local_start_time,",
      "?display_stat AS stat, tms.match_value AS total_value",
      "FROM team_match_stats AS tms",
      "INNER JOIN matches ON matches.match_id = tms.match_id",
      "WHERE tms.stat = ?source_stat"
    )
    filters <- apply_stat_filters(
      query, list(display_stat = stat, source_stat = source_stat), seasons = seasons_filter, team_id = team_id,
      round_number = round, table_alias = "tms"
    )
    if (!is.null(competition_phase)) {
      filters$query <- paste0(filters$query, " AND COALESCE(matches.competition_phase, '') = ?competition_phase")
      filters$params$competition_phase <- as.character(competition_phase)
    }
    filters$query <- paste0(
      filters$query,
      " ORDER BY tms.match_value ", order_direction, ", tms.season DESC, tms.round_number DESC, tms.squad_name ASC LIMIT ?limit"
    )
    filters$params$limit <- limit
    return(query_rows(conn, filters$query, filters$params))
  }

  # Fallback: aggregate period rows at query time (slower on B1ms)
  query <- paste(
    "SELECT stats.squad_id, stats.squad_name,",
    paste0(opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,"),
    "stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
    "?display_stat AS stat, ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
    "FROM team_period_stats AS stats",
    "INNER JOIN matches ON matches.match_id = stats.match_id",
    "WHERE stats.stat = ?source_stat"
  )
  filters <- apply_stat_filters(
    query,
    list(display_stat = stat, source_stat = source_stat),
    seasons = seasons_filter,
    team_id = team_id,
    round_number = round,
    table_alias = "stats"
  )
  if (!is.null(competition_phase)) {
    filters$query <- paste0(filters$query, " AND COALESCE(matches.competition_phase, '') = ?competition_phase")
    filters$params$competition_phase <- as.character(competition_phase)
  }
  filters$query <- paste0(
    filters$query,
    " GROUP BY stats.squad_id, stats.squad_name, stats.season, stats.round_number, stats.match_id, matches.local_start_time",
    " ORDER BY total_value ", order_direction, ", stats.season DESC, stats.round_number DESC, stats.squad_name ASC LIMIT ?limit"
  )
  filters$params$limit <- limit

  query_rows(conn, filters$query, filters$params)
}

numeric_equal <- function(left, right, tolerance = 1e-9) {
  if (is.null(left) || is.null(right) || any(is.na(c(left, right)))) {
    return(FALSE)
  }

  abs(as.numeric(left) - as.numeric(right)) <= tolerance
}

record_badge_label <- function(scope = c("season", "archive"), ranking = "highest") {
  scope <- match.arg(scope)
  prefix <- if (identical(scope, "season")) "Season" else "All-time"
  suffix <- if (identical(ranking, "lowest")) "low" else "high"
  paste(prefix, suffix)
}

extract_first_numeric <- function(rows, column = "total_value") {
  if (!nrow(rows) || !(column %in% names(rows))) {
    return(NA_real_)
  }

  suppressWarnings(as.numeric(rows[[column]][[1]]))
}

# ---------------------------------------------------------------------------
# Batch spotlight helpers — reduce ~195 queries to ~30 per round-summary call
# ---------------------------------------------------------------------------

# Validates that stat names are alphanumeric camelCase (internal constants only,
# never user input) and returns a SQL IN list string.
safe_stat_in_sql <- function(stats) {
  valid <- stats[grepl("^[A-Za-z0-9]+$", stats)]
  dropped <- setdiff(stats, valid)
  if (length(dropped)) stop("Invalid stat names rejected from SQL list: ", paste(dropped, collapse = ", "))
  if (!length(valid)) return("")
  paste(sprintf("'%s'", valid), collapse = ", ")
}

# Batch-fetch the top-1 player row per stat for a given season/round in a single
# DB round-trip.  Returns a named list keyed by stat name.
fetch_player_spotlight_rows <- function(conn, seasons, round, competition_phase, stats) {
  empty <- setNames(lapply(stats, function(s) data.frame()), stats)
  if (!length(stats)) return(empty)
  stat_sql <- safe_stat_in_sql(stats)
  if (!nzchar(stat_sql)) return(empty)

  if (has_player_match_stats(conn)) {
    query <- paste0(
      "WITH ranked AS (",
      " SELECT pms.stat, pms.player_id, players.canonical_name AS player_name, pms.squad_name,",
      "   ", opponent_name_sql("pms.squad_id"), " AS opponent,",
      "   pms.season, pms.round_number, pms.match_id, matches.local_start_time,",
      "   pms.match_value AS total_value,",
      "   ROW_NUMBER() OVER (PARTITION BY pms.stat",
      "     ORDER BY pms.match_value DESC, pms.season DESC, pms.round_number DESC,",
      "              players.canonical_name ASC) AS rn",
      " FROM player_match_stats pms",
      " INNER JOIN players ON players.player_id = pms.player_id",
      " INNER JOIN matches ON matches.match_id = pms.match_id",
      " WHERE pms.stat IN (", stat_sql, ")",
      "   AND pms.season = ?season",
      "   AND pms.round_number = ?round_number",
      "   AND COALESCE(matches.competition_phase, '') = ?competition_phase",
      ")",
      " SELECT stat, player_id, player_name, squad_name, opponent,",
      "   season, round_number, match_id, local_start_time, total_value",
      " FROM ranked WHERE rn = 1"
    )
    rows <- tryCatch(
      query_rows(conn, query, list(
        season            = as.integer(seasons[[1]]),
        round_number      = as.integer(round),
        competition_phase = as.character(competition_phase %||% "")
      )),
      error = function(e) {
        api_log("WARN", "spotlight_player_batch_failed",
          error_class = paste(class(e), collapse = "/"),
          error_message = conditionMessage(e))
        data.frame()
      }
    )
    result <- lapply(stats, function(s) {
      r <- rows[!is.na(rows$stat) & rows$stat == s, , drop = FALSE]
      if (nrow(r)) r else data.frame()
    })
    names(result) <- stats
    return(result)
  }

  # Fallback when player_match_stats is unavailable
  lapply(setNames(stats, stats), function(s) {
    fetch_player_game_high_rows(
      conn, seasons = seasons, round = round,
      competition_phase = competition_phase,
      stat = s, ranking = "highest", limit = 1L
    )
  })
}

# Batch-fetch the top-1 team row per stat for a given season/round in a single
# DB round-trip.  Returns a named list keyed by stat name.
fetch_team_spotlight_rows <- function(conn, seasons, round, competition_phase, stats, ranking = "highest") {
  empty <- setNames(lapply(stats, function(s) data.frame()), stats)
  if (!length(stats)) return(empty)
  stat_sql <- safe_stat_in_sql(stats)
  if (!nzchar(stat_sql)) return(empty)
  order_dir <- ranking_order_sql(ranking)

  if (has_team_match_stats(conn)) {
    query <- paste0(
      "WITH ranked AS (",
      " SELECT tms.stat, tms.squad_id, tms.squad_name,",
      "   ", opponent_name_sql("tms.squad_id"), " AS opponent,",
      "   tms.season, tms.round_number, tms.match_id, matches.local_start_time,",
      "   tms.match_value AS total_value,",
      "   ROW_NUMBER() OVER (PARTITION BY tms.stat",
      "     ORDER BY tms.match_value ", order_dir, ", tms.season DESC, tms.round_number DESC,",
      "              tms.squad_name ASC) AS rn",
      " FROM team_match_stats tms",
      " INNER JOIN matches ON matches.match_id = tms.match_id",
      " WHERE tms.stat IN (", stat_sql, ")",
      "   AND tms.season = ?season",
      "   AND tms.round_number = ?round_number",
      "   AND COALESCE(matches.competition_phase, '') = ?competition_phase",
      ")",
      " SELECT stat, squad_id, squad_name, opponent,",
      "   season, round_number, match_id, local_start_time, total_value",
      " FROM ranked WHERE rn = 1"
    )
    rows <- tryCatch(
      query_rows(conn, query, list(
        season            = as.integer(seasons[[1]]),
        round_number      = as.integer(round),
        competition_phase = as.character(competition_phase %||% "")
      )),
      error = function(e) {
        api_log("WARN", "spotlight_team_batch_failed",
          error_class = paste(class(e), collapse = "/"),
          error_message = conditionMessage(e))
        data.frame()
      }
    )
    result <- lapply(stats, function(s) {
      r <- rows[!is.na(rows$stat) & rows$stat == s, , drop = FALSE]
      if (nrow(r)) r else data.frame()
    })
    names(result) <- stats
    return(result)
  }

  # Fallback: aggregate period rows at query time
  query <- paste0(
    "WITH agg AS (",
    " SELECT stats.stat, stats.squad_id, stats.squad_name,",
    "   ", opponent_name_sql("stats.squad_id", aggregate = TRUE), " AS opponent,",
    "   stats.season, stats.round_number, stats.match_id, matches.local_start_time,",
    "   ROUND(CAST(SUM(stats.value_number) AS numeric), 2) AS total_value",
    " FROM team_period_stats stats",
    " INNER JOIN matches ON matches.match_id = stats.match_id",
    " WHERE stats.stat IN (", stat_sql, ")",
    "   AND stats.season = ?season",
    "   AND stats.round_number = ?round_number",
    "   AND COALESCE(matches.competition_phase, '') = ?competition_phase",
    " GROUP BY stats.stat, stats.squad_id, stats.squad_name,",
    "   stats.season, stats.round_number, stats.match_id, matches.local_start_time",
    "), ranked AS (",
    " SELECT *,",
    "   ROW_NUMBER() OVER (PARTITION BY stat",
    "     ORDER BY total_value ", order_dir, ", season DESC, round_number DESC, squad_name ASC) AS rn",
    " FROM agg",
    ")",
    " SELECT stat, squad_id, squad_name, opponent,",
    "   season, round_number, match_id, local_start_time, total_value",
    " FROM ranked WHERE rn = 1"
  )

  rows <- tryCatch(
    query_rows(conn, query, list(
      season            = as.integer(seasons[[1]]),
      round_number      = as.integer(round),
      competition_phase = as.character(competition_phase %||% "")
    )),
    error = function(e) {
      api_log("WARN", "spotlight_team_batch_failed",
        error_class = paste(class(e), collapse = "/"),
        error_message = conditionMessage(e))
      data.frame()
    }
  )

  result <- lapply(stats, function(s) {
    r <- rows[!is.na(rows$stat) & rows$stat == s, , drop = FALSE]
    if (nrow(r)) r else data.frame()
  })
  names(result) <- stats
  result
}

# Batch-fetch the best value per stat across all time (season=NULL) or within a season.
# Returns a named numeric vector.
fetch_spotlight_bests <- function(conn, subject_type, stats, season = NULL, ranking = "highest") {
  result <- setNames(rep(NA_real_, length(stats)), stats)
  if (!length(stats)) return(result)
  stat_sql <- safe_stat_in_sql(stats)
  if (!nzchar(stat_sql)) return(result)
  agg_fn        <- if (identical(ranking, "highest")) "MAX" else "MIN"
  season_clause <- if (!is.null(season)) " AND season = ?season" else ""
  params        <- if (!is.null(season)) list(season = as.integer(season)) else list()

  query <- if (identical(subject_type, "player") && has_player_match_stats(conn)) {
    paste0(
      "SELECT stat, ", agg_fn, "(match_value) AS best_value",
      " FROM player_match_stats WHERE stat IN (", stat_sql, ")", season_clause,
      " GROUP BY stat"
    )
  } else if (identical(subject_type, "player")) {
    paste0(
      "SELECT stat, ", agg_fn, "(total_value) AS best_value FROM (",
      " SELECT stat, player_id, match_id,",
      "   ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
      " FROM player_period_stats WHERE stat IN (", stat_sql, ")", season_clause,
      " GROUP BY stat, player_id, match_id) sub GROUP BY stat"
    )
  } else if (identical(subject_type, "team") && has_team_match_stats(conn)) {
    paste0(
      "SELECT stat, ", agg_fn, "(match_value) AS best_value",
      " FROM team_match_stats WHERE stat IN (", stat_sql, ")", season_clause,
      " GROUP BY stat"
    )
  } else {
    paste0(
      "SELECT stat, ", agg_fn, "(total_value) AS best_value FROM (",
      " SELECT stat, squad_id, match_id,",
      "   ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
      " FROM team_period_stats WHERE stat IN (", stat_sql, ")", season_clause,
      " GROUP BY stat, squad_id, match_id) sub GROUP BY stat"
    )
  }
  rows <- tryCatch(
    query_rows(conn, query, params),
    error = function(e) {
      api_log("WARN", "spotlight_bests_failed",
        error_class = paste(class(e), collapse = "/"),
        error_message = conditionMessage(e))
      data.frame()
    }
  )
  if (nrow(rows) && all(c("stat", "best_value") %in% names(rows))) {
    for (i in seq_len(nrow(rows))) {
      s <- as.character(rows$stat[[i]])
      if (s %in% names(result)) {
        result[[s]] <- suppressWarnings(as.numeric(rows$best_value[[i]]))
      }
    }
  }
  result
}

# Combined single-query fetch of archive bests AND archive ranks per stat.
# Saves one DB round-trip vs calling fetch_spotlight_bests + batch_compute_archive_ranks.
# stat_values: named list of stat -> numeric threshold (NA values pre-filtered).
# Returns list(bests = named numeric, ranks = named integer).
fetch_spotlight_archive_data <- function(conn, subject_type, stat_values, ranking = "highest") {
  stats      <- names(stat_values)
  stat_sql   <- safe_stat_in_sql(stats)
  agg_fn     <- if (identical(ranking, "highest")) "MAX" else "MIN"
  compare_op <- if (identical(ranking, "highest")) ">" else "<"

  empty_bests <- setNames(rep(NA_real_,    length(stats)), stats)
  empty_ranks <- setNames(rep(NA_integer_, length(stats)), stats)
  if (!length(stats) || !nzchar(stat_sql)) return(list(bests = empty_bests, ranks = empty_ranks))

  make_rank_case <- function(value_col) {
    parts <- vapply(stats, function(s) {
      v <- as.numeric(stat_values[[s]])
      sprintf("WHEN stat = '%s' AND %s %s %.15g THEN 1", s, value_col, compare_op, v)
    }, character(1))
    paste0("CASE ", paste(parts, collapse = " "), " END")
  }

  query <- tryCatch({
    if (identical(subject_type, "player") && has_player_match_stats(conn)) {
      paste0(
        "SELECT stat, ", agg_fn, "(match_value) AS best_value,",
        " COUNT(", make_rank_case("match_value"), ") + 1 AS rank_for_stat",
        " FROM player_match_stats WHERE stat IN (", stat_sql, ")",
        " GROUP BY stat"
      )
    } else if (identical(subject_type, "player")) {
      paste0(
        "SELECT stat, ", agg_fn, "(total_value) AS best_value,",
        " COUNT(", make_rank_case("total_value"), ") + 1 AS rank_for_stat FROM (",
        " SELECT stat, player_id, match_id,",
        "   ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
        " FROM player_period_stats WHERE stat IN (", stat_sql, ")",
        " GROUP BY stat, player_id, match_id) sub GROUP BY stat"
      )
    } else if (identical(subject_type, "team") && has_team_match_stats(conn)) {
      paste0(
        "SELECT stat, ", agg_fn, "(match_value) AS best_value,",
        " COUNT(", make_rank_case("match_value"), ") + 1 AS rank_for_stat",
        " FROM team_match_stats WHERE stat IN (", stat_sql, ")",
        " GROUP BY stat"
      )
    } else {
      paste0(
        "SELECT stat, ", agg_fn, "(total_value) AS best_value,",
        " COUNT(", make_rank_case("total_value"), ") + 1 AS rank_for_stat FROM (",
        " SELECT stat, squad_id, match_id,",
        "   ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
        " FROM team_period_stats WHERE stat IN (", stat_sql, ")",
        " GROUP BY stat, squad_id, match_id) sub GROUP BY stat"
      )
    }
  }, error = function(e) NULL)
  rows <- tryCatch(query_rows(conn, query, list()), error = function(e) data.frame())

  bests <- empty_bests
  ranks <- empty_ranks
  if (nrow(rows) && "stat" %in% names(rows)) {
    for (i in seq_len(nrow(rows))) {
      s <- as.character(rows$stat[[i]])
      if (s %in% stats) {
        if ("best_value" %in% names(rows))
          bests[[s]] <- suppressWarnings(as.numeric(rows$best_value[[i]]))
        if ("rank_for_stat" %in% names(rows)) {
          r <- suppressWarnings(as.integer(rows$rank_for_stat[[i]]))
          if (!is.na(r) && r > 0L) ranks[[s]] <- r
        }
      }
    }
  }
  list(bests = bests, ranks = ranks)
}

# Pure function: compute record badges from pre-fetched best vectors (no DB access).
spotlight_badges <- function(stat, ranking, total_value, season_bests, archive_bests) {
  if (is.null(total_value) || is.na(total_value)) return(character())
  compare_fn   <- if (identical(ranking, "highest")) `>=` else `<=`
  badges       <- character()
  season_best  <- season_bests[[stat]]
  archive_best <- archive_bests[[stat]]
  if (!is.null(season_best)  && !is.na(season_best)  && compare_fn(as.numeric(total_value), as.numeric(season_best)))
    badges <- c(badges, record_badge_label("season",  ranking))
  if (!is.null(archive_best) && !is.na(archive_best) && compare_fn(as.numeric(total_value), as.numeric(archive_best)))
    badges <- c(badges, record_badge_label("archive", ranking))
  badges
}

# ---------------------------------------------------------------------------

fetch_player_points_high <- function(conn, seasons = NULL, round = NULL, competition_phase = NULL, ranking = "highest", limit = 1L) {
  if (has_player_points_stat(conn)) {
    return(fetch_player_game_high_rows(
      conn,
      seasons = seasons,
      round = round,
      competition_phase = competition_phase,
      stat = "points",
      ranking = ranking,
      limit = limit
    ))
  }

  order_direction <- ranking_order_sql(ranking)

  query <- paste(
    "SELECT pms1.player_id, players.canonical_name AS player_name, pms1.squad_name,",
    paste0(opponent_name_sql("pms1.squad_id"), " AS opponent,"),
    "pms1.season, pms1.round_number, pms1.match_id, matches.local_start_time,",
    "'points' AS stat,",
    "(COALESCE(pms1.match_value, 0) + 2 * COALESCE(pms2.match_value, 0)) AS total_value",
    "FROM player_match_stats AS pms1",
    "LEFT JOIN player_match_stats AS pms2",
    "  ON pms1.player_id = pms2.player_id AND pms1.match_id = pms2.match_id AND pms2.stat = 'goal2'",
    "INNER JOIN players ON players.player_id = pms1.player_id",
    "INNER JOIN matches ON matches.match_id = pms1.match_id",
    "WHERE pms1.stat = 'goal1'"
  )

  params <- list()
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  if (!is.null(seasons_filter)) {
    season_result <- append_integer_in_filter(query, params, "pms1.season", seasons_filter, "season")
    query  <- season_result$query
    params <- season_result$params
  }
  if (!is.null(round)) {
    query <- paste0(query, " AND pms1.round_number = ?round_number")
    params$round_number <- as.integer(round)
  }
  if (!is.null(competition_phase)) {
    query <- paste0(query, " AND COALESCE(matches.competition_phase, '') = ?competition_phase")
    params$competition_phase <- as.character(competition_phase)
  }
  query <- paste0(
    query,
    " ORDER BY total_value ", order_direction,
    ", pms1.season DESC, pms1.round_number DESC, players.canonical_name ASC LIMIT ?limit"
  )
  params$limit <- limit

  query_rows(conn, query, params)
}

fetch_team_points_high <- function(conn, seasons = NULL, round = NULL, competition_phase = NULL, ranking = "highest", limit = 1L) {
  order_direction <- ranking_order_sql(ranking)

  query <- paste(
    "SELECT sq.squad_id, sq.squad_name, sq.opponent, sq.season, sq.round_number, sq.match_id,",
    "sq.local_start_time, 'points' AS stat, sq.total_value",
    "FROM (",
    "  SELECT m.home_squad_id AS squad_id, m.home_squad_name AS squad_name, m.away_squad_name AS opponent,",
    "  m.season, m.round_number, m.match_id, m.local_start_time,",
    "  COALESCE(m.competition_phase, '') AS competition_phase, CAST(m.home_score AS numeric) AS total_value",
    "  FROM matches m WHERE m.home_score IS NOT NULL",
    "  UNION ALL",
    "  SELECT m.away_squad_id, m.away_squad_name, m.home_squad_name,",
    "  m.season, m.round_number, m.match_id, m.local_start_time,",
    "  COALESCE(m.competition_phase, ''), CAST(m.away_score AS numeric)",
    "  FROM matches m WHERE m.away_score IS NOT NULL",
    ") sq WHERE 1=1"
  )

  params <- list()
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  if (!is.null(seasons_filter)) {
    season_result <- append_integer_in_filter(query, params, "sq.season", seasons_filter, "season")
    query  <- season_result$query
    params <- season_result$params
  }
  if (!is.null(round)) {
    query <- paste0(query, " AND sq.round_number = ?round_number")
    params$round_number <- as.integer(round)
  }
  if (!is.null(competition_phase)) {
    query <- paste0(query, " AND sq.competition_phase = ?competition_phase")
    params$competition_phase <- as.character(competition_phase)
  }
  query <- paste0(
    query,
    sprintf(" ORDER BY sq.total_value %s, sq.season DESC, sq.round_number DESC, sq.squad_name ASC LIMIT ?limit", order_direction)
  )
  params$limit <- limit

  query_rows(conn, query, params)
}

points_record_badges_from_values <- function(total_value, season_best_value, archive_best_value, ranking = "highest") {
  if (is.null(total_value) || is.na(total_value)) {
    return(character())
  }

  badges <- character()
  if (numeric_equal(total_value, season_best_value)) {
    badges <- c(badges, record_badge_label("season", ranking))
  }
  if (numeric_equal(total_value, archive_best_value)) {
    badges <- c(badges, record_badge_label("archive", ranking))
  }
  unique(badges)
}

points_record_badges <- function(conn, subject_type = c("team", "player"), ranking = "highest", total_value, season, season_best_value = NULL, archive_best_value = NULL) {
  subject_type <- match.arg(subject_type)

  if (is.null(total_value) || is.na(total_value) || is.null(season) || is.na(season)) {
    return(character())
  }

  if (!is.null(season_best_value) && !is.null(archive_best_value)) {
    return(points_record_badges_from_values(total_value, season_best_value, archive_best_value, ranking))
  }

  fetcher <- if (identical(subject_type, "team")) fetch_team_points_high else fetch_player_points_high
  if (is.null(season_best_value)) {
    season_best_value <- extract_first_numeric(fetcher(conn, seasons = as.integer(season), ranking = ranking, limit = 1L))
  }
  if (is.null(archive_best_value)) {
    archive_best_value <- extract_first_numeric(fetcher(conn, seasons = NULL, ranking = ranking, limit = 1L))
  }

  points_record_badges_from_values(total_value, season_best_value, archive_best_value, ranking)
}

# Compute all-time rank for a statistical value
# Uses standard competition ranking (COUNT(*) + 1): tied entries share same rank, next rank skips
# Handles special case of "points" stat which is synthetic (goal1 + 2*goal2)
# Wraps in tryCatch to gracefully handle rank query failures without crashing caller
# @param conn Database connection
# @param subject_type "team" or "player"
# @param stat Stat key (e.g., "goals", "intercepts", "points" for synthetic points)
# @param ranking "highest" (COUNT > value) or "lowest" (COUNT < value)
# @param total_value The value to rank against (e.g., 50 if ranking 50 goals)
# @return Integer rank (1st highest, 2nd highest, etc) or NA_integer_ if:
#   - total_value is NULL/NA
#   - query fails (returns NA, doesn't throw)
#   - player_match_stats table missing
compute_archive_rank <- function(conn, subject_type = c("team", "player"), stat, ranking = "highest", total_value) {
  subject_type <- match.arg(subject_type)

  if (is.null(total_value) || is.na(total_value)) {
    return(NA_integer_)
  }

  compare_op <- if (identical(ranking, "highest")) ">" else "<"

  count_row <- tryCatch({
    if (identical(stat, "points")) {
      if (identical(subject_type, "player") && has_player_points_stat(conn)) {
        query_rows(
          conn,
          paste0(
            "SELECT COUNT(*) + 1 AS rank FROM player_match_stats",
            " WHERE stat = 'points' AND match_value ", compare_op, " ?total_value"
          ),
          list(total_value = as.numeric(total_value))
        )
      } else if (identical(subject_type, "player")) {
        query_rows(
          conn,
          paste0(
            "SELECT COUNT(*) + 1 AS rank FROM (",
            " SELECT COALESCE(pms1.match_value, 0) + 2 * COALESCE(pms2.match_value, 0) AS total_value",
            " FROM player_match_stats pms1",
            " LEFT JOIN player_match_stats pms2",
            "   ON pms1.player_id = pms2.player_id AND pms1.match_id = pms2.match_id AND pms2.stat = 'goal2'",
            " WHERE pms1.stat = 'goal1'",
            ") sub WHERE total_value ", compare_op, " ?total_value"
          ),
          list(total_value = as.numeric(total_value))
        )
      } else {
        query_rows(
          conn,
          paste0(
            "SELECT COUNT(*) + 1 AS rank FROM (",
            " SELECT CAST(home_score AS numeric) AS total_value FROM matches WHERE home_score IS NOT NULL",
            " UNION ALL",
            " SELECT CAST(away_score AS numeric) FROM matches WHERE away_score IS NOT NULL",
            ") sq WHERE total_value ", compare_op, " ?total_value"
          ),
          list(total_value = as.numeric(total_value))
        )
      }
    } else if (identical(subject_type, "player")) {
      if (has_player_match_stats(conn)) {
        query_rows(
          conn,
          paste0(
            "SELECT COUNT(*) + 1 AS rank FROM player_match_stats",
            " WHERE stat = ?stat AND match_value ", compare_op, " ?total_value"
          ),
          list(stat = stat, total_value = as.numeric(total_value))
        )
      } else {
        query_rows(
          conn,
          paste0(
            "SELECT COUNT(*) + 1 AS rank FROM (",
            " SELECT ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
            " FROM player_period_stats WHERE stat = ?stat GROUP BY player_id, match_id",
            ") sub WHERE total_value ", compare_op, " ?total_value"
          ),
          list(stat = stat, total_value = as.numeric(total_value))
        )
      }
    } else if (has_team_match_stats(conn)) {
      source_stat <- canonical_team_query_stat(stat)
      query_rows(
        conn,
        paste0(
          "SELECT COUNT(*) + 1 AS rank FROM team_match_stats",
          " WHERE stat = ?source_stat AND match_value ", compare_op, " ?total_value"
        ),
        list(source_stat = source_stat, total_value = as.numeric(total_value))
      )
    } else {
      source_stat <- canonical_team_query_stat(stat)
      query_rows(
        conn,
        paste0(
          "SELECT COUNT(*) + 1 AS rank FROM (",
          " SELECT ROUND(CAST(SUM(value_number) AS numeric), 2) AS total_value",
          " FROM team_period_stats WHERE stat = ?source_stat GROUP BY squad_id, match_id",
          ") sub WHERE total_value ", compare_op, " ?total_value"
        ),
        list(source_stat = source_stat, total_value = as.numeric(total_value))
      )
    }
  }, error = function(e) {
    data.frame(rank = NA_integer_)
  })

  rank_val <- suppressWarnings(as.integer(count_row$rank[[1]] %||% NA_integer_))
  if (is.na(rank_val) || rank_val <= 0L) return(NA_integer_)
  rank_val
}

margin_record_badges <- function(conn, margin_value, season) {
  if (is.null(margin_value) || is.na(margin_value) || is.null(season) || is.na(season)) {
    return(character())
  }

  row <- query_rows(
    conn,
    paste(
      "SELECT",
      "  MAX(CASE WHEN season = ?season THEN ABS(home_score - away_score) END) AS season_max,",
      "  MAX(ABS(home_score - away_score)) AS archive_max",
      "FROM matches",
      "WHERE home_score IS NOT NULL AND away_score IS NOT NULL"
    ),
    list(season = as.integer(season))
  )

  badges <- character()
  if (numeric_equal(margin_value, extract_first_numeric(row, "season_max"))) {
    badges <- c(badges, record_badge_label("season", "highest"))
  }
  if (numeric_equal(margin_value, extract_first_numeric(row, "archive_max"))) {
    badges <- c(badges, record_badge_label("archive", "highest"))
  }

  unique(badges)
}

format_round_label <- function(competition_phase, round_number, season = NULL, conn = NULL) {
  phase <- trimws(as.character(competition_phase %||% ""))
  round_value <- suppressWarnings(as.integer(round_number))

  if (!nzchar(phase) || grepl("^regular", phase, ignore.case = TRUE)) {
    return(sprintf("Round %s", round_value))
  }

  if (grepl("^finals", phase, ignore.case = TRUE) && !is.null(conn) && !is.null(season)) {
    max_regular <- suppressWarnings(as.integer(
      query_rows(
        conn,
        paste(
          "SELECT MAX(round_number) AS max_round",
          "FROM matches",
          "WHERE season = ?season",
          "AND COALESCE(competition_phase, '') = 'regular'"
        ),
        list(season = as.integer(season))
      )$max_round[[1]]
    ))

    if (!is.na(max_regular) && max_regular > 0L && !is.na(round_value)) {
      finals_label <- switch(
        as.character(round_value - max_regular),
        "1" = "Semi Finals",
        "2" = "Preliminary Final",
        "3" = "Grand Final",
        NULL
      )
      if (!is.null(finals_label)) {
        return(finals_label)
      }
    }
  }

  sprintf("%s Round %s", phase, round_value)
}

fetch_latest_completed_round <- function(conn, season = NULL, round = NULL) {
  query <- paste(
    "SELECT season, COALESCE(competition_phase, '') AS competition_phase, round_number,",
    "COUNT(*) AS total_matches, MAX(local_start_time) AS round_end_time",
    "FROM matches",
    "WHERE home_score IS NOT NULL AND away_score IS NOT NULL"
  )
  params <- list()

  if (!is.null(season)) {
    query <- paste0(query, " AND season = ?season")
    params$season <- as.integer(season)
  }

  if (!is.null(round)) {
    query <- paste0(query, " AND round_number = ?round_number")
    params$round_number <- as.integer(round)
  }

  query <- paste0(
    query,
    " GROUP BY season, COALESCE(competition_phase, ''), round_number",
    " ORDER BY season DESC, round_end_time DESC, round_number DESC LIMIT 1"
  )

  query_rows(conn, query, params)
}

fetch_next_preview_round <- function(conn, season = NULL, now_utc = NULL) {
  if (is.null(now_utc)) {
    now_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  }

  query <- paste(
    "SELECT season, COALESCE(competition_phase, '') AS competition_phase, round_number,",
    "COUNT(*) AS total_matches, MIN(utc_start_time) AS round_start_time",
    "FROM matches",
    "WHERE home_score IS NULL AND away_score IS NULL",
    "AND utc_start_time IS NOT NULL AND utc_start_time > ?now"
  )
  params <- list(now = now_utc)

  if (!is.null(season)) {
    query <- paste0(query, " AND season = ?season")
    params$season <- as.integer(season)
  }

  query <- paste0(
    query,
    " GROUP BY season, COALESCE(competition_phase, ''), round_number",
    " ORDER BY round_start_time ASC, season DESC, round_number ASC LIMIT 1"
  )

  query_rows(conn, query, params)
}

fetch_round_matches <- function(conn, season, competition_phase = "", round_number) {
  query_rows(
    conn,
    paste(
      "SELECT match_id, season, COALESCE(competition_phase, '') AS competition_phase, round_number, game_number, local_start_time, venue_name,",
      "home_squad_id, home_squad_name, home_score, away_squad_id, away_squad_name, away_score,",
      "ABS(home_score - away_score) AS margin,",
      "CASE",
      "WHEN home_score = away_score THEN 'Draw'",
      "WHEN home_score > away_score THEN home_squad_name",
      "ELSE away_squad_name",
      "END AS winner_name",
      "FROM matches",
      "WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
      "AND season = ?season",
      "AND COALESCE(competition_phase, '') = ?competition_phase",
      "AND round_number = ?round_number",
      "ORDER BY local_start_time ASC, game_number ASC, match_id ASC"
    ),
    list(
      season = as.integer(season),
      competition_phase = as.character(competition_phase %||% ""),
      round_number = as.integer(round_number)
    )
  )
}

build_round_match_summary <- function(matches) {
  if (!nrow(matches)) {
    return(list(
      total_matches = 0L,
      total_goals = 0,
      biggest_margin = NULL,
      closest_margin = NULL,
      average_margin = NULL,
      round_high_team_score = NULL,
      biggest_margin_match = NULL,
      closest_match = NULL
    ))
  }

  all_scores <- suppressWarnings(as.numeric(c(matches$home_score, matches$away_score)))
  margins <- suppressWarnings(as.numeric(matches$margin))
  biggest_index <- which.max(margins)
  closest_index <- which.min(margins)

  list(
    total_matches = nrow(matches),
    total_goals = sum(all_scores, na.rm = TRUE),
    biggest_margin = suppressWarnings(as.numeric(matches$margin[[biggest_index]])),
    closest_margin = suppressWarnings(as.numeric(matches$margin[[closest_index]])),
    average_margin = round(mean(margins, na.rm = TRUE), 1),
    round_high_team_score = max(all_scores, na.rm = TRUE),
    biggest_margin_match = row_to_record(matches, biggest_index),
    closest_match = row_to_record(matches, closest_index)
  )
}

performance_entry_from_row <- function(row, title, subject_type = c("player", "team"), ranking = "highest", badges = character(), historical_rank = NULL) {
  subject_type <- match.arg(subject_type)

  if (!nrow(row)) {
    return(NULL)
  }

  list(
    title = title,
    stat = normalize_record_value(row$stat[[1]]),
    stat_label = query_stat_label(as.character(row$stat[[1]])),
    ranking = ranking,
    value = suppressWarnings(as.numeric(row$total_value[[1]])),
    subject_name = normalize_record_value(row[[if (identical(subject_type, "player")) "player_name" else "squad_name"]][[1]]),
    squad_name = normalize_record_value(row$squad_name[[1]] %||% NULL),
    opponent = normalize_record_value(row$opponent[[1]] %||% NULL),
    season = suppressWarnings(as.integer(row$season[[1]])),
    round_number = suppressWarnings(as.integer(row$round_number[[1]])),
    local_start_time = normalize_record_value(row$local_start_time[[1]] %||% NULL),
    player_id = if (identical(subject_type, "player") && "player_id" %in% names(row)) suppressWarnings(as.integer(row$player_id[[1]])) else NULL,
    badges = unique(as.character(badges)),
    historical_rank = if (!is.null(historical_rank) && !is.na(historical_rank)) as.integer(historical_rank) else NULL
  )
}

build_round_fact <- function(title, value, detail, badges = character()) {
  list(
    title = title,
    value = value,
    detail = detail,
    badges = unique(as.character(badges))
  )
}

fetch_next_upcoming_round <- function(conn, season = NULL, now_utc = NULL) {
  fetch_next_preview_round(conn, season, now_utc)
}

fetch_upcoming_round_matches <- function(conn, season, competition_phase = "", round_number, now_utc) {
  query_rows(
    conn,
    paste(
      "SELECT match_id, season, COALESCE(competition_phase, '') AS competition_phase, round_number, game_number, local_start_time, venue_name,",
      "home_squad_id, home_squad_name, away_squad_id, away_squad_name, home_score, away_score",
      "FROM matches",
      "WHERE utc_start_time IS NOT NULL",
      "AND season = ?season",
      "AND COALESCE(competition_phase, '') = ?competition_phase",
      "AND round_number = ?round_number",
      "AND home_score IS NULL AND away_score IS NULL",
      "AND utc_start_time > ?now",
      "ORDER BY local_start_time ASC, game_number ASC, match_id ASC"
    ),
    list(
      season = as.integer(season),
      competition_phase = as.character(competition_phase %||% ""),
      round_number = as.integer(round_number),
      now = as.character(now_utc)
    )
  )
}

round_preview_team_logo_url <- function(team_name) {
  normalized <- trimws(as.character(team_name %||% ""))
  if (!nzchar(normalized)) {
    return(NULL)
  }

  logo_file <- c(
    "NSW Swifts" = "swifts.svg",
    "GIANTS Netball" = "giants.svg",
    "Queensland Firebirds" = "firebirds.svg",
    "Sunshine Coast Lightning" = "lightning.svg",
    "Melbourne Mavericks" = "mavericks.svg",
    "West Coast Fever" = "fever.svg",
    "Adelaide Thunderbirds" = "thunderbirds.svg",
    "Melbourne Vixens" = "vixens.svg"
  )[normalized]

  if (is.null(logo_file) || !length(logo_file) || is.na(logo_file) || !nzchar(logo_file)) {
    return(NULL)
  }

  paste0("/team-logos/", logo_file)
}

preview_placeholder_params <- function(values, prefix) {
  values <- sort(unique(as.integer(values[!is.na(values)])))
  if (!length(values)) {
    return(list(placeholders = "", params = list(), values = values))
  }
  keys <- sprintf("%s_%d", prefix, seq_along(values))
  list(
    placeholders = paste0("?", keys, collapse = ", "),
    params = stats::setNames(as.list(values), keys),
    values = values
  )
}

preview_pair_history <- function(history, home_squad_id, away_squad_id) {
  if (!nrow(history)) return(history)
  history[
    (history$home_squad_id == home_squad_id & history$away_squad_id == away_squad_id) |
      (history$home_squad_id == away_squad_id & history$away_squad_id == home_squad_id),
    , drop = FALSE
  ]
}

preview_head_to_head_from_history <- function(history, home_squad_id, away_squad_id, home_team_name, away_team_name) {
  pair_rows <- preview_pair_history(history, home_squad_id, away_squad_id)
  if (!nrow(pair_rows)) return(NULL)
  meetings <- nrow(pair_rows)
  home_wins <- sum(
    (pair_rows$home_squad_id == home_squad_id & pair_rows$home_score > pair_rows$away_score) |
      (pair_rows$away_squad_id == home_squad_id & pair_rows$away_score > pair_rows$home_score)
  )
  away_wins <- sum(
    (pair_rows$home_squad_id == away_squad_id & pair_rows$home_score > pair_rows$away_score) |
      (pair_rows$away_squad_id == away_squad_id & pair_rows$away_score > pair_rows$home_score)
  )
  summary <- if (home_wins == away_wins) {
    sprintf("%s and %s are level %s-%s over %s meetings.", home_team_name, away_team_name, home_wins, away_wins, meetings)
  } else if (home_wins > away_wins) {
    sprintf("%s lead the head-to-head record %s-%s over %s meetings.", home_team_name, home_wins, away_wins, meetings)
  } else {
    sprintf("%s lead the head-to-head record %s-%s over %s meetings.", away_team_name, away_wins, home_wins, meetings)
  }
  list(meetings = as.integer(meetings), home_wins = as.integer(home_wins), away_wins = as.integer(away_wins), summary = summary)
}

preview_last_meeting_from_history <- function(history, home_squad_id, away_squad_id) {
  pair_rows <- preview_pair_history(history, home_squad_id, away_squad_id)
  if (!nrow(pair_rows)) return(NULL)
  row <- pair_rows[1, , drop = FALSE]
  home_score <- as.integer(row$home_score[[1]])
  away_score <- as.integer(row$away_score[[1]])
  if (home_score > away_score) {
    winner_name <- as.character(row$home_squad_name[[1]])
  } else if (away_score > home_score) {
    winner_name <- as.character(row$away_squad_name[[1]])
  } else {
    winner_name <- "Draw"
  }
  margin <- abs(home_score - away_score)
  is_draw <- identical(winner_name, "Draw")
  summary <- if (is_draw) {
    sprintf(
      "The last meeting ended in a draw (%s) in Round %s, %s.",
      sprintf("%s-%s", home_score, away_score),
      row$round_number[[1]],
      row$season[[1]]
    )
  } else {
    sprintf(
      "%s won the last meeting by %s points in Round %s, %s.",
      winner_name,
      margin,
      row$round_number[[1]],
      row$season[[1]]
    )
  }
  list(
    winner = normalize_record_value(winner_name),
    scoreline = sprintf("%s-%s", home_score, away_score),
    season = as.integer(row$season[[1]]),
    round_number = as.integer(row$round_number[[1]]),
    match_id = suppressWarnings(as.integer(row$match_id[[1]] %||% NA_integer_)),
    local_start_time = normalize_record_value(row$local_start_time[[1]] %||% NULL),
    summary = summary
  )
}

preview_recent_form_from_history <- function(history, squad_id, season, limit = 5L) {
  relevant <- history[
    history$season <= season &
      (history$home_squad_id == squad_id | history$away_squad_id == squad_id),
    , drop = FALSE
  ]
  results <- character()
  if (nrow(relevant)) {
    for (index in seq_len(nrow(relevant))) {
      row <- relevant[index, , drop = FALSE]
      home_score <- as.integer(row$home_score[[1]])
      away_score <- as.integer(row$away_score[[1]])
      if (row$home_squad_id[[1]] == squad_id) {
        result <- if (home_score > away_score) "W" else if (home_score < away_score) "L" else "D"
      } else {
        result <- if (away_score > home_score) "W" else if (away_score < home_score) "L" else "D"
      }
      results <- c(results, result)
      if (length(results) >= limit) break
    }
  }
  wins <- sum(results == "W")
  losses <- sum(results == "L")
  list(
    wins = wins,
    losses = losses,
    results = as.list(results),
    summary = sprintf("%s wins from the last %s completed matches.", wins, length(results))
  )
}

preview_recent_match_ids_from_history <- function(history, squad_id, season, limit = 5L) {
  relevant <- history[
    history$season <= season &
      (history$home_squad_id == squad_id | history$away_squad_id == squad_id),
    , drop = FALSE
  ]
  if (!nrow(relevant)) return(integer())
  head(unique(as.integer(relevant$match_id)), limit)
}

preview_top_player_metric <- function(rows, stat_transform, match_ids) {
  if (!nrow(rows) || !length(match_ids)) return(NULL)
  subset <- rows[rows$match_id %in% match_ids, , drop = FALSE]
  if (!nrow(subset)) return(NULL)
  subset$metric <- stat_transform(subset)
  subset <- subset[!is.na(subset$metric), , drop = FALSE]
  if (!nrow(subset)) return(NULL)
  totals <- stats::aggregate(metric ~ player_id + canonical_name, data = subset, FUN = sum)
  if (!nrow(totals)) return(NULL)
  totals <- totals[order(-totals$metric, totals$canonical_name), , drop = FALSE]
  top <- totals[1, , drop = FALSE]
  if (!is.finite(top$metric[[1]]) || top$metric[[1]] <= 0) return(NULL)
  list(name = as.character(top$canonical_name[[1]]), value = top$metric[[1]])
}

preview_player_watch_from_stats <- function(stats_rows, squad_id, match_ids, context) {
  if (!nrow(stats_rows) || !length(match_ids)) return(NULL)
  squad_rows <- stats_rows[stats_rows$squad_id == squad_id, , drop = FALSE]
  if (!nrow(squad_rows)) return(NULL)
  goals <- preview_top_player_metric(
    squad_rows[squad_rows$stat %in% c("goal1", "goal2"), , drop = FALSE],
    function(rows) ifelse(rows$stat == "goal1", as.numeric(rows$total_value), as.numeric(rows$total_value) * 2),
    match_ids
  )
  if (!is.null(goals)) {
    return(list(
      context = context,
      summary = if (identical(context, "recent_form")) {
        sprintf("%s leads this side with %s goals across its last five completed matches.", goals$name, goals$value)
      } else {
        sprintf("%s scored %s goals in the last meeting.", goals$name, goals$value)
      }
    ))
  }
  gains <- preview_top_player_metric(
    squad_rows[squad_rows$stat == "gain", , drop = FALSE],
    function(rows) as.numeric(rows$total_value),
    match_ids
  )
  if (is.null(gains)) return(NULL)
  list(
    context = context,
    summary = if (identical(context, "recent_form")) {
      sprintf("%s leads this side with %s gains across its last five completed matches.", gains$name, gains$value)
    } else {
      sprintf("%s recorded %s gains in the last meeting.", gains$name, gains$value)
    }
  )
}

preview_fantasy_watch_from_stats <- function(stats_rows, squad_id, match_ids) {
  if (!nrow(stats_rows) || !length(match_ids)) return(NULL)
  subset <- stats_rows[
    stats_rows$squad_id == squad_id &
      stats_rows$match_id %in% match_ids &
      stats_rows$stat %in% NWAR_STAT_KEYS,
    , drop = FALSE
  ]
  if (!nrow(subset)) return(NULL)
  subset$match_id <- as.character(subset$match_id)
  subset$value <- suppressWarnings(as.numeric(subset$total_value))
  subset$value[is.na(subset$value)] <- 0
  players <- split(subset, list(subset$player_id, subset$canonical_name), drop = TRUE)
  scored <- lapply(players, function(rows) {
    sums <- tapply(rows$value, rows$stat, sum)
    get_sum <- function(name) {
      value <- sums[name]
      if (!length(value) || is.na(value)) 0 else as.numeric(value)
    }
    games <- length(unique(rows$match_id))
    score <- games * 10 +
      get_sum("quartersPlayed") * 5 +
      get_sum("points") * 2 +
      get_sum("goal2") * 4 +
      get_sum("offensiveRebounds") * 4 +
      get_sum("feeds") * 2 +
      get_sum("centrePassReceives") +
      get_sum("secondPhaseReceive") +
      get_sum("gain") * 6 +
      get_sum("intercepts") * 8 +
      get_sum("deflections") * 6 +
      get_sum("defensiveRebounds") * 4 +
      get_sum("pickups") * 6 -
      get_sum("goalMisses") * 4 -
      get_sum("generalPlayTurnovers") * 4 -
      get_sum("penalties") * 0.5
    list(canonical_name = as.character(rows$canonical_name[[1]]), fantasy_score = round(score, 1))
  })
  scored <- Filter(function(item) is.finite(item$fantasy_score) && item$fantasy_score > 0, scored)
  if (!length(scored)) return(NULL)
  order_idx <- order(-vapply(scored, `[[`, numeric(1), "fantasy_score"), vapply(scored, `[[`, character(1), "canonical_name"))
  top <- scored[[order_idx[1]]]
  list(
    context = "recent_form",
    summary = sprintf("%s leads in fantasy scoring over the last five matches (%s pts).", top$canonical_name, top$fantasy_score)
  )
}

fetch_preview_round_context <- function(conn, matches, season_value) {
  home_ids <- suppressWarnings(as.integer(matches$home_squad_id))
  away_ids <- suppressWarnings(as.integer(matches$away_squad_id))
  squad_ids <- unique(c(home_ids, away_ids))
  squad_ids <- squad_ids[!is.na(squad_ids)]
  home_filter <- preview_placeholder_params(squad_ids, "home_squad")
  away_filter <- preview_placeholder_params(squad_ids, "away_squad")
  history_query <- paste0(
    "SELECT match_id, season, round_number, local_start_time, ",
    "home_squad_id, away_squad_id, home_squad_name, away_squad_name, home_score, away_score ",
    "FROM matches ",
    "WHERE home_score IS NOT NULL AND away_score IS NOT NULL ",
    "AND (home_squad_id IN (", home_filter$placeholders, ") ",
    "OR away_squad_id IN (", away_filter$placeholders, ")) ",
    "ORDER BY CASE WHEN season = ?season_order THEN 0 ELSE 1 END, season DESC, local_start_time DESC, round_number DESC"
  )
  history_params <- c(home_filter$params, away_filter$params, list(season_order = as.integer(season_value)))
  history <- query_rows(conn, history_query, history_params)

  last_meetings <- lapply(seq_len(nrow(matches)), function(index) {
    preview_last_meeting_from_history(history, home_ids[[index]], away_ids[[index]])
  })
  recent_match_ids <- lapply(seq_along(squad_ids), function(index) {
    preview_recent_match_ids_from_history(history, squad_ids[[index]], season_value)
  })
  names(recent_match_ids) <- as.character(squad_ids)

  all_watch_ids <- unique(c(
    unlist(recent_match_ids, use.names = FALSE),
    vapply(last_meetings, function(meeting) {
      if (is.null(meeting) || is.null(meeting$match_id)) NA_integer_ else as.integer(meeting$match_id)
    }, integer(1))
  ))
  all_watch_ids <- all_watch_ids[!is.na(all_watch_ids)]

  stats_rows <- data.frame(
    match_id = integer(), squad_id = integer(), player_id = integer(),
    canonical_name = character(), stat = character(), total_value = numeric(),
    stringsAsFactors = FALSE
  )
  if (has_player_match_stats(conn) && length(all_watch_ids) && length(squad_ids)) {
    match_filter <- preview_placeholder_params(all_watch_ids, "match")
    watch_filter <- preview_placeholder_params(squad_ids, "squad")
    stats_sql <- paste0(
      "SELECT pms.match_id, pms.squad_id, pms.player_id, players.canonical_name, pms.stat, SUM(pms.match_value) AS total_value ",
      "FROM player_match_stats pms JOIN players ON players.player_id = pms.player_id ",
      "WHERE pms.match_id IN (", match_filter$placeholders, ") ",
      "AND pms.squad_id IN (", watch_filter$placeholders, ") ",
      "AND pms.stat IN (", paste(sprintf("'%s'", unique(c(NWAR_STAT_KEYS, "goal1", "goal2", "gain"))), collapse = ", "), ") ",
      "GROUP BY pms.match_id, pms.squad_id, pms.player_id, players.canonical_name, pms.stat"
    )
    stats_params <- c(match_filter$params, watch_filter$params)
    stats_rows <- query_rows(conn, stats_sql, stats_params)
  }

  list(
    history = history,
    last_meetings = last_meetings,
    recent_match_ids = recent_match_ids,
    recent_results = stats::setNames(lapply(seq_along(squad_ids), function(index) {
      preview_recent_form_from_history(history, squad_ids[[index]], season_value)
    }), as.character(squad_ids)),
    stats_rows = stats_rows,
    squad_ids = squad_ids,
    home_ids = home_ids,
    away_ids = away_ids
  )
}

build_round_preview_payload <- function(conn, season = NULL) {
  now_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  selected_round <- fetch_next_upcoming_round(conn, season = season, now_utc = now_utc)
  if (!nrow(selected_round)) {
    return(NULL)
  }

  season_value <- suppressWarnings(as.integer(selected_round$season[[1]]))
  round_value <- suppressWarnings(as.integer(selected_round$round_number[[1]]))
  competition_phase <- as.character(selected_round$competition_phase[[1]] %||% "")
  matches <- fetch_upcoming_round_matches(conn, season_value, competition_phase, round_value, now_utc)
  if (!nrow(matches)) {
    return(NULL)
  }

  cache_key <- build_round_summary_cache_key(
    matches, season_value, round_value, competition_phase, archive_data_revision(conn)
  )
  cached <- .round_preview_cache[[cache_key]]
  if (!is.null(cached) && as.numeric(difftime(Sys.time(), cached$ts, units = "secs")) < .round_cache_ttl_secs) {
    return(cached$payload)
  }

  context <- fetch_preview_round_context(conn, matches, season_value)

  payload <- list(
    season = season_value,
    competition_phase = competition_phase,
    round_number = round_value,
    round_label = format_round_label(competition_phase, round_value, season = season_value, conn = conn),
    round_intro = if (identical(competition_phase, "finals")) {
      sprintf("%s fixture%s scheduled next.", nrow(matches), if (nrow(matches) == 1L) " is" else "s are")
    } else {
      sprintf("%s fixtures are scheduled in the next upcoming round.", nrow(matches))
    },
    summary_cards = list(
      list(label = "Matches", value = as.character(nrow(matches)))
    ),
    matches = lapply(seq_len(nrow(matches)), function(i) {
      row <- matches[i, , drop = FALSE]
      home_team <- normalize_record_value(row$home_squad_name[[1]])
      away_team <- normalize_record_value(row$away_squad_name[[1]])
      home_squad_id <- suppressWarnings(as.integer(row$home_squad_id[[1]]))
      away_squad_id <- suppressWarnings(as.integer(row$away_squad_id[[1]]))
      head_to_head <- preview_head_to_head_from_history(context$history, home_squad_id, away_squad_id, home_team, away_team)
      last_meeting <- context$last_meetings[[i]]
      home_recent <- context$recent_results[[as.character(home_squad_id)]] %||% list(wins = 0L, losses = 0L, results = list(), summary = "0 wins from the last 0 completed matches.")
      away_recent <- context$recent_results[[as.character(away_squad_id)]] %||% list(wins = 0L, losses = 0L, results = list(), summary = "0 wins from the last 0 completed matches.")
      home_recent_ids <- context$recent_match_ids[[as.character(home_squad_id)]] %||% integer()
      away_recent_ids <- context$recent_match_ids[[as.character(away_squad_id)]] %||% integer()
      last_meeting_id <- if (is.null(last_meeting) || is.null(last_meeting$match_id) || is.na(last_meeting$match_id)) integer() else as.integer(last_meeting$match_id)

      home_recent_note <- preview_player_watch_from_stats(context$stats_rows, home_squad_id, home_recent_ids, "recent_form")
      away_recent_note <- preview_player_watch_from_stats(context$stats_rows, away_squad_id, away_recent_ids, "recent_form")
      home_last_meeting_note <- preview_player_watch_from_stats(context$stats_rows, home_squad_id, last_meeting_id, "last_meeting")
      away_last_meeting_note <- preview_player_watch_from_stats(context$stats_rows, away_squad_id, last_meeting_id, "last_meeting")
      home_fantasy_note <- preview_fantasy_watch_from_stats(context$stats_rows, home_squad_id, home_recent_ids)
      away_fantasy_note <- preview_fantasy_watch_from_stats(context$stats_rows, away_squad_id, away_recent_ids)

      sparse_history_note <- if (is.null(head_to_head)) {
        "First time these teams have met in the database."
      } else if (head_to_head$meetings <= 2L) {
        sprintf("Only %s prior meetings are logged.", head_to_head$meetings)
      } else {
        NULL
      }

      list(
        fixture = list(
          match_id = suppressWarnings(as.integer(row$match_id[[1]])),
          home_team = home_team,
          away_team = away_team,
          home_team_id = home_squad_id,
          away_team_id = away_squad_id,
          home_logo_url = round_preview_team_logo_url(home_team),
          away_logo_url = round_preview_team_logo_url(away_team),
          venue = normalize_record_value(row$venue_name[[1]] %||% NULL),
          local_start_time = normalize_record_value(row$local_start_time[[1]] %||% NULL)
        ),
        head_to_head = head_to_head,
        last_meeting = last_meeting,
        recent_form = list(
          home = home_recent,
          away = away_recent,
          summary = sprintf("%s; %s", home_recent$summary, away_recent$summary)
        ),
        streaks = list(
          home = summarize_preview_streak(home_recent$results, home_team),
          away = summarize_preview_streak(away_recent$results, away_team)
        ),
        player_watch = Filter(Negate(is.null), list(
          if (!is.null(home_recent_note)) list(team = home_team, context = home_recent_note$context, summary = home_recent_note$summary) else NULL,
          if (!is.null(home_fantasy_note)) list(team = home_team, context = home_fantasy_note$context, summary = home_fantasy_note$summary) else NULL,
          if (!is.null(home_last_meeting_note)) list(team = home_team, context = home_last_meeting_note$context, summary = home_last_meeting_note$summary) else NULL,
          if (!is.null(away_recent_note)) list(team = away_team, context = away_recent_note$context, summary = away_recent_note$summary) else NULL,
          if (!is.null(away_fantasy_note)) list(team = away_team, context = away_fantasy_note$context, summary = away_fantasy_note$summary) else NULL,
          if (!is.null(away_last_meeting_note)) list(team = away_team, context = away_last_meeting_note$context, summary = away_last_meeting_note$summary) else NULL
        )),
        fact_cards = Filter(Negate(is.null), list(
          sparse_history_note,
          if (!is.null(last_meeting)) last_meeting$summary else NULL
        )),
        history_note = sparse_history_note
      )
    })
  )

  cache_prefix <- paste0(season_value, "_", round_value, "_", competition_phase, "_")
  stale_keys <- setdiff(ls(envir = .round_preview_cache, pattern = paste0("^", cache_prefix)), cache_key)
  if (length(stale_keys)) {
    rm(list = stale_keys, envir = .round_preview_cache)
  }
  .round_preview_cache[[cache_key]] <- list(payload = payload, ts = Sys.time())
  payload
}

fetch_preview_head_to_head <- function(conn, home_squad_id, away_squad_id, home_team_name, away_team_name) {
  rows <- query_rows(
    conn,
    paste(
      "SELECT COUNT(*) AS meetings,",
      "SUM(CASE WHEN home_score > away_score AND home_squad_id = ?home_squad_id THEN 1",
      "         WHEN away_score > home_score AND away_squad_id = ?home_squad_id THEN 1 ELSE 0 END) AS home_wins,",
      "SUM(CASE WHEN home_score > away_score AND home_squad_id = ?away_squad_id THEN 1",
      "         WHEN away_score > home_score AND away_squad_id = ?away_squad_id THEN 1 ELSE 0 END) AS away_wins",
      "FROM matches",
      "WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
      "AND ((home_squad_id = ?home_squad_id AND away_squad_id = ?away_squad_id)",
      "  OR (home_squad_id = ?away_squad_id AND away_squad_id = ?home_squad_id))"
    ),
    list(home_squad_id = as.integer(home_squad_id), away_squad_id = as.integer(away_squad_id))
  )

  if (!nrow(rows) || is.na(rows$meetings[[1]]) || rows$meetings[[1]] == 0) {
    return(NULL)
  }

  meetings <- as.integer(rows$meetings[[1]])
  home_wins <- as.integer(rows$home_wins[[1]] %||% 0L)
  away_wins <- as.integer(rows$away_wins[[1]] %||% 0L)
  summary <- if (home_wins == away_wins) {
    sprintf("%s and %s are level %s-%s over %s meetings.", home_team_name, away_team_name, home_wins, away_wins, meetings)
  } else if (home_wins > away_wins) {
    sprintf("%s lead the head-to-head record %s-%s over %s meetings.", home_team_name, home_wins, away_wins, meetings)
  } else {
    sprintf("%s lead the head-to-head record %s-%s over %s meetings.", away_team_name, away_wins, home_wins, meetings)
  }

  list(
    meetings = meetings,
    home_wins = home_wins,
    away_wins = away_wins,
    summary = summary
  )
}

fetch_preview_last_meeting <- function(conn, home_squad_id, away_squad_id) {
  rows <- query_rows(
    conn,
    paste(
      "SELECT match_id, season, round_number, local_start_time, home_squad_name, away_squad_name, home_score, away_score,",
      "CASE WHEN home_score > away_score THEN home_squad_name",
      "     WHEN away_score > home_score THEN away_squad_name",
      "     ELSE 'Draw' END AS winner_name",
      "FROM matches",
      "WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
      "AND ((home_squad_id = ?home_squad_id AND away_squad_id = ?away_squad_id)",
      "  OR (home_squad_id = ?away_squad_id AND away_squad_id = ?home_squad_id))",
      "ORDER BY local_start_time DESC, season DESC, round_number DESC LIMIT 1"
    ),
    list(home_squad_id = as.integer(home_squad_id), away_squad_id = as.integer(away_squad_id))
  )

  if (!nrow(rows)) {
    return(NULL)
  }

  margin <- abs(as.integer(rows$home_score[[1]]) - as.integer(rows$away_score[[1]]))
  winner_name <- rows$winner_name[[1]]
  is_draw <- identical(winner_name, "Draw")

  summary <- if (is_draw) {
    sprintf(
      "The last meeting ended in a draw (%s) in Round %s, %s.",
      sprintf("%s-%s", rows$home_score[[1]], rows$away_score[[1]]),
      rows$round_number[[1]],
      rows$season[[1]]
    )
  } else {
    sprintf(
      "%s won the last meeting by %s points in Round %s, %s.",
      winner_name,
      margin,
      rows$round_number[[1]],
      rows$season[[1]]
    )
  }

  list(
    winner = normalize_record_value(winner_name),
    scoreline = sprintf("%s-%s", rows$home_score[[1]], rows$away_score[[1]]),
    season = as.integer(rows$season[[1]]),
    round_number = as.integer(rows$round_number[[1]]),
    match_id = suppressWarnings(as.integer(rows$match_id[[1]] %||% NA_integer_)),
    local_start_time = normalize_record_value(rows$local_start_time[[1]] %||% NULL),
    summary = summary
  )
}

fetch_preview_recent_form <- function(conn, squad_id, season, limit = 5L) {
  rows <- query_rows(
    conn,
    paste(
      "SELECT season, round_number, local_start_time,",
      "CASE",
      "WHEN home_squad_id = ?squad_id AND home_score > away_score THEN 'W'",
      "WHEN away_squad_id = ?squad_id AND away_score > home_score THEN 'W'",
      "WHEN home_squad_id = ?squad_id AND home_score < away_score THEN 'L'",
      "WHEN away_squad_id = ?squad_id AND away_score < home_score THEN 'L'",
      "ELSE 'D' END AS result",
      "FROM matches",
      "WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
      "AND (home_squad_id = ?squad_id OR away_squad_id = ?squad_id)",
      "AND season <= ?season",
      "ORDER BY CASE WHEN season = ?season THEN 0 ELSE 1 END, season DESC, local_start_time DESC",
      "LIMIT ?limit"
    ),
    list(squad_id = as.integer(squad_id), season = as.integer(season), limit = as.integer(limit))
  )

  results <- unlist(rows$result %||% character(), use.names = FALSE)
  wins <- sum(results == "W")
  losses <- sum(results == "L")

  list(
    wins = wins,
    losses = losses,
    results = as.list(results),
    summary = sprintf("%s wins from the last %s completed matches.", wins, length(results))
  )
}

summarize_preview_streak <- function(results, team_name) {
  values <- unlist(results %||% character(), use.names = FALSE)
  if (!length(values)) {
    return(NULL)
  }

  first_value <- values[[1]]
  streak_length <- 1L
  if (length(values) > 1L) {
    for (idx in 2:length(values)) {
      if (!identical(values[[idx]], first_value)) break
      streak_length <- streak_length + 1L
    }
  }

  if (identical(first_value, "W")) {
    return(list(type = "win", length = streak_length, summary = sprintf("%s enter on a %s-match winning streak.", team_name, streak_length)))
  }
  if (identical(first_value, "L")) {
    return(list(type = "loss", length = streak_length, summary = sprintf("%s have dropped their last %s.", team_name, streak_length)))
  }

  list(type = "draw", length = streak_length, summary = sprintf("%s have drawn %s straight.", team_name, streak_length))
}

fetch_preview_player_watch <- function(conn, squad_id, match_id = NULL, seasons, context = c("recent_form", "last_meeting")) {
  context <- match.arg(context)
  if (!has_player_match_stats(conn)) {
    return(NULL)
  }
  if (identical(context, "last_meeting") && is.null(match_id)) {
    return(NULL)
  }

  if (identical(context, "recent_form")) {
    query <- paste(
      "WITH recent_matches AS (",
      "  SELECT match_id",
      "  FROM matches",
      "  WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
      "    AND (home_squad_id = ?squad_id OR away_squad_id = ?squad_id)",
      "    AND season <= ?season",
      "  ORDER BY CASE WHEN season = ?season THEN 0 ELSE 1 END, local_start_time DESC",
      "  LIMIT 5",
      "), goal_rows AS (",
      "  SELECT pms.player_id, players.canonical_name, SUM(CASE WHEN pms.stat = 'goal1' THEN pms.match_value WHEN pms.stat = 'goal2' THEN pms.match_value * 2 ELSE 0 END) AS total_goals",
      "  FROM player_match_stats pms",
      "  JOIN players ON players.player_id = pms.player_id",
      "  WHERE pms.match_id IN (SELECT match_id FROM recent_matches) AND pms.squad_id = ?squad_id",
      "  GROUP BY pms.player_id, players.canonical_name",
      "  ORDER BY total_goals DESC, players.canonical_name ASC",
      "  LIMIT 1",
      ")",
      "SELECT canonical_name, total_goals FROM goal_rows"
    )
    rows <- query_rows(conn, query, list(squad_id = as.integer(squad_id), season = as.integer(seasons)))
    if (nrow(rows) && !is.na(rows$total_goals[[1]]) && rows$total_goals[[1]] > 0) {
      return(list(
        context = "recent_form",
        summary = sprintf("%s leads this side with %s goals across its last five completed matches.", rows$canonical_name[[1]], rows$total_goals[[1]])
      ))
    }

    gain_rows <- query_rows(
      conn,
      paste(
        "WITH recent_matches AS (",
        "  SELECT match_id",
        "  FROM matches",
        "  WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
        "    AND (home_squad_id = ?squad_id OR away_squad_id = ?squad_id)",
        "    AND season <= ?season",
        "  ORDER BY CASE WHEN season = ?season THEN 0 ELSE 1 END, local_start_time DESC",
        "  LIMIT 5",
        ")",
        "SELECT players.canonical_name, SUM(pms.match_value) AS total_gain",
        "FROM player_match_stats pms",
        "JOIN players ON players.player_id = pms.player_id",
        "WHERE pms.match_id IN (SELECT match_id FROM recent_matches)",
        "  AND pms.squad_id = ?squad_id",
        "  AND pms.stat = 'gain'",
        "GROUP BY players.canonical_name",
        "ORDER BY total_gain DESC, players.canonical_name ASC",
        "LIMIT 1"
      ),
      list(squad_id = as.integer(squad_id), season = as.integer(seasons))
    )
    if (!nrow(gain_rows) || is.na(gain_rows$total_gain[[1]]) || gain_rows$total_gain[[1]] <= 0) {
      return(NULL)
    }

    return(list(
      context = "recent_form",
      summary = sprintf("%s leads this side with %s gains across its last five completed matches.", gain_rows$canonical_name[[1]], gain_rows$total_gain[[1]])
    ))
  }

  query <- paste(
    "WITH goal_rows AS (",
    "  SELECT pms.player_id, players.canonical_name, SUM(CASE WHEN pms.stat = 'goal1' THEN pms.match_value WHEN pms.stat = 'goal2' THEN pms.match_value * 2 ELSE 0 END) AS total_goals",
    "  FROM player_match_stats pms",
    "  JOIN players ON players.player_id = pms.player_id",
    "  WHERE pms.match_id = ?match_id AND pms.squad_id = ?squad_id",
    "  GROUP BY pms.player_id, players.canonical_name",
    "  ORDER BY total_goals DESC, players.canonical_name ASC",
    "  LIMIT 1",
    ")",
    "SELECT canonical_name, total_goals FROM goal_rows"
  )
  rows <- query_rows(conn, query, list(match_id = as.integer(match_id), squad_id = as.integer(squad_id)))
  if (nrow(rows) && !is.na(rows$total_goals[[1]]) && rows$total_goals[[1]] > 0) {
    return(list(
      context = "last_meeting",
      summary = sprintf("%s scored %s goals in the last meeting.", rows$canonical_name[[1]], rows$total_goals[[1]])
    ))
  }

  gain_rows <- query_rows(
    conn,
    paste(
      "SELECT players.canonical_name, SUM(pms.match_value) AS total_gain",
      "FROM player_match_stats pms",
      "JOIN players ON players.player_id = pms.player_id",
      "WHERE pms.match_id = ?match_id AND pms.squad_id = ?squad_id AND pms.stat = 'gain'",
      "GROUP BY players.canonical_name",
      "ORDER BY total_gain DESC, players.canonical_name ASC",
      "LIMIT 1"
    ),
    list(match_id = as.integer(match_id), squad_id = as.integer(squad_id))
  )
  if (!nrow(gain_rows) || is.na(gain_rows$total_gain[[1]]) || gain_rows$total_gain[[1]] <= 0) {
    return(NULL)
  }

  list(
    context = "last_meeting",
    summary = sprintf("%s recorded %s gains in the last meeting.", gain_rows$canonical_name[[1]], gain_rows$total_gain[[1]])
  )
}

fetch_preview_fantasy_watch <- function(conn, squad_id, seasons) {
  if (!has_player_match_stats(conn)) {
    return(NULL)
  }

  stat_in_sql <- paste0(
    "pms.stat IN (",
    paste(sprintf("'%s'", NWAR_STAT_KEYS), collapse = ", "),
    ")"
  )

  query <- paste(
    "WITH recent_matches AS (",
    "  SELECT match_id",
    "  FROM matches",
    "  WHERE home_score IS NOT NULL AND away_score IS NOT NULL",
    "    AND (home_squad_id = ?squad_id OR away_squad_id = ?squad_id)",
    "    AND season <= ?season",
    "  ORDER BY CASE WHEN season = ?season THEN 0 ELSE 1 END, local_start_time DESC",
    "  LIMIT 5",
    "), stats_agg AS (",
    "  SELECT pms.player_id, players.canonical_name,",
    "    COUNT(DISTINCT pms.match_id) AS games,",
    "    SUM(CASE WHEN pms.stat = 'quartersPlayed'        THEN pms.match_value ELSE 0 END) AS total_quarters,",
    "    SUM(CASE WHEN pms.stat = 'points'                THEN pms.match_value ELSE 0 END) AS total_points,",
    "    SUM(CASE WHEN pms.stat = 'goal2'                 THEN pms.match_value ELSE 0 END) AS total_goal2,",
    "    SUM(CASE WHEN pms.stat = 'offensiveRebounds'     THEN pms.match_value ELSE 0 END) AS total_off_reb,",
    "    SUM(CASE WHEN pms.stat = 'feeds'                 THEN pms.match_value ELSE 0 END) AS total_feeds,",
    "    SUM(CASE WHEN pms.stat = 'centrePassReceives'    THEN pms.match_value ELSE 0 END) AS total_cpr,",
    "    SUM(CASE WHEN pms.stat = 'secondPhaseReceive'    THEN pms.match_value ELSE 0 END) AS total_spr,",
    "    SUM(CASE WHEN pms.stat = 'gain'                  THEN pms.match_value ELSE 0 END) AS total_gain,",
    "    SUM(CASE WHEN pms.stat = 'intercepts'            THEN pms.match_value ELSE 0 END) AS total_intercepts,",
    "    SUM(CASE WHEN pms.stat = 'deflections'           THEN pms.match_value ELSE 0 END) AS total_deflections,",
    "    SUM(CASE WHEN pms.stat = 'defensiveRebounds'     THEN pms.match_value ELSE 0 END) AS total_def_reb,",
    "    SUM(CASE WHEN pms.stat = 'pickups'               THEN pms.match_value ELSE 0 END) AS total_pickups,",
    "    SUM(CASE WHEN pms.stat = 'goalMisses'            THEN pms.match_value ELSE 0 END) AS total_missed_goals,",
    "    SUM(CASE WHEN pms.stat = 'generalPlayTurnovers'  THEN pms.match_value ELSE 0 END) AS total_gpto,",
    "    SUM(CASE WHEN pms.stat = 'penalties'             THEN pms.match_value ELSE 0 END) AS total_penalties",
    "  FROM player_match_stats pms",
    "  JOIN players ON players.player_id = pms.player_id",
    paste0("  WHERE pms.match_id IN (SELECT match_id FROM recent_matches) AND pms.squad_id = ?squad_id AND ", stat_in_sql),
    "  GROUP BY pms.player_id, players.canonical_name",
    ")",
    "SELECT canonical_name,",
    "  ROUND(",
    "    games * 10.0 + total_quarters * 5.0",
    "    + total_points * 2.0 + total_goal2 * 4.0",
    "    + total_off_reb * 4.0 + total_feeds * 2.0",
    "    + total_cpr * 1.0 + total_spr * 1.0",
    "    + total_gain * 6.0 + total_intercepts * 8.0",
    "    + total_deflections * 6.0 + total_def_reb * 4.0",
    "    + total_pickups * 6.0",
    "    + total_missed_goals * (-4.0)",
    "    + total_gpto * (-4.0)",
    "    + total_penalties * (-0.5)",
    "  , 1) AS fantasy_score",
    "FROM stats_agg",
    "ORDER BY fantasy_score DESC, canonical_name ASC",
    "LIMIT 1"
  )

  rows <- tryCatch(
    query_rows(conn, query, list(squad_id = as.integer(squad_id), season = as.integer(seasons))),
    error = function(e) data.frame()
  )

  if (!nrow(rows) || is.na(rows$fantasy_score[[1]]) || rows$fantasy_score[[1]] <= 0) {
    return(NULL)
  }

  list(
    context = "recent_form",
    summary = sprintf(
      "%s leads in fantasy scoring over the last five matches (%s pts).",
      rows$canonical_name[[1]],
      rows$fantasy_score[[1]]
    )
  )
}
# Cached in the API process. DB refresh jobs do not restart the API, so the
# cache key must reflect the current round snapshot rather than just season/round.
.round_summary_cache <- new.env(parent = emptyenv())
.round_preview_cache <- new.env(parent = emptyenv())
.round_cache_ttl_secs <- 3600L  # 1 hour

round_summary_cache_fragment <- function(value) {
  if (is.null(value) || !length(value) || all(is.na(value))) {
    return("")
  }

  as.character(value[[1]])
}

archive_data_revision <- function(conn) {
  tryCatch(
    as.character(query_rows(conn, "SELECT value FROM metadata WHERE key = 'refreshed_at' LIMIT 1")$value[[1]] %||% ""),
    error = function(e) ""
  )
}

build_round_summary_cache_key <- function(matches, season, round_number, competition_phase = "", data_revision = "") {
  round_snapshot <- vapply(seq_len(nrow(matches)), function(index) {
    paste(
      round_summary_cache_fragment(matches$match_id[index]),
      round_summary_cache_fragment(matches$local_start_time[index]),
      round_summary_cache_fragment(matches$venue_name[index]),
      round_summary_cache_fragment(matches$home_squad_name[index]),
      round_summary_cache_fragment(matches$home_score[index]),
      round_summary_cache_fragment(matches$away_squad_name[index]),
      round_summary_cache_fragment(matches$away_score[index]),
      sep = ":"
    )
  }, character(1))

  paste0(
    as.integer(season),
    "_",
    as.integer(round_number),
    "_",
    as.character(competition_phase %||% ""),
    "_",
    as.character(data_revision %||% ""),
    "_",
    paste(round_snapshot, collapse = ";")
  )
}

build_round_summary_payload <- function(conn, season = NULL, round = NULL) {
  selected_round <- fetch_latest_completed_round(conn, season = season, round = round)
  if (!nrow(selected_round)) {
    return(NULL)
  }

  season_value <- suppressWarnings(as.integer(selected_round$season[[1]]))
  round_value <- suppressWarnings(as.integer(selected_round$round_number[[1]]))
  competition_phase <- as.character(selected_round$competition_phase[[1]] %||% "")

  matches <- fetch_round_matches(conn, season_value, competition_phase, round_value)
  if (!nrow(matches)) {
    return(NULL)
  }

  cache_key <- build_round_summary_cache_key(
    matches, season_value, round_value, competition_phase, archive_data_revision(conn)
  )
  cached <- .round_summary_cache[[cache_key]]
  if (!is.null(cached) && as.numeric(difftime(Sys.time(), cached$ts, units = "secs")) < .round_cache_ttl_secs) {
    return(cached$payload)
  }

  round_summary <- build_round_match_summary(matches)

  team_points_row <- fetch_team_points_high(
    conn,
    seasons = season_value,
    round = round_value,
    competition_phase = competition_phase,
    ranking = "highest",
    limit = 1L
  )
  player_points_row <- fetch_player_points_high(
    conn,
    seasons = season_value,
    round = round_value,
    competition_phase = competition_phase,
    ranking = "highest",
    limit = 1L
  )

  player_points_value <- extract_first_numeric(player_points_row)
  team_points_value <- extract_first_numeric(team_points_row)
  player_season_points_best <- extract_first_numeric(fetch_player_points_high(
    conn, seasons = season_value, ranking = "highest", limit = 1L
  ))
  player_archive_points_best <- extract_first_numeric(fetch_player_points_high(
    conn, seasons = NULL, ranking = "highest", limit = 1L
  ))
  team_season_points_best <- extract_first_numeric(fetch_team_points_high(
    conn, seasons = season_value, ranking = "highest", limit = 1L
  ))
  team_archive_points_best <- extract_first_numeric(fetch_team_points_high(
    conn, seasons = NULL, ranking = "highest", limit = 1L
  ))
  player_points_badges <- points_record_badges_from_values(
    player_points_value, player_season_points_best, player_archive_points_best, "highest"
  )
  team_points_badges <- points_record_badges_from_values(
    team_points_value, team_season_points_best, team_archive_points_best, "highest"
  )
  player_points_rank <- if (!is.na(player_points_value)) {
    compute_archive_rank(conn, "player", "points", "highest", player_points_value)
  } else {
    NA_integer_
  }
  team_points_rank <- if (!is.na(team_points_value)) {
    compute_archive_rank(conn, "team", "points", "highest", team_points_value)
  } else {
    NA_integer_
  }
  # --- Batch spotlight queries (replaces ~195 sequential queries with ~14) ---
  PLAYER_BATCH_STATS <- c(
    "goalAssists", "feeds", "gain", "deflections", "intercepts",
    "goals", "goalAttempts", "centrePassReceives", "rebounds",
    "offensiveRebounds", "defensiveRebounds",
    "netPoints", "goal2", "attempts2"
  )
  TEAM_BATCH_HIGHEST <- c(
    "gain", "deflections", "intercepts",
    "goalsFromCentrePass", "goalsFromGain",
    "netPoints", "attempts2"
  )
  TEAM_BATCH_LOWEST <- c("penalties", "generalPlayTurnovers")

  player_rows    <- fetch_player_spotlight_rows(conn, season_value, round_value, competition_phase, PLAYER_BATCH_STATS)
  team_rows_high <- fetch_team_spotlight_rows(conn, season_value, round_value, competition_phase, TEAM_BATCH_HIGHEST, "highest")
  team_rows_low  <- fetch_team_spotlight_rows(conn, season_value, round_value, competition_phase, TEAM_BATCH_LOWEST, "lowest")

  # Season bests (filtered — fast with indexed season column)
  player_season_bests <- fetch_spotlight_bests(conn, "player", PLAYER_BATCH_STATS, season_value, "highest")
  team_season_high    <- fetch_spotlight_bests(conn, "team", TEAM_BATCH_HIGHEST, season_value, "highest")
  team_season_low     <- fetch_spotlight_bests(conn, "team", TEAM_BATCH_LOWEST, season_value, "lowest")

  # Archive bests + ranks combined (single full-scan per subject/ranking)
  non_na <- function(vals) Filter(function(v) !is.null(v) && !is.na(v), vals)
  player_archive <- fetch_spotlight_archive_data(
    conn, "player",
    non_na(setNames(lapply(PLAYER_BATCH_STATS, function(s) extract_first_numeric(player_rows[[s]])), PLAYER_BATCH_STATS)),
    "highest"
  )
  team_archive_h <- fetch_spotlight_archive_data(
    conn, "team",
    non_na(setNames(lapply(TEAM_BATCH_HIGHEST, function(s) extract_first_numeric(team_rows_high[[s]])), TEAM_BATCH_HIGHEST)),
    "highest"
  )
  team_archive_l <- fetch_spotlight_archive_data(
    conn, "team",
    non_na(setNames(lapply(TEAM_BATCH_LOWEST, function(s) extract_first_numeric(team_rows_low[[s]])), TEAM_BATCH_LOWEST)),
    "lowest"
  )

  player_archive_bests <- player_archive$bests
  player_ranks         <- player_archive$ranks
  team_archive_high    <- team_archive_h$bests
  team_ranks_h         <- team_archive_h$ranks
  team_archive_low     <- team_archive_l$bests
  team_ranks_l         <- team_archive_l$ranks

  entry_player <- function(stat, title) {
    row <- player_rows[[stat]]
    if (!length(row) || !nrow(row)) return(NULL)
    val <- extract_first_numeric(row)
    performance_entry_from_row(
      row, title, subject_type = "player", ranking = "highest",
      badges = spotlight_badges(stat, "highest", val, player_season_bests, player_archive_bests),
      historical_rank = if (stat %in% names(player_ranks)) player_ranks[[stat]] else NA_integer_
    )
  }

  entry_team <- function(stat, title, ranking = "highest") {
    rows_src  <- if (identical(ranking, "highest")) team_rows_high else team_rows_low
    s_bests   <- if (identical(ranking, "highest")) team_season_high  else team_season_low
    a_bests   <- if (identical(ranking, "highest")) team_archive_high else team_archive_low
    ranks_src <- if (identical(ranking, "highest")) team_ranks_h else team_ranks_l
    row <- rows_src[[stat]]
    if (!length(row) || !nrow(row)) return(NULL)
    val <- extract_first_numeric(row)
    performance_entry_from_row(
      row, title, subject_type = "team", ranking = ranking,
      badges = spotlight_badges(stat, ranking, val, s_bests, a_bests),
      historical_rank = if (stat %in% names(ranks_src)) ranks_src[[stat]] else NA_integer_
    )
  }

  standout_players <- Filter(Negate(is.null), list(
    performance_entry_from_row(
      player_points_row, "Top score",
      subject_type = "player", ranking = "highest",
      badges = player_points_badges,
      historical_rank = player_points_rank
    ),
    entry_player("goalAssists",        "Most goal assists"),
    entry_player("feeds",              "Most feeds"),
    entry_player("gain",               "Most gains"),
    entry_player("deflections",        "Most deflections"),
    entry_player("intercepts",         "Most intercepts"),
    entry_player("goals",              "Most goals"),
    entry_player("goalAttempts",       "Most goal attempts"),
    entry_player("centrePassReceives", "Most centre pass receives"),
    entry_player("rebounds",           "Most rebounds"),
    entry_player("offensiveRebounds",  "Most offensive rebounds"),
    entry_player("defensiveRebounds",  "Most defensive rebounds"),
    entry_player("netPoints",          "Most net points"),
    entry_player("goal2",              "Most super shots"),
    entry_player("attempts2",          "Most super shot attempts")
  ))

  standout_teams <- Filter(Negate(is.null), list(
    performance_entry_from_row(
      team_points_row, "Highest team score",
      subject_type = "team", ranking = "highest",
      badges = team_points_badges,
      historical_rank = team_points_rank
    ),
    entry_team("gain",                 "Most gains"),
    entry_team("deflections",          "Most deflections"),
    entry_team("intercepts",           "Most intercepts"),
    entry_team("penalties",            "Fewest penalties",   "lowest"),
    entry_team("generalPlayTurnovers", "Fewest turnovers",   "lowest"),
    entry_team("goalsFromCentrePass",  "Most goals from centre pass"),
    entry_team("goalsFromGain",        "Most goals from gain"),
    entry_team("netPoints",            "Most net points"),
    entry_team("attempts2",            "Most super shot attempts")
  ))

  biggest_margin_match <- round_summary$biggest_margin_match
  closest_match <- round_summary$closest_match

  # Rehydrate convenience aliases from batch data for notable_facts
  team_turnover_row <- team_rows_low[["generalPlayTurnovers"]]

  notable_facts <- Filter(Negate(is.null), list(
    if (nrow(team_points_row)) {
      build_round_fact(
        "Highest team score",
        sprintf("%s points", format_query_number(extract_first_numeric(team_points_row))),
        sprintf(
          "%s scored %s against %s.",
          team_points_row$squad_name[[1]],
          format_query_number(extract_first_numeric(team_points_row)),
          team_points_row$opponent[[1]]
        ),
        points_record_badges(
          conn,
          subject_type = "team",
          ranking = "highest",
          total_value = team_points_value,
          season = season_value,
          season_best_value = team_season_points_best,
          archive_best_value = team_archive_points_best
        )
      )
    },
    if (!is.null(biggest_margin_match)) {
      build_round_fact(
        "Biggest winning margin",
        sprintf("%s points", format_query_number(biggest_margin_match$margin)),
        sprintf(
          "%s beat %s %s-%s.",
          biggest_margin_match$winner_name,
          if (identical(biggest_margin_match$winner_name, biggest_margin_match$home_squad_name)) biggest_margin_match$away_squad_name else biggest_margin_match$home_squad_name,
          format_query_number(if (identical(biggest_margin_match$winner_name, biggest_margin_match$home_squad_name)) biggest_margin_match$home_score else biggest_margin_match$away_score),
          format_query_number(if (identical(biggest_margin_match$winner_name, biggest_margin_match$home_squad_name)) biggest_margin_match$away_score else biggest_margin_match$home_score)
        ),
        margin_record_badges(conn, biggest_margin_match$margin, season_value)
      )
    },
    if (nrow(player_points_row)) {
      build_round_fact(
        "Top individual score",
        sprintf("%s points", format_query_number(extract_first_numeric(player_points_row))),
        sprintf(
          "%s scored %s for %s against %s.",
          player_points_row$player_name[[1]],
          format_query_number(extract_first_numeric(player_points_row)),
          player_points_row$squad_name[[1]],
          player_points_row$opponent[[1]]
        ),
        points_record_badges(
          conn,
          subject_type = "player",
          ranking = "highest",
          total_value = player_points_value,
          season = season_value,
          season_best_value = player_season_points_best,
          archive_best_value = player_archive_points_best
        )
      )
    },
    if (nrow(team_turnover_row)) {
      build_round_fact(
        "Cleanest ball security",
        sprintf("%s general play turnovers", format_query_number(extract_first_numeric(team_turnover_row))),
        sprintf(
          "%s kept it to %s against %s.",
          team_turnover_row$squad_name[[1]],
          format_query_number(extract_first_numeric(team_turnover_row)),
          team_turnover_row$opponent[[1]]
        ),
        spotlight_badges("generalPlayTurnovers", "lowest", extract_first_numeric(team_turnover_row), team_season_low, team_archive_low)
      )
    },
    if (!is.null(closest_match)) {
      build_round_fact(
        "Closest finish",
        if (numeric_equal(closest_match$margin, 0)) "Draw" else sprintf("%s-point margin", format_query_number(closest_match$margin)),
        if (numeric_equal(closest_match$margin, 0)) {
          sprintf(
            "%s and %s finished level at %s-%s.",
            closest_match$home_squad_name,
            closest_match$away_squad_name,
            format_query_number(closest_match$home_score),
            format_query_number(closest_match$away_score)
          )
        } else {
          sprintf(
            "%s edged %s %s-%s.",
            closest_match$winner_name,
            if (identical(closest_match$winner_name, closest_match$home_squad_name)) closest_match$away_squad_name else closest_match$home_squad_name,
            format_query_number(if (identical(closest_match$winner_name, closest_match$home_squad_name)) closest_match$home_score else closest_match$away_score),
            format_query_number(if (identical(closest_match$winner_name, closest_match$home_squad_name)) closest_match$away_score else closest_match$home_score)
          )
        }
      )
    }
  ))

  payload <- list(
    season = season_value,
    competition_phase = competition_phase,
    round_number = round_value,
    round_label = format_round_label(competition_phase, round_value, season = season_value, conn = conn),
    round_end_time = normalize_record_value(selected_round$round_end_time[[1]]),
    summary = round_summary,
    matches = rows_to_records(matches),
    standout_players = standout_players,
    standout_teams = standout_teams,
    notable_facts = notable_facts
  )

  cache_prefix <- paste0(season_value, "_", round_value, "_", competition_phase, "_")
  stale_keys <- setdiff(ls(envir = .round_summary_cache, pattern = paste0("^", cache_prefix)), cache_key)
  if (length(stale_keys)) {
    rm(list = stale_keys, envir = .round_summary_cache)
  }
  .round_summary_cache[[cache_key]] <- list(payload = payload, ts = Sys.time())
  payload
}

fetch_query_result_rows <- function(conn, intent) {
  # Resolve the season filter: specific seasons from the intent, or NULL (no
  # restriction) when the user didn't mention a season. Passing NULL lets the
  # planner do a stat-only index scan instead of an IN list covering every year.
  seasons_filter <- if (!is.null(intent$seasons) && length(intent$seasons)) {
    as.integer(intent$seasons)
  } else if (!is.null(intent$season) && length(intent$season)) {
    as.integer(intent$season)
  } else {
    NULL
  }

  team_query <- identical(intent$subject_type, "team") || identical(intent$subject_type, "teams")

  # Ladder position is season-ranked, not per-match.
  if (team_query && is_ladder_position_stat(intent$stat)) {
    order <- if (identical(intent$intent_type, "highest")) "desc" else "asc"
    list_limit <- if (identical(intent$intent_type, "list")) {
      min(intent$limit %||% 25L, 25L)
    } else if (identical(intent$intent_type, "highest") || identical(intent$intent_type, "lowest")) {
      1L
    } else if (identical(intent$intent_type, "count")) {
      NULL
    } else {
      intent$limit %||% 25L
    }

    rows <- fetch_ladder_position_result_rows(
      conn,
      seasons = seasons_filter,
      team_id = intent$team_id,
      limit = list_limit,
      order = order
    )

    if (identical(intent$intent_type, "count")) {
      total <- if (!is.null(intent$team_id) && nrow(rows)) {
        as.integer(rows$total_value[[1]])
      } else {
        nrow(rows)
      }
      sample_rows <- if (nrow(rows)) {
        utils::head(rows, min(intent$limit %||% 12L, 12L))
      } else {
        rows
      }
      attr(sample_rows, "total_matches") <- total
      return(sample_rows)
    }

    return(rows)
  }

  # Match-derived wins/losses/draws/pointsAgainst.
  if (team_query && is_match_derived_team_stat(intent$stat)) {
    source <- if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
    base_query <- build_match_result_team_query(
      stat = intent$stat,
      seasons = seasons_filter,
      team_id = intent$team_id,
      opponent_id = intent$opponent_id,
      comparison = intent$comparison,
      threshold = intent$threshold,
      source = source
    )
    order_name_expr <- "squad_name"

    # Season leaderboard for plural teams + outcome/pointsAgainst without per-match threshold.
    if (
      identical(intent$intent_type, "list") &&
      identical(intent$subject_type, "teams") &&
      is.null(intent$threshold)
    ) {
      list_limit <- min(intent$limit %||% 25L, 25L)
      aggregate_query <- paste0(
        "SELECT team_id, MAX(squad_name) AS squad_name, NULL AS opponent,",
        " MAX(season) AS season, NULL AS round_number, NULL AS match_id,",
        " NULL AS local_start_time, MAX(stat) AS stat,",
        " SUM(total_value) AS total_value",
        " FROM (", base_query$query, ") match_rows",
        " GROUP BY team_id",
        " ORDER BY total_value DESC, squad_name ASC",
        " LIMIT ", list_limit
      )
      return(sort_query_result_rows(
        query_rows(conn, aggregate_query, base_query$params),
        "list"
      ))
    }

    if (identical(intent$intent_type, "highest") || identical(intent$intent_type, "lowest")) {
      order_dir <- if (identical(intent$intent_type, "lowest")) "ASC" else "DESC"
      limited_query <- paste0(
        base_query$query,
        " ORDER BY total_value ", order_dir,
        ", season DESC, round_number DESC, ", order_name_expr, " ASC",
        " LIMIT 1"
      )
      return(query_rows(conn, limited_query, base_query$params))
    }

    if (identical(intent$intent_type, "list")) {
      list_limit <- min(intent$limit %||% 25L, 25L)
      limited_query <- paste0(
        base_query$query,
        " ORDER BY total_value DESC",
        ", season DESC, round_number DESC, ", order_name_expr, " ASC",
        " LIMIT ", list_limit
      )
      return(sort_query_result_rows(
        query_rows(conn, limited_query, base_query$params),
        "list"
      ))
    }

    if (identical(intent$intent_type, "count")) {
      # Outcome totals without threshold: SUM wins/losses/draws, not COUNT of matches.
      if (is_team_outcome_stat(intent$stat) && is.null(intent$threshold)) {
        sum_row <- query_rows(
          conn,
          paste0(
            "SELECT COALESCE(SUM(total_value), 0) AS total_matches FROM (",
            base_query$query,
            ") sub"
          ),
          base_query$params
        )
        sample_limit <- min(intent$limit %||% 12L, 12L)
        sample_base <- build_match_result_team_query(
          stat = intent$stat,
          seasons = seasons_filter,
          team_id = intent$team_id,
          opponent_id = intent$opponent_id,
          comparison = "eq",
          threshold = 1,
          source = source
        )
        sample_query <- paste0(
          sample_base$query,
          " ORDER BY season DESC, round_number DESC, squad_name ASC",
          " LIMIT ", sample_limit
        )
        sample_rows <- query_rows(conn, sample_query, sample_base$params)
        attr(sample_rows, "total_matches") <- as.integer(sum_row$total_matches[[1]] %||% 0L)
        return(sample_rows)
      }

      count_row <- query_rows(
        conn,
        paste0("SELECT COUNT(*) AS total_matches FROM (", base_query$query, ") sub"),
        base_query$params
      )
      sample_limit <- min(intent$limit %||% 12L, 12L)
      sample_query <- paste0(
        base_query$query,
        " ORDER BY season DESC, round_number DESC, squad_name ASC",
        " LIMIT ", sample_limit
      )
      sample_rows <- query_rows(conn, sample_query, base_query$params)
      attr(sample_rows, "total_matches") <- as.integer(count_row$total_matches[[1]] %||% 0L)
      return(sample_rows)
    }

    return(query_rows(conn, base_query$query, base_query$params))
  }

  if (team_query) {
    # Use the pre-aggregated table when available; fall back to period-level aggregation.
    builder <- if (has_team_match_stats(conn)) build_fast_team_match_query else build_team_match_query
    base_query <- builder(
      stat = intent$stat,
      seasons = seasons_filter,
      team_id = intent$team_id,
      opponent_id = intent$opponent_id,
      comparison = intent$comparison,
      threshold = intent$threshold
    )
    tbl_alias <- if (identical(builder, build_fast_team_match_query)) "tms" else "stats"
    order_name_expr <- paste0(tbl_alias, ".squad_name")
  } else {
    # Use the pre-aggregated table when available; fall back to period-level aggregation.
    builder <- if (has_player_match_stats(conn)) build_fast_player_match_query else build_player_match_query
    base_query <- builder(
      stat = intent$stat,
      seasons = seasons_filter,
      player_id = intent$player_id,
      opponent_id = intent$opponent_id,
      comparison = intent$comparison,
      threshold = intent$threshold
    )

    # Alias used in ORDER BY differs between the two tables.
    tbl_alias <- if (identical(builder, build_fast_player_match_query)) "pms" else "stats"
    order_name_expr <- "players.canonical_name"
  }

  # For highest/lowest intents we only ever display 1 row. Push ORDER BY + LIMIT
  # into SQL so the database returns one row instead of the full match history.
  if (identical(intent$intent_type, "highest") || identical(intent$intent_type, "lowest")) {
    order_dir <- if (identical(intent$intent_type, "lowest")) "ASC" else "DESC"
      limited_query <- paste0(
        base_query$query,
        " ORDER BY total_value ", order_dir,
        ", ", tbl_alias, ".season DESC, ", tbl_alias, ".round_number DESC, ", order_name_expr, " ASC",
        " LIMIT 1"
      )
      return(query_rows(conn, limited_query, base_query$params))
  }

  # For list intents push ORDER BY + LIMIT into SQL so we only transfer the
  # rows the caller will actually display, not the full match history.
  if (identical(intent$intent_type, "list")) {
    list_limit <- min(intent$limit %||% 25L, 25L)
    limited_query <- paste0(
      base_query$query,
      " ORDER BY total_value DESC",
      ", ", tbl_alias, ".season DESC, ", tbl_alias, ".round_number DESC, ", order_name_expr, " ASC",
      " LIMIT ", list_limit
    )
    return(sort_query_result_rows(
      query_rows(conn, limited_query, base_query$params),
      "list"
    ))
  }

  # For count intents use SQL-side COUNT(*) instead of transferring up to 2000 rows.
  if (identical(intent$intent_type, "count")) {
    count_row <- query_rows(
      conn,
      paste0("SELECT COUNT(*) AS total_matches FROM (", base_query$query, ") sub"),
      base_query$params
    )
    sample_limit <- min(intent$limit %||% 12L, 12L)
    sample_rows <- sort_query_result_rows(
      query_rows(
        conn,
        paste0(
          base_query$query,
          " ORDER BY total_value DESC",
          ", ", tbl_alias, ".season DESC, ", tbl_alias, ".round_number DESC, ", order_name_expr, " ASC",
          " LIMIT ", sample_limit
        ),
        base_query$params
      ),
      "list"
    )
    attr(sample_rows, "total_matches") <- as.integer(count_row$total_matches[[1]] %||% 0L)
    return(sample_rows)
  }

  # Non-count intents without a pushed LIMIT: cap transfer at 2000 rows.
  sort_query_result_rows(
    query_rows(conn, paste0(base_query$query, " LIMIT 2000"), base_query$params),
    intent$intent_type
  )
}

build_home_venue_impact_base_query <- function(seasons = NULL, team_id = NULL, venue_name = NULL, include_penalties = TRUE) {
  if (isTRUE(include_penalties)) {
    home_penalties_for_sql <- "COALESCE(home_pen.match_value, 0) AS penalties_for,"
    home_penalties_against_sql <- "COALESCE(away_pen.match_value, 0) AS penalties_against,"
    home_penalty_advantage_sql <- "COALESCE(away_pen.match_value, 0) - COALESCE(home_pen.match_value, 0) AS penalty_advantage"
    away_penalties_for_sql <- "COALESCE(away_pen.match_value, 0) AS penalties_for,"
    away_penalties_against_sql <- "COALESCE(home_pen.match_value, 0) AS penalties_against,"
    away_penalty_advantage_sql <- "COALESCE(home_pen.match_value, 0) - COALESCE(away_pen.match_value, 0) AS penalty_advantage"
    penalty_join_sql <- c(
      "LEFT JOIN team_match_stats home_pen",
      "  ON home_pen.match_id = matches.match_id",
      "  AND home_pen.squad_id = matches.home_squad_id",
      "  AND home_pen.stat = 'penalties'",
      "LEFT JOIN team_match_stats away_pen",
      "  ON away_pen.match_id = matches.match_id",
      "  AND away_pen.squad_id = matches.away_squad_id",
      "  AND away_pen.stat = 'penalties'"
    )
  } else {
    home_penalties_for_sql <- "NULL AS penalties_for,"
    home_penalties_against_sql <- "NULL AS penalties_against,"
    home_penalty_advantage_sql <- "NULL AS penalty_advantage"
    away_penalties_for_sql <- "NULL AS penalties_for,"
    away_penalties_against_sql <- "NULL AS penalties_against,"
    away_penalty_advantage_sql <- "NULL AS penalty_advantage"
    penalty_join_sql <- character()
  }

  match_filter_query <- "WHERE matches.home_score IS NOT NULL AND matches.away_score IS NOT NULL"
  params <- list()

  season_filter <- append_integer_in_filter(match_filter_query, params, "matches.season", seasons, "season")
  match_filter_query <- season_filter$query
  params <- season_filter$params

  if (!is.null(venue_name)) {
    match_filter_query <- paste0(match_filter_query, " AND matches.venue_name = ?venue_name")
    params$venue_name <- as.character(venue_name)
  }

  query <- paste(c(
    "SELECT * FROM (",
    "SELECT matches.match_id, matches.season, COALESCE(matches.competition_phase, '') AS competition_phase,",
    "  matches.round_number, matches.venue_name,",
    "  matches.home_squad_id AS team_id, matches.home_squad_name AS team_name,",
    "  matches.away_squad_id AS opponent_id, matches.away_squad_name AS opponent_name,",
    "  1 AS is_home,",
    "  matches.home_score AS team_score, matches.away_score AS opponent_score,",
    "  matches.home_score - matches.away_score AS margin,",
    "  CASE WHEN matches.home_score > matches.away_score THEN 1 ELSE 0 END AS won,",
    "  CASE WHEN matches.home_score = matches.away_score THEN 1 ELSE 0 END AS draw,",
    paste0("  ", home_penalties_for_sql),
    paste0("  ", home_penalties_against_sql),
    paste0("  ", home_penalty_advantage_sql),
    "FROM matches",
    penalty_join_sql,
    match_filter_query,
    "UNION ALL",
    "SELECT matches.match_id, matches.season, COALESCE(matches.competition_phase, '') AS competition_phase,",
    "  matches.round_number, matches.venue_name,",
    "  matches.away_squad_id AS team_id, matches.away_squad_name AS team_name,",
    "  matches.home_squad_id AS opponent_id, matches.home_squad_name AS opponent_name,",
    "  0 AS is_home,",
    "  matches.away_score AS team_score, matches.home_score AS opponent_score,",
    "  matches.away_score - matches.home_score AS margin,",
    "  CASE WHEN matches.away_score > matches.home_score THEN 1 ELSE 0 END AS won,",
    "  CASE WHEN matches.home_score = matches.away_score THEN 1 ELSE 0 END AS draw,",
    paste0("  ", away_penalties_for_sql),
    paste0("  ", away_penalties_against_sql),
    paste0("  ", away_penalty_advantage_sql),
    "FROM matches",
    penalty_join_sql,
    match_filter_query,
    ") AS impact_rows",
    "WHERE 1 = 1"
  ), collapse = " ")

  if (!is.null(team_id)) {
    query <- paste0(query, " AND team_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }

  list(query = query, params = params)
}

build_home_venue_impact_rows_query <- function(seasons = NULL, team_id = NULL, venue_name = NULL) {
  query <- paste(
    "SELECT match_id, season, competition_phase, round_number, venue_name,",
    "team_id, team_name, opponent_id, opponent_name, is_home,",
    "team_score, opponent_score, margin, won, draw,",
    "penalties_for, penalties_against, penalty_advantage",
    "FROM home_venue_impact_rows",
    "WHERE 1 = 1"
  )
  params <- list()

  season_filter <- append_integer_in_filter(query, params, "season", seasons, "season")
  query <- season_filter$query
  params <- season_filter$params

  if (!is.null(team_id)) {
    query <- paste0(query, " AND team_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }

  if (!is.null(venue_name)) {
    query <- paste0(query, " AND venue_name = ?venue_name")
    params$venue_name <- as.character(venue_name)
  }

  list(query = query, params = params)
}

# Per-match value expression for match-derived team stats.
match_result_value_sql <- function(stat, table_alias = "hvir") {
  col <- function(name) paste0(table_alias, ".", name)
  switch(
    as.character(stat)[[1]],
    wins = col("won"),
    losses = paste0(
      "CASE WHEN ", col("won"), " = 0 AND ", col("draw"),
      " = 0 THEN 1 ELSE 0 END"
    ),
    draws = col("draw"),
    points = col("team_score"),
    pointsAgainst = col("opponent_score"),
    stop(sprintf("Unsupported match-derived stat: %s", stat), call. = FALSE)
  )
}

# Build per-match team rows for wins/losses/draws/pointsAgainst.
# source = "hvir" uses home_venue_impact_rows; "matches" uses inline matches UNION.
build_match_result_team_query <- function(
  stat,
  seasons = NULL,
  team_id = NULL,
  opponent_id = NULL,
  comparison = NULL,
  threshold = NULL,
  source = c("hvir", "matches"),
  regular_season_only = FALSE
) {
  source <- match.arg(source)
  if (is_ladder_position_stat(stat)) {
    stop("ladderPosition requires build_season_ladder_query().", call. = FALSE)
  }

  value_sql <- match_result_value_sql(stat, "hvir")
  params <- list(display_stat = as.character(stat)[[1]])

  if (identical(source, "hvir")) {
    query <- paste(
      "SELECT hvir.team_id AS team_id, hvir.team_name AS squad_name,",
      "hvir.opponent_name AS opponent,",
      "hvir.season AS season, hvir.round_number AS round_number, hvir.match_id AS match_id,",
      "NULL AS local_start_time,",
      "?display_stat AS stat,",
      value_sql, "AS total_value",
      "FROM home_venue_impact_rows AS hvir",
      "WHERE 1 = 1"
    )
  } else {
    base <- build_home_venue_impact_base_query(
      seasons = seasons,
      team_id = NULL,
      include_penalties = FALSE
    )
    query <- paste(
      "SELECT hvir.team_id AS team_id, hvir.team_name AS squad_name,",
      "hvir.opponent_name AS opponent,",
      "hvir.season AS season, hvir.round_number AS round_number, hvir.match_id AS match_id,",
      "NULL AS local_start_time,",
      "?display_stat AS stat,",
      value_sql, "AS total_value",
      "FROM (", base$query, ") AS hvir",
      "WHERE 1 = 1"
    )
    params <- c(params, base$params)
  }

  if (identical(source, "hvir")) {
    season_filter <- append_integer_in_filter(query, params, "hvir.season", seasons, "season")
    query <- season_filter$query
    params <- season_filter$params
  }

  if (isTRUE(regular_season_only)) {
    query <- paste0(query, " AND hvir.competition_phase = 'regular'")
  }

  if (!is.null(team_id)) {
    query <- paste0(query, " AND hvir.team_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }

  if (!is.null(opponent_id)) {
    query <- paste0(query, " AND hvir.opponent_id = ?opponent_id")
    params$opponent_id <- as.integer(opponent_id)
  }

  if (!is.null(comparison) && !is.null(threshold)) {
    query <- paste0(
      query,
      " AND (", value_sql, ") ", query_comparison_sql(comparison), " ?threshold"
    )
    params$threshold <- threshold
  }

  list(query = query, params = params)
}

# Season ladder aggregates from regular-season match results.
# Ladder rules: 2 pts win, 1 pt draw; tiebreak percentage then points for.
build_season_ladder_aggregate_query <- function(
  seasons = NULL,
  source = c("hvir", "matches")
) {
  source <- match.arg(source)
  params <- list()

  if (identical(source, "hvir")) {
    base_query <- paste(
      "SELECT team_id, team_name, season, match_id, team_score, opponent_score, won, draw",
      "FROM home_venue_impact_rows",
      "WHERE competition_phase = 'regular'"
    )
    season_filter <- append_integer_in_filter(base_query, params, "season", seasons, "season")
    base_query <- season_filter$query
    params <- season_filter$params
  } else {
    base <- build_home_venue_impact_base_query(
      seasons = seasons,
      include_penalties = FALSE
    )
    base_query <- paste(
      "SELECT team_id, team_name, season, match_id, team_score, opponent_score, won, draw",
      "FROM (", base$query, ") AS impact_rows",
      "WHERE competition_phase = 'regular'"
    )
    params <- base$params
  }

  query <- paste(
    "SELECT",
    "  team_id,",
    "  MAX(team_name) AS squad_name,",
    "  season,",
    "  COUNT(DISTINCT match_id) AS games,",
    "  SUM(won) AS wins,",
    "  SUM(draw) AS draws,",
    "  SUM(CASE WHEN won = 0 AND draw = 0 THEN 1 ELSE 0 END) AS losses,",
    "  SUM(team_score) AS points_for,",
    "  SUM(opponent_score) AS points_against,",
    "  (2 * SUM(won) + SUM(draw)) AS competition_points,",
    "  CASE",
    "    WHEN SUM(opponent_score) > 0 THEN 100.0 * SUM(team_score) / SUM(opponent_score)",
    "    ELSE 0",
    "  END AS percentage",
    "FROM (", base_query, ") AS ladder_matches",
    "GROUP BY team_id, season"
  )

  list(query = query, params = params)
}

# Rank ladder rows in R (competition ranking: same points/pct/for → same position).
rank_season_ladder_rows <- function(rows) {
  if (!nrow(rows)) {
    return(rows)
  }

  rows <- rows[order(
    rows$season,
    -as.numeric(rows$competition_points),
    -as.numeric(rows$percentage),
    -as.numeric(rows$points_for),
    as.character(rows$squad_name)
  ), , drop = FALSE]

  rows$ladder_position <- NA_integer_
  for (season_value in unique(rows$season)) {
    idx <- which(rows$season == season_value)
    season_rows <- rows[idx, , drop = FALSE]
    positions <- integer(nrow(season_rows))
    for (i in seq_len(nrow(season_rows))) {
      if (
        i > 1L &&
        identical(
          as.numeric(season_rows$competition_points[[i]]),
          as.numeric(season_rows$competition_points[[i - 1L]])
        ) &&
        identical(
          as.numeric(season_rows$percentage[[i]]),
          as.numeric(season_rows$percentage[[i - 1L]])
        ) &&
        identical(
          as.numeric(season_rows$points_for[[i]]),
          as.numeric(season_rows$points_for[[i - 1L]])
        )
      ) {
        positions[[i]] <- positions[[i - 1L]]
      } else {
        positions[[i]] <- i
      }
    }
    rows$ladder_position[idx] <- positions
  }

  rows
}

fetch_season_ladder_rows <- function(conn, seasons = NULL) {
  source <- if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
  built <- build_season_ladder_aggregate_query(seasons = seasons, source = source)
  rows <- query_rows(conn, built$query, built$params)
  rank_season_ladder_rows(rows)
}

# Ladder position rows shaped like match-query results for Ask the Stats.
fetch_ladder_position_result_rows <- function(
  conn,
  seasons = NULL,
  team_id = NULL,
  limit = NULL,
  order = c("asc", "desc")
) {
  order <- match.arg(order)
  rows <- fetch_season_ladder_rows(conn, seasons = seasons)
  if (!nrow(rows)) {
    return(rows)
  }

  if (!is.null(team_id)) {
    rows <- rows[as.integer(rows$team_id) == as.integer(team_id), , drop = FALSE]
  }

  if (!nrow(rows)) {
    return(rows)
  }

  result <- data.frame(
    team_id = as.integer(rows$team_id),
    squad_name = as.character(rows$squad_name),
    opponent = NA_character_,
    season = as.integer(rows$season),
    round_number = NA_integer_,
    match_id = NA_integer_,
    local_start_time = NA_character_,
    stat = "ladderPosition",
    total_value = as.integer(rows$ladder_position),
    competition_points = as.numeric(rows$competition_points),
    percentage = as.numeric(rows$percentage),
    points_for = as.numeric(rows$points_for),
    points_against = as.numeric(rows$points_against),
    wins = as.integer(rows$wins),
    draws = as.integer(rows$draws),
    losses = as.integer(rows$losses),
    stringsAsFactors = FALSE
  )

  if (identical(order, "asc")) {
    result <- result[order(result$season, result$total_value, result$squad_name), , drop = FALSE]
  } else {
    result <- result[order(result$season, -result$total_value, result$squad_name), , drop = FALSE]
  }

  if (!is.null(limit) && nrow(result) > as.integer(limit)) {
    result <- result[seq_len(as.integer(limit)), , drop = FALSE]
  }

  result
}

build_home_venue_breakdown_rows_query <- function(seasons = NULL, team_id = NULL, venue_name = NULL) {
  query <- paste(
    "SELECT match_id, season, competition_phase, round_number, venue_name,",
    "team_id, team_name, opponent_id, opponent_name,",
    "team_score, opponent_score, margin, won, draw,",
    "generalplayturnovers AS \"generalPlayTurnovers\",",
    "turnoverheld AS \"turnoverHeld\",",
    "contactpenalties AS \"contactPenalties\",",
    "obstructionpenalties AS \"obstructionPenalties\",",
    "penalties",
    "FROM home_venue_breakdown_rows",
    "WHERE 1 = 1"
  )
  params <- list()

  season_filter <- append_integer_in_filter(query, params, "season", seasons, "season")
  query <- season_filter$query
  params <- season_filter$params

  if (!is.null(team_id)) {
    query <- paste0(query, " AND team_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }

  if (!is.null(venue_name)) {
    query <- paste0(query, " AND venue_name = ?venue_name")
    params$venue_name <- as.character(venue_name)
  }

  list(query = query, params = params)
}

empty_home_venue_impact_summary <- function() {
  list(
    league_summary = NULL,
    team_summary = data.frame(),
    venue_summary = data.frame(),
    team_venue_summary = data.frame()
  )
}

rate_or_na <- function(numerator, denominator, digits = 3L) {
  if (is.null(denominator) || is.na(denominator) || denominator <= 0) {
    return(NA_real_)
  }

  round(as.numeric(numerator) / as.numeric(denominator), digits)
}

mean_or_na <- function(values, digits = 2L) {
  numeric_values <- suppressWarnings(as.numeric(values))
  if (!length(numeric_values) || all(is.na(numeric_values))) {
    return(NA_real_)
  }

  round(mean(numeric_values, na.rm = TRUE), digits)
}

home_venue_group_metrics <- function(rows) {
  list(
    matches = nrow(rows),
    wins = sum(as.integer(rows$won), na.rm = TRUE),
    win_rate = rate_or_na(sum(as.integer(rows$won), na.rm = TRUE), nrow(rows)),
    avg_margin = mean_or_na(rows$margin),
    avg_penalties_for = mean_or_na(rows$penalties_for),
    avg_penalties_against = mean_or_na(rows$penalties_against),
    avg_penalty_advantage = mean_or_na(rows$penalty_advantage)
  )
}

summarise_home_venue_impact_rows <- function(rows, min_matches = 5L, limit = 50L) {
  if (!nrow(rows)) {
    return(empty_home_venue_impact_summary())
  }

  rows$is_home <- as.integer(rows$is_home)
  rows$won <- as.integer(rows$won)
  rows$draw <- as.integer(rows$draw)
  numeric_cols <- c(
    "match_id", "season", "round_number", "team_id", "opponent_id",
    "team_score", "opponent_score", "margin",
    "penalties_for", "penalties_against", "penalty_advantage"
  )
  for (column_name in numeric_cols) {
    rows[[column_name]] <- suppressWarnings(as.numeric(rows[[column_name]]))
  }
  rows$team_name <- as.character(rows$team_name)
  rows$venue_name <- as.character(rows$venue_name)

  home_rows <- rows[rows$is_home == 1L, , drop = FALSE]
  away_rows <- rows[rows$is_home == 0L, , drop = FALSE]

  home_metrics <- home_venue_group_metrics(home_rows)
  away_metrics <- home_venue_group_metrics(away_rows)
  league_summary <- list(
    matches = as.integer(length(unique(rows$match_id))),
    home_wins = as.integer(home_metrics$wins),
    away_wins = as.integer(away_metrics$wins),
    draws = as.integer(length(unique(rows$match_id[rows$draw == 1L]))),
    home_win_rate = home_metrics$win_rate,
    away_win_rate = away_metrics$win_rate,
    avg_home_margin = home_metrics$avg_margin,
    avg_away_margin = away_metrics$avg_margin,
    avg_home_penalties_for = home_metrics$avg_penalties_for,
    avg_home_penalties_against = home_metrics$avg_penalties_against,
    avg_home_penalty_advantage = home_metrics$avg_penalty_advantage
  )

  team_ids <- sort(unique(rows$team_id))
  team_summary_rows <- lapply(team_ids, function(team_id_value) {
    team_rows <- rows[rows$team_id == team_id_value, , drop = FALSE]
    team_home_rows <- team_rows[team_rows$is_home == 1L, , drop = FALSE]
    team_away_rows <- team_rows[team_rows$is_home == 0L, , drop = FALSE]
    if (nrow(team_home_rows) < min_matches || nrow(team_away_rows) < min_matches) {
      return(NULL)
    }

    home_values <- home_venue_group_metrics(team_home_rows)
    away_values <- home_venue_group_metrics(team_away_rows)
    data.frame(
      team_id = as.integer(team_id_value),
      team_name = team_rows$team_name[[1]],
      home_matches = as.integer(home_values$matches),
      away_matches = as.integer(away_values$matches),
      home_wins = as.integer(home_values$wins),
      away_wins = as.integer(away_values$wins),
      home_win_rate = home_values$win_rate,
      away_win_rate = away_values$win_rate,
      win_rate_delta_home_vs_away = round(home_values$win_rate - away_values$win_rate, 3),
      home_avg_margin = home_values$avg_margin,
      away_avg_margin = away_values$avg_margin,
      margin_delta_home_vs_away = round(home_values$avg_margin - away_values$avg_margin, 2),
      home_avg_penalties_for = home_values$avg_penalties_for,
      home_avg_penalties_against = home_values$avg_penalties_against,
      home_avg_penalty_advantage = home_values$avg_penalty_advantage,
      away_avg_penalties_for = away_values$avg_penalties_for,
      away_avg_penalties_against = away_values$avg_penalties_against,
      away_avg_penalty_advantage = away_values$avg_penalty_advantage,
      penalty_delta_home_vs_away = round(home_values$avg_penalty_advantage - away_values$avg_penalty_advantage, 2),
      stringsAsFactors = FALSE
    )
  })
  team_summary <- do.call(rbind, Filter(Negate(is.null), team_summary_rows))
  if (is.null(team_summary)) {
    team_summary <- data.frame()
  } else {
    team_summary <- team_summary[order(-team_summary$margin_delta_home_vs_away, team_summary$team_name), , drop = FALSE]
    team_summary <- utils::head(team_summary, limit)
    row.names(team_summary) <- NULL
  }

  venues <- sort(unique(home_rows$venue_name))
  venue_summary_rows <- lapply(venues, function(venue_name_value) {
    venue_rows <- home_rows[home_rows$venue_name == venue_name_value, , drop = FALSE]
    if (nrow(venue_rows) < min_matches) {
      return(NULL)
    }

    venue_values <- home_venue_group_metrics(venue_rows)
    data.frame(
      venue_name = venue_name_value,
      matches = as.integer(venue_values$matches),
      home_wins = as.integer(venue_values$wins),
      home_win_rate = venue_values$win_rate,
      avg_home_margin = venue_values$avg_margin,
      avg_home_penalties_for = venue_values$avg_penalties_for,
      avg_home_penalties_against = venue_values$avg_penalties_against,
      avg_home_penalty_advantage = venue_values$avg_penalty_advantage,
      win_rate_lift_vs_league_home = round(venue_values$win_rate - home_metrics$win_rate, 3),
      margin_lift_vs_league_home = round(venue_values$avg_margin - home_metrics$avg_margin, 2),
      penalty_lift_vs_league_home = round(venue_values$avg_penalty_advantage - home_metrics$avg_penalty_advantage, 2),
      stringsAsFactors = FALSE
    )
  })
  venue_summary <- do.call(rbind, Filter(Negate(is.null), venue_summary_rows))
  if (is.null(venue_summary)) {
    venue_summary <- data.frame()
  } else {
    venue_summary <- venue_summary[order(-venue_summary$margin_lift_vs_league_home, venue_summary$venue_name), , drop = FALSE]
    venue_summary <- utils::head(venue_summary, limit)
    row.names(venue_summary) <- NULL
  }

  home_keys <- unique(home_rows[, c("team_id", "team_name", "venue_name"), drop = FALSE])
  team_venue_summary_rows <- lapply(seq_len(nrow(home_keys)), function(index) {
    key_row <- home_keys[index, , drop = FALSE]
    team_home_venue_rows <- home_rows[
      home_rows$team_id == key_row$team_id &
      home_rows$venue_name == key_row$venue_name,
      ,
      drop = FALSE
    ]
    if (nrow(team_home_venue_rows) < min_matches) {
      return(NULL)
    }

    team_home_other_rows <- home_rows[
      home_rows$team_id == key_row$team_id &
      home_rows$venue_name != key_row$venue_name,
      ,
      drop = FALSE
    ]
    venue_values <- home_venue_group_metrics(team_home_venue_rows)
    other_matches <- nrow(team_home_other_rows)

    if (other_matches > 0L) {
      other_values <- home_venue_group_metrics(team_home_other_rows)
      comparison_matches <- as.integer(other_matches)
      other_win_rate <- other_values$win_rate
      other_avg_margin <- other_values$avg_margin
      other_avg_penalty_advantage <- other_values$avg_penalty_advantage
      win_rate_lift <- round(venue_values$win_rate - other_values$win_rate, 3)
      margin_lift <- round(venue_values$avg_margin - other_values$avg_margin, 2)
      penalty_lift <- round(venue_values$avg_penalty_advantage - other_values$avg_penalty_advantage, 2)
    } else {
      comparison_matches <- NA_integer_
      other_win_rate <- NA_real_
      other_avg_margin <- NA_real_
      other_avg_penalty_advantage <- NA_real_
      win_rate_lift <- NA_real_
      margin_lift <- NA_real_
      penalty_lift <- NA_real_
    }

    data.frame(
      team_id = as.integer(key_row$team_id),
      team_name = as.character(key_row$team_name),
      venue_name = as.character(key_row$venue_name),
      matches = as.integer(venue_values$matches),
      home_wins = as.integer(venue_values$wins),
      home_win_rate = venue_values$win_rate,
      avg_home_margin = venue_values$avg_margin,
      avg_home_penalties_for = venue_values$avg_penalties_for,
      avg_home_penalties_against = venue_values$avg_penalties_against,
      avg_home_penalty_advantage = venue_values$avg_penalty_advantage,
      comparison_matches_other_home_venues = comparison_matches,
      other_home_venues_win_rate = other_win_rate,
      other_home_venues_avg_margin = other_avg_margin,
      other_home_venues_avg_penalty_advantage = other_avg_penalty_advantage,
      win_rate_lift_vs_team_other_home_venues = win_rate_lift,
      margin_lift_vs_team_other_home_venues = margin_lift,
      penalty_lift_vs_team_other_home_venues = penalty_lift,
      stringsAsFactors = FALSE
    )
  })
  team_venue_summary <- do.call(rbind, Filter(Negate(is.null), team_venue_summary_rows))
  if (is.null(team_venue_summary)) {
    team_venue_summary <- data.frame()
  } else {
    team_venue_summary <- team_venue_summary[
      order(
        is.na(team_venue_summary$margin_lift_vs_team_other_home_venues),
        -team_venue_summary$margin_lift_vs_team_other_home_venues,
        team_venue_summary$team_name,
        team_venue_summary$venue_name,
        na.last = TRUE
      ),
      ,
      drop = FALSE
    ]
    team_venue_summary <- utils::head(team_venue_summary, limit)
    row.names(team_venue_summary) <- NULL
  }

  list(
    league_summary = league_summary,
    team_summary = team_summary,
    venue_summary = venue_summary,
    team_venue_summary = team_venue_summary
  )
}

fetch_home_venue_impact_summary <- function(conn, seasons = NULL, team_id = NULL, venue_name = NULL, min_matches = 5L, limit = 50L) {
  if (has_home_venue_impact_rows(conn)) {
    base_query <- build_home_venue_impact_rows_query(
      seasons = seasons,
      team_id = team_id,
      venue_name = venue_name
    )
  } else {
    include_penalties <- has_team_match_stats(conn)
    if (!include_penalties) {
      api_log("WARN", "home_venue_impact_no_team_match_stats",
              error_message = "home-venue-impact is running without team_match_stats; penalty metrics will be null.")
    }

    base_query <- build_home_venue_impact_base_query(
      seasons = seasons,
      team_id = team_id,
      venue_name = venue_name,
      include_penalties = include_penalties
    )
  }
  rows <- query_rows(conn, base_query$query, base_query$params)
  summarise_home_venue_impact_rows(rows, min_matches = min_matches, limit = limit)
}

build_home_edge_stat_groups <- function() {
  list(
    generalPlayTurnovers = list(
      stat_group = "generalPlayTurnovers",
      stat_key = "generalPlayTurnovers",
      stat_label = "General Play Turnovers",
      preferred_direction = "lower"
    ),
    heldBalls = list(
      stat_group = "heldBalls",
      stat_key = "turnoverHeld",
      stat_label = "Held Balls",
      preferred_direction = "lower"
    ),
    contactPenalties = list(
      stat_group = "contactPenalties",
      stat_key = "contactPenalties",
      stat_label = "Contacts",
      preferred_direction = "lower"
    ),
    obstructionPenalties = list(
      stat_group = "obstructionPenalties",
      stat_key = "obstructionPenalties",
      stat_label = "Obstructions",
      preferred_direction = "lower"
    ),
    penalties = list(
      stat_group = "penalties",
      stat_key = "penalties",
      stat_label = "Penalties",
      preferred_direction = "lower"
    )
  )
}

normalize_home_edge_stat_groups <- function(stat_groups = NULL) {
  catalog <- build_home_edge_stat_groups()
  requested_groups <- stat_groups

  if (is.list(requested_groups) && !is.null(requested_groups$requested_stat_groups)) {
    requested_groups <- requested_groups$requested_stat_groups
  }

  if (is.null(requested_groups) || !length(requested_groups)) {
    requested_groups <- names(catalog)
  } else if (length(requested_groups) == 1L && is.character(requested_groups) && grepl(",", requested_groups[[1]], fixed = TRUE)) {
    requested_groups <- strsplit(requested_groups[[1]], ",", fixed = TRUE)[[1]]
  }

  requested_groups <- trimws(as.character(unlist(requested_groups, use.names = FALSE)))
  requested_groups <- requested_groups[nzchar(requested_groups)]
  if (!length(requested_groups)) {
    requested_groups <- names(catalog)
  }

  normalized_groups <- unique(vapply(requested_groups, function(group_name) {
    group_name <- as.character(group_name)[[1]]
    if (!group_name %in% names(catalog)) {
      stop("Unsupported home edge stat group: ", group_name, ".", call. = FALSE)
    }
    group_name
  }, character(1)))

  resolved <- catalog[normalized_groups]
  requested_stat_keys <- vapply(resolved, function(group) group$stat_key, character(1))
  requested_stat_labels <- vapply(resolved, function(group) group$stat_label, character(1))

  list(
    requested_stat_groups = normalized_groups,
    requested_stat_keys = requested_stat_keys,
    requested_stat_labels = requested_stat_labels,
    available_stat_groups = normalized_groups,
    unavailable_stat_groups = character(0),
    catalog = catalog,
    resolved = resolved
  )
}

home_edge_stat_rows_empty <- function() {
  data.frame(
    stat_group = character(),
    stat_key = character(),
    stat_label = character(),
    matches = integer(),
    venue_average = numeric(),
    baseline_average = numeric(),
    lift = numeric(),
    preferred_direction = character(),
    stringsAsFactors = FALSE
  )
}

home_edge_opposition_overall_empty <- function() {
  data.frame(
    opponent_id = integer(),
    opponent_name = character(),
    matches = integer(),
    home_win_rate = numeric(),
    baseline_home_win_rate = numeric(),
    home_win_rate_lift = numeric(),
    avg_margin = numeric(),
    baseline_avg_margin = numeric(),
    margin_lift = numeric(),
    avg_penalties = numeric(),
    baseline_avg_penalties = numeric(),
    penalties_lift = numeric(),
    stringsAsFactors = FALSE
  )
}

home_edge_opposition_by_stat_empty <- function() {
  data.frame(
    opponent_id = integer(),
    opponent_name = character(),
    stat_group = character(),
    stat_key = character(),
    stat_label = character(),
    matches = integer(),
    venue_average = numeric(),
    baseline_average = numeric(),
    lift = numeric(),
    preferred_direction = character(),
    stringsAsFactors = FALSE
  )
}

home_edge_team_venue_stat_empty <- function() {
  data.frame(
    team_id = integer(),
    team_name = character(),
    venue_name = character(),
    stat_group = character(),
    stat_key = character(),
    stat_label = character(),
    matches = integer(),
    venue_average = numeric(),
    other_home_venues_average = numeric(),
    lift = numeric(),
    preferred_direction = character(),
    stringsAsFactors = FALSE
  )
}

home_edge_prepare_rows <- function(rows, stat_keys = character()) {
  if (!nrow(rows)) {
    return(rows)
  }

  integer_columns <- c("match_id", "season", "round_number", "team_id", "opponent_id", "team_score", "opponent_score", "margin", "won", "draw")
  numeric_columns <- unique(c(stat_keys, "penalties"))

  for (column_name in intersect(integer_columns, names(rows))) {
    rows[[column_name]] <- suppressWarnings(as.integer(rows[[column_name]]))
  }
  for (column_name in intersect(numeric_columns, names(rows))) {
    rows[[column_name]] <- suppressWarnings(as.numeric(rows[[column_name]]))
  }

  for (column_name in intersect(c("venue_name", "team_name", "opponent_name", "competition_phase"), names(rows))) {
    rows[[column_name]] <- as.character(rows[[column_name]])
  }

  rows
}

home_edge_stat_metric <- function(rows, column_name) {
  if (!nrow(rows) || !(column_name %in% names(rows))) {
    return(list(matches = 0L, average = NA_real_))
  }

  values <- suppressWarnings(as.numeric(rows[[column_name]]))
  list(matches = as.integer(nrow(rows)), average = mean_or_na(values))
}

build_home_edge_breakdown_base_query <- function(seasons = NULL, team_id = NULL, venue_name = NULL, stat_groups = NULL, use_match_stats = TRUE) {
  normalized <- normalize_home_edge_stat_groups(stat_groups)
  stat_keys <- unique(c(normalized$requested_stat_keys, "penalties"))
  stat_sql <- safe_stat_in_sql(stat_keys)
  stat_aliases <- vapply(stat_keys, function(stat_key) sprintf("MAX(CASE WHEN stats.stat = '%s' THEN stats.stat_value END) AS \"%s\"", stat_key, stat_key), character(1))
  stats_source_params <- list()

  if (isTRUE(use_match_stats)) {
    stats_source <- paste(
      "SELECT tms.match_id, tms.squad_id, tms.stat, tms.match_value AS stat_value",
      "FROM team_match_stats AS tms",
      "WHERE tms.stat IN (", stat_sql, ")"
    )
    stats_season_filter <- append_integer_in_filter(stats_source, stats_source_params, "tms.season", seasons, "stats_season")
    stats_source <- stats_season_filter$query
    stats_source_params <- stats_season_filter$params
    if (!is.null(team_id)) {
      stats_source <- paste0(stats_source, " AND tms.squad_id = ?stats_team_id")
      stats_source_params$stats_team_id <- as.integer(team_id)
    }
  } else {
    stats_source <- paste(
      "SELECT tps.match_id, tps.squad_id, tps.stat, ROUND(CAST(SUM(tps.value_number) AS numeric), 2) AS stat_value",
      "FROM team_period_stats AS tps",
      "WHERE tps.stat IN (", stat_sql, ")"
    )
    stats_season_filter <- append_integer_in_filter(stats_source, stats_source_params, "tps.season", seasons, "stats_season")
    stats_source <- stats_season_filter$query
    stats_source_params <- stats_season_filter$params
    if (!is.null(team_id)) {
      stats_source <- paste0(stats_source, " AND tps.squad_id = ?stats_team_id")
      stats_source_params$stats_team_id <- as.integer(team_id)
    }
    stats_source <- paste(
      stats_source,
      "GROUP BY tps.match_id, tps.squad_id, tps.stat"
    )
  }

  query <- paste(c(
    "SELECT",
    "  matches.match_id, matches.season, COALESCE(matches.competition_phase, '') AS competition_phase,",
    "  matches.round_number, matches.venue_name,",
    "  matches.home_squad_id AS team_id, matches.home_squad_name AS team_name,",
    "  matches.away_squad_id AS opponent_id, matches.away_squad_name AS opponent_name,",
    "  matches.home_score AS team_score, matches.away_score AS opponent_score,",
    "  matches.home_score - matches.away_score AS margin,",
    "  CASE WHEN matches.home_score > matches.away_score THEN 1 ELSE 0 END AS won,",
    "  CASE WHEN matches.home_score = matches.away_score THEN 1 ELSE 0 END AS draw,",
    paste0("  ", paste(stat_aliases, collapse = ",\n  ")),
    "FROM matches",
    "LEFT JOIN (",
    stats_source,
    ") AS stats",
    "  ON stats.match_id = matches.match_id",
    "  AND stats.squad_id = matches.home_squad_id",
    "WHERE matches.home_score IS NOT NULL AND matches.away_score IS NOT NULL"
  ), collapse = " ")

  params <- stats_source_params
  season_filter <- append_integer_in_filter(query, params, "matches.season", seasons, "season")
  query <- season_filter$query
  params <- season_filter$params

  if (!is.null(team_id)) {
    query <- paste0(query, " AND matches.home_squad_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }
  if (!is.null(venue_name)) {
    query <- paste0(query, " AND matches.venue_name = ?venue_name")
    params$venue_name <- as.character(venue_name)
  }

  query <- paste0(
    query,
    " GROUP BY matches.match_id, matches.season, matches.competition_phase, matches.round_number, matches.venue_name,",
    " matches.home_squad_id, matches.home_squad_name, matches.away_squad_id, matches.away_squad_name,",
    " matches.home_score, matches.away_score, matches.home_score - matches.away_score"
  )

  list(query = query, params = params)
}

summarise_home_edge_stat_rows <- function(rows, baseline_rows = rows, stat_groups = NULL, min_matches = 5L, limit = 50L) {
  normalized <- normalize_home_edge_stat_groups(stat_groups)
  if (!nrow(rows)) {
    return(home_edge_stat_rows_empty())
  }

  rows <- home_edge_prepare_rows(rows, normalized$requested_stat_keys)
  baseline_rows <- home_edge_prepare_rows(baseline_rows, normalized$requested_stat_keys)
  if (nrow(rows) < min_matches) {
    return(home_edge_stat_rows_empty())
  }

  summary_rows <- lapply(seq_along(normalized$requested_stat_groups), function(index) {
    group_name <- normalized$requested_stat_groups[[index]]
    group <- normalized$resolved[[group_name]]
    selected <- home_edge_stat_metric(rows, group$stat_key)
    baseline <- home_edge_stat_metric(baseline_rows, group$stat_key)
    data.frame(
      stat_group = group$stat_group,
      stat_key = group$stat_key,
      stat_label = group$stat_label,
      matches = as.integer(selected$matches),
      venue_average = selected$average,
      baseline_average = baseline$average,
      lift = if (is.na(selected$average) || is.na(baseline$average)) NA_real_ else round(selected$average - baseline$average, 3),
      preferred_direction = group$preferred_direction,
      stringsAsFactors = FALSE
    )
  })

  result <- do.call(rbind, summary_rows)
  if (is.null(result)) {
    return(home_edge_stat_rows_empty())
  }
  result <- result[order(result$stat_group), , drop = FALSE]
  result <- utils::head(result, limit)
  row.names(result) <- NULL
  result
}

summarise_home_edge_opposition_overall <- function(rows, baseline_rows = rows, min_matches = 5L, limit = 50L) {
  if (!nrow(rows)) {
    return(home_edge_opposition_overall_empty())
  }

  rows <- home_edge_prepare_rows(rows, c("penalties"))
  baseline_rows <- home_edge_prepare_rows(baseline_rows, c("penalties"))
  if (nrow(rows) < min_matches) {
    return(home_edge_opposition_overall_empty())
  }

  baseline_win_rate <- rate_or_na(sum(baseline_rows$won, na.rm = TRUE), nrow(baseline_rows))
  baseline_margin <- mean_or_na(baseline_rows$margin)
  baseline_penalties <- mean_or_na(baseline_rows$penalties)

  opponent_ids <- sort(unique(rows$opponent_id))
  summary_rows <- lapply(opponent_ids, function(opponent_id_value) {
    opponent_rows <- rows[rows$opponent_id == opponent_id_value, , drop = FALSE]
    if (nrow(opponent_rows) < min_matches) {
      return(NULL)
    }

    data.frame(
      opponent_id = as.integer(opponent_id_value),
      opponent_name = opponent_rows$opponent_name[[1]],
      matches = as.integer(nrow(opponent_rows)),
      home_win_rate = rate_or_na(sum(opponent_rows$won, na.rm = TRUE), nrow(opponent_rows)),
      baseline_home_win_rate = baseline_win_rate,
      home_win_rate_lift = if (is.na(baseline_win_rate)) NA_real_ else round(rate_or_na(sum(opponent_rows$won, na.rm = TRUE), nrow(opponent_rows)) - baseline_win_rate, 3),
      avg_margin = mean_or_na(opponent_rows$margin),
      baseline_avg_margin = baseline_margin,
      margin_lift = if (is.na(baseline_margin)) NA_real_ else round(mean_or_na(opponent_rows$margin) - baseline_margin, 3),
      avg_penalties = mean_or_na(opponent_rows$penalties),
      baseline_avg_penalties = baseline_penalties,
      penalties_lift = if (is.na(baseline_penalties)) NA_real_ else round(mean_or_na(opponent_rows$penalties) - baseline_penalties, 3),
      stringsAsFactors = FALSE
    )
  })

  result <- do.call(rbind, Filter(Negate(is.null), summary_rows))
  if (is.null(result)) {
    return(home_edge_opposition_overall_empty())
  }
  result <- result[order(is.na(result$margin_lift), -abs(result$margin_lift), result$opponent_name, na.last = TRUE), , drop = FALSE]
  result <- utils::head(result, limit)
  row.names(result) <- NULL
  result
}

summarise_home_edge_opposition_by_stat <- function(rows, baseline_rows = rows, stat_groups = NULL, min_matches = 5L, limit = 50L) {
  normalized <- normalize_home_edge_stat_groups(stat_groups)
  if (!nrow(rows)) {
    return(home_edge_opposition_by_stat_empty())
  }

  rows <- home_edge_prepare_rows(rows, normalized$requested_stat_keys)
  baseline_rows <- home_edge_prepare_rows(baseline_rows, normalized$requested_stat_keys)
  if (nrow(rows) < min_matches) {
    return(home_edge_opposition_by_stat_empty())
  }

  summary_rows <- lapply(seq_along(normalized$requested_stat_groups), function(index) {
    group_name <- normalized$requested_stat_groups[[index]]
    group <- normalized$resolved[[group_name]]
    baseline_metric <- home_edge_stat_metric(baseline_rows, group$stat_key)
    opponent_ids <- sort(unique(rows$opponent_id))
    lapply(opponent_ids, function(opponent_id_value) {
      opponent_rows <- rows[rows$opponent_id == opponent_id_value, , drop = FALSE]
      selected_metric <- home_edge_stat_metric(opponent_rows, group$stat_key)
      if (selected_metric$matches < min_matches) {
        return(NULL)
      }

      data.frame(
        opponent_id = as.integer(opponent_id_value),
        opponent_name = opponent_rows$opponent_name[[1]],
        stat_group = group$stat_group,
        stat_key = group$stat_key,
        stat_label = group$stat_label,
        matches = as.integer(selected_metric$matches),
        venue_average = selected_metric$average,
        baseline_average = baseline_metric$average,
        lift = if (is.na(selected_metric$average) || is.na(baseline_metric$average)) NA_real_ else round(selected_metric$average - baseline_metric$average, 3),
        preferred_direction = group$preferred_direction,
        stringsAsFactors = FALSE
      )
    })
  })

  result_rows <- list()
  for (group_result in summary_rows) {
    result_rows <- c(result_rows, Filter(Negate(is.null), group_result))
  }
  result <- if (length(result_rows)) do.call(rbind, result_rows) else NULL
  if (is.null(result)) {
    return(home_edge_opposition_by_stat_empty())
  }
  result <- result[order(result$stat_group, result$opponent_name), , drop = FALSE]
  result <- utils::head(result, limit)
  row.names(result) <- NULL
  result
}

summarise_home_edge_team_venue_stats <- function(rows, baseline_rows = rows, stat_groups = NULL, team_id = NULL, min_matches = 5L, limit = 50L) {
  normalized <- normalize_home_edge_stat_groups(stat_groups)
  if (is.null(team_id) || !nrow(rows)) {
    return(home_edge_team_venue_stat_empty())
  }

  rows <- home_edge_prepare_rows(rows, normalized$requested_stat_keys)
  baseline_rows <- home_edge_prepare_rows(baseline_rows, normalized$requested_stat_keys)
  rows <- rows[rows$team_id == as.integer(team_id), , drop = FALSE]
  baseline_rows <- baseline_rows[baseline_rows$team_id == as.integer(team_id), , drop = FALSE]
  if (!nrow(rows) || !nrow(baseline_rows)) {
    return(home_edge_team_venue_stat_empty())
  }

  venue_names <- sort(unique(rows$venue_name))
  summary_rows <- lapply(venue_names, function(venue_name_value) {
    venue_rows <- rows[rows$venue_name == venue_name_value, , drop = FALSE]
    other_rows <- baseline_rows[baseline_rows$venue_name != venue_name_value, , drop = FALSE]
    if (nrow(venue_rows) < min_matches || !nrow(other_rows)) {
      return(NULL)
    }

    venue_team_name <- venue_rows$team_name[[1]]
    lapply(seq_along(normalized$requested_stat_groups), function(index) {
      group_name <- normalized$requested_stat_groups[[index]]
      group <- normalized$resolved[[group_name]]
      venue_metric <- home_edge_stat_metric(venue_rows, group$stat_key)
      other_metric <- home_edge_stat_metric(other_rows, group$stat_key)
      data.frame(
        team_id = as.integer(team_id),
        team_name = venue_team_name,
        venue_name = venue_name_value,
        stat_group = group$stat_group,
        stat_key = group$stat_key,
        stat_label = group$stat_label,
        matches = as.integer(venue_metric$matches),
        venue_average = venue_metric$average,
        other_home_venues_average = other_metric$average,
        lift = if (is.na(venue_metric$average) || is.na(other_metric$average)) NA_real_ else round(venue_metric$average - other_metric$average, 3),
        preferred_direction = group$preferred_direction,
        stringsAsFactors = FALSE
      )
    })
  })

  result_rows <- list()
  for (venue_result in summary_rows) {
    result_rows <- c(result_rows, Filter(Negate(is.null), venue_result))
  }
  result <- if (length(result_rows)) do.call(rbind, result_rows) else NULL
  if (is.null(result)) {
    return(home_edge_team_venue_stat_empty())
  }
  result <- result[order(result$venue_name, result$stat_group), , drop = FALSE]
  result <- utils::head(result, limit)
  row.names(result) <- NULL
  result
}

fetch_home_venue_breakdown <- function(conn, seasons = NULL, team_id = NULL, venue_name = NULL, stat_groups = NULL, min_matches = 5L, limit = 50L) {
  bounded_limit <- suppressWarnings(as.integer(limit %||% 50L))
  if (is.na(bounded_limit) || bounded_limit < 1L) {
    bounded_limit <- 1L
  }
  bounded_limit <- min(bounded_limit, 50L)
  normalized <- normalize_home_edge_stat_groups(stat_groups)

  if (has_home_venue_breakdown_rows(conn)) {
    selected_query <- build_home_venue_breakdown_rows_query(
      seasons = seasons,
      team_id = team_id,
      venue_name = venue_name
    )
  } else {
    use_match_stats <- has_team_match_stats(conn)
    selected_query <- build_home_edge_breakdown_base_query(
      seasons = seasons,
      team_id = team_id,
      venue_name = venue_name,
      stat_groups = normalized,
      use_match_stats = use_match_stats
    )
  }
  selected_rows <- query_rows(conn, selected_query$query, selected_query$params)
  selected_rows <- home_edge_prepare_rows(selected_rows, normalized$requested_stat_keys)

  baseline_rows <- if (!is.null(venue_name) || !is.null(team_id)) {
    baseline_query <- if (has_home_venue_breakdown_rows(conn)) {
      build_home_venue_breakdown_rows_query(
        seasons = seasons,
        team_id = team_id,
        venue_name = NULL
      )
    } else {
      build_home_edge_breakdown_base_query(
        seasons = seasons,
        team_id = team_id,
        venue_name = NULL,
        stat_groups = normalized,
        use_match_stats = has_team_match_stats(conn)
      )
    }
    query_rows(conn, baseline_query$query, baseline_query$params)
  } else {
    selected_rows
  }
  baseline_rows <- home_edge_prepare_rows(baseline_rows, normalized$requested_stat_keys)

  list(
    filters = list(
      seasons = if (!is.null(seasons)) as.integer(seasons) else NULL,
      team_id = if (!is.null(team_id)) as.integer(team_id) else NULL,
      venue_name = if (!is.null(venue_name)) as.character(venue_name) else NULL,
      requested_stat_groups = normalized$requested_stat_groups,
      requested_stat_keys = normalized$requested_stat_keys,
      available_stat_groups = normalized$available_stat_groups,
      unavailable_stat_groups = normalized$unavailable_stat_groups,
      min_matches = as.integer(min_matches),
      limit = as.integer(bounded_limit)
    ),
    stat_summary = summarise_home_edge_stat_rows(
      selected_rows,
      baseline_rows = baseline_rows,
      stat_groups = normalized,
      min_matches = min_matches,
      limit = bounded_limit
    ),
    opposition_summary_overall = summarise_home_edge_opposition_overall(
      selected_rows,
      baseline_rows = baseline_rows,
      min_matches = min_matches,
      limit = bounded_limit
    ),
    opposition_summary_by_stat = summarise_home_edge_opposition_by_stat(
      selected_rows,
      baseline_rows = baseline_rows,
      stat_groups = normalized,
      min_matches = min_matches,
      limit = bounded_limit
    ),
    team_venue_stat_summary = summarise_home_edge_team_venue_stats(
      selected_rows,
      baseline_rows = baseline_rows,
      stat_groups = normalized,
      team_id = team_id,
      min_matches = min_matches,
      limit = bounded_limit
    )
  )
}

# Netball Wins Above Replacement (nWAR) constants.
#
# Scoring is based on the 2025 Fantasy Netball Blog scoring system:
#   https://fantasynetballblog.wordpress.com/2025/03/18/2025-fn-scoring-system/
# This replaces the old Champion Data netPoints metric, which was unavailable
# in early seasons (2017) and had calibration issues with replacement levels.
#
# NWAR_POINTS_PER_WIN: fantasy points per estimated win.
# Calibration target: elite player earns ~6–8 nWAR per full season;
# solid starter earns ~2–3 nWAR; fringe qualifier earns ~0.5–1 nWAR.
# Derived empirically: (Jhaniele avg_fs − shooter_repl) × 16 games / 7 target
# = (155.31 − 22.58) × 16 / 7 ≈ 303 → rounded to 300.
NWAR_POINTS_PER_WIN      <- 300.0
# NWAR_REPLACEMENT_PERCENTILE: bottom fraction of qualified players used to
# define the replacement-level baseline (e.g. 0.15 = bottom 15%).
NWAR_REPLACEMENT_PERCENTILE <- 0.15
# NWAR_STAT_KEYS: the exact set of player_match_stats.stat values consumed by
# fantasy scoring. Used as a literal IN filter in build_nwar_query() so that
# the aggregate only scans the relevant rows — roughly 16 of the ~50+ stat
# types stored in player_match_stats — reducing scan width by ~70%.
NWAR_STAT_KEYS <- c(
  "points", "goal2",
  "offensiveRebounds", "defensiveRebounds",
  "feeds", "centrePassReceives", "secondPhaseReceive",
  "gain", "intercepts", "deflections", "pickups",
  "goalMisses", "generalPlayTurnovers", "penalties",
  "quartersPlayed"
)

# Builds the SQL query and parameter list for the nWAR stat aggregate.
# Returns a list(query, params) ready to pass to query_rows(), or NULL when
# only period-level stats exist.
#
# Position resolution is intentionally absent from this query. It is handled
# by fetch_nwar_positions(), which runs a separate lightweight GROUP BY on
# player_match_positions and is merged in R inside fetch_nwar_rows(). Keeping
# the two concerns separate lets this aggregate stay cheap:
#   • Only NWAR_STAT_KEYS rows are scanned (stat IN literal filter).
#   • No JOIN to player_match_positions (removes the ordered-set MODE() aggregate
#     from an already-wide conditional-SUM scan).
build_nwar_query <- function(conn, seasons, team_id, min_games) {
  if (!has_player_match_stats(conn)) return(NULL)

  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL

  # Use player_match_participation to count only games where the player actually
  # played >= 1 minute. The INNER JOIN also gates all stat SUM columns so bench
  # appearances (minutesPlayed = 0) cannot contribute to the nWAR calculation.
  has_participation <- has_player_match_participation(conn)
  participation_join <- if (has_participation) {
    "INNER JOIN player_match_participation pmpart ON pmpart.player_id = stats.player_id AND pmpart.match_id = stats.match_id"
  } else ""
  games_played_expr <- if (has_participation) "pmpart.match_id" else "stats.match_id"

  # Literal IN filter over the 16 stat keys used by fantasy scoring. Inlining
  # as a string constant (not parameterised) lets the query planner see the
  # exact key set and exploit the stat-leading indexes on player_match_stats.
  stat_in_sql <- paste0(
    "stats.stat IN (",
    paste(sprintf("'%s'", NWAR_STAT_KEYS), collapse = ", "),
    ")"
  )

  query <- paste(
    # MAX(squad_name) is used because a player who transferred mid-season can
    # appear under multiple squad names. The MAX picks one name arbitrarily
    # (alphabetical); this is display-only and does not affect nWAR calculations.
    "SELECT stats.player_id, players.canonical_name AS player_name, MAX(stats.squad_name) AS squad_name,",
    "COUNT(DISTINCT stats.season) AS seasons_played,",
    paste0("COUNT(DISTINCT ", games_played_expr, ") AS games_played,"),
    "SUM(CASE WHEN stats.stat = 'points' THEN stats.match_value ELSE 0 END) AS total_points,",
    "SUM(CASE WHEN stats.stat = 'goal2' THEN stats.match_value ELSE 0 END) AS total_goal2,",
    "SUM(CASE WHEN stats.stat = 'offensiveRebounds' THEN stats.match_value ELSE 0 END) AS total_off_reb,",
    "SUM(CASE WHEN stats.stat = 'defensiveRebounds' THEN stats.match_value ELSE 0 END) AS total_def_reb,",
    "SUM(CASE WHEN stats.stat = 'feeds' THEN stats.match_value ELSE 0 END) AS total_feeds,",
    "SUM(CASE WHEN stats.stat = 'centrePassReceives' THEN stats.match_value ELSE 0 END) AS total_cpr,",
    "SUM(CASE WHEN stats.stat = 'secondPhaseReceive' THEN stats.match_value ELSE 0 END) AS total_spr,",
    "SUM(CASE WHEN stats.stat = 'gain' THEN stats.match_value ELSE 0 END) AS total_gain,",
    "SUM(CASE WHEN stats.stat = 'intercepts' THEN stats.match_value ELSE 0 END) AS total_intercepts,",
    "SUM(CASE WHEN stats.stat = 'deflections' THEN stats.match_value ELSE 0 END) AS total_deflections,",
    "SUM(CASE WHEN stats.stat = 'pickups' THEN stats.match_value ELSE 0 END) AS total_pickups,",
    "SUM(CASE WHEN stats.stat = 'goalMisses' THEN stats.match_value ELSE 0 END) AS total_missed_goals,",
    "SUM(CASE WHEN stats.stat = 'generalPlayTurnovers' THEN stats.match_value ELSE 0 END) AS total_gpto,",
    "SUM(CASE WHEN stats.stat = 'penalties' THEN stats.match_value ELSE 0 END) AS total_penalties,",
    "SUM(CASE WHEN stats.stat = 'quartersPlayed' THEN stats.match_value ELSE 0 END) AS total_quarters",
    "FROM player_match_stats AS stats",
    "INNER JOIN players ON players.player_id = stats.player_id",
    participation_join,
    paste("WHERE", stat_in_sql)
  )

  filters <- apply_stat_filters(
    query,
    list(),
    seasons = seasons_filter,
    team_id = team_id,
    round_number = NULL,
    table_alias = "stats"
  )
  filters$query <- paste0(
    filters$query,
    " GROUP BY stats.player_id, players.canonical_name",
    paste0(" HAVING COUNT(DISTINCT ", games_played_expr, ") >= ?min_games")
  )
  filters$params$min_games <- as.integer(min_games)
  filters
}

# Fetches each player's dominant position code from player_match_positions.
#
# Runs as a separate lightweight query (one GROUP BY on the small pre-built
# position table) and is merged in R by fetch_nwar_rows(). Keeping position
# resolution here — instead of inside the stat aggregate — avoids a JOIN and
# a MODE() WITHIN GROUP ordered-set aggregate on an already-wide scan.
#
# Two-level resolution in a single SQL pass:
#   1. Per-filter MODE: the CASE WHEN expression returns starting_position_code
#      only for matches that satisfy the active season and team_id filters, so
#      MODE picks the dominant field position within that filtered match set.
#      This preserves the same scoping semantics as the pre-refactor query which
#      computed position from the same JOIN-filtered rows as the stat aggregate.
#   2. All-time fallback via COALESCE: when the per-filter MODE is NULL (player
#      has no valid position records in the filtered scope), the outer MODE across
#      all seasons/teams provides the fallback, still excluding invalid markers.
# When both seasons_filter and team_id are NULL the COALESCE is omitted and only
# the all-time MODE is computed.
#
# Returns a data.frame(player_id, position_code). Called by fetch_nwar_rows().
fetch_nwar_positions <- function(conn, seasons_filter, team_id = NULL) {
  params <- list()
  has_filter <- (!is.null(seasons_filter) && length(seasons_filter) > 0L) ||
                (!is.null(team_id))

  if (has_filter) {
    # Build the CASE WHEN condition for the per-filter branch. Both clauses are
    # AND-combined when both filters are active.
    filter_parts <- character(0)

    if (!is.null(seasons_filter) && length(seasons_filter) > 0L) {
      phs <- character(length(seasons_filter))
      for (i in seq_along(seasons_filter)) {
        key <- sprintf("pos_season_%d", i)
        phs[[i]] <- paste0("?", key)
        params[[key]] <- seasons_filter[[i]]
      }
      filter_parts <- c(filter_parts, sprintf("season IN (%s)", paste(phs, collapse = ", ")))
    }

    if (!is.null(team_id)) {
      filter_parts <- c(filter_parts, "squad_id = ?pos_team_id")
      params[["pos_team_id"]] <- as.integer(team_id)
    }

    filter_expr <- paste(filter_parts, collapse = " AND ")
    pos_col <- paste(
      "COALESCE(",
      sprintf("  MODE() WITHIN GROUP (ORDER BY CASE WHEN %s", filter_expr),
      "    THEN starting_position_code END),",
      "  MODE() WITHIN GROUP (ORDER BY starting_position_code)",
      ") AS position_code"
    )
  } else {
    # No filters: compute the all-time dominant position directly.
    pos_col <- "MODE() WITHIN GROUP (ORDER BY starting_position_code) AS position_code"
  }

  query <- paste(
    "SELECT player_id,",
    pos_col,
    "FROM player_match_positions",
    "WHERE starting_position_code IS NOT NULL",
    "  AND starting_position_code NOT IN ('I', 'S', '-')",
    "GROUP BY player_id"
  )
  query_rows(conn, query, params)
}

# Calculates Netball Wins Above Replacement (nWAR) for all qualified players.
#
# Scoring uses the 2025 Fantasy Netball Blog system (court time + attack +
# defence − errors) instead of Champion Data's netPoints, so rankings are
# meaningful across all seasons including those predating netPoints.
#
# Steps:
#   1. Aggregate each player's per-match stats via conditional SQL SUM.
#      Only NWAR_STAT_KEYS rows are scanned (stat IN literal filter), cutting
#      the player_match_stats scan to the ~16 relevant stat types.
#   2. Restrict to players with at least min_games qualifying matches.
#   3. Compute fantasy score in R from component stat totals.
#      CPR multiplier is position-specific: GD/WD = 3 pts each, others = 0.5.
#      Court time = games × 10 + quarters_played × 5.
#   4. If player_match_positions exists, resolve each qualifying player's dominant
#      position via fetch_nwar_positions() — a separate lightweight GROUP BY
#      on the small pre-built position table, merged in R by player_id.
#      Without position data a single global replacement level is used.
#   5. Map players to position groups (Shooter / Midcourt / Defender) and
#      compute a per-group replacement level = mean avg fantasy score of the
#      bottom NWAR_REPLACEMENT_PERCENTILE of that group (global fallback for
#      groups with fewer than 2 valid players).
#   6. Compute FPAR/game = avg_fantasy_score - replacement_level.
#   7. Compute nWAR = FPAR/game × games_played / NWAR_POINTS_PER_WIN.
#   8. When no season filter is applied, also compute nWAR/season and rank the
#      all-seasons leaderboard by that normalized value so longer careers do
#      not dominate purely on accumulated volume.
fetch_nwar_rows <- function(conn, seasons = NULL, team_id = NULL, min_games = 5L, limit = 50L, position_group = NULL) {
  filters <- build_nwar_query(conn, seasons, team_id, min_games)

  empty_frame <- data.frame(
    player_id         = integer(0),
    player_name       = character(0),
    squad_name        = character(0),
    seasons_played    = integer(0),
    games_played      = integer(0),
    total_fantasy_score = numeric(0),
    avg_fantasy_score = numeric(0),
    position_code     = character(0),
    position_group    = character(0),
    replacement_level = numeric(0),
    npar              = numeric(0),
    nwar_per_season   = numeric(0),
    nwar              = numeric(0),
    stringsAsFactors  = FALSE
  )

  if (is.null(filters)) {
    api_log("WARN", "nwar_no_match_stats",
            error_message = "Fantasy nWAR requires player_match_stats table; returning empty result.")
    return(empty_frame)
  }

  all_rows <- query_rows(conn, filters$query, filters$params)

  if (nrow(all_rows) == 0L) return(empty_frame)

  games <- as.integer(all_rows$games_played)
  seasons_played <- if ("seasons_played" %in% names(all_rows)) {
    pmax(1L, as.integer(all_rows$seasons_played))
  } else {
    rep.int(1L, nrow(all_rows))
  }

  # Resolve dominant position code via the separate lightweight position query
  # (fetch_nwar_positions). This runs a single GROUP BY on player_match_positions
  # — a small pre-computed table — and is merged here by player_id. Players not
  # found in the position result (no valid position records) get NA.
  seasons_filter <- if (!is.null(seasons) && length(seasons)) as.integer(seasons) else NULL
  has_positions  <- has_player_match_positions(conn)
  pos_code <- if (has_positions) {
    pos_df <- fetch_nwar_positions(conn, seasons_filter, team_id = team_id)
    as.character(pos_df$position_code[match(all_rows$player_id, pos_df$player_id)])
  } else {
    rep(NA_character_, nrow(all_rows))
  }
  pos_group <- position_group_from_code(pos_code)

  # CPR multiplier: GD/WD receive rare centre passes worth 3 pts each;
  # all other positions get 0.5 pts per CPR (1 per 2).
  cpr_mult <- ifelse(!is.na(pos_code) & pos_code %in% c("GD", "WD"), 3.0, 0.5)

  # Court time: 10 pts per game on court + 5 pts per quarter played.
  # quartersPlayed stat may be absent in very early seasons; fall back to
  # assuming a full 4-quarter game so court time is not zeroed out.
  total_quarters <- as.numeric(all_rows$total_quarters)
  total_quarters <- ifelse(
    total_quarters == 0 & games > 0L,
    as.numeric(games) * 4.0,
    total_quarters
  )
  court_time_pts <- as.numeric(games) * 10.0 + total_quarters * 5.0

  fantasy_score <-
    court_time_pts +
    # Materialized points normalise legacy goals and modern goal1 + 2*goal2.
    # Super shots receive their additional four-point fantasy bonus separately.
    calculate_player_fantasy_scoring_points(all_rows$total_points, all_rows$total_goal2) +
    as.numeric(all_rows$total_off_reb)      *  4.0 +
    as.numeric(all_rows$total_feeds)        *  2.0 +
    as.numeric(all_rows$total_cpr)          * cpr_mult +
    as.numeric(all_rows$total_spr)          *  1.0 +
    as.numeric(all_rows$total_gain)         *  6.0 +
    as.numeric(all_rows$total_intercepts)   *  8.0 +
    as.numeric(all_rows$total_deflections)  *  6.0 +
    as.numeric(all_rows$total_def_reb)      *  4.0 +
    as.numeric(all_rows$total_pickups)      *  6.0 +
    as.numeric(all_rows$total_missed_goals) * -4.0 +
    # generalPlayTurnovers is a composite of all turnover types (bad passes,
    # bad hands, intercepted passes, etc.) — applying -4 once covers all of them.
    # Do NOT also add individual turnover-type penalties here.
    as.numeric(all_rows$total_gpto)         * -4.0 +
    as.numeric(all_rows$total_penalties)    * -0.5

  avg_fs <- round(fantasy_score / pmax(as.numeric(games), 1L), 2)
  n_valid <- sum(!is.na(avg_fs))

  if (n_valid == 0L) {
    api_log("WARN", "nwar_no_valid_avg",
            error_message = "All avg_fantasy_score values are NA after computation; cannot compute replacement level.")
    stop("Unable to compute replacement level: no valid average fantasy scores.", call. = FALSE)
  }

  # Compute global replacement level (fallback and reference).
  n_repl_global <- max(1L, ceiling(n_valid * NWAR_REPLACEMENT_PERCENTILE))
  repl_global   <- round(mean(head(sort(avg_fs, na.last = TRUE), n_repl_global), na.rm = TRUE), 2)

  # Compute per-position-group replacement levels when position data is present.
  # Groups with fewer than 2 valid players fall back to the global level to avoid
  # replacement levels driven by a single outlier.
  has_position_data <- any(!is.na(pos_code))
  if (has_position_data) {
    groups <- unique(pos_group[!is.na(pos_group)])
    repl_by_group <- vapply(groups, function(g) {
      grp_avg   <- avg_fs[pos_group == g & !is.na(pos_group)]
      grp_valid <- grp_avg[!is.na(grp_avg)]
      if (length(grp_valid) < 2L) return(repl_global)
      n_r <- max(1L, ceiling(length(grp_valid) * NWAR_REPLACEMENT_PERCENTILE))
      round(mean(head(sort(grp_valid, na.last = TRUE), n_r), na.rm = TRUE), 2)
    }, numeric(1L))
    names(repl_by_group) <- groups
    repl_by_player <- repl_by_group[pos_group]
    repl_by_player[is.na(repl_by_player)] <- repl_global
  } else {
    repl_by_player <- rep(repl_global, nrow(all_rows))
  }

  npar <- round(avg_fs - repl_by_player, 2)
  nwar <- round(npar * as.numeric(games) / NWAR_POINTS_PER_WIN, 2)
  nwar_per_season <- round(nwar / pmax(as.numeric(seasons_played), 1), 2)

  all_rows$seasons_played       <- seasons_played
  all_rows$games_played         <- games
  all_rows$total_fantasy_score  <- round(fantasy_score, 2)
  all_rows$avg_fantasy_score    <- avg_fs
  all_rows$position_code        <- pos_code
  all_rows$position_group       <- pos_group
  all_rows$replacement_level    <- repl_by_player
  all_rows$npar                 <- npar
  all_rows$nwar_per_season      <- nwar_per_season
  all_rows$nwar                 <- nwar

  # Drop intermediate stat columns — only retain the computed summary fields.
  keep_cols <- c("player_id", "player_name", "squad_name", "seasons_played", "games_played",
                 "total_fantasy_score", "avg_fantasy_score",
                 "position_code", "position_group", "replacement_level",
                 "npar", "nwar_per_season", "nwar")
  all_rows <- all_rows[, intersect(keep_cols, names(all_rows)), drop = FALSE]

  if (!is.null(position_group)) {
    all_rows <- all_rows[all_rows$position_group == position_group, , drop = FALSE]
    if (nrow(all_rows) == 0L) {
      return(empty_frame)
    }
  }

  ranking_metric <- if (is.null(seasons) || !length(seasons)) all_rows$nwar_per_season else all_rows$nwar
  all_rows <- all_rows[order(-ranking_metric, -all_rows$nwar, all_rows$player_name, na.last = TRUE), , drop = FALSE]
  rownames(all_rows) <- NULL
  head(all_rows, as.integer(limit))
}

# ---------------------------------------------------------------------------
# Scoreflow analytics helpers
# ---------------------------------------------------------------------------

# Supported metric column names for /scoreflow-game-records.
SCOREFLOW_GAME_METRICS <- c(
  "comeback_deficit_points",
  "largest_lead_points",
  "deepest_deficit_points",
  "seconds_leading",
  "seconds_trailing",
  "trailing_share"
)

# Supported scenario filter names for /scoreflow-game-records.
SCOREFLOW_GAME_SCENARIOS <- c(
  "all",
  "comeback_wins",
  "won_trailing_most",
  "trailed_most",
  "wins"
)

# Supported sort_by column names for /scoreflow-team-summary.
SCOREFLOW_TEAM_SORT_KEYS <- c(
  "total_seconds_leading",
  "total_seconds_trailing",
  "games_led_most",
  "games_trailed_most",
  "comeback_wins",
  "won_trailing_most",
  "largest_comeback_win_points"
)

# Returns TRUE when match_scoreflow_summary is available.
# Uses cache_table_exists_once(): cache-only-TRUE so a transient miss at
# startup during a rolling deploy does not permanently disable the endpoint.
has_match_scoreflow_summary <- function(conn) cache_table_exists_once(conn, "match_scoreflow_summary", "netballstats.mss_available")

# Parses the metric parameter for /scoreflow-game-records.
# Returns a validated metric column name (default: comeback_deficit_points).
parse_scoreflow_metric <- function(value) {
  if (is.null(value) || !nzchar(trimws(value))) {
    return("comeback_deficit_points")
  }
  parsed <- tolower(trimws(value))
  if (!parsed %in% SCOREFLOW_GAME_METRICS) {
    stop(
      "metric must be one of: ", paste(SCOREFLOW_GAME_METRICS, collapse = ", "), ".",
      call. = FALSE
    )
  }
  parsed
}

# Parses the scenario parameter for /scoreflow-game-records.
# Returns a validated scenario name (default: all).
parse_scoreflow_scenario <- function(value) {
  if (is.null(value) || !nzchar(trimws(value))) {
    return("all")
  }
  parsed <- tolower(trimws(value))
  if (!parsed %in% SCOREFLOW_GAME_SCENARIOS) {
    stop(
      "scenario must be one of: ", paste(SCOREFLOW_GAME_SCENARIOS, collapse = ", "), ".",
      call. = FALSE
    )
  }
  parsed
}

# Parses the sort_by parameter for /scoreflow-team-summary.
# Returns a validated column name (default: total_seconds_leading).
parse_scoreflow_team_sort <- function(value) {
  if (is.null(value) || !nzchar(trimws(value))) {
    return("total_seconds_leading")
  }
  parsed <- tolower(trimws(value))
  if (!parsed %in% SCOREFLOW_TEAM_SORT_KEYS) {
    stop(
      "sort_by must be one of: ", paste(SCOREFLOW_TEAM_SORT_KEYS, collapse = ", "), ".",
      call. = FALSE
    )
  }
  parsed
}

# Returns per-team-match scoreflow records from match_scoreflow_summary with
# editorial context columns joined from matches and teams.
#
# metric: one of SCOREFLOW_GAME_METRICS — the column used for ordering.
# scenario: one of SCOREFLOW_GAME_SCENARIOS — filters rows to a named subset.
# seasons: integer vector of season years, or NULL for all seasons.
# team_id: optional squad_id filter (team's own perspective rows).
# opponent_id: optional squad_id filter for the opposing team.
# limit: max rows returned.
fetch_scoreflow_game_records <- function(
  conn,
  metric    = "comeback_deficit_points",
  scenario  = "all",
  seasons   = NULL,
  team_id   = NULL,
  opponent_id = NULL,
  limit     = 25L
) {
  query <- paste(
    "SELECT",
    "  mss.match_id,",
    "  mss.season,",
    "  mss.round_number,",
    "  mss.game_number,",
    "  mss.squad_id,",
    "  t.squad_name,",
    "  t.squad_code,",
    "  mss.opponent_id,",
    "  opp.squad_name AS opponent_name,",
    "  opp.squad_code AS opponent_code,",
    "  mss.is_home,",
    "  mss.won,",
    "  mss.seconds_leading,",
    "  mss.seconds_trailing,",
    "  mss.seconds_tied,",
    "  mss.match_total_seconds,",
    "  mss.trailing_share,",
    "  mss.largest_lead_points,",
    "  mss.deepest_deficit_points,",
    "  mss.comeback_deficit_points,",
    "  mss.comeback_win,",
    "  mss.won_trailing_most,",
    "  mss.trailed_most_of_match,",
    "  mss.lead_changes,",
    "  mss.match_has_scoreflow",
    "FROM match_scoreflow_summary mss",
    "JOIN teams t   ON t.squad_id   = mss.squad_id",
    "JOIN teams opp ON opp.squad_id = mss.opponent_id",
    "WHERE mss.match_has_scoreflow = 1"
  )
  params <- list()

  season_result <- append_integer_in_filter(query, params, "mss.season", seasons, "season")
  query  <- season_result$query
  params <- season_result$params

  if (!is.null(team_id)) {
    query  <- paste(query, "AND mss.squad_id = ?team_id")
    params[["team_id"]] <- as.integer(team_id)
  }

  if (!is.null(opponent_id)) {
    query  <- paste(query, "AND mss.opponent_id = ?opponent_id")
    params[["opponent_id"]] <- as.integer(opponent_id)
  }

  scenario_sql <- switch(scenario,
    comeback_wins    = "AND mss.comeback_win = 1",
    won_trailing_most = "AND mss.won_trailing_most = 1",
    trailed_most     = "AND mss.trailed_most_of_match = 1",
    wins             = "AND mss.won = 1",
    ""  # "all" — no additional filter
  )
  if (nzchar(scenario_sql)) {
    query <- paste(query, scenario_sql)
  }

  order_col <- switch(metric,
    comeback_deficit_points = "mss.comeback_deficit_points DESC",
    largest_lead_points     = "mss.largest_lead_points DESC",
    deepest_deficit_points  = "mss.deepest_deficit_points DESC",
    seconds_leading         = "mss.seconds_leading DESC",
    seconds_trailing        = "mss.seconds_trailing DESC",
    trailing_share          = "mss.trailing_share DESC",
    "mss.comeback_deficit_points DESC"
  )

  query <- paste(query, "ORDER BY", order_col, ", mss.season DESC, mss.round_number DESC")
  query <- paste(query, "LIMIT", as.integer(limit))

  query_rows(conn, query, params)
}

# Returns per-team aggregates from match_scoreflow_summary.
#
# Aggregates include time-share totals, scenario counts, and the largest
# single-match comeback for each team.
#
# seasons: integer vector of season years, or NULL for all seasons.
# team_id: optional squad_id to restrict to a single team.
# min_matches: minimum number of matches with scoreflow data for inclusion.
# sort_by: one of SCOREFLOW_TEAM_SORT_KEYS.
# limit: max rows returned.
fetch_scoreflow_team_summary <- function(
  conn,
  seasons     = NULL,
  team_id     = NULL,
  min_matches = 1L,
  sort_by     = "total_seconds_leading",
  limit       = 20L
) {
  query <- paste(
    "SELECT",
    "  mss.squad_id,",
    "  t.squad_name,",
    "  t.squad_code,",
    "  COUNT(*) AS matches_with_scoreflow,",
    "  SUM(mss.seconds_leading)  AS total_seconds_leading,",
    "  SUM(mss.seconds_trailing) AS total_seconds_trailing,",
    "  SUM(mss.seconds_tied)     AS total_seconds_tied,",
    "  SUM(CASE WHEN mss.seconds_leading > mss.match_total_seconds / 2.0",
    "           THEN 1 ELSE 0 END) AS games_led_most,",
    "  SUM(CASE WHEN mss.trailed_most_of_match = 1 THEN 1 ELSE 0 END) AS games_trailed_most,",
    "  SUM(CASE WHEN mss.comeback_win = 1 THEN 1 ELSE 0 END) AS comeback_wins,",
    "  SUM(CASE WHEN mss.won_trailing_most = 1 THEN 1 ELSE 0 END) AS won_trailing_most,",
    "  MAX(mss.comeback_deficit_points) AS largest_comeback_win_points",
    "FROM match_scoreflow_summary mss",
    "JOIN teams t ON t.squad_id = mss.squad_id",
    "WHERE mss.match_has_scoreflow = 1"
  )
  params <- list()

  season_result <- append_integer_in_filter(query, params, "mss.season", seasons, "season")
  query  <- season_result$query
  params <- season_result$params

  if (!is.null(team_id)) {
    query  <- paste(query, "AND mss.squad_id = ?team_id")
    params[["team_id"]] <- as.integer(team_id)
  }

  query <- paste(query, "GROUP BY mss.squad_id, t.squad_name, t.squad_code")

  if (!is.null(min_matches) && min_matches > 1L) {
    query <- paste(query, "HAVING COUNT(*) >=", as.integer(min_matches))
  }

  order_col <- switch(sort_by,
    total_seconds_leading      = "total_seconds_leading DESC",
    total_seconds_trailing     = "total_seconds_trailing DESC",
    games_led_most             = "games_led_most DESC",
    games_trailed_most         = "games_trailed_most DESC",
    comeback_wins              = "comeback_wins DESC",
    won_trailing_most          = "won_trailing_most DESC",
    largest_comeback_win_points = "largest_comeback_win_points DESC",
    "total_seconds_leading DESC"
  )

  query <- paste(query, "ORDER BY", order_col, ", t.squad_name")
  query <- paste(query, "LIMIT", as.integer(limit))

  query_rows(conn, query, params)
}

scoreflow_statement_timeout_ms <- function() {
  parse_nonnegative_env_int("NETBALL_STATS_DB_SCOREFLOW_STATEMENT_TIMEOUT_MS", 20000L)
}

SCOREFLOW_FEATURED_CONFIG <- list(
  list(
    slug = "biggest-comeback",
    label = "Biggest comeback",
    metric = "comeback_deficit_points",
    scenario = "comeback_wins"
  ),
  list(
    slug = "won-trailing-most",
    label = "Won trailing most",
    metric = "trailing_share",
    scenario = "won_trailing_most"
  ),
  list(
    slug = "most-time-in-front",
    label = "Most time in front",
    metric = "seconds_leading",
    scenario = "all"
  )
)

fetch_scoreflow_featured_records <- function(conn, seasons = NULL, team_id = NULL) {
  lapply(SCOREFLOW_FEATURED_CONFIG, function(card) {
    rows <- fetch_scoreflow_game_records(
      conn,
      metric = card$metric,
      scenario = card$scenario,
      seasons = seasons,
      team_id = team_id,
      limit = 1L
    )
    list(
      slug = card$slug,
      label = card$label,
      metric = card$metric,
      scenario = card$scenario,
      href_query = list(
        seasons = seasons,
        team_id = team_id,
        metric = card$metric,
        scenario = card$scenario
      ),
      record = if (nrow(rows)) rows_to_records(rows)[[1]] else NULL
    )
  })
}

# cache_table_exists_once() variants: cache only TRUE so a transient miss
# during a rolling deploy does not permanently disable these endpoints.
# See cache_table_exists_once() for full rationale.
has_player_reference           <- function(conn) cache_table_exists_once(conn, "player_reference",                "netballstats.pr_available")
has_player_season_demographics <- function(conn) cache_table_exists_once(conn, "player_season_demographics",    "netballstats.psd_available")
has_league_composition_summary <- function(conn) cache_table_exists_once(conn, "league_composition_summary",    "netballstats.lcs_available")
has_league_composition_debut_bands <- function(conn) cache_table_exists_once(conn, "league_composition_debut_bands", "netballstats.lcdb_available")

# Delegates to parse_season_filter so the composition endpoints share the same
# season-parsing rules as every other season-filtered endpoint.
parse_composition_seasons <- function(season = "", seasons = "") {
  parse_season_filter(season, seasons)
}

# Queries league_composition_summary with optional season filtering.
# Returns list(data = rows_to_records(...), coverage = record_to_scalars(...)).
query_league_composition_summary <- function(conn, seasons = NULL) {
  base_where  <- "WHERE 1=1"
  base_params <- list()

  season_result <- append_integer_in_filter(
    paste("SELECT * FROM league_composition_summary", base_where),
    base_params,
    "season", seasons, "season"
  )
  # Strip the leading SELECT clause to get only the WHERE fragment for reuse.
  where_fragment <- sub(
    "^SELECT \\* FROM league_composition_summary",
    "",
    season_result$query
  )
  params <- season_result$params

  rows <- query_rows(
    conn,
    paste("SELECT * FROM league_composition_summary", where_fragment, "ORDER BY season"),
    params
  )

  cov_rows <- query_rows(
    conn,
    paste(
      "SELECT",
      "  SUM(players_with_matches)       AS players_with_matches,",
      "  SUM(players_with_birth_date)    AS players_with_birth_date,",
      "  SUM(players_with_import_status) AS players_with_import_status",
      "FROM league_composition_summary",
      where_fragment
    ),
    params
  )

  coverage <- record_to_scalars(list(
    players_with_matches       = if (nrow(cov_rows)) cov_rows$players_with_matches[[1L]]       else NA_integer_,
    players_with_birth_date    = if (nrow(cov_rows)) cov_rows$players_with_birth_date[[1L]]    else NA_integer_,
    players_with_import_status = if (nrow(cov_rows) && nrow(rows) > 0L && all(rows$season >= 2017L)) {
      cov_rows$players_with_import_status[[1L]]
    } else {
      NA_integer_
    }
  ))

  list(
    data     = rows_to_records(rows),
    coverage = coverage
  )
}

# Queries league_composition_debut_bands with optional season filtering.
# Returns rows via rows_to_records().
query_league_composition_debut_bands <- function(conn, seasons = NULL) {
  query  <- "SELECT * FROM league_composition_debut_bands WHERE 1=1"
  params <- list()

  season_result <- append_integer_in_filter(query, params, "season", seasons, "season")
  query  <- season_result$query
  params <- season_result$params
  query  <- paste(query, "ORDER BY season, age_band")

  rows <- query_rows(conn, query, params)
  rows_to_records(rows)
}

format_yoy_change_label <- function(stat_key, change_value) {
  label <- query_stat_label(stat_key)
  label_lower <- tolower(label)

  suffix <- if (endsWith(label_lower, "s") || endsWith(label_lower, "ss")) {
    label_lower
  } else if (endsWith(label_lower, "y")) {
    sub("y$", "ies", label_lower)
  } else {
    paste0(label_lower, "s")
  }

  sign <- if (change_value > 0) "+" else ""
  paste0(sign, round(change_value, 0L), " ", suffix)
}

build_trend_query <- function(subject, stat, seasons = NULL, conn) {
  if (is.null(subject) || !nzchar(as.character(subject))) {
    return(query_error_payload(
      "unsupported",
      subject,
      "Subject is required for trend queries."
    ))
  }

  if (is.null(stat) || !nzchar(as.character(stat))) {
    return(query_error_payload(
      "unsupported",
      stat,
      "Stat is required for trend queries."
    ))
  }

  resolved_subject <- resolve_query_subject(conn, subject)
  if (is.list(resolved_subject) && !is.null(resolved_subject$status) &&
      !identical(resolved_subject$status, "supported")) {
    return(resolved_subject)
  }

  subject_type <- resolved_subject$subject_type %||% NULL
  if (is.null(subject_type)) {
    return(query_error_payload(
      "unsupported",
      subject,
      "Could not determine if subject is a player or team."
    ))
  }

  if (identical(subject_type, "player")) {
    subject_id <- resolved_subject$player_id
    subject_name <- resolved_subject$player_name
  } else if (identical(subject_type, "team")) {
    subject_id <- resolved_subject$team_id
    subject_name <- resolved_subject$team_name
  } else {
    return(query_error_payload(
      "unsupported",
      subject,
      "Subject type must be either player or team."
    ))
  }

  if (identical(subject_type, "player") && is_match_derived_team_stat(stat)) {
    return(query_error_payload(
      "unsupported",
      subject,
      paste0(query_stat_label(stat), " questions are team-only.")
    ))
  }

  if (
    !stat %in% c(DEFAULT_PLAYER_STATS, DEFAULT_TEAM_STATS) &&
    !(identical(subject_type, "team") && is_match_derived_team_stat(stat))
  ) {
    return(query_error_payload(
      "unsupported",
      stat,
      paste0("Stat '", stat, "' is not supported for trend queries.")
    ))
  }

  requested_seasons <- requested_or_available_seasons(conn, seasons)
  requested_seasons <- sort(as.integer(requested_seasons))

  if (!length(requested_seasons)) {
    return(query_error_payload(
      "unsupported",
      subject,
      "No seasons available for trend data."
    ))
  }

  season_keys <- as.character(requested_seasons)
  totals <- stats::setNames(rep(0, length(season_keys)), season_keys)
  games <- stats::setNames(rep(0, length(season_keys)), season_keys)

  if (identical(subject_type, "player")) {
    query <- paste0(
      "SELECT pms.season, SUM(pms.match_value) AS total, ",
      "COUNT(DISTINCT pms.match_id) AS games ",
      "FROM player_match_stats pms ",
      "WHERE pms.player_id = ?player_id AND pms.stat = ?stat"
    )
    params <- list(player_id = subject_id, stat = stat)
    filtered <- append_integer_in_filter(query, params, "pms.season", requested_seasons, "season")
    season_data <- query_rows(conn, paste0(filtered$query, " GROUP BY pms.season"), filtered$params)
  } else if (is_match_result_team_stat(stat)) {
    source <- if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
    base_query <- build_match_result_team_query(
      stat = stat,
      seasons = as.integer(requested_seasons),
      team_id = as.integer(subject_id),
      source = source
    )
    season_data <- query_rows(
      conn,
      paste0(
        "SELECT season, COALESCE(SUM(total_value), 0) AS total, COUNT(*) AS games ",
        "FROM (", base_query$query, ") match_rows GROUP BY season"
      ),
      base_query$params
    )
  } else {
    source_stat <- canonical_team_query_stat(stat)
    table_sql <- if (has_team_match_stats(conn)) {
      "team_match_stats tms"
    } else {
      "team_period_stats tms"
    }
    value_sql <- if (has_team_match_stats(conn)) "tms.match_value" else "tms.value_number"
    query <- paste0(
      "SELECT tms.season, SUM(", value_sql, ") AS total, ",
      "COUNT(DISTINCT tms.match_id) AS games ",
      "FROM ", table_sql, " ",
      "WHERE tms.squad_id = ?team_id AND tms.stat = ?source_stat"
    )
    params <- list(team_id = subject_id, source_stat = source_stat)
    filtered <- append_integer_in_filter(query, params, "tms.season", requested_seasons, "season")
    season_data <- query_rows(conn, paste0(filtered$query, " GROUP BY tms.season"), filtered$params)
  }

  if (nrow(season_data)) {
    for (index in seq_len(nrow(season_data))) {
      key <- as.character(as.integer(season_data$season[[index]]))
      if (key %in% names(totals)) {
        totals[[key]] <- as.numeric(season_data$total[[index]] %||% 0)
        games[[key]] <- as.numeric(season_data$games[[index]] %||% 0)
      }
    }
  }

  results <- list()
  previous_total <- NULL

  for (season in requested_seasons) {
    key <- as.character(season)
    season_total <- unname(totals[[key]]) %||% 0
    season_games <- unname(games[[key]]) %||% 0

    average <- if (season_games > 0) round(season_total / season_games, 2) else 0
    result <- list(
      season = jsonlite::unbox(as.integer(season)),
      total = jsonlite::unbox(season_total),
      games = jsonlite::unbox(season_games),
      average = jsonlite::unbox(average)
    )

    if (!is.null(previous_total) && previous_total > 0) {
      yoy_change <- season_total - previous_total
      yoy_change_pct <- round((yoy_change / previous_total) * 100, 1)
      yoy_change_label <- format_yoy_change_label(stat, yoy_change)
      result$yoy_change <- jsonlite::unbox(yoy_change_pct)
      result$yoy_change_label <- jsonlite::unbox(yoy_change_label)
    }

    results[[length(results) + 1]] <- result
    previous_total <- season_total
  }

  list(
    status = jsonlite::unbox("supported"),
    intent_type = jsonlite::unbox("trend"),
    subject = jsonlite::unbox(subject_name),
    subject_type = jsonlite::unbox(subject_type),
    stat = jsonlite::unbox(stat),
    stat_label = jsonlite::unbox(query_stat_label(stat)),
    seasons = requested_seasons,
    results = results
  )
}

# ============================================================================
# Combination Query Builder
# ============================================================================

# Build a multi-filter query combining multiple stats with AND/OR logic.
# Each filter specifies a stat, comparison operator, and threshold.
# Returns results sorted by combined value (goals + gains DESC) with limit of 100.
#
# filters: list of filter objects, each with:
#   - stat: "goals", "gain", "intercept", "turnover", "penalty", "rebound", etc.
#   - operator: ">=", "<=", ">", "<", "="
#   - threshold: numeric threshold value
# logical_operator: "AND" or "OR" to join filter conditions
# season: optional season filter (integer or NULL for all seasons)
# conn: database connection
build_combination_query <- function(filters, logical_operator = "AND", season = NULL, conn) {
  # Validate inputs
  if (!is.list(filters) || length(filters) == 0L) {
    return(list(
      status = jsonlite::unbox("error"),
      error = jsonlite::unbox("At least one filter is required")
    ))
  }

  if (!tolower(logical_operator) %in% c("and", "or")) {
    return(list(
      status = jsonlite::unbox("error"),
      error = jsonlite::unbox("Logical operator must be 'AND' or 'OR'")
    ))
  }

  logical_operator <- toupper(logical_operator)

  # Validate each filter structure, operator, stat key, and coerce threshold to numeric before loop.
  # Capture validation result and check for errors before continuing
  validation_result <- tryCatch({
    normalized_filters <- lapply(seq_along(filters), function(i) {
      f <- filters[[i]]

      # Validate filter structure
      if (!is.list(f) || is.null(f$stat) || is.null(f$operator) || is.null(f$threshold)) {
        stop(sprintf("Filter %d must have stat, operator, and threshold", i))
      }

      # Validate operator
      if (!f$operator %in% c(">=", "<=", ">", "<", "=")) {
        stop(sprintf("Filter %d has invalid operator: %s", i, f$operator))
      }

      # Validate stat key (case-insensitive lookup, handle "goals" special case)
      stat_key <- tolower(f$stat)
      if (!identical(stat_key, "goals")) {
        resolved_stat <- resolve_stat_key(stat_key)
        if (is.null(resolved_stat)) {
          stop(sprintf("Filter %d: stat '%s' not recognized", i, f$stat))
        }
        stat_key <- resolved_stat
      }

      # Coerce threshold to numeric
      threshold_numeric <- suppressWarnings(as.numeric(f$threshold))
      if (is.na(threshold_numeric)) {
        stop(sprintf("Filter %d threshold must be numeric (got '%s')", i, f$threshold))
      }

      list(
        stat = stat_key,
        operator = f$operator,
        threshold = threshold_numeric
      )
    })
    list(success = TRUE, filters = normalized_filters)
  }, error = function(e) {
    api_log("WARN", "combination_query_validation_failed",
            error_class = class(e)[[1]] %||% "unknown",
            error_message = substr(conditionMessage(e), 1L, 200L))
    list(success = FALSE, error = list(
      status = jsonlite::unbox("error"),
      error = jsonlite::unbox("Invalid query filters.")
    ))
  })

  # Check validation result and return error if validation failed
  if (!isTRUE(validation_result$success)) {
    return(validation_result$error)
  }
  filters <- validation_result$filters

  params <- list()
  stat_selects <- character(length(filters))
  having_conditions <- character(length(filters))
  score_parts <- character(length(filters))

  for (i in seq_along(filters)) {
    f <- filters[[i]]
    source_stat <- f$stat
    stat_param <- sprintf("stat_%d", i)
    threshold_param <- sprintf("threshold_%d", i)
    value_column <- sprintf("filter_%d", i)
    params[[stat_param]] <- source_stat
    params[[threshold_param]] <- f$threshold
    stat_selects[[i]] <- sprintf(
      "COALESCE(SUM(CASE WHEN pms.stat = ?%s THEN pms.match_value ELSE 0 END), 0) AS %s",
      stat_param, value_column
    )
    having_conditions[[i]] <- sprintf("%s %s ?%s", value_column, f$operator, threshold_param)
    score_parts[[i]] <- value_column
  }

  season_value <- NULL
  if (!is.null(season)) {
    season_value <- as.integer(season)
    if (is.na(season_value) || season_value < 2008L || season_value > 2100L) {
      return(list(
        status = jsonlite::unbox("error"),
        intent_type = jsonlite::unbox("combination"),
        error = jsonlite::unbox(sprintf("Season must be between 2008 and 2100 (got %s)", season)),
        code = jsonlite::unbox("VALIDATION_ERROR")
      ))
    }
    params$season <- season_value
  }

  stat_placeholders <- paste(sprintf("?stat_%d", seq_along(filters)), collapse = ", ")
  query <- paste(
    "WITH per_match AS (",
    "SELECT pms.player_id, players.canonical_name AS player_name, MAX(pms.squad_name) AS squad_name,",
    paste0("MAX(", opponent_name_sql("pms.squad_id"), ") AS opponent,"),
    "pms.season, pms.match_id, MAX(matches.local_start_time) AS local_start_time,",
    paste(stat_selects, collapse = ", "),
    "FROM player_match_stats pms",
    "INNER JOIN players ON players.player_id = pms.player_id",
    "INNER JOIN matches ON matches.match_id = pms.match_id",
    paste0("WHERE pms.stat IN (", stat_placeholders, ")"),
    if (!is.null(season_value)) "AND pms.season = ?season" else "",
    "GROUP BY pms.player_id, players.canonical_name, pms.season, pms.match_id",
    ") SELECT * FROM per_match",
    paste("WHERE", paste(having_conditions, collapse = sprintf(" %s ", logical_operator))),
    paste0("ORDER BY (", paste(score_parts, collapse = " + "), ") DESC, season DESC, local_start_time DESC LIMIT 100")
  )

  # Execute query
  tryCatch({
    rows <- query_rows(conn, query, params)

    # Transform results
    results <- if (nrow(rows) > 0) {
      lapply(seq_len(nrow(rows)), function(i) {
        result <- list(
          player = jsonlite::unbox(rows$player_name[[i]]),
          team = jsonlite::unbox(rows$squad_name[[i]]),
          opponent = jsonlite::unbox(rows$opponent[[i]]),
          season = jsonlite::unbox(rows$season[[i]]),
          date = jsonlite::unbox(as.character(rows$local_start_time[[i]]))
        )

        for (filter_index in seq_along(filters)) {
          result[[filters[[filter_index]]$stat]] <- jsonlite::unbox(
            rows[[paste0("filter_", filter_index)]][[i]]
          )
        }

        result
      })
    } else {
      list()
    }

    # Build filter list with labels for response
    filter_specs <- lapply(seq_along(filters), function(i) {
      f <- filters[[i]]
      list(
        stat = f$stat,
        stat_label = jsonlite::unbox(query_stat_label(f$stat)),
        operator = jsonlite::unbox(f$operator),
        threshold = jsonlite::unbox(f$threshold)
      )
    })

    list(
      status = jsonlite::unbox("supported"),
      intent_type = jsonlite::unbox("combination"),
      filters = filter_specs,
      logical_operator = jsonlite::unbox(logical_operator),
      season = if (is.null(season)) NULL else jsonlite::unbox(as.integer(season)),
      total_matches = jsonlite::unbox(nrow(rows)),
      results = results
    )
  }, error = function(e) {
    api_log("WARN", "trend_query_failed",
            error_class = class(e)[[1]] %||% "unknown",
            error_message = substr(conditionMessage(e), 1L, 200L))
    list(
      status = jsonlite::unbox("error"),
      error = jsonlite::unbox("Query execution failed.")
    )
  })
}

# Builds a comparison query for side-by-side aggregates on 2 subjects (teams/players)
# for a single stat and season.
build_comparison_query <- function(subjects, stat, season, conn) {
  tryCatch(
    {
      # 1. Validate inputs: exactly 2 subjects required
      if (!is.character(subjects) || length(subjects) != 2L) {
        return(list(
          status = jsonlite::unbox("error"),
          intent_type = jsonlite::unbox("comparison"),
          error = jsonlite::unbox("Exactly 2 subjects required for comparison"),
          code = jsonlite::unbox("VALIDATION_ERROR")
        ))
      }

      # 2. Validate season
      season_int <- as.integer(season)
      if (is.na(season_int) || season_int < 2008L || season_int > 2100L) {
        return(list(
          status = jsonlite::unbox("error"),
          intent_type = jsonlite::unbox("comparison"),
          error = jsonlite::unbox("Invalid season"),
          code = jsonlite::unbox("VALIDATION_ERROR")
        ))
      }

      # 3. Resolve stat key (map label to DB column)
      stat_key <- resolve_stat_key(stat)
      if (is.null(stat_key)) {
        return(list(
          status = jsonlite::unbox("error"),
          intent_type = jsonlite::unbox("comparison"),
          error = jsonlite::unbox("Stat not found"),
          code = jsonlite::unbox("STAT_NOT_FOUND")
        ))
      }

      # Get stat label
      stat_label <- QUERY_STAT_DEFINITIONS[[stat_key]]$label %||% stat_key

      # 4. Determine if subjects are teams or players and fetch aggregates
      results <- list()
      total_by_subject <- list()

      for (i in seq_along(subjects)) {
        subject_name <- subjects[[i]]

        # Try to resolve as team first
        team_result <- resolve_query_team(conn, subject_name)
        if (!is.null(team_result) && team_result$status == "supported") {
          # Subject is a team
          team_id <- team_result$squad_id
          team_name <- team_result$squad_name

          # Fetch team aggregates for the season
          agg <- fetch_team_season_aggregate(conn, team_id, stat_key, season_int)
          if (is.null(agg)) {
            return(list(
              status = jsonlite::unbox("error"),
              intent_type = jsonlite::unbox("comparison"),
              error = jsonlite::unbox(paste("No data found for", team_name, "in season", season_int)),
              code = jsonlite::unbox("NO_DATA")
            ))
          }

          # Fetch round-by-round breakdown
          rounds <- fetch_team_round_breakdown(conn, team_id, stat_key, season_int)

          results[[i]] <- list(
            subject = jsonlite::unbox(team_name),
            subject_type = jsonlite::unbox("team"),
            total = jsonlite::unbox(agg$total),
            games = jsonlite::unbox(agg$games),
            average_per_game = jsonlite::unbox(if (agg$games > 0) round(agg$total / agg$games, 2) else 0),
            rounds = rounds
          )

          total_by_subject[[team_name]] <- agg$total
        } else {
          # Try to resolve as player
          player_result <- resolve_query_player(conn, subject_name)
          if (!is.null(player_result) && player_result$status == "supported") {
            if (is_match_derived_team_stat(stat_key)) {
              return(list(
                status = jsonlite::unbox("error"),
                intent_type = jsonlite::unbox("comparison"),
                error = jsonlite::unbox(paste0(stat_label, " questions are team-only.")),
                code = jsonlite::unbox("VALIDATION_ERROR")
              ))
            }
            # Subject is a player
            player_id <- player_result$player_id
            player_name <- player_result$player_name

            # Fetch player aggregates for the season
            agg <- fetch_player_season_aggregate(conn, player_id, stat_key, season_int)
            if (is.null(agg)) {
              return(list(
                status = jsonlite::unbox("error"),
                intent_type = jsonlite::unbox("comparison"),
                error = jsonlite::unbox(paste("No data found for", player_name, "in season", season_int)),
                code = jsonlite::unbox("NO_DATA")
              ))
            }

            # Fetch round-by-round breakdown
            rounds <- fetch_player_round_breakdown(conn, player_id, stat_key, season_int)

            results[[i]] <- list(
              subject = jsonlite::unbox(player_name),
              subject_type = jsonlite::unbox("player"),
              total = jsonlite::unbox(agg$total),
              games = jsonlite::unbox(agg$games),
              average_per_game = jsonlite::unbox(if (agg$games > 0) round(agg$total / agg$games, 2) else 0),
              rounds = rounds
            )

            total_by_subject[[player_name]] <- agg$total
          } else {
            return(list(
              status = jsonlite::unbox("error"),
              intent_type = jsonlite::unbox("comparison"),
              error = jsonlite::unbox(paste("Could not resolve subject:", subject_name)),
              code = jsonlite::unbox("SUBJECT_NOT_FOUND")
            ))
          }
        }
      }

      # 5. Calculate comparison metrics
      total1 <- total_by_subject[[1]]
      total2 <- total_by_subject[[2]]
      low_is_better <- is_ladder_position_stat(stat_key) ||
        identical(stat_key, "losses") ||
        identical(stat_key, "pointsAgainst")
      leader_idx <- if (isTRUE(low_is_better)) {
        if (total1 <= total2) 1L else 2L
      } else {
        if (total1 >= total2) 1L else 2L
      }
      leader_name <- results[[leader_idx]]$subject
      loser_total <- if (leader_idx == 1L) total2 else total1
      difference <- abs(total1 - total2)
      percentage_ahead <- if (loser_total > 0) round((difference / loser_total) * 100, 1) else 0

      # 6. Return structured response
      list(
        status = jsonlite::unbox("supported"),
        intent_type = jsonlite::unbox("comparison"),
        subjects = subjects,
        stat = jsonlite::unbox(stat_key),
        stat_label = jsonlite::unbox(stat_label),
        season = jsonlite::unbox(season_int),
        results = results,
        comparison = list(
          leader = jsonlite::unbox(leader_name),
          difference = jsonlite::unbox(difference),
          percentage_ahead = jsonlite::unbox(percentage_ahead)
        )
      )
    },
    error = function(e) {
      api_log("WARN", "comparison_query_failed",
              error_class = class(e)[[1]] %||% "unknown",
              error_message = substr(conditionMessage(e), 1L, 200L))
      list(
        status = jsonlite::unbox("error"),
        error = jsonlite::unbox("Query failed."),
        intent_type = jsonlite::unbox("comparison")
      )
    }
  )
}

# Attempts to parse a natural language query with confidence scoring
# Returns a list with status, shape, confidence score, and extracted components
attempt_complex_parse <- function(question) {
  if (is.null(question) || !nzchar(trimws(question))) {
    return(list(
      status = "error",
      confidence = 0,
      shape = NA_character_,
      parsed = list(),
      error_message = "Empty question provided"
    ))
  }

  question_lower <- tolower(trimws(question))

  # Initialize result structure
  result <- list(
    status = "error",
    confidence = 0,
    shape = NA_character_,
    parsed = list(),
    error_message = ""
  )

  # Try to detect shape and extract components
  # Order matters: check more specific patterns first

  # Pattern 1: Record patterns (all-time, highest, lowest, ranking)
  if (grepl("\\b(all.?time|ever|ranking|record)\\b", question_lower)) {
    record_parse <- detect_record_pattern(question_lower)
    if (!is.null(record_parse) && record_parse$confidence > 0) {
      result$shape <- "record"
      result$parsed <- record_parse$parsed
      result$confidence <- record_parse$confidence

      # Determine status based on confidence tier
      if (result$confidence >= 0.85) {
        result$status <- "success"
      } else if (result$confidence >= 0.65) {
        result$status <- "parse_help_needed"
        result$builder_prefill <- extract_builder_prefill(result$shape, result$parsed)
      } else {
        result$status <- "error"
        result$error_message <- "Confidence too low for reliable parsing"
      }
      return(result)
    }
  }

  # Pattern 2: Comparison patterns (vs, versus, compared to)
  if (grepl("\\b(vs\\.?|versus|compared?\\s+to)\\b", question_lower)) {
    comp_parse <- detect_comparison_pattern(question_lower)
    if (!is.null(comp_parse) && comp_parse$confidence > 0) {
      result$shape <- "comparison"
      result$parsed <- comp_parse$parsed
      result$confidence <- comp_parse$confidence

      # Determine status based on confidence tier
      if (result$confidence >= 0.85) {
        result$status <- "success"
      } else if (result$confidence >= 0.65) {
        result$status <- "parse_help_needed"
        result$builder_prefill <- extract_builder_prefill(result$shape, result$parsed)
      } else {
        result$status <- "error"
        result$error_message <- "Confidence too low for reliable parsing"
      }
      return(result)
    }
  }

  # Pattern 3: Trend patterns (across, by season, over seasons)
  if (grepl("\\b(across|over|by\\s+season|throughout)\\b", question_lower)) {
    trend_parse <- detect_trend_pattern(question_lower)
    if (!is.null(trend_parse) && trend_parse$confidence > 0) {
      result$shape <- "trend"
      result$parsed <- trend_parse$parsed
      result$confidence <- trend_parse$confidence

      # Determine status based on confidence tier
      if (result$confidence >= 0.85) {
        result$status <- "success"
      } else if (result$confidence >= 0.65) {
        result$status <- "parse_help_needed"
        result$builder_prefill <- extract_builder_prefill(result$shape, result$parsed)
      } else {
        result$status <- "error"
        result$error_message <- "Confidence too low for reliable parsing"
      }
      return(result)
    }
  }

  # Pattern 4: Combination patterns (and, or with multiple conditions)
  if (grepl("\\b(and|or)\\b", question_lower)) {
    comb_parse <- detect_combination_pattern(question_lower)
    if (!is.null(comb_parse) && comb_parse$confidence > 0) {
      result$shape <- "combination"
      result$parsed <- comb_parse$parsed
      result$confidence <- comb_parse$confidence

      # Determine status based on confidence tier
      if (result$confidence >= 0.85) {
        result$status <- "success"
      } else if (result$confidence >= 0.65) {
        result$status <- "parse_help_needed"
        result$builder_prefill <- extract_builder_prefill(result$shape, result$parsed)
      } else {
        result$status <- "error"
        result$error_message <- "Confidence too low for reliable parsing"
      }
      return(result)
    }
  }

  result$error_message <- "Could not parse query into a recognized pattern"
  result
}

extract_builder_prefill <- function(shape, parsed) {
  if (is.null(shape) || is.null(parsed)) {
    return(list())
  }

  prefill <- list()

  if (shape == "comparison") {
    # Comparison: subjects, stat, seasons
    if (!is.null(parsed$subjects)) {
      prefill$subjects <- parsed$subjects
    }
    if (!is.null(parsed$stat)) {
      prefill$stat <- parsed$stat
    }
    if (!is.null(parsed$seasons)) {
      prefill$seasons <- parsed$seasons
    }
  } else if (shape == "trend") {
    # Trend: subject, stat, seasons
    if (!is.null(parsed$subject)) {
      prefill$subject <- parsed$subject
    }
    if (!is.null(parsed$stat)) {
      prefill$stat <- parsed$stat
    }
    if (!is.null(parsed$seasons)) {
      prefill$seasons <- parsed$seasons
    }
  } else if (shape == "record") {
    # Record: stat, operator, seasons, scope
    if (!is.null(parsed$stat)) {
      prefill$stat <- parsed$stat
    }
    if (!is.null(parsed$operator)) {
      prefill$operator <- parsed$operator
    }
    if (!is.null(parsed$seasons)) {
      prefill$seasons <- parsed$seasons
    }
    if (!is.null(parsed$scope)) {
      prefill$scope <- parsed$scope
    }
  } else if (shape == "combination") {
    # Combination: filters, logical_operator, seasons
    if (!is.null(parsed$filters)) {
      prefill$filters <- parsed$filters
    }
    if (!is.null(parsed$logical_operator)) {
      prefill$logical_operator <- parsed$logical_operator
    }
    if (!is.null(parsed$seasons)) {
      prefill$seasons <- parsed$seasons
    }
  }

  prefill
}

detect_record_pattern <- function(question_lower) {
  confidence <- 0
  parsed <- list()

  # Extract stat from patterns like "highest [stat]", "lowest [stat]", etc.
  stat_match <- extract_stat_from_text(question_lower)
  if (!is.null(stat_match)) {
    parsed$stat <- stat_match
    confidence <- confidence + 0.35
  } else {
    return(NULL)
  }

  # Extract operator if present
  if (grepl("\\bhighest\\b", question_lower)) {
    parsed$operator <- "highest"
    confidence <- confidence + 0.25
  } else if (grepl("\\blowest\\b", question_lower)) {
    parsed$operator <- "lowest"
    confidence <- confidence + 0.25
  } else if (grepl("\\bmost\\b", question_lower)) {
    parsed$operator <- "highest"
    confidence <- confidence + 0.25
  } else if (grepl("\\bfewest\\b", question_lower)) {
    parsed$operator <- "lowest"
    confidence <- confidence + 0.25
  }

  # Subject is optional for record queries (defaults to "all")
  subject_match <- extract_subject_from_text(question_lower)
  if (!is.null(subject_match)) {
    parsed$subjects <- list(subject_match)
    confidence <- confidence + 0.20
  } else if (grepl("\\b(all.?time|ever)\\b", question_lower)) {
    # Archive-wide records are complete without an individual subject.
    confidence <- confidence + 0.10
  }

  # Scope
  parsed$scope <- if (grepl("\\b(all.?time|ever)\\b", question_lower)) "all_time" else "season"
  if (parsed$scope == "all_time") {
    confidence <- confidence + 0.15
  }

  # Extract seasons if present (but not for all-time)
  if (parsed$scope != "all_time") {
    seasons <- extract_seasons(question_lower)
    if (length(seasons) > 0) {
      parsed$seasons <- seasons
      confidence <- confidence + 0.05
    }
  }

  # Ensure we have at least a stat
  if (confidence < 0.35) {
    return(NULL)
  }

  list(confidence = min(confidence, 1.0), parsed = parsed)
}

detect_comparison_pattern <- function(question_lower) {
  confidence <- 0
  parsed <- list()

  # Extract two subjects (teams/players)
  subjects <- extract_comparison_subjects(question_lower)
  if (is.null(subjects) || length(subjects) < 2) {
    return(NULL)
  }
  parsed$subjects <- subjects[1:2]
  confidence <- confidence + 0.40

  # Extract stat
  stat_match <- extract_stat_from_text(question_lower)
  if (!is.null(stat_match)) {
    parsed$stat <- stat_match
    confidence <- confidence + 0.35
  } else {
    # If stat isn't explicit, lower confidence but don't fail
    confidence <- confidence + 0.20
  }

  # Extract season(s) if present
  seasons <- extract_seasons(question_lower)
  if (length(seasons) > 0) {
    parsed$seasons <- seasons
    confidence <- confidence + 0.10
  }

  # Check for ambiguities
  if (grepl("\\b(or|either)\\b", question_lower)) {
    confidence <- confidence - 0.15
  }

  list(confidence = min(max(confidence, 0), 1.0), parsed = parsed)
}

detect_trend_pattern <- function(question_lower) {
  confidence <- 0
  parsed <- list()

  # Extract single subject
  subject_match <- extract_subject_from_text(question_lower)
  if (!is.null(subject_match)) {
    parsed$subject <- subject_match
    confidence <- confidence + 0.40
  } else {
    return(NULL)
  }

  # Extract stat
  stat_match <- extract_stat_from_text(question_lower)
  if (!is.null(stat_match)) {
    parsed$stat <- stat_match
    confidence <- confidence + 0.35
  } else {
    confidence <- confidence + 0.20
  }

  # Extract seasons (required for trend)
  seasons <- extract_seasons(question_lower)
  if (length(seasons) > 0) {
    parsed$seasons <- seasons
    confidence <- confidence + 0.15
  } else {
    # If no explicit seasons, imply recent seasons (lower confidence)
    confidence <- confidence + 0.05
  }

  list(confidence = min(max(confidence, 0), 1.0), parsed = parsed)
}

detect_combination_pattern <- function(question_lower) {
  confidence <- 0
  parsed <- list()

  # Extract filters (conditions with operators)
  filters <- extract_filters(question_lower)
  if (is.null(filters) || length(filters) == 0) {
    return(NULL)
  }
  parsed$filters <- filters
  confidence <- confidence + 0.45
  if (length(filters) >= 2L) {
    confidence <- confidence + 0.05
  }

  # Extract logical operator (AND/OR)
  logical_op <- if (grepl("\\band\\b", question_lower)) "AND" else "OR"
  parsed$logical_operator <- logical_op
  confidence <- confidence + 0.20

  # Extract season(s) if present
  seasons <- extract_seasons(question_lower)
  if (length(seasons) > 0) {
    parsed$seasons <- seasons
    confidence <- confidence + 0.15
  }

  # Check for ambiguities (mixed operators)
  and_matches <- gregexpr("\\band\\b", question_lower, perl = TRUE)[[1]]
  or_matches <- gregexpr("\\bor\\b", question_lower, perl = TRUE)[[1]]
  and_count <- if (length(and_matches) == 1L && identical(and_matches[[1]], -1L)) 0L else length(and_matches)
  or_count <- if (length(or_matches) == 1L && identical(or_matches[[1]], -1L)) 0L else length(or_matches)
  if (and_count > 0 && or_count > 0) {
    confidence <- confidence - 0.20
  }

  list(confidence = min(max(confidence, 0), 1.0), parsed = parsed)
}

extract_subject_prefix <- function(question_lower) {
  best_start <- Inf

  for (stat_name in names(QUERY_STAT_DEFINITIONS)) {
    aliases <- QUERY_STAT_DEFINITIONS[[stat_name]]$aliases %||% character()
    all_names <- unique(c(stat_name, aliases))

    for (alias in all_names) {
      match <- regexpr(paste0("\\b", tolower(alias), "\\b"), question_lower, perl = TRUE)
      if (match[[1]] > 0 && match[[1]] < best_start) {
        best_start <- match[[1]]
      }
    }
  }

  if (!is.finite(best_start) || best_start <= 1) {
    return(NULL)
  }

  candidate <- trimws(substr(question_lower, 1L, best_start - 1L))
  candidate <- gsub(
    "^(how\\s+many\\s+times\\s+has|how\\s+many\\s+times\\s+have|what\\s+is|what\\s+are|show\\s+me|track|compare)\\s+",
    "",
    candidate,
    perl = TRUE
  )
  candidate <- gsub("'s\\s*$", "", candidate, perl = TRUE)
  candidate <- gsub("\\s+(highest|lowest|most|fewest|record|all\\s+time|single\\s+game)$", "", candidate, perl = TRUE)
  candidate <- trimws(candidate)

  if (!nzchar(candidate)) {
    return(NULL)
  }

  generic_tokens <- c(
    "a", "all", "an", "are", "compare", "ever", "fewest", "game", "had",
    "has", "have", "highest", "how", "in", "is", "list", "lowest", "many",
    "me", "most", "player", "players", "ranking", "record", "show",
    "single", "singlegame", "team", "teams", "time", "times", "track", "what"
  )

  normalized_words <- strsplit(gsub("[^a-z0-9\\s]", " ", candidate), "\\s+")[[1]]
  normalized_words <- normalized_words[nzchar(normalized_words)]
  if (!length(normalized_words) || all(normalized_words %in% generic_tokens)) {
    return(NULL)
  }

  candidate
}

extract_subject_from_text <- function(question_lower) {
  # Known team names
  teams <- c(
    "vixens", "swifts", "fever", "firebirds",
    "giants", "lightning", "tacticians", "magpies"
  )

  # Try to match team names
  for (team in teams) {
    if (grepl(paste0("\\b", team, "\\b"), question_lower)) {
      return(team)
    }
  }

  subject_prefix <- extract_subject_prefix(question_lower)
  if (!is.null(subject_prefix)) {
    return(subject_prefix)
  }

  # Try to extract player names (capitalized words not preceded by common words)
  # This is a heuristic; proper implementation would use a player database
  words <- strsplit(question_lower, "\\s+")[[1]]
  for (i in seq_along(words)) {
    word <- words[[i]]
    # Skip common words and stat keywords
    if (!grepl("^(the|a|an|how|what|which|is|has|highest|lowest|most|fewest|record|single|single-game|game|all|time|scored|goals|assists|in|on|against)$", word) &&
        !grepl("[0-9]", word) &&
        is.null(extract_stat_from_text(word)) &&
        nchar(word) > 2) {
      # This might be a player name
      # In a real implementation, check against player database
      return(word)
    }
  }

  NULL
}

extract_comparison_subjects <- function(question_lower) {
  subjects <- character()

  teams <- c(
    "vixens", "swifts", "fever", "firebirds",
    "giants", "lightning", "tacticians", "magpies"
  )

  for (team in teams) {
    if (grepl(paste0("\\b", team, "\\b"), question_lower)) {
      subjects <- c(subjects, team)
    }
  }

  # Return at most 2 subjects
  if (length(subjects) >= 2) {
    return(subjects[1:2])
  }

  NULL
}

extract_stat_from_text <- function(question_lower) {
  # Try to match stat aliases from QUERY_STAT_DEFINITIONS
  for (stat_name in names(QUERY_STAT_DEFINITIONS)) {
    aliases <- QUERY_STAT_DEFINITIONS[[stat_name]]$aliases %||% character()
    for (alias in aliases) {
      if (grepl(paste0("\\b", tolower(alias), "\\b"), question_lower)) {
        return(stat_name)
      }
    }
  }

  # Also check the key itself
  for (stat_name in names(QUERY_STAT_DEFINITIONS)) {
    if (grepl(paste0("\\b", stat_name, "\\b"), question_lower)) {
      return(stat_name)
    }
  }

  NULL
}

extract_seasons <- function(question_lower) {
  seasons <- integer()

  # Try to match year patterns: 2023, 2024, etc.
  year_pattern <- "\\b(20[0-9]{2})\\b"
  year_matches <- gregexpr(year_pattern, question_lower)
  if (year_matches[[1]][1] > 0) {
    years <- as.integer(regmatches(question_lower, year_matches)[[1]])
    years <- years[years >= 2008 & years <= 2100]
    seasons <- sort(unique(years))
  }

  # Try to match year ranges: "2023-2025" or "2023 to 2025"
  # Simpler approach without lookahead
  if (grepl("[0-9]{4}\\s*(?:to|through|-|–)\\s*[0-9]{4}", question_lower, perl = TRUE) ||
      grepl("[0-9]{4}\\s*-\\s*[0-9]{4}", question_lower)) {
    # Extract all year patterns
    all_years_pattern <- "[0-9]{4}"
    all_years_matches <- gregexpr(all_years_pattern, question_lower)
    if (all_years_matches[[1]][1] > 0) {
      all_years <- as.integer(regmatches(question_lower, all_years_matches)[[1]])
      all_years <- all_years[all_years >= 2008 & all_years <= 2100]
      if (length(all_years) >= 2) {
        # Generate range from min to max
        range_start <- min(all_years)
        range_end <- max(all_years)
        if (range_end > range_start) {
          seasons <- sort(unique(c(seasons, seq(range_start, range_end))))
        } else {
          seasons <- sort(unique(c(seasons, all_years)))
        }
      } else {
        seasons <- sort(unique(c(seasons, all_years)))
      }
    }
  }

  # Try to match comma-separated years
  if (grepl("\\b20[0-9]{2}\\s*,.*\\b20[0-9]{2}", question_lower)) {
    year_pattern <- "\\b(20[0-9]{2})\\b"
    year_matches <- gregexpr(year_pattern, question_lower)
    if (year_matches[[1]][1] > 0) {
      years <- as.integer(regmatches(question_lower, year_matches)[[1]])
      years <- years[years >= 2008 & years <= 2100]
      seasons <- sort(unique(c(seasons, years)))
    }
  }

  seasons
}

extract_filters <- function(question_lower) {
  filters <- list()

  # Look for patterns like "50+ goals", "40 or more assists", "less than 5 turnovers"
  # This is a simplified approach; more sophisticated parsing would use NLP

  comparison_operators <- c(
    ">=|greater than or equal|at least|or more",
    ">|greater than|more than",
    "<=|less than or equal|at most",
    "<|less than|fewer than",
    "=|equals|equal to|exactly"
  )

  stat_keywords <- names(QUERY_STAT_DEFINITIONS)

  # Try to find stat + operator + number patterns
  for (stat_name in stat_keywords) {
    aliases <- QUERY_STAT_DEFINITIONS[[stat_name]]$aliases %||% character()
    all_names <- c(stat_name, aliases)

    for (name in all_names) {
      # Match patterns like "goals > 50", "5+ gains", etc.
      pattern <- paste0("\\b(", name, ")\\s*([><=]+|greater|less|at least|or more)\\s*([0-9]+)")
      if (grepl(pattern, question_lower, ignore.case = TRUE)) {
        matches <- gregexpr(pattern, question_lower, ignore.case = TRUE)
        if (matches[[1]][1] > 0) {
          matched_text <- regmatches(question_lower, matches)[[1]]
          for (match in matched_text) {
            # Parse the match
            parts <- strsplit(match, "\\s+")[[1]]
            stat_part <- tolower(parts[1])
            op_part <- tolower(parts[2])
            threshold_part <- as.integer(tail(parts, 1))

            # Normalize operator
            if (grepl("^(>=|greater than or equal|at least|or more)", op_part)) {
              op <- ">="
            } else if (grepl("^(>|greater|more than)", op_part)) {
              op <- ">"
            } else if (grepl("^(<=|less than or equal|at most)", op_part)) {
              op <- "<="
            } else if (grepl("^(<|less|fewer)", op_part)) {
              op <- "<"
            } else if (grepl("^(=|equals|exactly)", op_part)) {
              op <- "="
            } else {
              next
            }

            # Resolve stat key
            resolved_stat <- resolve_stat_key(stat_part)
            if (!is.null(resolved_stat)) {
              filters[[length(filters) + 1]] <- list(
                stat = resolved_stat,
                operator = op,
                threshold = threshold_part
              )
            }
          }
        }
      }

      # Also try reverse: "50 goals", "5 gains", etc.
      pattern2 <- paste0("\\b([0-9]+)\\s*(\\+)?\\s*(", name, ")\\b")
      if (grepl(pattern2, question_lower, ignore.case = TRUE)) {
        matches2 <- gregexpr(pattern2, question_lower, ignore.case = TRUE)
        if (matches2[[1]][1] > 0) {
          matched_text2 <- regmatches(question_lower, matches2)[[1]]
          for (match in matched_text2) {
            # Extract threshold and determine operator
            threshold <- as.integer(regmatches(match, gregexpr("[0-9]+", match))[[1]][1])
            op <- if (grepl("\\+", match)) ">=" else "="

            resolved_stat <- resolve_stat_key(name)
            if (!is.null(resolved_stat)) {
              filters[[length(filters) + 1]] <- list(
                stat = resolved_stat,
                operator = op,
                threshold = threshold
              )
            }
          }
        }
      }
    }
  }

  if (!length(filters)) return(NULL)

  filter_keys <- vapply(filters, function(filter) {
    paste(filter$stat, filter$operator, format(filter$threshold), sep = "|")
  }, character(1))
  filters[!duplicated(filter_keys)]
}

# Resolves a stat key from various input formats (label, alias, or key)
resolve_stat_key <- function(stat_input) {
  if (stat_input %in% names(QUERY_STAT_DEFINITIONS)) {
    return(stat_input)
  }

  # Try to match via aliases
  for (stat_name in names(QUERY_STAT_DEFINITIONS)) {
    aliases <- QUERY_STAT_DEFINITIONS[[stat_name]]$aliases %||% character()
    if (tolower(stat_input) %in% tolower(aliases)) {
      return(stat_name)
    }
  }

  NULL
}

# Fetches team aggregates for a season and stat
fetch_team_season_aggregate <- function(conn, team_id, stat_key, season) {
  if (is_ladder_position_stat(stat_key)) {
    rows <- fetch_ladder_position_result_rows(
      conn,
      seasons = as.integer(season),
      team_id = as.integer(team_id),
      limit = 1L
    )
    if (!nrow(rows)) {
      return(NULL)
    }
    return(list(
      total = as.numeric(rows$total_value[[1]]),
      games = as.integer(rows$wins[[1]] + rows$draws[[1]] + rows$losses[[1]])
    ))
  }

  if (is_match_result_team_stat(stat_key)) {
    source <- if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
    base_query <- build_match_result_team_query(
      stat = stat_key,
      seasons = as.integer(season),
      team_id = as.integer(team_id),
      source = source
    )
    result <- query_rows(
      conn,
      paste0(
        "SELECT COALESCE(SUM(total_value), 0) AS total,",
        " COUNT(*) AS games",
        " FROM (", base_query$query, ") match_rows"
      ),
      base_query$params
    )
    if (!nrow(result)) {
      return(NULL)
    }
    return(list(
      total = as.numeric(result$total[[1]]),
      games = as.integer(result$games[[1]])
    ))
  }

  source_stat <- canonical_team_query_stat(stat_key)
  query <- paste(
    "SELECT",
    "  SUM(CAST(value_number AS NUMERIC)) AS total,",
    "  COUNT(DISTINCT match_id) AS games",
    "FROM team_period_stats",
    "WHERE squad_id = ?team_id",
    "  AND season = ?season",
    "  AND stat = ?source_stat"
  )

  params <- list(source_stat = source_stat, team_id = team_id, season = season)
  result <- query_rows(conn, query, params)

  if (!nrow(result) || is.na(result$total[[1]])) {
    return(NULL)
  }

  list(
    total = as.numeric(result$total[[1]]),
    games = as.integer(result$games[[1]])
  )
}

# Fetches player aggregates for a season and stat (handles points specially)
fetch_player_season_aggregate <- function(conn, player_id, stat_key, season) {
  if (stat_key == "points") {
    query <- if (has_player_points_stat(conn)) {
      paste(
        "SELECT SUM(match_value) AS total, COUNT(DISTINCT match_id) AS games",
        "FROM player_match_stats",
        "WHERE player_id = ?player_id AND season = ?season AND stat = 'points'"
      )
    } else {
      paste(
        "SELECT",
        "  SUM(CASE WHEN pms1.stat = 'goal1' THEN pms1.match_value ELSE 0 END +",
        "      2 * (SELECT COALESCE(SUM(CASE WHEN pms2.stat = 'goal2' THEN pms2.match_value ELSE 0 END), 0)",
        "           FROM player_match_stats pms2",
        "           WHERE pms2.player_id = pms1.player_id AND pms2.match_id = pms1.match_id)) AS total,",
        "  COUNT(DISTINCT pms1.match_id) AS games",
        "FROM player_match_stats pms1",
        "WHERE pms1.player_id = ?player_id AND pms1.season = ?season AND pms1.stat = 'goal1'"
      )
    }
  } else {
    query <- paste(
      "SELECT",
      "  SUM(COALESCE(match_value, 0)) AS total,",
      "  COUNT(DISTINCT match_id) AS games",
      "FROM player_match_stats",
      "WHERE player_id = ?player_id",
      "  AND season = ?season",
      "  AND stat = ?stat"
    )
  }

  params <- list(player_id = player_id, season = season, stat = stat_key)
  result <- query_rows(conn, query, params)

  if (!nrow(result) || is.na(result$total[[1]])) {
    return(NULL)
  }

  list(
    total = as.numeric(result$total[[1]]),
    games = as.integer(result$games[[1]])
  )
}

# Fetches round-by-round breakdown for a team
fetch_team_round_breakdown <- function(conn, team_id, stat_key, season) {
  if (is_ladder_position_stat(stat_key)) {
    return(list())
  }

  if (is_match_result_team_stat(stat_key)) {
    source <- if (has_home_venue_impact_rows(conn)) "hvir" else "matches"
    base_query <- build_match_result_team_query(
      stat = stat_key,
      seasons = as.integer(season),
      team_id = as.integer(team_id),
      source = source
    )
    rows <- query_rows(
      conn,
      paste0(
        "SELECT round_number, opponent, total_value AS value",
        " FROM (", base_query$query, ") match_rows",
        " ORDER BY round_number ASC"
      ),
      base_query$params
    )
    if (!nrow(rows)) {
      return(list())
    }
    return(lapply(seq_len(nrow(rows)), function(i) {
      list(
        round = as.integer(rows$round_number[[i]]),
        opponent = rows$opponent[[i]],
        value = as.numeric(rows$value[[i]])
      )
    }))
  }

  source_stat <- canonical_team_query_stat(stat_key)
  query <- paste(
    "SELECT",
    "  stats.round_number,",
    "  CAST(SUM(stats.value_number) AS NUMERIC) AS value,",
    paste0("  ", opponent_name_sql("stats.squad_id"), " AS opponent"),
    "FROM team_period_stats stats",
    "INNER JOIN matches ON matches.match_id = stats.match_id",
    "WHERE stats.squad_id = ?team_id",
    "  AND stats.season = ?season",
    "  AND stats.stat = ?source_stat",
    "GROUP BY stats.round_number, stats.match_id, stats.squad_id, matches.home_squad_id, matches.home_squad_name, matches.away_squad_id, matches.away_squad_name",
    "ORDER BY stats.round_number ASC"
  )

  params <- list(source_stat = source_stat, team_id = team_id, season = season)
  rows <- query_rows(conn, query, params)

  if (!nrow(rows)) {
    return(list())
  }

  lapply(seq_len(nrow(rows)), function(i) {
    list(
      round = as.integer(rows$round_number[[i]]),
      opponent = rows$opponent[[i]],
      value = as.numeric(rows$value[[i]])
    )
  })
}

# Fetches round-by-round breakdown for a player
fetch_player_round_breakdown <- function(conn, player_id, stat_key, season) {
  if (stat_key == "points") {
    query <- if (has_player_points_stat(conn)) {
      paste(
        "SELECT pms.round_number,", paste0(opponent_name_sql("pms.squad_id"), " AS opponent,"),
        "pms.match_value AS value",
        "FROM player_match_stats pms",
        "INNER JOIN matches ON matches.match_id = pms.match_id",
        "WHERE pms.player_id = ?player_id AND pms.season = ?season AND pms.stat = 'points'",
        "ORDER BY pms.round_number ASC"
      )
    } else {
      paste(
        "SELECT pms1.round_number,", paste0(opponent_name_sql("pms1.squad_id"), " AS opponent,"),
        "COALESCE(pms1.match_value, 0) +",
        "2 * COALESCE((SELECT SUM(pms2.match_value) FROM player_match_stats pms2",
        "WHERE pms2.player_id = pms1.player_id AND pms2.match_id = pms1.match_id AND pms2.stat = 'goal2'), 0) AS value",
        "FROM player_match_stats pms1",
        "INNER JOIN matches ON matches.match_id = pms1.match_id",
        "WHERE pms1.player_id = ?player_id AND pms1.season = ?season AND pms1.stat = 'goal1'",
        "ORDER BY pms1.round_number ASC"
      )
    }
  } else {
    query <- paste(
      "SELECT",
      "  pms.round_number,",
      paste0("  ", opponent_name_sql("pms.squad_id"), " AS opponent,"),
      "  COALESCE(pms.match_value, 0) AS value",
      "FROM player_match_stats pms",
      "INNER JOIN matches ON matches.match_id = pms.match_id",
      "WHERE pms.player_id = ?player_id",
      "  AND pms.season = ?season",
      "  AND pms.stat = ?stat",
      "ORDER BY pms.round_number ASC"
    )
  }

  params <- list(player_id = player_id, season = season, stat = stat_key)
  rows <- query_rows(conn, query, params)

  if (!nrow(rows)) {
    return(list())
  }

  lapply(seq_len(nrow(rows)), function(i) {
    list(
      round = as.integer(rows$round_number[[i]]),
      opponent = rows$opponent[[i]],
      value = as.numeric(rows$value[[i]])
    )
  })
}


ask_the_stats_parse <- function(question_text) {
  # Parse natural language question and score confidence
  if (!exists("parse_natural_language_question", mode = "function")) {
    source(file.path(repo_root(), "api", "R", "parse_question.R"), local = TRUE)
  }
  
  result <- parse_natural_language_question(question_text)
  
  if (!result$success) {
    return(list(
      success = FALSE,
      error = result$error,
      confidence = NULL,
      parsed = NULL
    ))
  }
  
  # Score confidence based on what was extracted
  parsed <- result$parsed
  confidence_score <- 0
  
  # Check what fields were successfully extracted
  if (!is.null(parsed$subject) && nzchar(as.character(parsed$subject))) confidence_score <- confidence_score + 35
  if (!is.null(parsed$stat) && nzchar(as.character(parsed$stat))) confidence_score <- confidence_score + 35
  if (!is.null(parsed$operator) && nzchar(as.character(parsed$operator))) confidence_score <- confidence_score + 30
  
  # Bonus for optional fields
  if (!is.null(parsed$opponent_name) && nzchar(as.character(parsed$opponent_name))) confidence_score <- confidence_score + 5
  if (!is.null(parsed$season) && as.integer(parsed$season) > 0) confidence_score <- confidence_score + 5
  if (!is.null(parsed$threshold)) confidence_score <- confidence_score + 5
  
  confidence_tier <- if (confidence_score >= 85) "HIGH" else if (confidence_score >= 65) "MEDIUM" else "LOW"
  
  list(
    success = TRUE,
    error = NULL,
    confidence = confidence_tier,
    confidence_score = confidence_score,
    parsed = parsed
  )
}

complex_parse_confidence_label <- function(confidence_score) {
  score <- suppressWarnings(as.numeric(confidence_score %||% 0))
  if (is.na(score)) {
    return("LOW")
  }
  if (score >= 0.85) {
    return("HIGH")
  }
  if (score >= 0.65) {
    return("MEDIUM")
  }
  "LOW"
}

simple_parse_shape <- function(parsed) {
  operator <- parsed$operator %||% NULL
  if (identical(operator, "count_threshold")) {
    return("count")
  }
  if (identical(operator, "head_to_head")) {
    return("comparison")
  }
  if (identical(operator, "highest")) {
    return("highest")
  }
  if (identical(operator, "lowest")) {
    return("lowest")
  }
  if (identical(operator, "list")) {
    return("list")
  }
  NULL
}

build_complex_parse_guidance <- function(parse_result) {
  shape <- parse_result$shape %||% NULL
  parsed <- parse_result$parsed %||% list()
  builder_prefill <- parse_result$builder_prefill %||% extract_builder_prefill(shape, parsed)
  if (!is.null(shape)) {
    builder_prefill$shape <- shape
  }

  list(
    success = FALSE,
    status = "parse_help_needed",
    shape = shape,
    confidence = complex_parse_confidence_label(parse_result$confidence),
    confidence_score = parse_result$confidence %||% 0,
    error_message = parse_result$error_message %||% "I couldn't match all the parts of that question.",
    builder_prefill = builder_prefill,
    parsed_hints = parsed
  )
}

preview_ask_the_stats_parse <- function(question_text) {
  question_text <- parse_query_question(question_text)
  complex_result <- attempt_complex_parse(question_text)
  complex_shape <- complex_result$shape %||% NA_character_
  recognized_complex_shape <- is.character(complex_shape) && length(complex_shape) == 1L &&
    !is.na(complex_shape) && nzchar(complex_shape)

  if (recognized_complex_shape) {
    if (identical(complex_result$status, "success")) {
      return(list(
        success = TRUE,
        status = "supported",
        shape = complex_shape,
        confidence = complex_parse_confidence_label(complex_result$confidence),
        confidence_score = complex_result$confidence %||% 0,
        parsed = complex_result$parsed %||% list()
      ))
    }

    return(build_complex_parse_guidance(complex_result))
  }

  simple_result <- ask_the_stats_parse(question_text)
  if (!isTRUE(simple_result$success)) {
    return(list(
      success = FALSE,
      status = "unsupported",
      confidence = simple_result$confidence %||% "LOW",
      confidence_score = simple_result$confidence_score %||% 0,
      error_message = simple_result$error,
      parsed_hints = list()
    ))
  }

  list(
    success = TRUE,
    status = "supported",
    shape = simple_parse_shape(simple_result$parsed),
    confidence = simple_result$confidence %||% "LOW",
    confidence_score = simple_result$confidence_score %||% 0,
    parsed = simple_result$parsed %||% list()
  )
}

FEEDBACK_CATEGORIES <- c("idea", "bug", "data_question")
FEEDBACK_MESSAGE_MIN_LENGTH <- 10L
FEEDBACK_MESSAGE_MAX_LENGTH <- 1000L
FEEDBACK_MIN_SUBMIT_DELAY_MS <- 3000L
FEEDBACK_MAX_CLOCK_SKEW_MS <- 300000L
FEEDBACK_INBOX_EVENT_NAME <- "feedback_inbox_item"
FEEDBACK_MAX_BODY_BYTES <- 4096L
TELEMETRY_MAX_BODY_BYTES <- 8192L
TELEMETRY_MAX_PROPERTIES <- 32L
TELEMETRY_BLOCKED_PROPERTY_NAMES <- c(
  "message",
  "question",
  "prompt",
  "body",
  "text",
  "content",
  "note",
  "comment"
)

# Trust forwarding headers only when the immediate peer is a configured proxy.
resolve_rate_limit_client_key <- function(req) {
  resolve_stats_request_client_ip(req)
}

feedback_scalar_string <- function(value, field_name) {
  if (is.null(value)) {
    return("")
  }

  if (is.list(value)) {
    if (length(value) != 1L) {
      stop(sprintf("%s must be a single string.", field_name), call. = FALSE)
    }
    value <- value[[1]]
  }

  if (!(is.character(value) || is.numeric(value) || is.logical(value))) {
    stop(sprintf("%s must be a string.", field_name), call. = FALSE)
  }

  if (length(value) != 1L) {
    stop(sprintf("%s must be a single string.", field_name), call. = FALSE)
  }

  as.character(value)
}

feedback_normalise_message <- function(value) {
  trimmed <- gsub("\\s+", " ", trimws(as.character(value %||% "")[[1]]))
  substr(trimmed, 1L, FEEDBACK_MESSAGE_MAX_LENGTH)
}

parse_feedback_request_body <- function(raw_body) {
  if (!nzchar(raw_body %||% "")) {
    stop("Request body is required.", call. = FALSE)
  }
  if (nchar(raw_body, type = "bytes") > FEEDBACK_MAX_BODY_BYTES) {
    stop("Request body must be 4 KB or smaller.", call. = FALSE)
  }

  body_data <- tryCatch({
    jsonlite::fromJSON(raw_body, simplifyVector = FALSE)
  }, error = function(error) {
    NULL
  })

  if (is.null(body_data) || !is.list(body_data)) {
    stop("Request body must be valid JSON.", call. = FALSE)
  }

  honeypot <- feedback_scalar_string(
    body_data$website_url %||% body_data$company %||% "",
    "website_url"
  )

  list(
    category = feedback_scalar_string(body_data$category %||% "", "category"),
    message = feedback_scalar_string(body_data$message %||% "", "message"),
    website_url = honeypot,
    rendered_at = body_data$rendered_at %||% NULL
  )
}

# Soft client-side timing signal only — never treat rendered_at as authoritative.
# Returns: NULL (ok), "too_fast" (user-visible soft reject), or "spam" (silent 202).
feedback_spam_verdict <- function(parsed) {
  if (nzchar(trimws(parsed$website_url %||% ""))) {
    return("spam")
  }

  rendered_at <- suppressWarnings(as.numeric(parsed$rendered_at %||% NA))
  if (is.na(rendered_at)) {
    return("spam")
  }

  elapsed_ms <- as.numeric(Sys.time()) * 1000 - rendered_at
  if (is.na(elapsed_ms)) {
    return("spam")
  }

  # Client clock ahead of server within skew window: allow through.
  if (elapsed_ms < 0) {
    if (elapsed_ms < -FEEDBACK_MAX_CLOCK_SKEW_MS) {
      return("spam")
    }
  } else if (elapsed_ms < FEEDBACK_MIN_SUBMIT_DELAY_MS) {
    return("too_fast")
  }

  message <- feedback_normalise_message(parsed$message)
  if (grepl("(.)\\1{29,}", message)) {
    return("spam")
  }

  link_matches <- gregexpr("https?://", message, ignore.case = TRUE)[[1]]
  link_count <- if (length(link_matches) == 1L && link_matches[[1]] == -1L) {
    0L
  } else {
    length(link_matches)
  }
  if (link_count > 5L) {
    return("spam")
  }

  NULL
}

validate_feedback_submission <- function(parsed) {
  category <- tolower(trimws(parsed$category %||% ""))
  if (!nzchar(category) || !(category %in% FEEDBACK_CATEGORIES)) {
    stop(
      sprintf(
        "category must be one of: %s.",
        paste(FEEDBACK_CATEGORIES, collapse = ", ")
      ),
      call. = FALSE
    )
  }

  message <- feedback_normalise_message(parsed$message)
  if (nchar(message) < FEEDBACK_MESSAGE_MIN_LENGTH) {
    stop(
      sprintf(
        "message must be at least %s characters.",
        FEEDBACK_MESSAGE_MIN_LENGTH
      ),
      call. = FALSE
    )
  }

  verdict <- feedback_spam_verdict(parsed)
  if (identical(verdict, "too_fast")) {
    stop("Please wait a few seconds and send again.", call. = FALSE)
  }

  if (identical(verdict, "spam")) {
    return(list(
      ok = TRUE,
      spam = TRUE,
      category = category,
      message = message
    ))
  }

  list(
    ok = TRUE,
    spam = FALSE,
    category = category,
    message = message
  )
}
