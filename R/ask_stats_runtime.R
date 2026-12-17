source(file.path(dirname(tail(Filter(Negate(is.null), lapply(sys.frames(), function(frame) frame$ofile)), 1L)[[1L]]), "ask_stats_continuation.R"), local = TRUE)
source(file.path(dirname(tail(Filter(Negate(is.null), lapply(sys.frames(), function(frame) frame$ofile)), 1L)[[1L]]), "ask_stats_catalog_cache.R"), local = TRUE)
source(file.path(dirname(tail(Filter(Negate(is.null), lapply(sys.frames(), function(frame) frame$ofile)), 1L)[[1L]]), "international_scope.R"), local = TRUE)

ask_stats_clarification_text <- function(missing) {
  first <- as.character(missing[[1]] %||% "query_shape")
  switch(
    first,
    question = "What archive question would you like answered?",
    entity = "Which player or team do you mean?",
    measure = "Which stat should I use?",
    scope = "Do you mean a match, season, or career total?",
    comparator = "Should that mean more than, at least, or exactly that value?",
    opponent = "Which opposing team do you mean?",
    season_not_in_archive = "That season is not present in this archive. Which available season should I use?",
    comparison_entity = "Which two players or teams should I compare?",
    comparison_entity_or_period = "Which second entity or season period should I compare?",
    query_shape = "What kind of answer do you want: a record, count, comparison, or trend?",
    "Which part of the question should I clarify?"
  )
}

ask_stats_entity_catalog <- function(rows, kind) {
  rows <- rows[rows$kind == kind & !is.na(rows$entity_id) & !is.na(rows$entity_name), , drop = FALSE]
  if (!nrow(rows)) {
    return(data.frame(id = integer(), name = character(), aliases = I(list()), stringsAsFactors = FALSE))
  }
  ids <- unique(rows$entity_id)
  entities <- lapply(ids, function(id) {
    matched <- rows[rows$entity_id == id, , drop = FALSE]
    names <- sort(unique(as.character(matched$entity_name)))
    name <- names[[1]]
    aliases <- unique(c(names, as.character(matched$alias[!is.na(matched$alias)])))
    list(id = as.integer(id), name = name, aliases = aliases[nzchar(aliases)])
  })
  data.frame(
    id = vapply(entities, `[[`, integer(1), "id"),
    name = vapply(entities, `[[`, character(1), "name"),
    aliases = I(lapply(entities, `[[`, "aliases")),
    stringsAsFactors = FALSE
  )
}

ask_stats_domestic_status_available <- "EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'matches'::regclass AND attname = 'match_status' AND NOT attisdropped)"

load_ask_stats_catalog <- function(conn, domain, context = NULL) {
  if (identical(domain, "domestic")) {
    query <- paste(
      "SELECT DISTINCT 'player' AS kind, player_id::text AS entity_id, canonical_name AS entity_name, player_name AS alias, NULL::integer AS season, NULL::text AS stat, NULL::text AS competition FROM players",
      "UNION SELECT DISTINCT 'player', player_id::text, canonical_name, short_display_name, NULL::integer, NULL::text, NULL::text FROM players",
      "UNION SELECT DISTINCT 'player', p.player_id::text, p.canonical_name, a.alias_name, NULL::integer, NULL::text, NULL::text FROM players p JOIN player_aliases a ON a.player_id = p.player_id",
      "UNION SELECT DISTINCT 'team', squad_id::text, squad_name, squad_code, NULL::integer, NULL::text, NULL::text FROM teams",
      "UNION SELECT DISTINCT 'team', squad_id::text, squad_name, squad_nickname, NULL::integer, NULL::text, NULL::text FROM teams",
      paste("UNION SELECT DISTINCT 'season', NULL::text, NULL::text, NULL::text, season, NULL::text, NULL::text FROM matches m WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND (to_jsonb(m)->>'match_status' = 'complete' OR NOT", ask_stats_domestic_status_available, ")"),
      "UNION SELECT DISTINCT 'player_stat', NULL::text, NULL::text, NULL::text, NULL::integer, stat, NULL::text FROM player_match_stats WHERE match_value IS NOT NULL",
      "UNION SELECT DISTINCT 'team_stat', NULL::text, NULL::text, NULL::text, NULL::integer, stat, NULL::text FROM team_match_stats WHERE match_value IS NOT NULL"
    )
  } else {
    # shortcut: international team stats are absent from this catalog; add them when all fixtures and deployments have the table.
    query <- paste(
      paste("SELECT DISTINCT 'player' AS kind, player_id::text AS entity_id, canonical_name AS entity_name, player_name AS alias, NULL::integer AS season, NULL::text AS stat, NULL::text AS competition FROM", international_public_players_sql("p")),
      paste("UNION SELECT DISTINCT 'player', player_id::text, canonical_name, short_display_name, NULL::integer, NULL::text, NULL::text FROM", international_public_players_sql("p")),
      paste("UNION SELECT DISTINCT 'team', squad_id::text, squad_name, squad_code, NULL::integer, NULL::text, NULL::text FROM", international_public_teams_sql("t")),
      paste("UNION SELECT DISTINCT 'team', squad_id::text, squad_name, squad_nickname, NULL::integer, NULL::text, NULL::text FROM", international_public_teams_sql("t")),
      paste("UNION SELECT DISTINCT 'team', sides.nation_id::text, policy.display_name, aliases.alias, NULL::integer, NULL::text, NULL::text",
            "FROM", international_public_matches_sql("m"),
            "CROSS JOIN LATERAL (VALUES (m.scope_home_id, m.home_squad_id, m.home_squad_name),",
            "(m.scope_away_id, m.away_squad_id, m.away_squad_name)) sides(nation_id, raw_id, raw_name)",
            "JOIN public_senior_womens_national_sides policy ON policy.application_source = m.application_source AND policy.squad_id = sides.raw_id AND policy.squad_name = sides.raw_name",
            "CROSS JOIN LATERAL (VALUES (policy.squad_name), (policy.nation)) aliases(alias)"),
      paste("UNION SELECT DISTINCT 'season', NULL::text, NULL::text, NULL::text, season, NULL::text, NULL::text FROM", international_public_matches_sql("m"), "WHERE match_status = 'complete'"),
      paste("UNION SELECT DISTINCT 'player_stat', NULL::text, NULL::text, NULL::text, NULL::integer, stats.stat, NULL::text",
            "FROM international_player_match_stats stats JOIN", international_public_matches_sql("m"), "ON m.match_id = stats.match_id",
            "WHERE stats.match_value IS NOT NULL AND LOWER(stats.stat) NOT LIKE '%perc%' AND stats.stat NOT IN ('timeInPossession', 'missedShotConversion')",
            ask_stats_international_player_filter),
      paste("UNION SELECT DISTINCT 'competition', NULL::text, competition_name, NULL::text, season, NULL::text, competition_name FROM", international_public_matches_sql("m"), "WHERE competition_name IS NOT NULL AND match_status = 'complete'")
    )
  }
  loaded <- ask_stats_catalog_rows(conn, domain, query, context)
  if (!is.null(loaded$catalog)) return(loaded$catalog)
  rows <- loaded$rows
  competition_rows <- rows[rows$kind == "competition" & !is.na(rows$competition) & !is.na(rows$season), , drop = FALSE]
  competition_seasons <- lapply(split(as.integer(competition_rows$season), competition_rows$competition), function(seasons) sort(unique(seasons)))
  catalog <- list(
    players = ask_stats_entity_catalog(rows, "player"),
    teams = ask_stats_entity_catalog(rows, "team"),
    stats = sort(unique(as.character(rows$stat[rows$kind %in% c("player_stat", "team_stat") & !is.na(rows$stat)]))),
    player_stats = sort(unique(as.character(rows$stat[rows$kind == "player_stat" & !is.na(rows$stat)]))),
    team_stats = sort(unique(as.character(rows$stat[rows$kind == "team_stat" & !is.na(rows$stat)]))),
    seasons = sort(unique(as.integer(rows$season[rows$kind == "season" & !is.na(rows$season)]))),
    competitions = sort(unique(as.character(rows$competition[rows$kind == "competition" & !is.na(rows$competition)]))),
    competition_seasons = competition_seasons
  )
  ask_stats_cache_catalog(domain, loaded$version, catalog)
}

ask_stats_add_season_filter <- function(query, params, seasons, column) {
  if (!length(seasons)) return(list(query = query, params = params))
  append_integer_in_filter(query, params, column, as.integer(seasons), "ask_season")
}

# Keep the status check in the evidence statement, including when there are no rows.
ask_stats_domestic_query_rows <- function(conn, query, params, order, keep_empty = FALSE, context = NULL) {
  rows <- ask_stats_evidence_rows(conn, paste("SELECT evidence.*,", ask_stats_domestic_status_available, "AS status_available",
    "FROM (SELECT 1) marker LEFT JOIN (", query, ") evidence ON TRUE",
    "ORDER BY evidence.total_value", order, "NULLS LAST, evidence.season DESC, evidence.local_start_time DESC"), params, context)
  available <- if ("status_available" %in% names(rows)) isTRUE(rows$status_available[[1]]) else NULL
  rows$status_available <- NULL
  if (!keep_empty) rows <- rows[!is.na(rows$match_id), , drop = FALSE]
  attr(rows, "status_available") <- available
  rows
}

# Canonical display labels are pinned alongside national IDs in the scope policy.
ask_stats_nation_label <- function(id) {
  paste0("(SELECT display_name FROM public_senior_womens_national_sides WHERE canonical_id = ", id, " LIMIT 1)")
}

ask_stats_match_score_rows <- function(conn, domain, plan, context = NULL) {
  if (identical(domain, "domestic")) {
    query <- paste(
      "WITH match_rows AS (",
      "SELECT home_squad_id AS entity_id, home_squad_name AS entity_name, away_squad_id AS opponent_id, away_squad_name AS opponent_name, season, round_number, match_id, local_start_time, home_score AS total_value FROM matches m WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      "UNION ALL",
      "SELECT away_squad_id, away_squad_name, home_squad_id, home_squad_name, season, round_number, match_id, local_start_time, away_score FROM matches m WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      ") SELECT match_rows.*, COUNT(*) OVER() AS result_count FROM match_rows WHERE 1=1"
    )
  } else {
    query <- paste(
      "WITH match_rows AS (",
      "SELECT scope_home_id AS entity_id,", ask_stats_nation_label("m.scope_home_id"), "AS entity_name, scope_away_id AS opponent_id,", ask_stats_nation_label("m.scope_away_id"), "AS opponent_name, season, round_number, match_id, local_start_time, utc_start_time, competition_name, home_score AS total_value FROM", international_public_matches_sql("m"), "WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
      "UNION ALL",
      "SELECT scope_away_id,", ask_stats_nation_label("m.scope_away_id"), ", scope_home_id,", ask_stats_nation_label("m.scope_home_id"), ", season, round_number, match_id, local_start_time, utc_start_time, competition_name, away_score FROM", international_public_matches_sql("m"), "WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
      ") SELECT match_rows.*, COUNT(*) OVER() AS result_count FROM match_rows WHERE 1=1"
    )
  }
  params <- list()
  if (!is.null(plan$entity$id)) {
    query <- paste0(query, " AND entity_id = ?entity_id")
    params$entity_id <- as.integer(plan$entity$id)
  }
  if (!is.null(plan$opponent$id)) {
    query <- paste0(query, " AND opponent_id = ?opponent_id")
    params$opponent_id <- as.integer(plan$opponent$id)
  }
  if (!is.null(plan$competition) && identical(domain, "international")) {
    query <- paste0(query, " AND competition_name = ?competition")
    params$competition <- plan$competition
  }
  filtered <- ask_stats_add_season_filter(query, params, plan$seasons, "season")
  query <- paste(filtered$query, sprintf("ORDER BY total_value %s, season DESC, local_start_time DESC LIMIT 20", ranking_order_sql(plan$ranking)))
  if (identical(domain, "domestic")) {
    ask_stats_domestic_query_rows(conn, query, filtered$params, ranking_order_sql(plan$ranking), context = context)
  } else ask_stats_evidence_rows(conn, query, filtered$params, context)
}

ask_stats_international_player_filter <- paste(
  "AND m.match_status = 'complete' AND m.season = stats.season",
  "AND to_jsonb(m)->>'player_stats_source' = 'playerStats'",
  "AND (stats.squad_id = m.home_squad_id OR stats.squad_id = m.away_squad_id)",
  "AND EXISTS (SELECT 1 FROM international_player_match_participation part",
  "WHERE part.player_id = stats.player_id AND part.match_id = stats.match_id",
  "AND part.season = stats.season AND part.squad_id = stats.squad_id",
  "AND (part.minutes_played > 0 OR part.quarters_played > 0))"
)

ask_stats_player_match_record_rows <- function(conn, domain, plan, context = NULL) {
  table <- if (identical(domain, "domestic")) "player_match_stats" else "international_player_match_stats"
  player_table <- if (identical(domain, "domestic")) "players" else international_public_players_sql("ip")
  match_table <- if (identical(domain, "domestic")) "matches m" else international_public_matches_sql("m")
  player_name <- "canonical_name"
  competition_column <- if (identical(domain, "international")) "MAX(m.competition_name) AS competition_name, MAX(m.utc_start_time) AS utc_start_time," else ""
  team_name <- if (identical(domain, "international")) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = stats.squad_id THEN m.scope_home_id ELSE m.scope_away_id END"), ")") else "MAX(stats.squad_name)"
  opponent_name <- if (identical(domain, "international")) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = stats.squad_id THEN m.scope_away_id ELSE m.scope_home_id END"), ")") else "MAX(CASE WHEN m.home_squad_id = stats.squad_id THEN m.away_squad_name WHEN m.away_squad_id = stats.squad_id THEN m.home_squad_name END)"
  params <- list(stat = plan$measure)
  query <- paste(
    "SELECT stats.player_id AS entity_id, MAX(p.entity_name) AS entity_name,", team_name, "AS team_name,",
    opponent_name, "AS opponent_name,",
    "stats.season, MAX(m.round_number) AS round_number, stats.match_id, MAX(m.local_start_time) AS local_start_time,", competition_column,
    "SUM(stats.match_value) AS total_value, COUNT(*) OVER() AS result_count",
    "FROM ", table, " stats JOIN (SELECT player_id, MIN(", player_name, ") AS entity_name FROM ", player_table, " GROUP BY player_id) p ON p.player_id = stats.player_id",
    "JOIN ", match_table, " ON m.match_id = stats.match_id",
    "WHERE stats.stat = ?stat AND stats.match_value IS NOT NULL"
  )
  if (identical(domain, "domestic")) {
    query <- paste(query, "AND m.season = stats.season AND m.home_score IS NOT NULL AND m.away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      "AND (stats.squad_id = m.home_squad_id OR stats.squad_id = m.away_squad_id)",
      "AND EXISTS (SELECT 1 FROM player_match_participation part WHERE part.player_id = stats.player_id AND part.match_id = stats.match_id AND part.season = stats.season AND part.squad_id = stats.squad_id)")
  } else if (identical(domain, "international")) query <- paste(query, ask_stats_international_player_filter)
  if (!is.null(plan$entity$id) && identical(plan$entity$type, "player")) {
    query <- paste0(query, " AND stats.player_id = ?player_id")
    params$player_id <- as.integer(plan$entity$id)
  }
  if (!is.null(plan$team_filter$id)) {
    query <- paste0(query, if (identical(domain, "international")) " AND ((stats.squad_id = m.home_squad_id AND m.scope_home_id = ?team_id) OR (stats.squad_id = m.away_squad_id AND m.scope_away_id = ?team_id))" else " AND stats.squad_id = ?team_id")
    params$team_id <- as.integer(plan$team_filter$id)
  }
  if (!is.null(plan$opponent$id)) {
    query <- paste0(query, if (identical(domain, "international")) " AND ((stats.squad_id = m.home_squad_id AND m.scope_away_id = ?opponent_id) OR (stats.squad_id = m.away_squad_id AND m.scope_home_id = ?opponent_id))" else " AND ((stats.squad_id = m.home_squad_id AND m.away_squad_id = ?opponent_id) OR (stats.squad_id = m.away_squad_id AND m.home_squad_id = ?opponent_id))")
    params$opponent_id <- as.integer(plan$opponent$id)
  }
  if (!is.null(plan$competition) && identical(domain, "international")) {
    query <- paste0(query, " AND m.competition_name = ?competition")
    params$competition <- plan$competition
  }
  filtered <- ask_stats_add_season_filter(query, params, plan$seasons, "stats.season")
  query <- paste(filtered$query, "GROUP BY stats.player_id, stats.season, stats.match_id",
    sprintf("ORDER BY total_value %s, season DESC, local_start_time DESC LIMIT 20", ranking_order_sql(plan$ranking)))
  if (identical(domain, "domestic")) {
    ask_stats_domestic_query_rows(conn, query, filtered$params, ranking_order_sql(plan$ranking), context = context)
  } else ask_stats_evidence_rows(conn, query, filtered$params, context)
}

ask_stats_threshold_match_rows <- function(conn, domain, plan, context = NULL) {
  if (is.null(plan$entity$id) || !identical(plan$entity$type, "player")) return(NULL)
  table <- if (identical(domain, "domestic")) "player_match_stats" else "international_player_match_stats"
  player_table <- if (identical(domain, "domestic")) "players" else international_public_players_sql("ip")
  match_table <- if (identical(domain, "domestic")) "matches m" else international_public_matches_sql("m")
  player_name <- "canonical_name"
  if (!plan$comparator %in% c(">", ">=", "<", "<=", "=")) {
    stop("Unsupported threshold comparator.", call. = FALSE)
  }
  params <- list(stat = plan$measure, player_id = as.integer(plan$entity$id), threshold = as.numeric(plan$threshold))
  competition_column <- if (identical(domain, "international")) "MAX(m.competition_name) AS competition_name, MAX(m.utc_start_time) AS utc_start_time," else ""
  team_name <- if (identical(domain, "international")) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = stats.squad_id THEN m.scope_home_id ELSE m.scope_away_id END"), ")") else "MAX(stats.squad_name)"
  opponent_name <- if (identical(domain, "international")) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = stats.squad_id THEN m.scope_away_id ELSE m.scope_home_id END"), ")") else "MAX(CASE WHEN m.home_squad_id = stats.squad_id THEN m.away_squad_name WHEN m.away_squad_id = stats.squad_id THEN m.home_squad_name END)"
  query <- paste(
    "WITH per_match AS (",
    "SELECT stats.player_id AS entity_id, MAX(p.entity_name) AS entity_name,", team_name, "AS team_name,",
    opponent_name, "AS opponent_name,",
    "stats.season, MAX(m.round_number) AS round_number, stats.match_id, MAX(m.local_start_time) AS local_start_time,", competition_column, "SUM(stats.match_value) AS total_value",
    "FROM ", table, " stats JOIN (SELECT player_id, MIN(", player_name, ") AS entity_name FROM ", player_table, " GROUP BY player_id) p ON p.player_id = stats.player_id",
    "JOIN ", match_table, " ON m.match_id = stats.match_id",
    "WHERE stats.player_id = ?player_id AND stats.stat = ?stat AND stats.match_value IS NOT NULL"
  )
  if (identical(domain, "domestic")) {
    query <- paste(query, "AND m.season = stats.season AND m.home_score IS NOT NULL AND m.away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      "AND (stats.squad_id = m.home_squad_id OR stats.squad_id = m.away_squad_id)",
      "AND EXISTS (SELECT 1 FROM player_match_participation part WHERE part.player_id = stats.player_id AND part.match_id = stats.match_id AND part.season = stats.season AND part.squad_id = stats.squad_id)")
  } else if (identical(domain, "international")) query <- paste(query, ask_stats_international_player_filter)
  if (!is.null(plan$team_filter$id)) {
    query <- paste0(query, if (identical(domain, "international")) " AND ((stats.squad_id = m.home_squad_id AND m.scope_home_id = ?team_id) OR (stats.squad_id = m.away_squad_id AND m.scope_away_id = ?team_id))" else " AND stats.squad_id = ?team_id")
    params$team_id <- as.integer(plan$team_filter$id)
  }
  if (!is.null(plan$opponent$id)) {
    query <- paste0(query, if (identical(domain, "international")) " AND ((stats.squad_id = m.home_squad_id AND m.scope_away_id = ?opponent_id) OR (stats.squad_id = m.away_squad_id AND m.scope_home_id = ?opponent_id))" else " AND ((stats.squad_id = m.home_squad_id AND m.away_squad_id = ?opponent_id) OR (stats.squad_id = m.away_squad_id AND m.home_squad_id = ?opponent_id))")
    params$opponent_id <- as.integer(plan$opponent$id)
  }
  if (!is.null(plan$competition) && identical(domain, "international")) {
    query <- paste0(query, " AND m.competition_name = ?competition")
    params$competition <- plan$competition
  }
  filtered <- ask_stats_add_season_filter(query, params, plan$seasons, "stats.season")
  order <- if (plan$comparator %in% c("<", "<=")) "ASC" else "DESC"
  query <- paste(filtered$query, "GROUP BY stats.player_id, stats.season, stats.match_id",
    paste0("), counted AS (SELECT COUNT(*) AS recorded_match_count, COUNT(*) FILTER (WHERE total_value ", plan$comparator, " ?threshold) AS match_count FROM per_match),"),
    sprintf("evidence AS (SELECT * FROM per_match WHERE total_value %s ?threshold ORDER BY total_value %s, season DESC, local_start_time DESC LIMIT 20)", plan$comparator, order),
    "SELECT counted.match_count, counted.recorded_match_count, evidence.* FROM counted LEFT JOIN evidence ON TRUE",
    sprintf("ORDER BY evidence.total_value %s NULLS LAST, evidence.season DESC", order))
  if (identical(domain, "domestic")) {
    ask_stats_domestic_query_rows(conn, query, filtered$params, order, keep_empty = TRUE, context = context)
  } else ask_stats_evidence_rows(conn, query, filtered$params, context)
}

ask_stats_team_count_plan <- function(domain, plan, catalog) {
  if (!domain %in% c("domestic", "international") ||
      !plan$shape %in% c("team_wins", "threshold_count") ||
      !identical(plan$entity$type, "team")) return(FALSE)
  allowed <- c("shape", "entity", "entities", "group_type", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent")
  if (length(setdiff(names(plan), allowed)) || !is.null(plan$entities) || !is.null(plan$group_type) ||
      length(plan$conditions) || !is.null(plan$team_filter)) return(FALSE)
  valid_team <- function(team) is.list(team) && identical(team$type, "team") &&
    is.numeric(team$id) && length(team$id) == 1L && is.finite(team$id) && team$id > 0 &&
    team$id <= .Machine$integer.max && team$id == floor(team$id) &&
    is.character(team$name) && length(team$name) == 1L && !is.na(team$name) && nzchar(team$name)
  if (!valid_team(plan$entity) || (!is.null(plan$opponent) && !valid_team(plan$opponent)) ||
      (!is.null(plan$opponent) && plan$entity$id == plan$opponent$id)) return(FALSE)
  if (!is.null(plan$competition) && (!identical(domain, "international") || !is.character(plan$competition) ||
      length(plan$competition) != 1L || is.na(plan$competition) || !nzchar(plan$competition))) return(FALSE)
  seasons <- plan$seasons
  if (length(seasons) && (!is.numeric(seasons) || length(seasons) > 20L || any(!is.finite(seasons)) ||
      any(seasons < 1 | seasons > .Machine$integer.max | seasons != floor(seasons)) || anyDuplicated(seasons))) return(FALSE)
  if (!is.null(plan$season_window)) {
    window <- plan$season_window
    available <- if (!is.null(plan$competition)) catalog$competition_seasons[[plan$competition]] else catalog$seasons
    if (!is.list(window) || !identical(window$kind, "latest_available") || !is.numeric(window$count) ||
        length(window$count) != 1L || !is.finite(window$count) || window$count < 1 || window$count > 20 ||
        window$count != floor(window$count) || !is.numeric(available) || !length(available) ||
        any(!is.finite(available)) || any(available < 1 | available > .Machine$integer.max | available != floor(available)) ||
        !setequal(seasons, tail(sort(unique(available)), window$count))) return(FALSE)
  }
  if (identical(plan$shape, "team_wins")) {
    return(identical(plan$measure, "wins") && !is.null(plan$opponent) && is.null(plan$comparator) &&
      is.null(plan$threshold) && is.null(plan$grain))
  }
  identical(plan$grain, "match") && length(plan$measure) == 1L && plan$measure %in% c("team_match_score", "winning_margin") &&
    is.character(plan$comparator) && length(plan$comparator) == 1L && !is.na(plan$comparator) &&
    plan$comparator %in% c(">", ">=", "<", "<=", "=") && is.numeric(plan$threshold) &&
    length(plan$threshold) == 1L && is.finite(plan$threshold) && plan$threshold >= 0 && plan$threshold <= 1000000
}

ask_stats_team_count_rows <- function(conn, domain, plan, context = NULL) {
  international <- identical(domain, "international")
  table <- if (international) "international_matches" else "matches"
  match_relation <- if (international) international_public_matches_sql("m") else "matches m"
  extra <- if (international) ", utc_start_time, competition_name" else ""
  home_id <- if (international) "scope_home_id" else "home_squad_id"
  away_id <- if (international) "scope_away_id" else "away_squad_id"
  home_name <- if (international) ask_stats_nation_label("m.scope_home_id") else "home_squad_name"
  away_name <- if (international) ask_stats_nation_label("m.scope_away_id") else "away_squad_name"
  query <- paste("WITH per_match AS (SELECT",
    "CASE WHEN", home_id, "= ?team_id THEN", home_id, "ELSE", away_id, "END AS entity_id,",
    "CASE WHEN", home_id, "= ?team_id THEN", home_name, "ELSE", away_name, "END AS entity_name,",
    "CASE WHEN", home_id, "= ?team_id THEN", away_id, "ELSE", home_id, "END AS opponent_id,",
    "CASE WHEN", home_id, "= ?team_id THEN", away_name, "ELSE", home_name, "END AS opponent_name,",
    "CASE WHEN", home_id, "= ?team_id THEN home_score ELSE away_score END AS team_score,",
    "CASE WHEN", home_id, "= ?team_id THEN away_score ELSE home_score END AS opponent_score,",
    "season, round_number, match_id, local_start_time", extra, "FROM", match_relation,
    "WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND (", home_id, "= ?team_id OR", away_id, "= ?team_id)",
    "AND to_jsonb(m)->>'match_status' = 'complete'")
  params <- list(team_id = as.integer(plan$entity$id))
  if (!is.null(plan$opponent)) {
    query <- paste(query, "AND ((", home_id, "= ?team_id AND", away_id, "= ?opponent_id) OR (", away_id, "= ?team_id AND", home_id, "= ?opponent_id))")
    params$opponent_id <- as.integer(plan$opponent$id)
  }
  if (!is.null(plan$competition)) {
    query <- paste(query, "AND competition_name = ?competition")
    params$competition <- plan$competition
  }
  filtered <- ask_stats_add_season_filter(query, params, plan$seasons, "season")
  margin <- identical(plan$measure, "winning_margin")
  value <- if (margin) "ABS(team_score - opponent_score)" else "team_score"
  eligible <- if (margin) "WHERE team_score <> opponent_score" else ""
  predicate <- if (identical(plan$shape, "team_wins")) "team_score > opponent_score" else paste("total_value", plan$comparator, "?threshold")
  if (!identical(plan$shape, "team_wins")) filtered$params$threshold <- as.numeric(plan$threshold)
  result <- ask_stats_evidence_rows(conn, paste(filtered$query, "), measured AS (SELECT per_match.*,", value, "AS total_value FROM per_match", eligible, "),",
    "counted AS (SELECT COUNT(*) AS recorded_match_count, COUNT(*) FILTER (WHERE", predicate, ") AS match_count FROM measured),",
    "evidence AS (SELECT * FROM measured WHERE", predicate, "ORDER BY season DESC, local_start_time DESC NULLS LAST, match_id DESC LIMIT 20)",
    "SELECT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid =", paste0("'", table, "'::regclass"),
    "AND attname = 'match_status' AND NOT attisdropped) AS status_available,",
    "counted.match_count, counted.recorded_match_count, evidence.* FROM counted LEFT JOIN evidence ON TRUE",
    "ORDER BY evidence.season DESC, evidence.local_start_time DESC NULLS LAST, evidence.match_id DESC"), filtered$params, context)
  status_available <- isTRUE(result$status_available[[1]])
  match_count <- as.integer(result$match_count[[1]])
  recorded <- as.integer(result$recorded_match_count[[1]])
  rows <- result[!is.na(result$match_id), , drop = FALSE]
  rows$status_available <- NULL
  rows$match_count <- NULL
  rows$recorded_match_count <- NULL
  list(rows = rows, match_count = match_count, recorded_match_count = recorded,
    status_available = status_available, seasons_used = NULL, statements_used = 2L)
}

ask_stats_seasonal_plan <- function(domain, plan) {
  # shortcut: the international renderer labels these rows as leaders and hides match context; enable when it supports evidence rows.
  if (!identical(domain, "domestic") || !plan$shape %in% c("comparison", "trend") || !identical(plan$grain, "season")) return(NULL)
  if (!is.null(plan$aggregation) && (!identical(plan$shape, "comparison") ||
      !is.character(plan$aggregation) || length(plan$aggregation) != 1L ||
      is.na(plan$aggregation) || !plan$aggregation %in% c("average", "total"))) return(NULL)
  entities <- if (identical(plan$shape, "comparison")) plan$entities else list(plan$entity)
  if (!is.list(entities) || !length(entities) || length(entities) > 2L ||
      (identical(plan$shape, "trend") && length(entities) != 1L) ||
      any(!vapply(entities, function(x) is.list(x) && length(x$id) == 1L &&
        is.numeric(x$id) && is.finite(x$id) && x$id > 0 && x$id <= .Machine$integer.max && x$id == floor(x$id) &&
        length(x$name) == 1L && is.character(x$name) && !is.na(x$name) && nzchar(x$name) &&
        length(x$type) == 1L && !is.na(x$type) && x$type %in% c("player", "team"), logical(1)))) return(NULL)
  types <- vapply(entities, `[[`, character(1), "type")
  ids <- vapply(entities, function(x) as.integer(x$id), integer(1))
  seasons <- plan$seasons
  if (length(unique(types)) != 1L || anyDuplicated(ids) || !length(seasons) || length(seasons) > 10L ||
      !is.numeric(seasons) || any(!is.finite(seasons)) || any(seasons < 1 | seasons > .Machine$integer.max | seasons != floor(seasons)) || anyDuplicated(seasons) ||
      (identical(plan$shape, "comparison") && length(entities) == 1L && length(seasons) < 2L) ||
      !is.null(plan$opponent) || !is.null(plan$team_filter) || !is.null(plan$threshold) ||
      !is.null(plan$comparator) || length(plan$conditions) || !is.null(plan$competition)) return(NULL)
  if (!plan$measure %in% c("team_match_score", "netPoints", "generalPlayTurnovers", "goalAssists", "intercepts", "feeds", "gain", "goals", "points", "deflections", "penalties")) return(NULL)
  if ((plan$measure %in% c("deflections", "penalties") && types[[1]] != "player") ||
      (identical(plan$measure, "team_match_score") && types[[1]] != "team") ||
      (plan$measure %in% c("goals", "points") && types[[1]] != "player")) return(NULL)
  attr(entities, "seasonal_aliases") <- attr(plan, "seasonal_aliases")
  entities
}

ask_stats_seasonal_rows <- function(conn, plan, entities, context = NULL) {
  team <- identical(entities[[1]]$type, "team")
  score <- identical(plan$measure, "team_match_score")
  params <- list()
  if (score) {
    query <- paste("WITH source_rows AS (",
      "SELECT home_squad_id AS entity_id, home_squad_name AS entity_name, away_squad_id AS opponent_id, away_squad_name AS opponent_name, season, round_number, match_id, local_start_time, home_score AS total_value FROM matches m WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      "UNION ALL SELECT away_squad_id, away_squad_name, home_squad_id, home_squad_name, season, round_number, match_id, local_start_time, away_score FROM matches m WHERE home_score IS NOT NULL AND away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      ") SELECT * FROM source_rows WHERE 1=1")
  } else {
    table <- if (team) "team_match_stats" else "player_match_stats"
    id <- if (team) "s.squad_id" else "s.player_id"
    player_join <- if (team) "" else "JOIN (SELECT player_id, MIN(canonical_name) AS entity_name FROM players GROUP BY player_id) p ON p.player_id = s.player_id"
    name <- if (team) "MAX(s.squad_name)" else "MAX(p.entity_name)"
    query <- paste("SELECT", id, "AS entity_id,", name, "AS entity_name, MAX(s.squad_name) AS team_name,",
      "MAX(CASE WHEN m.home_squad_id = s.squad_id THEN m.away_squad_name WHEN m.away_squad_id = s.squad_id THEN m.home_squad_name END) AS opponent_name,",
      "s.season, MAX(m.round_number) AS round_number, s.match_id, MAX(m.local_start_time) AS local_start_time,",
      "SUM(s.match_value) AS total_value FROM", table, "s", player_join, "JOIN matches m ON m.match_id = s.match_id AND m.season = s.season",
      "WHERE s.stat = ?stat AND s.match_value IS NOT NULL AND m.home_score IS NOT NULL AND m.away_score IS NOT NULL AND to_jsonb(m)->>'match_status' = 'complete'",
      "AND (s.squad_id = m.home_squad_id OR s.squad_id = m.away_squad_id)",
      if (!team) "AND EXISTS (SELECT 1 FROM player_match_participation part WHERE part.player_id = s.player_id AND part.match_id = s.match_id AND part.season = s.season AND part.squad_id = s.squad_id)" else "")
    params$stat <- plan$measure
  }
  id_column <- if (score) "entity_id" else if (team) "s.squad_id" else "s.player_id"
  season_column <- if (score) "season" else "s.season"
  filtered <- append_integer_in_filter(query, params, id_column, vapply(entities, function(x) as.integer(x$id), integer(1)), "ask_entity")
  filtered <- ask_stats_add_season_filter(filtered$query, filtered$params, plan$seasons, season_column)
  if (!score) filtered$query <- paste(filtered$query, "GROUP BY", id_column, ", s.season, s.match_id")
  base <- paste("WITH per_match AS (", filtered$query, ")")
  result <- ask_stats_evidence_rows(conn, paste(base,
    "SELECT", ask_stats_domestic_status_available, "AS status_available, COALESCE((SELECT json_agg(t) FROM (SELECT entity_id, season, SUM(total_value) AS total_value, COUNT(*) AS matches_played FROM per_match GROUP BY entity_id, season ORDER BY entity_id, season) t), '[]'::json) AS totals_json,",
    "COALESCE((SELECT json_agg(e) FROM (SELECT entity_id, entity_name, opponent_name, season, round_number, match_id, local_start_time, total_value",
    if (score) ", opponent_id" else ", team_name",
    "FROM (SELECT per_match.*, ROW_NUMBER() OVER (PARTITION BY entity_id, season ORDER BY local_start_time DESC, match_id DESC) AS evidence_rank FROM per_match) ranked",
    "ORDER BY evidence_rank, entity_id, season DESC LIMIT 20) e), '[]'::json) AS rows_json"), filtered$params, context)
  totals <- jsonlite::fromJSON(as.character(result$totals_json[[1]]))
  rows <- jsonlite::fromJSON(as.character(result$rows_json[[1]]))
  if (!length(totals)) totals <- data.frame()
  if (!length(rows)) rows <- data.frame()
  if (nrow(totals)) {
    entity_ids <- vapply(entities, function(x) as.integer(x$id), integer(1))
    totals$entity_name <- vapply(entities, `[[`, character(1), "name")[match(totals$entity_id, entity_ids)]
    totals$average_per_match <- totals$total_value / totals$matches_played
  }
  list(rows = rows, totals = totals, match_count = if (nrow(totals)) sum(as.integer(totals$matches_played)) else 0L,
       status_available = if ("status_available" %in% names(result)) isTRUE(result$status_available[[1]]) else NULL,
       seasons_used = as.integer(plan$seasons), statements_used = 2L, entities = entities)
}

ask_stats_execute_plan <- function(conn, domain, plan, catalog = NULL, context = NULL) {
  if (plan$shape %in% c("comparison", "trend")) {
    entities <- ask_stats_seasonal_plan(domain, plan)
    if (is.null(entities)) return(NULL)
    return(ask_stats_seasonal_rows(conn, plan, entities, context))
  }
  team_count <- identical(plan$shape, "team_wins") ||
    (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "team"))
  if (team_count && !ask_stats_team_count_plan(domain, plan, catalog)) return(NULL)
  if (!team_count && !plan$shape %in% c("match_record", "threshold_count")) return(NULL)
  is_score <- identical(plan$measure, "team_match_score")
  subject_type <- plan$entity$type %||% plan$group_type
  if (is.null(subject_type)) return(NULL)
  if (subject_type %in% c("team", "player") && is.null(plan$entity$id)) return(NULL)
  if ((!is.null(plan$opponent) && is.null(plan$opponent$id)) ||
      (!is.null(plan$team_filter) && is.null(plan$team_filter$id)) ||
      (!is.null(plan$competition) && !identical(domain, "international"))) return(NULL)
  if (!is.null(plan$season_window) && !length(plan$seasons) && is.null(plan$competition)) return(NULL)
  if (team_count) {
    # Validated above; team counts use final scores rather than stat rows.
  } else if (is_score) {
    if (!identical(plan$shape, "match_record") || !subject_type %in% c("team", "teams") || !is.null(plan$team_filter)) return(NULL)
  } else {
    if (!subject_type %in% c("player", "players")) return(NULL)
    if (identical(plan$shape, "threshold_count") && (is.null(plan$entity$id) || !identical(subject_type, "player"))) return(NULL)
    if (identical(plan$measure, "points") && !identical(domain, "domestic")) return(NULL)
  }

  seasons_used <- NULL
  if (identical(domain, "international") && !is.null(plan$competition) &&
      (!length(plan$seasons) || !is.null(plan$season_window))) {
    available <- catalog$competition_seasons[[plan$competition]]
    if (!is.numeric(available) || !length(available) || any(!is.finite(available)) ||
        any(available < 1 | available > .Machine$integer.max | available != floor(available))) return(NULL)
    seasons_used <- sort(unique(as.integer(available)))
    if (!is.null(plan$season_window)) {
      count <- plan$season_window$count
      if (!identical(plan$season_window$kind, "latest_available") || !is.numeric(count) || length(count) != 1L ||
          !is.finite(count) || count < 1L || count > 20L || count != floor(count)) return(NULL)
      seasons_used <- tail(seasons_used, as.integer(count))
      if (!setequal(plan$seasons, seasons_used)) return(NULL)
    }
    plan$seasons <- seasons_used
  }

  if (team_count) {
    result <- ask_stats_team_count_rows(conn, domain, plan, context)
    result$seasons_used <- seasons_used
    result$team_catalog <- catalog$teams
    return(result)
  }
  recorded_match_count <- NULL
  if (identical(plan$shape, "match_record")) {
    rows <- if (is_score) ask_stats_match_score_rows(conn, domain, plan, context) else ask_stats_player_match_record_rows(conn, domain, plan, context)
    status_available <- attr(rows, "status_available")
    match_count <- if (nrow(rows)) as.integer(rows$result_count[[1]]) else 0L
    rows$result_count <- NULL
  } else {
    rows <- ask_stats_threshold_match_rows(conn, domain, plan, context)
    status_available <- attr(rows, "status_available")
    match_count <- if (nrow(rows)) as.integer(rows$match_count[[1]]) else 0L
    recorded_match_count <- if (nrow(rows)) as.integer(rows$recorded_match_count[[1]]) else 0L
    rows <- rows[!is.na(rows$match_id), , drop = FALSE]
    rows$match_count <- NULL
    rows$recorded_match_count <- NULL
  }
  list(rows = rows, match_count = match_count, recorded_match_count = recorded_match_count,
    status_available = status_available, seasons_used = seasons_used, statements_used = 2L)
}

ask_stats_seasonal_question_supported <- function(question, plan, entities) {
  text <- ask_stats_normalize_text(question)
  aliases <- attr(entities, "seasonal_aliases")
  for (i in seq_along(entities)) {
    alternatives <- if (!is.null(aliases)) aliases[[i]] else ask_stats_normalize_text(entities[[i]]$name)
    found <- FALSE
    for (alias in alternatives[order(nchar(alternatives), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(alias), "\\b")
      if (grepl(pattern, text, perl = TRUE)) {
        text <- sub(pattern, paste0("subject", i), text, perl = TRUE)
        found <- TRUE
        break
      }
    }
    if (!found) return(FALSE)
  }
  stat <- switch(plan$measure,
    team_match_score = "(?:match scores?|scores?|points)",
    netPoints = "(?:netpoints|net points)",
    generalPlayTurnovers = "(?:general play turnovers|turnovers)",
    goalAssists = "(?:goal assists|assists)",
    intercepts = "(?:intercepts|interceptions)", feeds = "feeds", gain = "gains?", goals = "goals?", points = "(?:points?|scores?)"
  )
  if (is.null(stat)) return(FALSE)
  years <- "[12][0-9]{3}(?: (?:and|to|through) [12][0-9]{3})?"
  relative <- "(?:the )?(?:past|last|latest) (?:one|two|three|four|five|six|seven|eight|nine|ten|[0-9]+) (?:years?|seasons?)|(?:the )?(?:last|latest)(?: available)? season"
  period <- paste0("(?:(?:in|across|for|during) (?:the )?(?:", years, "|", relative, ")|from ", years, "|between [12][0-9]{3} and [12][0-9]{3}|since [12][0-9]{3})")
  prefix <- if (identical(plan$shape, "trend")) {
    paste0("(?:show )?(?:the )?subject1 (?:", stat, ") (?:trend|by season)")
  } else if (length(entities) == 2L) {
    paste0("compare subject1 (?:and|with) subject2 (?:(?:in|on) )?(?:", stat, ")")
  } else {
    paste0("compare (?:the )?subject1 (?:average |total )?(?:", stat, ")")
  }
  grepl(paste0("^", prefix, " ", period, "(?: seasons?)?$"), text, perl = TRUE)
}

ask_stats_team_count_question_supported <- function(question, plan, teams) {
  if (!is.data.frame(teams)) return(FALSE)
  text <- ask_stats_normalize_text(question)
  for (item in list(list(plan$entity, "subject"), list(plan$opponent, "opponent"))) {
    entity <- item[[1]]
    if (is.null(entity)) next
    index <- which(teams$id == entity$id)
    if (length(index) != 1L) return(FALSE)
    aliases <- unique(c(teams$name[[index]], teams$aliases[[index]]))
    aliases <- vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1))
    found <- FALSE
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(alias), "\\b")
      if (grepl(pattern, text, perl = TRUE)) {
        text <- sub(pattern, item[[2]], text, perl = TRUE)
        found <- TRUE
        break
      }
    }
    if (!found) return(FALSE)
  }
  if (!is.null(plan$competition)) {
    aliases <- unique(c(plan$competition, sub("^Netball ", "", plan$competition, ignore.case = TRUE)))
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(ask_stats_normalize_text(alias)), "\\b")
      if (grepl(pattern, text, perl = TRUE)) {
        text <- sub(pattern, "competition", text, perl = TRUE)
        break
      }
    }
  }
  comparator <- "(?:more than|greater than|over|above|at least|less than|fewer than|under|below|at most|exactly|[0-9]+ or (?:more|fewer|less))"
  number <- "(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)"
  threshold <- paste0("(?:", comparator, " ", number, "|", number, " or (?:more|fewer|less))")
  prefix <- if (identical(plan$shape, "team_wins")) {
    "how many times did (?:the )?subject beat (?:the )?opponent"
  } else if (identical(plan$measure, "team_match_score")) {
    paste0("how many matches did (?:the )?subject scor(?:e|ed) ", threshold, " points?(?: against (?:the )?opponent)?(?: in)?")
  } else {
    paste0("how many (?:the )?subject matches were decided by ", threshold, " points?(?: against (?:the )?opponent)?")
  }
  period <- "(?:(?:in|during|from|across|for) (?:the )?(?:[12][0-9]{3}(?: competition)?|competition|(?:last|latest|past) (?:[0-9]+|one|two|three|four|five|six|seven|eight|nine|ten) (?:years|seasons)|(?:last|latest)(?: available)? season)(?: of (?:the )?competition)?)*"
  grepl(paste0("^", prefix, "(?: ", period, ")?$"), text, perl = TRUE)
}

ask_stats_query_response <- function(question, domain, plan, execution, available_seasons = integer(), typed = FALSE) {
  seasonal <- plan$shape %in% c("comparison", "trend")
  team_count <- identical(plan$shape, "team_wins") ||
    (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "team"))
  if ((identical(domain, "domestic") && identical(execution$status_available, FALSE)) ||
      (team_count && (!isTRUE(execution$status_available) || (!typed && !ask_stats_team_count_question_supported(question, plan, execution$team_catalog))))) {
    return(list(action = jsonlite::unbox("builder"), status = jsonlite::unbox("parse_help_needed"),
      reason = jsonlite::unbox(if (!isTRUE(execution$status_available)) "This archive cannot confirm match completion status." else "That wording needs a more specific query in the builder."),
      builder_prefill = ask_stats_handoff_prefill(plan, domain, question),
      query_budget = list(used = jsonlite::unbox(execution$statements_used), maximum = jsonlite::unbox(3L)), rows = list()))
  }
  if (seasonal && !typed && !ask_stats_seasonal_question_supported(question, plan, execution$entities)) {
    return(list(action = jsonlite::unbox("builder"), status = jsonlite::unbox("parse_help_needed"),
      reason = jsonlite::unbox("That wording needs a more specific query in the builder."),
      builder_prefill = ask_stats_handoff_prefill(plan, domain, question),
      query_budget = list(used = jsonlite::unbox(execution$statements_used), maximum = jsonlite::unbox(3L)), rows = list()))
  }
  rows <- execution$rows
  seasons_used <- if (!is.null(execution$seasons_used)) as.integer(execution$seasons_used) else if (length(plan$seasons)) as.integer(plan$seasons) else as.integer(available_seasons)
  if (team_count || identical(plan$measure, "team_match_score") || (seasonal && identical(execution$entities[[1]]$type, "team"))) {
    names(rows)[names(rows) == "entity_id"] <- "squad_id"
    names(rows)[names(rows) == "entity_name"] <- "squad_name"
    names(rows)[names(rows) == "opponent_name"] <- "opponent"
  } else {
    names(rows)[names(rows) == "entity_id"] <- "player_id"
    names(rows)[names(rows) == "entity_name"] <- "player_name"
    names(rows)[names(rows) == "opponent_name"] <- "opponent"
  }
  answer <- if (seasonal) {
    details <- unlist(lapply(execution$entities, function(entity) {
      vapply(sort(seasons_used), function(season) {
        selected <- execution$totals[execution$totals$entity_id == entity$id & execution$totals$season == season, , drop = FALSE]
        if (!nrow(selected)) return(sprintf("%s %s: no recorded data", entity$name, season))
        total <- as.numeric(selected$total_value[[1]])
        matches <- as.integer(selected$matches_played[[1]])
        sprintf("%s %s: total %s in %d recorded match%s (average %s per match)", entity$name, season,
          format(total, trim = TRUE, scientific = FALSE), matches, if (matches == 1L) "" else "es",
          format(round(total / matches, 2), trim = TRUE, scientific = FALSE))
      }, character(1))
    }))
    paste0("Recorded ", if (identical(plan$measure, "team_match_score")) "match scores" else query_stat_label(plan$measure),
      " by season: ", paste(details, collapse = "; "), ". Missing data is not zero; averages cover recorded matches only and are rounded to two decimal places.",
      if (length(execution$entities) > 1L) " Match counts are per subject, so shared fixtures can appear twice." else "")
  } else ask_stats_answer_text(plan, rows, execution$match_count, execution$recorded_match_count)
  if (execution$match_count > nrow(rows)) {
    answer <- paste0(answer, sprintf(" Showing %d of %d matching performances.", nrow(rows), execution$match_count))
  }
  rows$measure <- rep(plan$measure, nrow(rows))
  rows$stat_label <- rep(if (identical(plan$measure, "team_match_score") || identical(plan$shape, "team_wins")) "Points" else if (identical(plan$measure, "winning_margin")) "Winning Margin" else query_stat_label(plan$measure), nrow(rows))
  intent_type <- if (seasonal) plan$shape else if (team_count || identical(plan$shape, "threshold_count")) "count" else "record"
  subject_type <- plan$entity$type %||% plan$group_type %||% "player"
  if (identical(subject_type, "teams")) subject_type <- "team"
  display_stat <- if (identical(plan$measure, "team_match_score") || identical(plan$shape, "team_wins")) "points" else plan$measure
  parsed <- list(
    intent_type = jsonlite::unbox(intent_type),
    subject_type = jsonlite::unbox(subject_type),
    stat = jsonlite::unbox(display_stat),
    stat_label = jsonlite::unbox(if (display_stat == "points" && team_count || identical(plan$measure, "team_match_score")) "Points" else if (identical(plan$measure, "winning_margin")) "Winning Margin" else query_stat_label(plan$measure)),
    ranking = if (seasonal || team_count) NULL else jsonlite::unbox(plan$ranking),
    seasons = if (length(seasons_used)) as.list(seasons_used) else NULL,
    threshold = if (is.null(plan$threshold)) NULL else jsonlite::unbox(plan$threshold),
    comparison = if (is.null(plan$comparator)) NULL else jsonlite::unbox(plan$comparator),
    opponent_name = if (is.null(plan$opponent$name)) NULL else jsonlite::unbox(plan$opponent$name),
    team_filter = if (is.null(plan$team_filter$name)) NULL else jsonlite::unbox(plan$team_filter$name),
    competition = if (is.null(plan$competition)) NULL else jsonlite::unbox(plan$competition)
  )
  if (team_count) parsed$measure <- jsonlite::unbox(plan$measure)
  if (identical(plan$shape, "team_wins")) parsed$filter_label <- jsonlite::unbox(paste("Wins against", plan$opponent$name))
  if (seasonal) parsed$subject_label <- jsonlite::unbox(paste(vapply(execution$entities, `[[`, character(1), "name"), collapse = " vs "))
  if (identical(subject_type, "team") && !is.null(plan$entity$name)) parsed$team_name <- jsonlite::unbox(plan$entity$name)
  if (identical(subject_type, "player") && !is.null(plan$entity$name)) parsed$player_name <- jsonlite::unbox(plan$entity$name)
  list(
    action = jsonlite::unbox("answer"),
    status = jsonlite::unbox("supported"),
    answer = jsonlite::unbox(answer),
    parsed = parsed,
    summary = list(
      question_type = jsonlite::unbox(plan$shape),
      match_count = jsonlite::unbox(execution$match_count),
      recorded_match_count = if (is.null(execution$recorded_match_count)) NULL else jsonlite::unbox(execution$recorded_match_count),
      evidence_count = jsonlite::unbox(nrow(rows)),
      evidence_truncated = jsonlite::unbox(execution$match_count > nrow(rows)),
      stat_label = jsonlite::unbox(parsed$stat_label)
    ),
    scope = list(
      domain = jsonlite::unbox(domain),
      seasons = as.list(seasons_used),
      season_range = jsonlite::unbox(if (length(seasons_used)) paste(range(seasons_used), collapse = "–") else "no season metadata available"),
      competition = if (is.null(plan$competition)) NULL else jsonlite::unbox(plan$competition),
      team = if (is.null(plan$team_filter$name)) NULL else jsonlite::unbox(plan$team_filter$name),
      opponent = if (is.null(plan$opponent$name)) NULL else jsonlite::unbox(plan$opponent$name),
      coverage = jsonlite::unbox(paste0(if (identical(domain, "international")) paste0(
        "available senior women's national team catalogues only; not every international fixture is covered",
        if (!team_count && !identical(plan$measure, "team_match_score")) "; only matches marked playerStats are included; legacy and other unverified player stats are excluded; participation metadata may be incomplete; only matches with positive recorded minutes or quarters played are included" else ""
      ) else "available domestic archive records",
        if (team_count || identical(domain, "domestic")) "; only matches marked complete with both final scores are included; matches with unknown completion status are excluded" else ""))
    ),
    query_budget = list(used = jsonlite::unbox(execution$statements_used %||% 2L), maximum = jsonlite::unbox(3L)),
    seasonal_results = if (seasonal) rows_to_records(execution$totals) else NULL,
    rows = rows_to_records(rows)
  )
}

ask_stats_answer_text <- function(plan, rows, match_count, recorded_match_count = NULL) {
  team_count <- identical(plan$shape, "team_wins") ||
    (identical(plan$shape, "threshold_count") && identical(plan$entity$type, "team"))
  if (team_count) {
    context <- paste(c(if (!is.null(plan$opponent$name)) paste("against", plan$opponent$name),
      if (!is.null(plan$competition)) paste("in", plan$competition)), collapse = " ")
    context <- if (nzchar(context)) paste0(" ", context) else ""
    decisive <- identical(plan$measure, "winning_margin")
    if (recorded_match_count == 0L) return(sprintf("No recorded, confirmed complete %smatches for %s%s in the selected archive coverage.",
      if (decisive) "decisive " else "", plan$entity$name, context))
    if (identical(plan$shape, "team_wins")) return(sprintf("%s won %d of %d recorded matches%s.",
      plan$entity$name, match_count, recorded_match_count, context))
    comparator_copy <- c(">" = "more than", ">=" = "at least", "<" = "fewer than", "<=" = "at most", "=" = "exactly")[[plan$comparator]]
    return(sprintf("%s had %d of %d recorded %smatches%s with %s %s %s points.%s", plan$entity$name,
      match_count, recorded_match_count, if (decisive) "decisive " else "", context,
      if (decisive) "a winning margin of" else "a team score of", comparator_copy,
      format(plan$threshold, trim = TRUE), if (decisive) " Draws are excluded." else ""))
  }
  label <- if (identical(plan$measure, "team_match_score")) "team match score" else query_stat_label(plan$measure)
  if (identical(plan$shape, "threshold_count")) {
    comparator_copy <- c(">" = "more than", ">=" = "at least", "<" = "fewer than", "<=" = "at most", "=" = "exactly")[[plan$comparator]]
    filters <- c(
      if (!is.null(plan$team_filter$name)) paste("for", plan$team_filter$name),
      if (!is.null(plan$opponent$name)) paste("against", plan$opponent$name),
      if (!is.null(plan$competition)) paste("in", plan$competition)
    )
    context <- if (length(filters)) paste0(" ", paste(filters, collapse = " ")) else ""
    if (recorded_match_count == 0L) {
      return(sprintf("No recorded %s data for %s%s in the selected archive coverage.", label, plan$entity$name, context))
    }
    return(sprintf("%s recorded %s %s %s in %d match%s%s, out of %d recorded match%s with %s data.", plan$entity$name, label,
      comparator_copy, format(plan$threshold, trim = TRUE), match_count, if (match_count == 1L) "" else "es", context,
      recorded_match_count, if (recorded_match_count == 1L) "" else "es", label))
  }
  if (!nrow(rows)) {
    filters <- c(
      if (!is.null(plan$team_filter$name)) paste("for", plan$team_filter$name),
      if (!is.null(plan$opponent$name)) paste("against", plan$opponent$name),
      if (!is.null(plan$competition)) paste("in", plan$competition)
    )
    return(sprintf("No matching %s was found%s in the selected archive coverage.", label,
      if (length(filters)) paste0(" ", paste(filters, collapse = " ")) else ""))
  }
  row <- rows[1, , drop = FALSE]
  subject_value <- row$entity_name %||% row$player_name %||% row$squad_name %||% "The selected team"
  subject <- as.character(subject_value[[1]])
  value_if_present <- function(value) {
    if (is.null(value) || !length(value) || is.na(value[[1]]) || !nzchar(as.character(value[[1]]))) NULL else as.character(value[[1]])
  }
  opponent <- value_if_present(row$opponent_name %||% row$opponent)
  team <- value_if_present(row$team_name)
  utc_date <- value_if_present(row$utc_start_time)
  date <- utc_date %||% value_if_present(row$local_start_time)
  round <- value_if_present(row$round_number)
  competition <- value_if_present(row$competition_name)
  details <- c(
    if (!is.null(team)) paste("for", team),
    if (!is.null(opponent)) paste("against", opponent),
    if (!is.null(date)) paste("on", substr(date, 1L, 10L), if (!is.null(utc_date)) "(UTC)" else ""),
    if (!is.null(round)) paste("in round", round),
    if (!is.null(competition)) paste("in", competition)
  )
  context <- if (length(details)) paste0(" ", paste(details, collapse = " ")) else ""
  score_direction <- if (identical(plan$ranking, "lowest")) "lowest" else "highest"
  if (identical(plan$measure, "team_match_score")) {
    return(sprintf("%s's %s recorded match score was %s in %s%s.", subject, score_direction,
      format(row$total_value[[1]], trim = TRUE), row$season[[1]], context))
  }
  sprintf("%s's %s recorded %s in a match was %s in %s%s.", subject, score_direction, label,
    format(row$total_value[[1]], trim = TRUE), row$season[[1]], context)
}
