#!/usr/bin/env Rscript

# Logging helper with severity levels
api_log <- function(level = "INFO", msg) {
  timestamp <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  cat(sprintf("[%s] %s: %s\n", timestamp, level, msg))
}

# International Netball Database Builder
#
# This script builds the international netball database using the netballR package
# to fetch data from Champion Data for Australian Diamonds and other international
# competitions.

require_international_refresh_packages <- function() {
  required <- c("DBI", "dplyr", "purrr", "netballR", "RPostgres", "httr", "jsonlite")
  missing <- required[!vapply(required, requireNamespace, logical(1), quietly = TRUE)]
  if (length(missing)) {
    stop("Missing international refresh packages: ", paste(missing, collapse = ", "), call. = FALSE)
  }

  suppressPackageStartupMessages({
    library(DBI)
    library(dplyr)
    library(purrr)
    library(netballR)
    library(RPostgres)
    library(httr)
    library(jsonlite)
  })

  invisible(TRUE)
}

script_path <- function() {
  frame_files <- vapply(sys.frames(), function(frame) {
    if (is.null(frame$ofile)) return("")
    as.character(frame$ofile[[1]])
  }, character(1))
  frame_files <- frame_files[basename(frame_files) == "build_international_database.R"]
  if (length(frame_files)) {
    return(normalizePath(frame_files[[length(frame_files)]], mustWork = TRUE))
  }

  file_arg <- grep("^--file=", commandArgs(), value = TRUE)
  if (length(file_arg)) {
    return(normalizePath(sub("^--file=", "", file_arg[[1]]), mustWork = TRUE))
  }

  normalizePath(file.path("scripts", "build_international_database.R"), mustWork = TRUE)
}

repo_root_path <- normalizePath(file.path(dirname(script_path()), ".."), mustWork = FALSE)
source(file.path(repo_root_path, "R", "database.R"), local = TRUE)
source(file.path(repo_root_path, "R", "international_refresh.R"), local = TRUE)
source(file.path(repo_root_path, "R", "bootstrap_fixtures.R"), local = TRUE)
source(file.path(repo_root_path, "R", "player_reference.R"), local = TRUE)
source(file.path(repo_root_path, "api", "R", "helpers.R"), local = TRUE)

wrap_netball_api_call <- function(fn, ..., operation = "API call") {
  tryCatch(
    fn(...),
    error = function(e) {
      stop(sprintf("%s failed: %s", operation, conditionMessage(e)), call. = FALSE)
    }
  )
}

filter_international_competitions <- function(competitions) {
  filtered <- competitions %>%
    dplyr::arrange(is.na(competition_name) | !nzchar(trimws(competition_name))) %>%
    dplyr::distinct(comp_id, .keep_all = TRUE) %>%
    dplyr::filter(is.na(competition_name) | !grepl("\\bMen's|\\bMens|U19|U-19|Under.19|Boys", competition_name, ignore.case = TRUE))

  # England's 122117 entry is a broken duplicate of Australia's 12117 finals fixture.
  if ("application_source" %in% names(filtered)) {
    broken <- !is.na(filtered$comp_id) & !is.na(filtered$competition_name) & !is.na(filtered$application_source) &
      filtered$comp_id == 122117L & filtered$competition_name == "2023 January Quad Series Finals" &
      filtered$application_source == "england_netball"
    if (any(broken)) {
      real <- !is.na(filtered$comp_id) & !is.na(filtered$competition_name) & !is.na(filtered$application_source) &
        filtered$comp_id == 12117L & filtered$competition_name == "2023 January Netball Quad Series Finals" &
        filtered$application_source == "netball_aus"
      if (!any(real)) stop("The valid 2023 Quad Series finals fixture is missing.", call. = FALSE)
      api_log("WARN", "Ignoring broken duplicate fixture 122117; using 12117 for 2023 Quad Series finals.")
      filtered <- filtered[!broken, , drop = FALSE]
    }
  }
  filtered
}

# Get competitions across all supported international sources
get_all_international_competitions <- function() {
  api_log("INFO", "Discovering all international netball competitions...")

  if (!requireNamespace("netballR", quietly = TRUE)) {
    stop("netballR package not found.", call. = FALSE)
  }
  desc <- packageDescription("netballR")
  api_log("INFO", sprintf("netballR version: %s", desc$Version))

  # All 5 international sources plus netball_aus for Diamonds
  sources <- c("netball_aus", "netball_nz", "england_netball", "nwc2015", "nwc2019", "nwc2023")

  api_log("INFO", sprintf("Fetching competitions from %d sources...", length(sources)))
  all_comps <- wrap_netball_api_call(
    netballR::listAllCompetitions,
    sources = sources,
    deduplicate = FALSE,
    on_error = "error",
    operation = "listAllCompetitions"
  )

  if (!is.data.frame(all_comps) || nrow(all_comps) == 0) {
    stop("International competition discovery returned no competitions.", call. = FALSE)
  }

  api_log("INFO", sprintf("Got %d competition entries across all sources", nrow(all_comps)))

  # Exclude men's and youth competitions
  filtered <- filter_international_competitions(all_comps)

  api_log("INFO", sprintf("After filtering: %d competitions to process", nrow(filtered)))
  api_log("INFO", "Competitions list:")
  print(filtered %>% dplyr::select(comp_id, competition_name, application_source, season))

  filtered$competition_id <- as.integer(filtered$comp_id)
  filtered
}

extract_international_fixture <- function(payload) {
  matches <- payload$fixture$match
  if (!is.list(matches) || !length(matches)) stop("International fixture has no matches.", call. = FALSE)
  if (!is.list(matches[[1]])) matches <- list(matches)
  fields <- c(round = "roundNumber", game = "matchNumber", matchId = "matchId", matchStatus = "matchStatus",
              utcStartTime = "utcStartTime", homeSquadId = "homeSquadId", homeSquadName = "homeSquadName",
              homeSquadScore = "homeSquadScore", awaySquadId = "awaySquadId", awaySquadName = "awaySquadName",
              awaySquadScore = "awaySquadScore")
  integer_fields <- c("round", "game", "matchId", "homeSquadId", "homeSquadScore", "awaySquadId", "awaySquadScore")
  dplyr::bind_rows(lapply(matches, function(match) {
    if (!is.list(match)) stop("Invalid international fixture match.", call. = FALSE)
    values <- lapply(names(fields), function(name) {
      value <- match[[fields[[name]]]]
      if (is.null(value)) value <- NA
      if (!is.atomic(value) || length(value) != 1L) stop("Invalid international fixture field: ", name, call. = FALSE)
      if (name %in% integer_fields) suppressWarnings(as.integer(value)) else as.character(value)
    })
    as.data.frame(stats::setNames(values, names(fields)), stringsAsFactors = FALSE)
  }))
}

download_international_json <- function(path) {
  response <- httr::RETRY(
    "GET", paste0("https://mc.championdata.com/data/", path),
    httr::timeout(30), times = 3, pause_base = 1, terminate_on = c(400, 401, 403, 404), quiet = TRUE
  )
  httr::stop_for_status(response)
  httr::content(response, as = "parsed", type = "application/json")
}

download_international_fixture <- function(competition_id) {
  extract_international_fixture(download_international_json(sprintf("%s/fixture.json", competition_id)))
}

download_international_match <- function(competition_id, match_id) {
  match <- download_international_json(sprintf("%s/%s.json", competition_id, match_id))$matchStats
  if (is.null(match)) stop("Champion Data response did not include matchStats.", call. = FALSE)
  match
}

# Safe number conversion
safe_convert_number <- function(x) {
  suppressWarnings(as.numeric(as.character(x)))
}

international_unfinished_status <- function(status) {
  is.na(status) | tolower(trimws(as.character(status))) != "complete"
}

# Process match data for international competitions
process_match_data <- function(fixture_data) {
  api_log("INFO", "Processing match data...")
  
  # Validate input data
  if (is.null(fixture_data) || !is.data.frame(fixture_data) || nrow(fixture_data) == 0) {
    stop("International fixture data is empty or invalid.", call. = FALSE)
  }
  
  # Check required columns
  required_columns <- c("matchId", "utcStartTime", "round", "game", "homeSquadId", "awaySquadId", "homeSquadScore", "awaySquadScore", "matchStatus", "homeSquadName", "awaySquadName")
  missing_columns <- required_columns[!required_columns %in% names(fixture_data)]
  if (length(missing_columns) > 0) {
    stop(
      "International fixture is missing required columns: ", paste(missing_columns, collapse = ", "), ".",
      call. = FALSE
    )
  }
  
  completed <- !international_unfinished_status(fixture_data$matchStatus)
  invalid_home_score <- is.na(suppressWarnings(as.numeric(as.character(fixture_data$homeSquadScore))))
  invalid_away_score <- is.na(suppressWarnings(as.numeric(as.character(fixture_data$awaySquadScore))))
  if (any(completed & (invalid_home_score | invalid_away_score))) {
    stop("Completed international fixtures contain invalid scores.", call. = FALSE)
  }

  matches_df <- fixture_data %>%
    mutate(
      match_id = as.integer(matchId),
      season = as.integer(format(as.POSIXct(utcStartTime, tz = "UTC"), "%Y")),
      round_number = as.integer(round),
      game_number = as.integer(game),
      home_squad_id = as.integer(homeSquadId),
      away_squad_id = as.integer(awaySquadId),
      home_score = safe_convert_number(homeSquadScore),
      away_score = safe_convert_number(awaySquadScore),
      local_start_time = utcStartTime,
      utc_start_time = utcStartTime,
      match_status = tolower(trimws(as.character(matchStatus))),
      match_type = "international"
    ) %>%
    select(
      match_id, season, round_number, game_number, match_type, match_status,
      home_squad_id, home_squad_name = homeSquadName, away_squad_id, away_squad_name = awaySquadName,
      home_score, away_score, local_start_time, utc_start_time
    )

  required_values <- c(
    "match_id", "season", "round_number", "game_number", "match_status",
    "home_squad_id", "away_squad_id", "home_squad_name", "away_squad_name",
    "local_start_time", "utc_start_time"
  )
  invalid_values <- vapply(matches_df[required_values], function(values) any(is.na(values)), logical(1))
  if (any(invalid_values)) {
    stop(
      "International fixture contains invalid required values: ",
      paste(names(invalid_values)[invalid_values], collapse = ", "), ".",
      call. = FALSE
    )
  }

  api_log("INFO", sprintf("Processed %d matches", nrow(matches_df)))
  return(matches_df)
}

# Extract unique teams from match data
extract_teams <- function(matches_df) {
  api_log("INFO", "Extracting teams...")
  
  home_teams <- matches_df %>%
    select(squad_id = home_squad_id, squad_name = home_squad_name) %>%
    distinct()
  
  away_teams <- matches_df %>%
    select(squad_id = away_squad_id, squad_name = away_squad_name) %>%
    distinct()
  
  teams_df <- bind_rows(home_teams, away_teams) %>%
    distinct(squad_id, squad_name)
  
  api_log("INFO", sprintf("Extracted %d unique teams", nrow(teams_df)))
  return(teams_df)
}

# Create international tables
create_international_tables <- function(conn) {
  api_log("INFO", "Creating international tables...")
  
  # Create international_matches table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_matches (
      match_id INTEGER PRIMARY KEY,
      season INTEGER NOT NULL,
      round_number INTEGER NOT NULL,
      game_number INTEGER NOT NULL,
      match_type VARCHAR(50) NOT NULL,
      competition_name TEXT,
      match_status VARCHAR(50) NOT NULL,
      home_squad_id INTEGER NOT NULL,
      home_squad_name VARCHAR(100) NOT NULL,
      away_squad_id INTEGER NOT NULL,
      away_squad_name VARCHAR(100) NOT NULL,
      home_score INTEGER,
      away_score INTEGER,
      local_start_time TEXT NOT NULL,
      utc_start_time TEXT NOT NULL,
      application_source TEXT,
      stats_source TEXT,
      player_stats_source TEXT,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  ")
  
  # Create international_teams table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_teams (
      squad_id INTEGER PRIMARY KEY,
      squad_name VARCHAR(100) NOT NULL,
      squad_nickname VARCHAR(100),
      squad_code VARCHAR(10),
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  ")
  
  # Create international_players table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_players (
      player_id INTEGER PRIMARY KEY,
      firstname VARCHAR(50) NOT NULL,
      surname VARCHAR(50) NOT NULL,
      short_display_name VARCHAR(100),
      player_name VARCHAR(100) NOT NULL,
      canonical_name VARCHAR(100) NOT NULL,
      search_name VARCHAR(100),
      squad_id INTEGER,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  ")
  
  # Create international_player_match_stats table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_player_match_stats (
      player_id INTEGER NOT NULL,
      match_id INTEGER NOT NULL,
      squad_id INTEGER NOT NULL,
      season INTEGER NOT NULL,
      squad_name VARCHAR(100) NOT NULL,
      stat VARCHAR(50) NOT NULL,
      match_value NUMERIC,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      PRIMARY KEY (player_id, match_id, stat)
    )
  ")

  # Create international_player_match_participation table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_player_match_participation (
      player_id INTEGER NOT NULL,
      match_id INTEGER NOT NULL,
      squad_id INTEGER NOT NULL,
      season INTEGER NOT NULL,
      starting_position_code VARCHAR(5),
      current_position_code VARCHAR(5),
      quarters_played INTEGER,
      minutes_played NUMERIC,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      PRIMARY KEY (player_id, match_id)
    )
  ")

  # Create international_team_match_stats table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_team_match_stats (
      squad_id INTEGER NOT NULL,
      match_id INTEGER NOT NULL,
      season INTEGER NOT NULL,
      squad_name VARCHAR(100) NOT NULL,
      stat VARCHAR(50) NOT NULL,
      match_value NUMERIC,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      PRIMARY KEY (squad_id, match_id, stat)
    )
  ")

  # Create international_player_reference table
  dbExecute(conn, "
    CREATE TABLE IF NOT EXISTS international_player_reference (
      player_id INTEGER PRIMARY KEY,
      date_of_birth TEXT,
      nationality TEXT,
      debut_season INTEGER,
      notes TEXT,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  ")
  
  # Create indexes for better query performance
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_matches_season ON international_matches(season)")
  if (inherits(conn, "PqConnection")) {
    dbExecute(conn, "ALTER TABLE international_matches ALTER COLUMN home_score DROP NOT NULL")
    dbExecute(conn, "ALTER TABLE international_matches ALTER COLUMN away_score DROP NOT NULL")
  }

  # Portable schema migration for databases created before these source columns existed.
  match_columns <- DBI::dbListFields(conn, "international_matches")
  if (!"competition_name" %in% match_columns) {
    DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN competition_name TEXT")
  }
  if (!"application_source" %in% match_columns) {
    DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN application_source TEXT")
  }
  if (!"stats_source" %in% match_columns) {
    DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN stats_source TEXT")
  }
  if (!"player_stats_source" %in% match_columns) {
    DBI::dbExecute(conn, "ALTER TABLE international_matches ADD COLUMN player_stats_source TEXT")
  }
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_player_stats_player ON international_player_match_stats(player_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_player_stats_match ON international_player_match_stats(match_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_player_stats_stat ON international_player_match_stats(stat)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_participation_player ON international_player_match_participation(player_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_participation_match ON international_player_match_participation(match_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_team_stats_match ON international_team_match_stats(match_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_team_stats_stat ON international_team_match_stats(stat)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_players_search_name ON international_players(search_name)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_pms_stat_season_player ON international_player_match_stats(stat, season, player_id)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_pms_player_stat_value ON international_player_match_stats(player_id, stat, match_value DESC)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_matches_comp_season ON international_matches(competition_name, season)")
  dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_matches_complete_start ON international_matches(utc_start_time DESC) WHERE match_status = 'complete'")

  if (inherits(conn, "PqConnection")) {
    dbExecute(conn, "CREATE INDEX IF NOT EXISTS idx_intl_players_search_trgm ON international_players USING gin(search_name gin_trgm_ops)")
  }
  
  api_log("INFO", "International tables created successfully")
}

# Insert matches data
insert_matches <- function(conn, matches_df) {
  if (nrow(matches_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d matches...", nrow(matches_df)))
  DBI::dbWriteTable(conn, "international_matches", matches_df, append = TRUE, row.names = FALSE)
  invisible(TRUE)
}

# Insert teams data
insert_teams <- function(conn, teams_df) {
  if (nrow(teams_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d teams...", nrow(teams_df)))
  output <- unique(teams_df[, c("squad_id", "squad_name"), drop = FALSE])
  DBI::dbWriteTable(conn, "international_teams", output, append = TRUE, row.names = FALSE)
  invisible(TRUE)
}

# Insert players data
insert_players <- function(conn, players_df) {
  if (nrow(players_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d players...", nrow(players_df)))
  output <- as.data.frame(players_df, stringsAsFactors = FALSE)
  output$search_name <- vapply(output$canonical_name, normalize_player_search_name, character(1))
  output <- output[, c(
    "player_id", "firstname", "surname", "short_display_name",
    "player_name", "canonical_name", "search_name"
  ), drop = FALSE]
  DBI::dbWriteTable(conn, "international_players", output, append = TRUE, row.names = FALSE)
  invisible(TRUE)
}

# Insert player stats data using bulk insert for performance
insert_player_stats <- function(conn, stats_df) {
  if (nrow(stats_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d player stats rows...", nrow(stats_df)))
  DBI::dbWriteTable(conn, "international_player_match_stats", stats_df, append = TRUE, row.names = FALSE)
  invisible(TRUE)
}

# Insert player participation data using bulk insert for performance
insert_player_participation <- function(conn, participation_df) {
  if (nrow(participation_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d participation rows...", nrow(participation_df)))
  DBI::dbWriteTable(
    conn, "international_player_match_participation", participation_df,
    append = TRUE, row.names = FALSE
  )
  invisible(TRUE)
}

# Insert team stats data using bulk insert for performance
insert_team_stats <- function(conn, team_stats_df) {
  if (nrow(team_stats_df) == 0) return(invisible(NULL))
  api_log("INFO", sprintf("Inserting %d team stats rows...", nrow(team_stats_df)))
  DBI::dbWriteTable(conn, "international_team_match_stats", team_stats_df, append = TRUE, row.names = FALSE)
  invisible(TRUE)
}

# Safe optional column extraction helper
# Extracts a column from a data frame with type coercion and NA defaults
# @param df Data frame to extract from
# @param col_name Column name (string)
# @param type Type to coerce to: "character", "integer", "numeric"
# @param default Default value if column missing
# @return Coerced vector or default
safe_extract_col <- function(df, col_name, type = "character", default = NA) {
  if (!col_name %in% names(df)) {
    return(default)
  }
  
  col_data <- df[[col_name]]
  switch(type,
    integer = suppressWarnings(as.integer(col_data)),
    numeric = suppressWarnings(as.numeric(as.character(col_data))),
    character = as.character(col_data),
    default
  )
}

# Extract player identity rows from a match payload (payload$playerInfo$player)
extract_player_info_from_payload <- function(payload) {
  if (is.null(payload) || is.null(payload$playerInfo) || is.null(payload$playerInfo$player)) {
    return(data.frame())
  }
  tryCatch({
    raw <- dplyr::bind_rows(payload$playerInfo$player)
    if (nrow(raw) == 0) return(data.frame())

    if ("playerId"         %in% names(raw)) names(raw)[names(raw) == "playerId"]         <- "player_id"
    if ("shortDisplayName" %in% names(raw)) names(raw)[names(raw) == "shortDisplayName"] <- "short_display_name"
    if (!"short_display_name" %in% names(raw)) raw$short_display_name <- NA_character_

    missing <- setdiff(c("player_id", "firstname", "surname"), names(raw))
    if (length(missing) > 0) {
      stop("Missing player info columns: ", paste(missing, collapse = ", "), call. = FALSE)
    }

    raw %>%
      dplyr::transmute(
        player_id          = as.integer(player_id),
        firstname          = as.character(firstname),
        surname            = as.character(surname),
        short_display_name = as.character(short_display_name),
        player_name        = trimws(paste(firstname, surname)),
        canonical_name     = trimws(paste(firstname, surname))
      ) %>%
      dplyr::filter(!is.na(player_id), !is.na(firstname), !is.na(surname),
                    nzchar(trimws(firstname)), nzchar(trimws(surname))) %>%
      dplyr::distinct(player_id, .keep_all = TRUE)
  }, error = function(e) {
    stop("Failed to extract international player info: ", conditionMessage(e), call. = FALSE)
  })
}

# Match totals are authoritative; period values include non-additive fields.
extract_match_stats_from_payload <- function(payload, kind, match_id_val, season_val) {
  source <- if (kind == "player") payload$playerStats$player else payload$teamStats$team
  teams <- payload$teamInfo$team
  if (!length(source) || !length(teams)) {
    stop("Missing international ", kind, " match stats or team info for match ", match_id_val, ".", call. = FALSE)
  }

  team_lookup <- dplyr::bind_rows(teams)
  if (!all(c("squadId", "squadName") %in% names(team_lookup)) ||
      anyNA(team_lookup$squadId) || anyNA(team_lookup$squadName) ||
      any(!nzchar(trimws(team_lookup$squadName))) || anyDuplicated(team_lookup$squadId)) {
    stop("Invalid team info for match ", match_id_val, ".", call. = FALSE)
  }

  entity_key <- if (kind == "player") "playerId" else "squadId"
  ids <- vapply(source, function(row) {
    value <- row[[entity_key]]
    if (length(value) != 1L) return(NA_integer_)
    suppressWarnings(as.integer(value))
  }, integer(1))
  squads <- vapply(source, function(row) {
    if (length(row$squadId) != 1L) return(NA_integer_)
    suppressWarnings(as.integer(row$squadId))
  }, integer(1))
  match_squads <- suppressWarnings(as.integer(c(payload$matchInfo$homeSquadId, payload$matchInfo$awaySquadId)))
  if (anyNA(ids) || anyNA(squads) || anyDuplicated(ids) ||
      length(match_squads) != 2L || anyNA(match_squads) ||
      any(!squads %in% team_lookup$squadId) || any(!squads %in% match_squads)) {
    stop("Invalid international ", kind, " match stats identifiers for match ", match_id_val, ".", call. = FALSE)
  }
  if (kind == "team") {
    if (!setequal(squads, match_squads)) {
      stop("Incomplete international team match stats for match ", match_id_val, ".", call. = FALSE)
    }
  }

  result <- purrr::map_dfr(seq_along(source), function(i) {
    row <- source[[i]]
    fields <- setdiff(names(row), c("playerId", "squadId", "startingPositionCode", "currentPositionCode",
                                    if (identical(kind, "team")) "lastCentrePass"))
    values <- vapply(fields, function(field) {
      value <- row[[field]]
      if (is.null(value) || (length(value) == 1L && is.atomic(value) && is.na(value))) return(NA_real_)
      number <- if (length(value) == 1L && is.atomic(value)) suppressWarnings(as.numeric(as.character(value))) else NA_real_
      if (!is.finite(number)) {
        stop("Invalid international ", kind, " stat ", field, " for match ", match_id_val, ".", call. = FALSE)
      }
      number
    }, numeric(1))
    present <- is.finite(values)
    stat_names <- fields[present]
    stat_names[stat_names == "attempt1"] <- "attempts1"
    stat_names[stat_names == "attempt2"] <- "attempts2"
    if (anyDuplicated(stat_names)) stop("Duplicate international stat aliases for match ", match_id_val, ".", call. = FALSE)
    data.frame(
      entity_id = rep(ids[[i]], sum(present)),
      match_id = rep(as.integer(match_id_val), sum(present)),
      squad_id = rep(squads[[i]], sum(present)),
      season = rep(as.integer(season_val), sum(present)),
      squad_name = rep(as.character(team_lookup$squadName[match(squads[[i]], team_lookup$squadId)]), sum(present)),
      stat = stat_names, match_value = unname(values[present]),
      stringsAsFactors = FALSE
    )
  })
  if (!nrow(result)) stop("No numeric international ", kind, " match stats for match ", match_id_val, ".", call. = FALSE)
  if (kind == "player") {
    names(result)[names(result) == "entity_id"] <- "player_id"
  } else {
    result$entity_id <- NULL
    result <- result[, c("squad_id", "match_id", "season", "squad_name", "stat", "match_value")]
  }
  result
}

extract_player_stats_from_payload <- function(payload, match_id_val, season_val) {
  extract_match_stats_from_payload(payload, "player", match_id_val, season_val)
}

extract_player_participation_from_payload <- function(payload, match_id_val, season_val) {
  if (is.null(payload) || is.null(payload$playerStats) || is.null(payload$playerStats$player)) {
    return(data.frame())
  }

  tryCatch({
    raw <- dplyr::bind_rows(payload$playerStats$player)
    if (nrow(raw) == 0) return(data.frame())

    rename_col <- function(df, from, to) {
      if (from %in% names(df) && !to %in% names(df)) names(df)[names(df) == from] <- to
      df
    }
    raw <- rename_col(raw, "playerId", "player_id")
    raw <- rename_col(raw, "squadId", "squad_id")
    raw <- rename_col(raw, "startingPositionCode", "starting_position_code")
    raw <- rename_col(raw, "currentPositionCode", "current_position_code")
    raw <- rename_col(raw, "quartersPlayed", "quarters_played")
    raw <- rename_col(raw, "minutesPlayed", "minutes_played")

    missing <- setdiff(c("player_id", "squad_id"), names(raw))
    if (length(missing) > 0) {
      stop("Missing participation columns: ", paste(missing, collapse = ", "), call. = FALSE)
    }

    result <- raw %>%
      dplyr::transmute(
        player_id = as.integer(player_id),
        match_id = as.integer(match_id_val),
        squad_id = as.integer(squad_id),
        season = as.integer(season_val),
        starting_position_code = dplyr::na_if(safe_extract_col(raw, "starting_position_code", type = "character", default = NA_character_), "Unknown"),
        current_position_code = dplyr::na_if(safe_extract_col(raw, "current_position_code", type = "character", default = NA_character_), "Unknown"),
        quarters_played = safe_extract_col(raw, "quarters_played", type = "integer", default = NA_integer_),
        minutes_played = safe_extract_col(raw, "minutes_played", type = "numeric", default = NA_real_)
      ) %>%
      dplyr::distinct(player_id, match_id, .keep_all = TRUE) %>%
      dplyr::filter(!is.na(player_id), !is.na(squad_id))

    api_log("INFO", sprintf("Extracted %d participation rows for %d players", nrow(result), length(unique(result$player_id))))
    result
  }, error = function(e) {
    stop("Failed to extract international participation: ", conditionMessage(e), call. = FALSE)
  })
}

extract_team_stats_from_payload <- function(payload, match_id_val, season_val) {
  extract_match_stats_from_payload(payload, "team", match_id_val, season_val)
}

# Main execution
bind_international_rows <- function(rows) {
  if (!length(rows)) return(data.frame())
  dplyr::bind_rows(rows)
}

assert_unique_international_rows <- function(rows, keys, label) {
  if (!nrow(rows)) return(invisible(rows))
  if (anyDuplicated(rows[, keys, drop = FALSE])) {
    stop(label, " contains duplicate primary-key rows.", call. = FALSE)
  }
  invisible(rows)
}

assert_international_player_identities <- function(players, player_stats, participation) {
  valid_players <- if (nrow(players)) {
    players$player_id[!is.na(players$player_id) & !is.na(players$firstname) & !is.na(players$surname) &
                        nzchar(trimws(players$firstname)) & nzchar(trimws(players$surname))]
  } else integer()
  missing <- setdiff(unique(c(player_stats$player_id, participation$player_id)), valid_players)
  if (length(missing)) {
    stop("International player identities missing for IDs: ", paste(missing, collapse = ", "), ".", call. = FALSE)
  }
  invisible(TRUE)
}

# Champion Data leaves the competition name blank for the Netball World Cup sources.
# A reviewed, source-keyed mapping fills only blank names; a name the source supplies always wins.
read_source_competition_names <- function(path = file.path(repo_root_path, "config", "international-source-competition-names.csv")) {
  mapping <- utils::read.csv(path, stringsAsFactors = FALSE)
  if (!all(c("application_source", "competition_name") %in% names(mapping))) {
    stop("International source competition names need application_source and competition_name columns.", call. = FALSE)
  }
  if (anyDuplicated(mapping$application_source) || any(!nzchar(trimws(mapping$application_source))) ||
      any(!nzchar(trimws(mapping$competition_name)))) {
    stop("International source competition names must be unique and non-blank.", call. = FALSE)
  }
  mapping
}

apply_source_competition_names <- function(matches, mapping) {
  blank <- is.na(matches$competition_name) | !nzchar(trimws(matches$competition_name))
  named <- mapping$competition_name[match(matches$application_source, mapping$application_source)]
  use <- blank & !is.na(named)
  matches$competition_name[use] <- named[use]
  matches
}

collect_international_refresh <- function() {
  cache_dir <- trimws(Sys.getenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR", ""))
  force_refresh <- identical(tolower(Sys.getenv("NETBALL_STATS_REFRESH_FORCE", "false")), "true")
  competitions <- get_all_international_competitions()
  competitions <- competitions[order(competitions$comp_id, decreasing = TRUE), , drop = FALSE]
  source_competition_names <- read_source_competition_names()

  all_matches <- list()
  all_teams <- list()
  all_players <- list()
  all_player_stats <- list()
  all_participation <- list()
  all_team_stats <- list()

  for (i in seq_len(nrow(competitions))) {
    competition <- competitions[i, , drop = FALSE]
    competition_id <- as.integer(competition$competition_id[[1]])
    competition_name <- as.character(competition$competition_name[[1]])
    if (is.na(competition_id)) {
      stop("International competition discovery returned an invalid competition row.", call. = FALSE)
    }
    if (is.na(competition_name) || !nzchar(trimws(competition_name))) competition_name <- NA_character_
    api_log("INFO", sprintf(
      "Competition %d/%d: %s (ID: %s)",
      i, nrow(competitions), competition_name, competition_id
    ))

    competition_season <- suppressWarnings(as.integer(competition$season[[1]]))
    fixture_cache <- international_cache_file(cache_dir, "fixture", competition_season, competition_id)
    fixture_cached <- nzchar(fixture_cache) && file.exists(fixture_cache) && !force_refresh
    fixture_result <- tryCatch({
      fixture <- if (fixture_cached) readRDS(fixture_cache) else wrap_netball_api_call(
        download_international_fixture,
        competition_id,
        operation = sprintf("downloadFixture(%s)", competition_id)
      )
      matches <- process_match_data(fixture)
      if (fixture_cached && any(international_unfinished_status(matches$match_status))) {
        unlink(fixture_cache)
        fixture_cached <- FALSE
        fixture <- wrap_netball_api_call(
          download_international_fixture, competition_id,
          operation = sprintf("downloadFixture(%s)", competition_id)
        )
        matches <- process_match_data(fixture)
      }
      assert_unique_international_rows(matches, "match_id", "international fixture")
      previous_ids <- unlist(lapply(all_matches, function(rows) rows$match_id), use.names = FALSE)
      if (any(matches$match_id %in% previous_ids)) {
        stop("International fixture contains matches already seen in another competition.", call. = FALSE)
      }
      list(fixture = fixture, matches = matches)
    }, error = function(e) {
      if (fixture_cached) unlink(fixture_cache)
      stop(e)
    })
    fixture <- fixture_result$fixture
    matches <- fixture_result$matches
    if (!fixture_cached && nzchar(fixture_cache) && !any(international_unfinished_status(matches$match_status))) {
      atomic_save_rds(fixture, fixture_cache, compress = "xz")
    }
    matches$competition_name <- competition_name
    matches$application_source <- if ("application_source" %in% names(competition)) {
      as.character(competition$application_source[[1]])
    } else {
      NA_character_
    }
    matches <- apply_source_competition_names(matches, source_competition_names)
    matches$stats_source <- NA_character_
    matches$player_stats_source <- NA_character_
    all_teams[[length(all_teams) + 1L]] <- extract_teams(matches)

    for (j in seq_len(nrow(fixture))) {
      fixture_match <- fixture[j, , drop = FALSE]
      if (international_unfinished_status(fixture_match$matchStatus[[1]])) next

      match_id <- as.integer(fixture_match$matchId[[1]])
      round_number <- as.integer(fixture_match$round[[1]])
      game_number <- as.integer(fixture_match$game[[1]])
      season <- suppressWarnings(as.integer(format(
        as.POSIXct(fixture_match$utcStartTime[[1]], tz = "UTC"),
        "%Y"
      )))
      if (is.na(match_id) || is.na(round_number) || is.na(game_number) || is.na(season)) {
        stop("Invalid fixture identifiers for competition ", competition_id, ".", call. = FALSE)
      }

      payload_cache <- international_cache_file(cache_dir, "match", competition_season, competition_id, match_id)
      payload_cached <- nzchar(payload_cache) && file.exists(payload_cache) && !force_refresh
      extracted <- tryCatch({
        payload <- if (payload_cached) readRDS(payload_cache) else wrap_netball_api_call(
          download_international_match,
          competition_id, match_id,
          operation = sprintf(
            "downloadMatch(%s, round %s, game %s)",
            competition_id, round_number, game_number
          )
        )
        if (is.null(payload) || !is.list(payload)) {
          stop("downloadMatch returned an invalid payload for match ", match_id, ".", call. = FALSE)
        }

        payload_status <- payload$matchInfo$matchStatus
        if (length(payload_status) != 1L || !is.character(payload_status)) {
          stop("International match payload status is not complete for match ", match_id, ".", call. = FALSE)
        }
        postmatch <- identical(tolower(trimws(payload_status)), "postmatch")
        if (international_unfinished_status(payload_status) && !postmatch) {
          stop("International match payload status is not complete for match ", match_id, ".", call. = FALSE)
        }
        payload_id <- suppressWarnings(as.integer(payload$matchInfo$matchId))
        payload_squads <- suppressWarnings(as.integer(c(payload$matchInfo$homeSquadId, payload$matchInfo$awaySquadId)))
        if (length(payload_id) != 1L || is.na(payload_id) || payload_id != match_id ||
            length(payload_squads) != 2L || anyNA(payload_squads) ||
            !identical(payload_squads, c(matches$home_squad_id[[j]], matches$away_squad_id[[j]]))) {
          stop("International match payload does not match fixture ", match_id, ".", call. = FALSE)
        }
        list(
          payload = payload, verified = !postmatch,
          player_stats = if (postmatch) data.frame() else extract_player_stats_from_payload(payload, match_id, season),
          participation = if (postmatch) data.frame() else extract_player_participation_from_payload(payload, match_id, season),
          team_stats = if (postmatch) data.frame() else extract_team_stats_from_payload(payload, match_id, season),
          players = extract_player_info_from_payload(payload)
        )
      }, error = function(e) {
        if (payload_cached) unlink(payload_cache)
        stop(e)
      })
      player_stats <- extracted$player_stats
      participation <- extracted$participation
      team_stats <- extracted$team_stats
      players <- extracted$players
      missing_identities <- setdiff(unique(c(player_stats$player_id, participation$player_id)), players$player_id)
      if (!extracted$verified || length(missing_identities)) {
        if (payload_cached) unlink(payload_cache)
      } else if (!payload_cached && nzchar(payload_cache)) {
        atomic_save_rds(extracted$payload, payload_cache, compress = "xz")
      }
      if (extracted$verified) {
        matches$stats_source[[j]] <- "teamStats"
        matches$player_stats_source[[j]] <- "playerStats"
      } else {
        api_log("WARN", sprintf("Match %s has a postmatch snapshot; legacy stats remain unverified.", match_id))
      }

      if (nrow(player_stats)) all_player_stats[[length(all_player_stats) + 1L]] <- player_stats
      if (nrow(participation)) all_participation[[length(all_participation) + 1L]] <- participation
      if (nrow(team_stats)) all_team_stats[[length(all_team_stats) + 1L]] <- team_stats
      if (nrow(players)) all_players[[length(all_players) + 1L]] <- players
    }
    all_matches[[length(all_matches) + 1L]] <- matches
  }

  matches <- bind_international_rows(all_matches)
  teams <- bind_international_rows(all_teams)
  players <- bind_international_rows(all_players)
  player_stats <- bind_international_rows(all_player_stats)
  participation <- bind_international_rows(all_participation)
  team_stats <- bind_international_rows(all_team_stats)

  if (nrow(teams)) teams <- dplyr::distinct(teams, squad_id, .keep_all = TRUE)
  if (nrow(players)) players <- dplyr::distinct(players, player_id, .keep_all = TRUE)
  assert_international_player_identities(players, player_stats, participation)
  assert_unique_international_rows(matches, "match_id", "international_matches")
  assert_unique_international_rows(
    player_stats, c("player_id", "match_id", "stat"), "international_player_match_stats"
  )
  assert_unique_international_rows(
    participation, c("player_id", "match_id"), "international_player_match_participation"
  )
  assert_unique_international_rows(
    team_stats, c("squad_id", "match_id", "stat"), "international_team_match_stats"
  )

  if (!nrow(matches)) {
    stop("International source collection produced no matches.", call. = FALSE)
  }

  list(
    international_matches = matches,
    international_teams = teams,
    international_players = players,
    international_player_match_stats = player_stats,
    international_player_match_participation = participation,
    international_team_match_stats = team_stats
  )
}

write_international_refresh <- function(conn, tables) {
  insert_matches(conn, tables$international_matches)
  insert_teams(conn, tables$international_teams)
  insert_players(conn, tables$international_players)
  insert_player_stats(conn, tables$international_player_match_stats)
  insert_player_participation(conn, tables$international_player_match_participation)
  insert_team_stats(conn, tables$international_team_match_stats)

  for (table_name in international_refresh_table_names()) {
    DBI::dbExecute(
      conn,
      paste0("ANALYZE ", DBI::dbQuoteIdentifier(conn, table_name))
    )
  }
}

publish_checked_international_refresh <- function(conn, tables) {
  assert_international_player_identities(
    tables$international_players, tables$international_player_match_stats,
    tables$international_player_match_participation
  )
  publish_international_refresh(
    conn, tables,
    create_schema = function(conn) {
      create_international_tables(conn)
      previous_matches <- DBI::dbGetQuery(conn, "SELECT match_id, competition_name, match_status FROM international_matches")
      matches <- tables$international_matches
      missing_completed <- setdiff(
        previous_matches$match_id[!international_unfinished_status(previous_matches$match_status)],
        matches$match_id[!international_unfinished_status(matches$match_status)]
      )
      if (length(missing_completed)) {
        stop("International completed match coverage would decrease; first missing match ID: ",
             missing_completed[[1]], ". Publication aborted.", call. = FALSE)
      }
      old_names <- previous_matches$competition_name[match(matches$match_id, previous_matches$match_id)]
      missing_names <- is.na(matches$competition_name) | !nzchar(trimws(matches$competition_name))
      matches$competition_name[missing_names] <- old_names[missing_names]
      tables$international_matches <<- matches

      unverified <- matches$match_id[matches$match_status == "complete" &
                                       is.na(matches$stats_source) & is.na(matches$player_stats_source)]
      preserved_players <- integer()
      columns <- list(
        international_player_match_stats = c("player_id", "match_id", "squad_id", "season", "squad_name", "stat", "match_value"),
        international_team_match_stats = c("squad_id", "match_id", "season", "squad_name", "stat", "match_value"),
        international_player_match_participation = c("player_id", "match_id", "squad_id", "season", "starting_position_code", "current_position_code", "quarters_played", "minutes_played")
      )
      for (match_id in unverified) for (table_name in names(columns)) {
        query <- paste("SELECT", paste(columns[[table_name]], collapse = ", "), "FROM", table_name, "WHERE match_id = ?id")
        old_rows <- DBI::dbGetQuery(conn, DBI::sqlInterpolate(conn, query, id = as.integer(match_id)))
        tables[[table_name]] <<- dplyr::bind_rows(tables[[table_name]], old_rows)
        if ("player_id" %in% names(old_rows)) preserved_players <- union(preserved_players, old_rows$player_id)
      }
      missing_players <- setdiff(preserved_players, tables$international_players$player_id)
      for (player_id in missing_players) {
        query <- paste("SELECT player_id, firstname, surname, short_display_name, player_name, canonical_name",
                       "FROM international_players WHERE player_id = ?id")
        old_player <- DBI::dbGetQuery(conn, DBI::sqlInterpolate(conn, query, id = as.integer(player_id)))
        tables$international_players <<- dplyr::bind_rows(tables$international_players, old_player)
      }
      assert_international_player_identities(tables$international_players, tables$international_player_match_stats,
                                             tables$international_player_match_participation)

      for (table_name in c("international_player_match_stats", "international_team_match_stats")) {
        entity <- if (table_name == "international_player_match_stats") "player_id" else "squad_id"
        marker <- if (table_name == "international_team_match_stats") "stats_source" else "player_stats_source"
        source <- if (table_name == "international_team_match_stats") "teamStats" else "playerStats"
        columns <- paste0("s.match_id, s.", entity, ", s.stat, m.", marker)
        old <- DBI::dbGetQuery(conn, paste0(
          "SELECT ", columns, " FROM ", table_name,
          " s JOIN international_matches m ON m.match_id = s.match_id"
        ))
        new <- tables[[table_name]]
        missing_matches <- setdiff(unique(old$match_id), unique(new$match_id))
        if (length(missing_matches)) {
          stop("International ", table_name, " match coverage would decrease; missing match IDs: ",
               paste(head(missing_matches, 5L), collapse = ", "), ". Publication aborted.", call. = FALSE)
        }
        # The two markers are independent; unmarked legacy keys are not comparable.
        trusted <- old[!is.na(old[[marker]]) & old[[marker]] == source, c("match_id", entity, "stat"), drop = FALSE]
        if (nrow(trusted)) {
          marked_ids <- matches$match_id[!is.na(matches[[marker]]) & matches[[marker]] == source]
          comparable <- if (nrow(new)) new[new$match_id %in% marked_ids, , drop = FALSE] else trusted[FALSE, , drop = FALSE]
          missing_stats <- dplyr::anti_join(trusted, comparable, by = c("match_id", entity, "stat"))
          if (nrow(missing_stats)) {
            stop("International ", table_name, " trusted stat coverage would decrease (", nrow(missing_stats),
                 " rows); first missing match ID: ", missing_stats$match_id[[1]], ", stat: ",
                 missing_stats$stat[[1]], ". Publication aborted.", call. = FALSE)
          }
        }
      }

      old_participation <- DBI::dbGetQuery(conn, paste(
        "SELECT p.match_id, p.player_id FROM international_player_match_participation p",
        "JOIN international_matches m ON m.match_id = p.match_id",
        "WHERE m.player_stats_source = 'playerStats' AND (p.minutes_played > 0 OR p.quarters_played > 0)"
      ))
      if (nrow(old_participation)) {
        new_participation <- tables$international_player_match_participation
        if (nrow(new_participation)) {
          positive <- (!is.na(new_participation$minutes_played) & new_participation$minutes_played > 0) |
            (!is.na(new_participation$quarters_played) & new_participation$quarters_played > 0)
          marked_ids <- matches$match_id[!is.na(matches$player_stats_source) & matches$player_stats_source == "playerStats"]
          new_participation <- new_participation[positive & new_participation$match_id %in% marked_ids, , drop = FALSE]
        } else {
          new_participation <- old_participation[FALSE, , drop = FALSE]
        }
        missing_participation <- dplyr::anti_join(old_participation, new_participation, by = c("match_id", "player_id"))
        if (nrow(missing_participation)) {
          stop("International trusted positive participation coverage would decrease (", nrow(missing_participation),
               " rows); first missing match ID: ", missing_participation$match_id[[1]], ". Publication aborted.", call. = FALSE)
        }
      }
    },
    write_tables = function(conn, ignored) write_international_refresh(conn, tables)
  )
  invisible(tables)
}

main <- function() {
  if (!nzchar(Sys.getenv("NETBALL_STATS_DB_STATEMENT_TIMEOUT_MS", ""))) {
    Sys.setenv(NETBALL_STATS_DB_STATEMENT_TIMEOUT_MS = "300000")
  }
  require_international_refresh_packages()
  cache_dir <- trimws(Sys.getenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR", ""))
  prepare_international_cache(
    cache_dir,
    force = identical(tolower(Sys.getenv("NETBALL_STATS_REFRESH_FORCE", "false")), "true")
  )

  api_log("INFO", "=== Starting International Database Build Process ===")
  api_log("INFO", sprintf("Timestamp: %s", Sys.time()))
  api_log("INFO", sprintf("Database target: %s", database_target_description()))

  conn <- connect_international_database()
  on.exit(DBI::dbDisconnect(conn), add = TRUE)

  tables <- collect_international_refresh()
  tables <- publish_checked_international_refresh(conn, tables)

  api_log("INFO", sprintf("Published %d international matches", nrow(tables$international_matches)))
  api_log("INFO", sprintf("Published %d international players", nrow(tables$international_players)))
  api_log("INFO", sprintf("Published %d player-stat rows", nrow(tables$international_player_match_stats)))
  api_log("INFO", sprintf("Published %d participation rows", nrow(tables$international_player_match_participation)))
  api_log("INFO", sprintf("Published %d team-stat rows", nrow(tables$international_team_match_stats)))
  complete_international_cache(cache_dir)
  api_log("INFO", "=== International Database Build Complete ===")
  invisible(tables)
}

if (sys.nframe() == 0L) {
  main()
}
