# International Netball Helpers
#
# This file contains functions for retrieving and processing international
# netball data (Australian Diamonds and other international teams) from the
# international_* database tables.

international_player_coverage_note <- "Stats and appearance counts include verified matches only; missing appearances and archive coverage can make totals incomplete."
international_match_coverage_note <- "Results cover available completed fixtures; international archive coverage may be incomplete."
international_team_coverage_note <- "Team totals use verified team match stats; international archive coverage may be incomplete."
international_team_points_coverage_note <- "Points use recorded final match scores; international archive coverage may be incomplete."
international_team_season_coverage_note <- "Season totals include only matches with verified stats for both teams; international archive coverage may be incomplete."
international_team_shooting_coverage_note <- "Goal Shooting % pools recorded goals and attempts from verified team matches; invalid, missing or zero-attempt pairs are excluded. Rates are rounded to two decimals; rankings use unrounded counts. Total and average modes show the same pooled rate. Archive coverage may be incomplete."
international_team_shooting_season_note <- "Goal Shooting % pools recorded goals and attempts only where both teams have valid pairs. Rates are rounded to two decimals; total and average modes show the same pooled rate. Archive coverage may be incomplete."
international_pooled_team_stat <- "goalShootingPercentage"
international_additive_team_stats <- setdiff(union(DEFAULT_TEAM_STATS, c("defensiveRebounds", "offensiveRebounds", "deflectionPossessionGain", "turnovers")), "timeInPossession")

# Check if international tables exist in the database
has_international_matches <- function(conn) {
  cache_table_exists_once(conn, "international_matches", "netballstats.int_matches_available")
}

has_international_teams <- function(conn) {
  cache_table_exists_once(conn, "international_teams", "netballstats.int_teams_available")
}

has_international_players <- function(conn) {
  cache_table_exists_once(conn, "international_players", "netballstats.int_players_available")
}

has_international_player_match_stats <- function(conn) {
  cache_table_exists_once(conn, "international_player_match_stats", "netballstats.int_pms_available")
}

has_international_team_match_stats <- function(conn) {
  cache_table_exists_once(conn, "international_team_match_stats", "netballstats.int_tms_available")
}

has_international_player_match_participation <- function(conn) {
  cache_table_exists_once(conn, "international_player_match_participation", "netballstats.int_pmpart_available")
}

has_international_scoreflow_summary <- function(conn) {
  cache_table_exists_once(conn, "international_match_scoreflow_summary", "netballstats.int_scoreflow_available")
}

international_has_trusted_player_data <- function(conn) {
  has_international_matches(conn) && has_international_player_match_participation(conn) &&
    all(c("match_id", "season", "match_status", "home_squad_id", "away_squad_id", "player_stats_source") %in%
          DBI::dbListFields(conn, "international_matches")) &&
    all(c("player_id", "match_id", "squad_id", "season", "minutes_played", "quarters_played") %in%
          DBI::dbListFields(conn, "international_player_match_participation"))
}

international_player_stats_source <- function(conn, alias = "stats") {
  if (!has_international_player_match_stats(conn) || !international_has_trusted_player_data(conn)) {
    return(paste("(SELECT CAST(NULL AS INTEGER) AS player_id, CAST(NULL AS INTEGER) AS match_id,",
                 "CAST(NULL AS INTEGER) AS squad_id, CAST(NULL AS INTEGER) AS season, CAST(NULL AS TEXT) AS squad_name,",
                 "CAST(NULL AS TEXT) AS stat, CAST(NULL AS NUMERIC) AS match_value WHERE 1 = 0)", alias))
  }
  paste(
    "(SELECT s.* FROM international_player_match_stats s",
    "JOIN international_matches match_row ON match_row.match_id = s.match_id",
    "WHERE match_row.player_stats_source = 'playerStats' AND match_row.match_status = 'complete'",
    "AND LOWER(s.stat) NOT LIKE '%perc%' AND s.stat NOT IN ('timeInPossession', 'missedShotConversion')",
    "AND s.season = match_row.season AND s.squad_id IN (match_row.home_squad_id, match_row.away_squad_id)",
    "AND EXISTS (SELECT 1 FROM international_player_match_participation part",
    "WHERE part.player_id = s.player_id AND part.match_id = s.match_id AND part.squad_id = s.squad_id",
    "AND part.season = s.season AND (part.minutes_played > 0 OR part.quarters_played > 0)))", alias
  )
}

international_participation_source <- function(conn, alias = "part") {
  if (!international_has_trusted_player_data(conn)) {
    return(paste("(SELECT CAST(NULL AS INTEGER) AS player_id, CAST(NULL AS INTEGER) AS match_id,",
                 "CAST(NULL AS INTEGER) AS squad_id, CAST(NULL AS INTEGER) AS season WHERE 1 = 0)", alias))
  }
  paste(
    "(SELECT part.* FROM international_player_match_participation part",
    "JOIN international_matches match_row ON match_row.match_id = part.match_id",
    "WHERE match_row.player_stats_source = 'playerStats' AND match_row.match_status = 'complete'",
    "AND part.season = match_row.season AND part.squad_id IN (match_row.home_squad_id, match_row.away_squad_id)",
    "AND (part.minutes_played > 0 OR part.quarters_played > 0))", alias
  )
}

international_team_stats_source <- function(conn, stat, alias = "stats") {
  if (!is.character(stat) || length(stat) != 1L || is.na(stat) || !stat %in% c(international_additive_team_stats, international_pooled_team_stat)) {
    stop("Unsupported international team statistic.", call. = FALSE)
  }
  empty <- paste("(SELECT CAST(NULL AS INTEGER) AS squad_id, CAST(NULL AS INTEGER) AS match_id,",
                 "CAST(NULL AS INTEGER) AS season, CAST(NULL AS TEXT) AS squad_name, CAST(NULL AS TEXT) AS stat,",
                 "CAST(NULL AS NUMERIC) AS match_value, CAST(NULL AS NUMERIC) AS goals, CAST(NULL AS NUMERIC) AS attempts WHERE 1 = 0)", alias)
  if (!has_international_matches(conn)) return(empty)
  match_fields <- DBI::dbListFields(conn, "international_matches")
  required <- c("match_id", "season", "match_status", "home_squad_id", "away_squad_id")
  if (!all(required %in% match_fields)) return(empty)
  if (identical(stat, "points")) {
    if (!all(c("home_squad_name", "away_squad_name", "home_score", "away_score") %in% match_fields)) return(empty)
    return(paste(
      "(SELECT home_squad_id AS squad_id, match_id, season, home_squad_name AS squad_name, 'points' AS stat, home_score AS match_value",
      "FROM international_matches WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
      "UNION ALL SELECT away_squad_id, match_id, season, away_squad_name, 'points', away_score",
      "FROM international_matches WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL)", alias
    ))
  }
  if (!has_international_team_match_stats(conn) || !"stats_source" %in% match_fields ||
      !all(c("squad_id", "match_id", "season", "squad_name", "stat", "match_value") %in%
           DBI::dbListFields(conn, "international_team_match_stats"))) return(empty)
  if (identical(stat, international_pooled_team_stat)) {
    return(paste(
      "(SELECT g.squad_id, g.match_id, g.season, g.squad_name, 'goalShootingPercentage' AS stat,",
      "g.match_value AS goals, a.match_value AS attempts",
      "FROM international_team_match_stats g JOIN international_team_match_stats a",
      "ON a.match_id = g.match_id AND a.squad_id = g.squad_id AND a.season = g.season AND a.stat = 'goalAttempts'",
      "JOIN international_matches m ON m.match_id = g.match_id",
      "WHERE g.stat = 'goals' AND m.stats_source = 'teamStats' AND m.match_status = 'complete'",
      "AND g.season = m.season AND g.squad_id IN (m.home_squad_id, m.away_squad_id)",
      "AND g.match_value >= 0 AND a.match_value > 0 AND g.match_value <= a.match_value",
      "AND g.match_value = ROUND(g.match_value, 0) AND a.match_value = ROUND(a.match_value, 0)",
      "AND LOWER(CAST(g.match_value AS TEXT)) NOT IN ('nan', 'inf', '-inf', 'infinity', '-infinity')",
      "AND LOWER(CAST(a.match_value AS TEXT)) NOT IN ('nan', 'inf', '-inf', 'infinity', '-infinity'))", alias
    ))
  }
  paste(
    "(SELECT s.squad_id, s.match_id, s.season, s.squad_name, s.stat, s.match_value",
    "FROM international_team_match_stats s JOIN international_matches m ON m.match_id = s.match_id",
    "WHERE m.stats_source = 'teamStats' AND m.match_status = 'complete' AND s.season = m.season",
    "AND s.squad_id IN (m.home_squad_id, m.away_squad_id) AND s.match_value IS NOT NULL)", alias
  )
}

international_team_available_stats <- function(conn) {
  source <- international_team_stats_source(conn, "goals")
  stats <- as.character(query_rows(conn, paste("SELECT DISTINCT stat FROM", source, "WHERE stat <> 'points'"))$stat)
  scores <- query_rows(conn, paste("SELECT 1 AS recorded FROM", international_team_stats_source(conn, "points"), "LIMIT 1"))
  shooting <- query_rows(conn, paste("SELECT 1 AS recorded FROM", international_team_stats_source(conn, international_pooled_team_stat), "LIMIT 1"))
  sort(unique(c(intersect(stats, international_additive_team_stats), if (nrow(scores)) "points", if (nrow(shooting)) international_pooled_team_stat)))
}

international_team_note <- function(stat) {
  if (identical(stat, international_pooled_team_stat)) international_team_shooting_coverage_note else if (identical(stat, "points")) international_team_points_coverage_note else international_team_coverage_note
}

international_team_aggregation <- function(stat) {
  if (identical(stat, international_pooled_team_stat)) {
    raw <- "100.0 * SUM(stats.goals) / NULLIF(SUM(stats.attempts), 0)"
    rate <- paste0("ROUND(", raw, ", 2)")
    return(list(total = rate, average = rate, raw = raw, evidence = ", SUM(stats.goals) AS goals, SUM(stats.attempts) AS attempts"))
  }
  list(total = "SUM(stats.match_value)",
       average = "SUM(stats.match_value) * 1.0 / NULLIF(COUNT(DISTINCT stats.match_id), 0)", raw = NULL, evidence = "")
}

# Fetch international player profile data
fetch_international_player_profile <- function(conn, player_id) {
  player <- query_rows(
    conn,
    paste(
      "SELECT player_id, firstname, surname, short_display_name, player_name, canonical_name, search_name",
      "FROM international_players",
      "WHERE player_id = ?player_id",
      "LIMIT 1"
    ),
    list(player_id = player_id)
  )
  
  if (!nrow(player)) {
    return(NULL)
  }
  
  player
}

# Fetch international player stats for profile (SQL-aggregated when match stats exist).
fetch_international_player_stats <- function(conn, player_id) {
  if (!has_international_player_match_stats(conn)) {
    career_stats <- data.frame(stat = character(), total = numeric(), average = numeric(), games = integer())
    season_stats <- data.frame(season = integer(), stat = character(), total = numeric(), average = numeric(), games = integer())
  } else {
    stats_source <- international_player_stats_source(conn)

    career_stats <- query_rows(
      conn,
      paste(
        "SELECT stats.stat,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric), 2) AS total,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric) * 1.0 / NULLIF(COUNT(DISTINCT stats.match_id), 0), 2) AS average,",
        " CAST(COUNT(DISTINCT stats.match_id) AS integer) AS games",
        "FROM", stats_source,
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
        " ROUND(CAST(SUM(stats.match_value) AS numeric), 2) AS total,",
        " ROUND(CAST(SUM(stats.match_value) AS numeric) * 1.0 / NULLIF(COUNT(DISTINCT stats.match_id), 0), 2) AS average,",
        " CAST(COUNT(DISTINCT stats.match_id) AS integer) AS games",
        "FROM", stats_source,
        "WHERE stats.player_id = ?player_id AND stats.match_value IS NOT NULL",
        "GROUP BY stats.season, stats.stat",
        "ORDER BY stats.season DESC, stats.stat"
      ),
      list(player_id = player_id)
    )
  }

  games_played <- if (has_international_player_match_participation(conn)) {
    as.integer(query_rows(
      conn,
      paste("SELECT COUNT(DISTINCT match_id) AS games_played FROM", international_participation_source(conn), "WHERE player_id = ?player_id"),
      list(player_id = player_id)
    )$games_played[[1]] %||% 0L)
  } else 0L

  season_teams <- if (has_international_player_match_participation(conn) && has_international_matches(conn)) {
    squad_name <- "CASE WHEN part.squad_id = profile_match.home_squad_id THEN profile_match.home_squad_name ELSE profile_match.away_squad_name END"
    query_rows(conn, paste(
      "SELECT part.season, part.squad_id,", squad_name, "AS squad_name, COUNT(DISTINCT part.match_id) AS games",
      "FROM", international_participation_source(conn),
      "JOIN international_matches profile_match ON profile_match.match_id = part.match_id",
      "WHERE part.player_id = ?player_id GROUP BY part.season, part.squad_id,", squad_name,
      "ORDER BY part.season DESC, squad_name"
    ), list(player_id = player_id))
  } else data.frame(season = integer(), squad_id = integer(), squad_name = character(), games = integer())

  list(
    mode = "aggregated",
    career_stats = career_stats,
    season_stats = season_stats,
    season_teams = season_teams,
    games_played = games_played
  )
}

# Fetch international player identity data
fetch_international_player_identity <- function(conn, player_id) {
  query_rows(
    conn,
    paste(
      "SELECT * FROM international_player_reference",
      "WHERE player_id = ?player_id",
      "LIMIT 1"
    ),
    list(player_id = player_id)
  )
}

# Fetch international player season stats
fetch_international_player_season_stats <- function(conn, player_id, season = NULL) {
  season_filter <- if (!is.null(season)) {
    "AND stats.season = ?season"
  } else {
    ""
  }
  
  params <- list(player_id = player_id)
  if (!is.null(season)) {
    params$season <- as.integer(season)
  }
  
  query_rows(
    conn,
    paste(
      "SELECT stats.season, stats.squad_name, stats.stat,",
      "  SUM(stats.match_value) AS total_value,",
      "  AVG(stats.match_value) AS average_value,",
      "  COUNT(stats.match_id) AS match_count",
      "FROM", international_player_stats_source(conn),
      "WHERE stats.player_id = ?player_id",
      season_filter,
      "GROUP BY stats.season, stats.squad_name, stats.stat",
      "ORDER BY stats.season DESC, stats.stat"
    ),
    params
  )
}

# Fetch international player match records (best performances)
fetch_international_player_match_records <- function(conn, player_id, stat = "points", limit = 10L) {
  query_rows(
    conn,
    paste(
      "SELECT stats.match_id, stats.season, stats.squad_name,",
      "  m.home_squad_name, m.away_squad_name, m.local_start_time,",
      "  stats.match_value AS value",
      "FROM", international_player_stats_source(conn),
      "JOIN international_matches m ON m.match_id = stats.match_id",
      "WHERE stats.player_id = ?player_id",
      "  AND stats.stat = ?stat",
      "  AND stats.match_value IS NOT NULL",
      "ORDER BY stats.match_value DESC, stats.match_id",
      "LIMIT ?limit"
    ),
    list(
      player_id = player_id,
      stat = stat,
      limit = as.integer(limit)
    )
  )
}

# Fetch international team data
fetch_international_team_by_id <- function(conn, squad_id) {
  query_rows(
    conn,
    paste(
      "SELECT squad_id, squad_name, squad_nickname, squad_code",
      "FROM international_teams",
      "WHERE squad_id = ?squad_id",
      "LIMIT 1"
    ),
    list(squad_id = squad_id)
  )
}

# Append a string IN filter to an existing parameterised query fragment.
# Works like append_integer_in_filter but for character values.
append_string_in_filter <- function(query, params, column_name, values, prefix) {
  if (is.null(values) || !length(values)) {
    return(list(query = query, params = params))
  }
  placeholders <- character(length(values))
  for (index in seq_along(values)) {
    key <- sprintf("%s_%s", prefix, index)
    placeholders[[index]] <- paste0("?", key)
    params[[key]] <- as.character(values[[index]])
  }
  list(
    query = paste0(query, " AND ", column_name, " IN (", paste(placeholders, collapse = ", "), ")"),
    params = params
  )
}

# Fetch international player leaders
fetch_international_player_leaders <- function(conn, seasons = NULL, team_id = NULL, stat = "points", search = "", limit = 12L, stat_mode = "total", ranking = "highest", competition_names = NULL) {
  if (!has_international_player_match_stats(conn)) {
    return(data.frame())
  }

  sort_col <- if (identical(stat_mode, "average")) "average_value" else "total_value"
  sort_dir <- ranking_order_sql(ranking)

  need_match_join <- !is.null(competition_names) && length(competition_names) > 0

  base_query <- paste(
    "SELECT p.player_id, p.player_name, stats.squad_id,",
    "  COALESCE(t.squad_name, stats.squad_name) AS squad_name,",
    "  SUM(stats.match_value) AS total_value,",
    "  COUNT(stats.match_id) AS match_count,",
    "  AVG(stats.match_value) AS average_value",
    "FROM", international_player_stats_source(conn),
    "JOIN international_players p ON p.player_id = stats.player_id",
    "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(base_query, params, "m.competition_name", competition_names, "comp")
    base_query <- result$query
    params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(base_query, params, "stats.season", as.integer(seasons), "season")
    base_query <- result$query
    params <- result$params
  }

  if (!is.null(team_id)) {
    base_query <- paste0(base_query, " AND stats.squad_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }

  if (nzchar(search)) {
    base_query <- paste0(base_query, " AND p.player_name ILIKE ?search")
    params$search <- paste0("%", search, "%")
  }

  full_query <- paste(
    base_query,
    "GROUP BY p.player_id, p.player_name, stats.squad_id, COALESCE(t.squad_name, stats.squad_name)",
    sprintf("ORDER BY %s %s, match_count DESC, p.player_name ASC", sort_col, sort_dir),
    "LIMIT ?limit"
  )
  params$limit <- as.integer(limit)

  query_rows(conn, full_query, params)
}

# Fetch international team leaders from team match totals or final scores.
fetch_international_team_leaders <- function(conn, seasons = NULL, stat = "points", limit = 10L, stat_mode = "total", ranking = "highest", competition_names = NULL) {
  stats_source <- international_team_stats_source(conn, stat)
  aggregate <- international_team_aggregation(stat)

  sort_col <- if (!is.null(aggregate$raw)) aggregate$raw else if (identical(stat_mode, "average")) "average_value" else "total_value"
  sort_dir <- ranking_order_sql(ranking)
  rank_sql <- if (!is.null(aggregate$raw)) paste(", CAST(RANK() OVER (ORDER BY", aggregate$raw, sort_dir, ") AS INTEGER) AS rank") else ""

  need_match_join <- !is.null(competition_names) && length(competition_names) > 0

  base_query <- paste(
    "SELECT stats.squad_id,",
    "  COALESCE(t.squad_name, stats.squad_name) AS squad_name,",
    aggregate$total, "AS total_value,",
    "  COUNT(DISTINCT stats.match_id) AS match_count,",
    aggregate$average, "AS average_value", aggregate$evidence, rank_sql,
    "FROM", stats_source,
    "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(base_query, params, "m.competition_name", competition_names, "comp")
    base_query <- result$query
    params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(base_query, params, "stats.season", as.integer(seasons), "season")
    base_query <- result$query
    params <- result$params
  }

  full_query <- paste(
    base_query,
    "GROUP BY stats.squad_id, COALESCE(t.squad_name, stats.squad_name)",
    sprintf("ORDER BY %s %s, match_count DESC, squad_name ASC", sort_col, sort_dir),
    "LIMIT ?limit"
  )
  params$limit <- as.integer(limit)

  query_rows(conn, full_query, params)
}

# Fetch international match data
fetch_international_match_by_id <- function(conn, match_id) {
  query_rows(
    conn,
    paste(
      "SELECT match_id, season, round_number, game_number,",
      "  match_type, match_status, local_start_time, utc_start_time,",
      "  home_squad_id, home_squad_name, away_squad_id, away_squad_name,",
      "  home_score, away_score",
      "FROM international_matches",
      "WHERE match_id = ?match_id",
      "LIMIT 1"
    ),
    list(match_id = match_id)
  )
}

# Fetch international matches by season
fetch_international_matches_by_season <- function(conn, season, limit = 100L) {
  query_rows(
    conn,
    paste(
      "SELECT match_id, season, round_number, game_number,",
      "  local_start_time, utc_start_time,",
      "  home_squad_id, home_squad_name, away_squad_id, away_squad_name,",
      "  home_score, away_score, match_status",
      "FROM international_matches",
      "WHERE season = ?season",
      "ORDER BY round_number, game_number, local_start_time",
      "LIMIT ?limit"
    ),
    list(season = as.integer(season), limit = as.integer(limit))
  )
}

# Fetch most recent international matches across all seasons, ordered by date desc
fetch_recent_international_matches <- function(conn, limit = 20L) {
  query_rows(
    conn,
    paste(
      "SELECT match_id, season, round_number, game_number,",
      "  local_start_time, utc_start_time,",
      "  home_squad_id, home_squad_name, away_squad_id, away_squad_name,",
      "  home_score, away_score, match_status",
      "FROM international_matches",
      "WHERE match_status = 'complete'",
      "ORDER BY utc_start_time DESC",
      "LIMIT ?limit"
    ),
    list(limit = as.integer(limit))
  )
}

# Fetch international matches filtered by seasons (ordered newest first)
fetch_international_matches_filtered <- function(conn, seasons = NULL, limit = 20L) {
  base_query <- paste(
    "SELECT match_id, season, round_number, game_number,",
    "  local_start_time, utc_start_time, match_status,",
    "  home_squad_id, home_squad_name, away_squad_id, away_squad_name,",
    "  home_score, away_score",
    "FROM international_matches",
    "WHERE 1 = 1"
  )
  params <- list()

  if (!is.null(seasons) && length(seasons) > 0) {
    result <- append_integer_in_filter(base_query, params, "season", as.integer(seasons), "season")
    base_query <- result$query
    params <- result$params
  }

  full_query <- paste(base_query, "ORDER BY utc_start_time DESC LIMIT ?limit")
  params$limit <- as.integer(limit)
  query_rows(conn, full_query, params)
}

# Fetch international metadata: available seasons, stats, and summary counts
fetch_international_meta <- function(conn) {
  seasons <- tryCatch(
    as.integer(query_rows(conn,
      "SELECT DISTINCT season FROM international_matches ORDER BY season DESC", list())$season),
    error = function(e) integer(0)
  )

  # Non-performance metadata fields stored as stats — exclude from dropdowns
  non_perf_stats <- c("currentPositionCode", "startingPositionCode",
                      "jumperNumber", "quartersPlayed")

  player_stats <- tryCatch({
    if (has_international_player_match_stats(conn)) {
      all_stats <- as.character(query_rows(conn,
        paste("SELECT DISTINCT stat FROM", international_player_stats_source(conn), "ORDER BY stat"), list())$stat)
      setdiff(all_stats, non_perf_stats)
    } else {
      character(0)
    }
  }, error = function(e) character(0))

  team_stats <- international_team_available_stats(conn)

  match_count <- tryCatch(
    as.integer(query_rows(conn,
      "SELECT COUNT(*) AS n FROM international_matches", list())$n[1]),
    error = function(e) NA_integer_
  )

  player_count <- tryCatch({
    if (has_international_players(conn)) {
      as.integer(query_rows(conn,
        "SELECT COUNT(*) AS n FROM international_players", list())$n[1])
    } else {
      NA_integer_
    }
  }, error = function(e) NA_integer_)

  team_count <- tryCatch({
    if (has_international_teams(conn)) {
      as.integer(query_rows(conn,
        "SELECT COUNT(*) AS n FROM international_teams", list())$n[1])
    } else {
      as.integer(query_rows(conn,
        "SELECT COUNT(DISTINCT home_squad_id) AS n FROM international_matches", list())$n[1])
    }
  }, error = function(e) NA_integer_)

  competitions <- tryCatch({
    rows <- query_rows(conn,
      "SELECT DISTINCT competition_name, season FROM international_matches WHERE competition_name IS NOT NULL ORDER BY competition_name, season DESC",
      list())
    if (nrow(rows)) {
      comp_seasons <- split(as.integer(rows$season), rows$competition_name)
      lapply(names(comp_seasons), function(name) {
        list(
          competition_name = jsonlite::unbox(name),
          seasons = sort(unique(comp_seasons[[name]]), decreasing = TRUE)
        )
      })
    } else {
      list()
    }
  }, error = function(e) list())

  list(
    seasons      = seasons,
    competitions = competitions,
    player_stats = player_stats,
    team_stats   = team_stats,
    match_count  = jsonlite::unbox(match_count),
    player_count = jsonlite::unbox(player_count),
    team_count   = jsonlite::unbox(team_count)
  )
}

# Build international player profile payload
build_international_player_profile_payload <- function(player_row, stats_data, identity_row = NULL) {
  if (is.list(stats_data) && identical(stats_data$mode, "aggregated")) {
    career_stats <- stats_data$career_stats
    season_stats <- stats_data$season_stats
    available_stats <- if (nrow(career_stats)) sort(as.character(career_stats$stat)) else character()
    games_played <- stats_data$games_played %||% 0L
  } else {
    stats_rows <- if (is.list(stats_data) && identical(stats_data$mode, "raw")) {
      stats_data$stats_rows
    } else {
      stats_data
    }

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

    career_stats <- if (nrow(stats_rows)) {
      stats_rows %>%
        dplyr::group_by(stat) %>%
        dplyr::summarise(
          total = sum(value_number, na.rm = TRUE),
          average = round(mean(value_number, na.rm = TRUE), 2),
          games = length(unique(match_id)),
          .groups = "drop"
        ) %>%
        dplyr::mutate(total = round(total, 2)) %>%
        dplyr::arrange(stat)
    } else {
      data.frame(stat = character(), total = numeric(), average = numeric(), games = integer())
    }

    season_stats <- if (nrow(stats_rows)) {
      stats_rows %>%
        dplyr::group_by(season, stat) %>%
        dplyr::summarise(
          total = sum(value_number, na.rm = TRUE),
          average = round(mean(value_number, na.rm = TRUE), 2),
          games = length(unique(match_id)),
          .groups = "drop"
        ) %>%
        dplyr::mutate(total = round(total, 2)) %>%
        dplyr::arrange(dplyr::desc(season), stat)
    } else {
      data.frame(season = integer(), stat = character(), total = numeric(), average = numeric(), games = integer())
    }
  }
  
  result <- list(
    player = list(
      player_id = player_row$player_id[[1]],
      firstname = player_row$firstname[[1]],
      surname = player_row$surname[[1]],
      short_display_name = player_row$short_display_name[[1]],
      player_name = player_row$player_name[[1]],
      canonical_name = player_row$canonical_name[[1]]
    ),
    identity = if (!is.null(identity_row) && nrow(identity_row)) as.list(identity_row[1, ]) else list(),
    stats = list(
      available = available_stats,
      career = career_stats,
      seasons = split(season_stats, season_stats$season),
      season_teams = stats_data$season_teams %||% data.frame(season = integer(), squad_id = integer(), squad_name = character(), games = integer()),
      games_played = games_played
    ),
    coverage_note = jsonlite::unbox(international_player_coverage_note)
  )
  
  result
}

# Season totals across the international archive (one row per season).
fetch_international_season_totals_series <- function(conn, seasons = NULL, stat = "points", competition_names = NULL) {
  stats_source <- international_team_stats_source(conn, stat)
  coverage_source <- international_team_stats_source(conn, stat, "coverage")
  aggregate <- international_team_aggregation(stat)

  need_match_join <- !is.null(competition_names) && length(competition_names) > 0

  base_query <- paste(
    "SELECT stats.season, ?stat AS stat,",
    aggregate$total, "AS total_value,",
    "  COUNT(DISTINCT stats.match_id) AS matches_played,",
    aggregate$average, "AS average_value", aggregate$evidence,
    "FROM", stats_source,
    "JOIN (SELECT coverage.match_id FROM", coverage_source,
    "WHERE coverage.stat = ?stat GROUP BY coverage.match_id HAVING COUNT(DISTINCT coverage.squad_id) = 2) complete_pair",
    "ON complete_pair.match_id = stats.match_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(base_query, params, "m.competition_name", competition_names, "comp")
    base_query <- result$query
    params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(base_query, params, "stats.season", as.integer(seasons), "season")
    base_query <- result$query
    params <- result$params
  }

  query_rows(
    conn,
    paste(base_query, "GROUP BY stats.season ORDER BY stats.season ASC"),
    params
  )
}

# Per-player season rows for trend charts; limited to top entities by aggregate stat.
fetch_international_player_season_series <- function(conn, seasons = NULL, stat = "points", stat_mode = "total", ranking = "highest", limit = 10L, competition_names = NULL) {
  if (!has_international_player_match_stats(conn)) {
    return(data.frame())
  }

  need_match_join <- !is.null(competition_names) && length(competition_names) > 0

  base_query <- paste(
    "SELECT p.player_id, p.player_name,",
    "  MAX(COALESCE(t.squad_name, stats.squad_name)) AS squad_name,",
    "  stats.season, ?stat AS stat,",
    "  SUM(stats.match_value) AS total_value,",
    "  COUNT(stats.match_id) AS matches_played,",
    "  AVG(stats.match_value) AS average_value",
    "FROM", international_player_stats_source(conn),
    "JOIN international_players p ON p.player_id = stats.player_id",
    "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(base_query, params, "m.competition_name", competition_names, "comp")
    base_query <- result$query
    params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(base_query, params, "stats.season", as.integer(seasons), "season")
    base_query <- result$query
    params <- result$params
  }

  rows <- query_rows(
    conn,
    paste(
      base_query,
      "GROUP BY p.player_id, p.player_name, stats.season",
      "ORDER BY stats.season ASC, p.player_name ASC"
    ),
    params
  )

  ranked_ids <- top_player_ids_from_series_rows(rows, metric = stat_mode, ranking = ranking, limit = limit)
  if (length(ranked_ids)) {
    rows <- rows[rows$player_id %in% ranked_ids, , drop = FALSE]
  } else {
    rows <- rows[0, , drop = FALSE]
  }

  sort_player_series_rows(rows, metric = stat_mode, ranking = ranking)
}

# Per-team season rows for trend charts.
fetch_international_team_season_series <- function(conn, seasons = NULL, stat = "points", stat_mode = "total", ranking = "highest", limit = 10L, competition_names = NULL) {
  stats_source <- international_team_stats_source(conn, stat)
  aggregate <- international_team_aggregation(stat)

  need_match_join <- !is.null(competition_names) && length(competition_names) > 0
  ranked_order_column <- if (!is.null(aggregate$raw)) aggregate$raw else if (identical(stat_mode, "average")) "average_value" else "grand_total"
  sort_dir <- ranking_order_sql(ranking)

  ranked_query <- paste(
    "SELECT stats.squad_id,",
    "  COALESCE(t.squad_name, stats.squad_name) AS squad_name,",
    aggregate$total, "AS grand_total,",
    "  COUNT(DISTINCT stats.match_id) AS matches_played,",
    aggregate$average, "AS average_value",
    "FROM", stats_source,
    "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(ranked_query, params, "m.competition_name", competition_names, "comp")
    ranked_query <- result$query
    params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(ranked_query, params, "stats.season", as.integer(seasons), "season")
    ranked_query <- result$query
    params <- result$params
  }

  ranked_filters <- paste(
    ranked_query,
    "GROUP BY stats.squad_id, COALESCE(t.squad_name, stats.squad_name)",
    sprintf("ORDER BY %s %s, squad_name ASC LIMIT ?limit", ranked_order_column, sort_dir)
  )
  params$limit <- as.integer(limit)
  ranked_ids <- query_rows(conn, ranked_filters, params)$squad_id
  if (!length(ranked_ids)) {
    return(data.frame())
  }

  series_query <- paste(
    "SELECT stats.squad_id,",
    "  COALESCE(t.squad_name, stats.squad_name) AS squad_name,",
    "  stats.season, ?stat AS stat,",
    aggregate$total, "AS total_value,",
    "  COUNT(DISTINCT stats.match_id) AS matches_played,",
    aggregate$average, "AS average_value", aggregate$evidence,
    "FROM", stats_source,
    "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
    if (need_match_join) "JOIN international_matches m ON m.match_id = stats.match_id" else "",
    "WHERE stats.stat = ?stat"
  )
  series_params <- list(stat = stat)

  if (need_match_join) {
    result <- append_string_in_filter(series_query, series_params, "m.competition_name", competition_names, "comp")
    series_query <- result$query
    series_params <- result$params
  }

  if (!is.null(seasons) && length(seasons)) {
    result <- append_integer_in_filter(series_query, series_params, "stats.season", as.integer(seasons), "season")
    series_query <- result$query
    series_params <- result$params
  }

  result <- append_integer_in_filter(series_query, series_params, "stats.squad_id", as.integer(ranked_ids), "squad")
  series_query <- result$query
  series_params <- result$params

  query_rows(
    conn,
    paste(
      series_query,
      "GROUP BY stats.squad_id, COALESCE(t.squad_name, stats.squad_name), stats.season",
      "ORDER BY stats.season ASC, squad_name ASC"
    ),
    series_params
  )
}

international_query_entities <- function(conn) {
  players <- query_rows(
    conn,
    "SELECT player_id, player_name, canonical_name FROM international_players ORDER BY player_name"
  )
  teams <- query_rows(
    conn,
    paste(
      "SELECT squad_id, squad_name FROM international_teams",
      if (has_international_player_match_stats(conn)) paste(
        "UNION SELECT DISTINCT squad_id, squad_name FROM", international_player_stats_source(conn),
        "WHERE squad_id IS NOT NULL AND squad_name IS NOT NULL"
      ) else "",
      "ORDER BY squad_name"
    )
  )
  list(players = players, teams = teams)
}

international_query_text <- function(question) {
  if (is.null(question) || !length(question)) return("")
  if (!is.character(question) || length(question) != 1L || is.na(question)) {
    stop("question must be a single string.", call. = FALSE)
  }
  text <- trimws(question[[1]])
  if (nchar(text) > 500L) {
    stop("question must be 500 characters or fewer.", call. = FALSE)
  }
  text
}

international_query_team_aliases <- function(team_name) {
  words <- strsplit(tolower(gsub("[^a-z0-9]+", " ", team_name)), "\\s+")[[1]]
  words <- words[nzchar(words)]
  aliases <- c(team_name, if (length(words)) tail(words, 1L), "")
  if (grepl("australian diamonds", team_name, ignore.case = TRUE)) {
    aliases <- c(aliases, "Diamonds")
  }
  unique(aliases[nzchar(aliases)])
}

international_query_match_entity <- function(question, rows, type = c("player", "team"), search_text = NULL) {
  type <- match.arg(type)
  haystack <- tolower(search_text %||% question)
  name_column <- if (identical(type, "player")) "player_name" else "squad_name"
  matches <- list()

  for (index in seq_len(nrow(rows))) {
    name <- as.character(rows[[name_column]][[index]])
    aliases <- if (identical(type, "team")) international_query_team_aliases(name) else c(name, rows$canonical_name[[index]])
    aliases <- unique(aliases[!is.na(aliases) & nzchar(aliases)])
    for (alias in aliases) {
      normalised <- normalize_player_search_name(alias)
      if (nzchar(normalised) && grepl(normalised, normalize_player_search_name(haystack), fixed = TRUE)) {
        matches[[length(matches) + 1L]] <- list(
          row = rows[index, , drop = FALSE],
          alias_length = nchar(normalised),
          name = name
        )
      }
    }
  }

  if (!length(matches)) return(NULL)
  matches[[which.max(vapply(matches, `[[`, numeric(1), "alias_length"))]]
}

international_query_available_stats <- function(conn, subject_type = "player") {
  if (identical(subject_type, "team")) return(setdiff(international_team_available_stats(conn), international_pooled_team_stat))
  if (!has_international_player_match_stats(conn)) return(character())
  as.character(query_rows(
    conn,
    paste("SELECT DISTINCT stat FROM", international_player_stats_source(conn), "WHERE match_value IS NOT NULL ORDER BY stat")
  )$stat)
}

international_query_stat <- function(question, available_stats) {
  text <- tolower(question)
  if (!length(available_stats) || grepl("\\b(percent|percentage|rate|conversion|accuracy)\\b|%", text, perl = TRUE)) return(NULL)

  aliases <- list()
  for (stat in unique(c(available_stats, DEFAULT_PLAYER_STATS, international_additive_team_stats))) {
    words <- trimws(gsub("([a-z0-9])([A-Z])", "\\1 \\2", stat, perl = TRUE))
    aliases[[length(aliases) + 1L]] <- list(stat = stat, alias = tolower(stat))
    aliases[[length(aliases) + 1L]] <- list(stat = stat, alias = tolower(words))
  }

  aliases <- c(aliases, list(
    list(stat = "gain", alias = "gains"),
    list(stat = "goalAssists", alias = "goal assists"),
    list(stat = "goalAssists", alias = "assists"),
    list(stat = "intercepts", alias = "interceptions"),
    list(stat = "generalPlayTurnovers", alias = "turnovers"),
    list(stat = "generalPlayTurnovers", alias = "general play turnovers")
  ))
  aliases <- aliases[order(vapply(aliases, function(x) nchar(x$alias), integer(1)), decreasing = TRUE)]
  matched <- Filter(function(x) grepl(paste0("\\b", gsub(" ", "\\\\s+", x$alias), "\\b"), text, perl = TRUE), aliases)
  if (!length(matched)) return(NULL)
  available <- Filter(function(x) identical(x$alias, matched[[1]]$alias) && x$stat %in% available_stats, matched)
  if (!length(available)) return(NULL)
  available[[1]]$stat
}

international_query_seasons <- function(question) {
  matches <- gregexpr("\\b20[0-9]{2}\\b", question, perl = TRUE)
  values <- if (matches[[1]][[1]] > 0L) regmatches(question, matches)[[1]] else character()
  values <- unique(as.integer(values))
  values[values >= 2008L & values <= 2100L]
}

international_query_threshold <- function(question) {
  text <- tolower(question)
  patterns <- c(
    "(?:over|more than)\\s+([0-9]+)",
    "at least\\s+([0-9]+)",
    "([0-9]+)\\s*(?:\\+|or more)",
    "(?:under|fewer than|less than)\\s+([0-9]+)",
    "at most\\s+([0-9]+)"
  )
  operators <- c(">", ">=", ">=", "<", "<=")
  for (index in seq_along(patterns)) {
    match <- regmatches(text, regexec(patterns[[index]], text, perl = TRUE))[[1]]
    if (length(match) > 1L) {
      return(list(operator = operators[[index]], value = as.numeric(match[[2]])))
    }
  }
  NULL
}

international_query_leaders <- function(conn, stat, seasons, ranking, team_id = NULL, threshold = NULL, subject_type = "player") {
  if (identical(stat, international_pooled_team_stat)) stop("Pooled percentage questions are not supported.", call. = FALSE)
  params <- list(stat = stat)
  if (identical(subject_type, "team")) {
    query <- paste(
      "SELECT stats.squad_id, MAX(COALESCE(t.squad_name, stats.squad_name)) AS team_name,",
      "SUM(stats.match_value) AS total_value, COUNT(DISTINCT stats.match_id) AS matches_played,",
      "SUM(stats.match_value) * 1.0 / NULLIF(COUNT(DISTINCT stats.match_id), 0) AS average_value",
      "FROM", international_team_stats_source(conn, stat),
      "LEFT JOIN international_teams t ON t.squad_id = stats.squad_id",
      "WHERE stats.stat = ?stat"
    )
  } else {
    query <- paste(
      "SELECT p.player_id, p.player_name,",
      "SUM(stats.match_value) AS total_value, COUNT(DISTINCT stats.match_id) AS matches_played,",
      "SUM(stats.match_value) * 1.0 / NULLIF(COUNT(DISTINCT stats.match_id), 0) AS average_value",
      "FROM", international_player_stats_source(conn),
      "JOIN international_players p ON p.player_id = stats.player_id",
      "WHERE stats.stat = ?stat"
    )
  }

  if (!is.null(team_id) && !identical(subject_type, "team")) {
    query <- paste0(query, " AND stats.squad_id = ?team_id")
    params$team_id <- as.integer(team_id)
  }
  if (length(seasons)) {
    applied <- append_integer_in_filter(query, params, "stats.season", seasons, "season")
    query <- applied$query
    params <- applied$params
  }

  query <- paste0(query, if (identical(subject_type, "team")) " GROUP BY stats.squad_id" else " GROUP BY p.player_id, p.player_name")
  if (!is.null(threshold)) {
    query <- paste0(query, " HAVING SUM(stats.match_value) ", threshold$operator, " ?threshold")
    params$threshold <- threshold$value
  }

  direction <- ranking_order_sql(ranking)
  order_name <- if (identical(subject_type, "team")) "team_name" else "p.player_name"
  query <- paste0(query, sprintf(" ORDER BY total_value %s, matches_played DESC, %s ASC LIMIT 20", direction, order_name))
  query_rows(conn, query, params)
}

international_query_player_record <- function(conn, player_id, stat, seasons, ranking) {
  params <- list(player_id = as.integer(player_id), stat = stat)
  query <- paste(
    "SELECT p.player_id, p.player_name, stats.season, stats.match_id,",
    "m.home_squad_name, m.away_squad_name, m.local_start_time,",
    "SUM(stats.match_value) AS total_value",
    "FROM", international_player_stats_source(conn),
    "JOIN international_players p ON p.player_id = stats.player_id",
    "JOIN international_matches m ON m.match_id = stats.match_id",
    "WHERE stats.player_id = ?player_id AND stats.stat = ?stat"
  )
  if (length(seasons)) {
    applied <- append_integer_in_filter(query, params, "stats.season", seasons, "season")
    query <- applied$query
    params <- applied$params
  }
  query <- paste0(
    query,
    " GROUP BY p.player_id, p.player_name, stats.season, stats.match_id,",
    " m.home_squad_name, m.away_squad_name, m.local_start_time",
    sprintf(" ORDER BY total_value %s, m.local_start_time DESC LIMIT 10", ranking_order_sql(ranking))
  )
  query_rows(conn, query, params)
}

international_query_team_wins <- function(conn, opponent_id, seasons, ranking) {
  params <- list(opponent_id = as.integer(opponent_id))
  query <- paste(
    "SELECT team_id, team_name, SUM(won) AS total_value, COUNT(*) AS matches_played",
    "FROM (",
    "  SELECT home_squad_id AS team_id, home_squad_name AS team_name, away_squad_id AS opponent_id, season,",
    "    CASE WHEN home_score > away_score THEN 1 ELSE 0 END AS won",
    "  FROM international_matches",
    "  WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
    "  UNION ALL",
    "  SELECT away_squad_id, away_squad_name, home_squad_id, season,",
    "    CASE WHEN away_score > home_score THEN 1 ELSE 0 END",
    "  FROM international_matches",
    "  WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
    ") match_rows WHERE opponent_id = ?opponent_id"
  )
  if (length(seasons)) {
    applied <- append_integer_in_filter(query, params, "season", seasons, "season")
    query <- applied$query
    params <- applied$params
  }
  query <- paste0(
    query,
    " GROUP BY team_id, team_name",
    sprintf(" ORDER BY total_value %s, matches_played DESC, team_name ASC LIMIT 20", ranking_order_sql(ranking))
  )
  query_rows(conn, query, params)
}

international_query_stat_label <- function(stat) {
  if (is.null(stat) || !length(stat)) return("Wins")
  if (identical(stat, "wins")) return("Wins")
  query_stat_label(stat %||% "wins")
}

parse_international_query_contract <- function(question, entities, available_stats, team_stats = available_stats) {
  question <- international_query_text(question)
  if (!nzchar(question)) {
    return(list(status = "unsupported", reason = "question is required.", contract = NULL))
  }
  if (query_contract_is_percentage_question(question)) {
    return(list(status = "unsupported", reason = "Percentage questions are not supported here.", contract = NULL))
  }

  text <- tolower(question)
  seasons <- international_query_seasons(question)
  ranking <- if (grepl("\\b(lowest|fewest|least)\\b", text)) "lowest" else "highest"
  threshold <- international_query_threshold(question)
  player_match <- international_query_match_entity(question, entities$players, "player")
  team_match <- international_query_match_entity(question, entities$teams, "team")
  player_record <- !is.null(player_match) && grepl("\\b(highest|lowest|record|most|fewest|game|match)\\b", text)
  team_leaders <- !player_record && grepl("\\b(which|what)\\s+teams?\\b", text)
  stat <- international_query_stat(question, if (team_leaders) team_stats else available_stats)

  contract <- if (grepl("\\b(wins|win|won|victories|victory)\\b", text) && grepl("\\bagainst\\b", text)) {
    opponent_text <- sub("^.*\\bagainst\\s+", "", text)
    opponent <- international_query_match_entity(question, entities$teams, "team", opponent_text)
    if (is.null(opponent)) return(list(status = "unsupported", reason = "I could not identify the opponent in that question.", contract = NULL))
    query_contract(
      domain = "international", shape = "team_wins", stat = "wins",
      ranking = ranking, opponent_id = opponent$row$squad_id[[1]],
      opponent_name = opponent$name, seasons = seasons, subject_type = "teams"
    )
  } else if (player_record && !is.null(stat)) {
    query_contract(
      domain = "international", shape = "player_record", subject_type = "player",
      subject_id = player_match$row$player_id[[1]], subjects = player_match$name,
      stat = stat, ranking = ranking, seasons = seasons
    )
  } else if (!is.null(stat) && team_leaders) {
    query_contract(
      domain = "international", shape = "team_leaders", subject_type = "teams",
      stat = stat, ranking = ranking, seasons = seasons,
      comparison = threshold$operator %||% NULL, threshold = threshold$value %||% NULL
    )
  } else if (!is.null(stat) && (grepl("\\b(which|who|show|list)\\s+", text) || !is.null(threshold))) {
    query_contract(
      domain = "international", shape = "player_leaders", subject_type = "players",
      subjects = if (!is.null(player_match)) player_match$name else character(),
      team_id = if (!is.null(team_match)) team_match$row$squad_id[[1]] else NULL,
      stat = stat, ranking = ranking, seasons = seasons,
      comparison = threshold$operator %||% NULL, threshold = threshold$value %||% NULL
    )
  } else {
    NULL
  }

  if (is.null(contract)) {
    return(list(
      status = "unsupported",
      reason = "That international question is not supported yet. Try asking who has the most of a stat, a player's highest match, or team wins against an opponent.",
      contract = NULL
    ))
  }
  if (inherits(contract, "query_contract_error")) {
    return(list(status = "unsupported", reason = contract$reason, contract = NULL))
  }
  list(status = "supported", contract = contract)
}

international_query_answer <- function(question, intent_type, rows, stat = NULL) {
  if (!nrow(rows)) return("No matching international archive data was found.")
  first <- rows[1, , drop = FALSE]
  label <- international_query_stat_label(stat)
  if (identical(intent_type, "player_record")) {
    return(sprintf("%s recorded %s %s in that match.", first$player_name, format(first$total_value, trim = TRUE), label))
  }
  subject <- if (identical(intent_type, "team_leaders") || identical(intent_type, "team_wins")) first$team_name else first$player_name
  sprintf("%s leads with %s %s across %s matches.", subject, format(first$total_value, trim = TRUE), label, first$matches_played)
}

answer_international_query <- function(conn, question) {
  question <- international_query_text(question)
  if (!nzchar(question)) {
    stop("question is required.", call. = FALSE)
  }
  if (!has_international_matches(conn)) {
    return(list(status = jsonlite::unbox("unsupported"), answer = jsonlite::unbox("International archive data is unavailable."), rows = list()))
  }

  team_question <- grepl("\\b(which|what)\\s+teams?\\b", tolower(question), perl = TRUE)
  parsed <- parse_international_query_contract(
    question,
    international_query_entities(conn),
    international_query_available_stats(conn),
    if (team_question) international_query_available_stats(conn, "team") else character()
  )
  if (!identical(parsed$status, "supported") || inherits(parsed$contract, "query_contract_error")) {
    return(list(
      status = jsonlite::unbox("unsupported"),
      answer = jsonlite::unbox(parsed$reason %||% "That international question is not supported yet."),
      rows = list()
    ))
  }

  contract <- parsed$contract
  intent_type <- contract$shape
  stat <- contract$stat
  coverage_note <- if (identical(intent_type, "team_wins")) international_match_coverage_note else if (identical(intent_type, "team_leaders")) international_team_note(stat) else international_player_coverage_note
  threshold <- if (is.null(contract$threshold)) NULL else list(
    operator = contract$comparison,
    value = contract$threshold
  )
  rows <- switch(
    contract$shape,
    team_wins = international_query_team_wins(conn, contract$opponent_id, contract$seasons, contract$ranking),
    player_record = international_query_player_record(conn, contract$subject_id, contract$stat, contract$seasons, contract$ranking),
    team_leaders = international_query_leaders(conn, contract$stat, contract$seasons, contract$ranking, threshold = threshold, subject_type = "team"),
    player_leaders = international_query_leaders(conn, contract$stat, contract$seasons, contract$ranking, team_id = contract$team_id, threshold = threshold, subject_type = "player")
  )

  if (!nrow(rows)) {
    return(list(
      status = jsonlite::unbox("supported"),
      intent_type = jsonlite::unbox(intent_type),
      stat = jsonlite::unbox(stat),
      stat_label = jsonlite::unbox(international_query_stat_label(stat)),
      answer = jsonlite::unbox("No matching international archive data was found."),
      coverage_note = jsonlite::unbox(coverage_note),
      rows = list()
    ))
  }

  list(
    status = jsonlite::unbox("supported"),
    intent_type = jsonlite::unbox(intent_type),
    stat = jsonlite::unbox(stat),
    stat_label = jsonlite::unbox(international_query_stat_label(stat)),
    answer = jsonlite::unbox(international_query_answer(question, intent_type, rows, stat)),
    coverage_note = jsonlite::unbox(coverage_note),
    rows = rows_to_records(rows)
  )
}
