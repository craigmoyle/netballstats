# Preflight is deliberately narrower than the interpreter: unrepresented wording must
# reach the builder before a data query, rather than being silently dropped.
ask_stats_international_seasonal_supported <- function(plan, question, catalog) {
  if (!is.list(plan) || is.null(names(plan)) || anyDuplicated(names(plan)) ||
      length(setdiff(names(plan), c("shape", "entity", "entities", "group_type", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent"))) ||
      !is.character(question) || length(question) != 1L || is.na(question) || nchar(question) > 500L ||
      !grepl("^[A-Za-z0-9 ']+[.?]?$", trimws(question)) ||
      !is.list(catalog) || !is.data.frame(catalog$teams) ||
      !all(c("id", "name", "aliases") %in% names(catalog$teams))) return(FALSE)
  if (!is.null(plan$group_type) || !is.null(plan$season_window) || !is.null(plan$comparator) ||
      !is.null(plan$threshold) || length(plan$conditions) || !is.null(plan$team_filter) ||
      !is.null(plan$opponent) || !(is.null(plan$ranking) || identical(plan$ranking, "highest"))) return(FALSE)
  seasons <- plan$seasons
  if (!is.numeric(seasons) || !length(seasons) || length(seasons) > 10L ||
      any(!is.finite(seasons)) || any(seasons < 1000 | seasons > 2999 | seasons != floor(seasons)) ||
      anyDuplicated(seasons) || !identical(as.integer(seasons), sort(as.integer(seasons))) ||
      !is.numeric(catalog$seasons) || any(!is.finite(catalog$seasons))) return(FALSE)
  valid_entity <- function(entity) {
    if (!is.list(entity) || is.null(names(entity)) || anyDuplicated(names(entity)) ||
        length(setdiff(names(entity), c("type", "id", "name"))) || !identical(entity$type, "team") ||
        !is.numeric(entity$id) || length(entity$id) != 1L || !is.finite(entity$id) ||
        entity$id < 1 || entity$id > .Machine$integer.max || entity$id != floor(entity$id) ||
        !is.character(entity$name) || length(entity$name) != 1L || is.na(entity$name) || !nzchar(entity$name)) return(FALSE)
    index <- which(!is.na(catalog$teams$id) & catalog$teams$id == entity$id)
    length(index) == 1L && identical(as.character(catalog$teams$name[[index]]), entity$name)
  }
  matches_entity <- function(text, entity) {
    found <- ask_stats_match_catalog_entities(text, catalog$teams, "team", exact = TRUE)
    players <- ask_stats_match_catalog_entities(text, catalog$players, "player", exact = TRUE)
    length(found) == 1L && !length(players) && identical(found[[1]]$id, as.integer(entity$id))
  }
  text <- ask_stats_normalize_text(question)
  if (identical(plan$shape, "trend") && identical(plan$measure, "intercepts")) {
    if (!is.null(plan$entities) || !is.null(plan$competition) ||
        !identical(plan$grain, "season") || !valid_entity(plan$entity)) return(FALSE)
    parts <- regmatches(text, regexec("^(?:show )?(?:the )?(.+?) (?:intercepts|interceptions) (?:by season|trend) from ([12][0-9]{3}) (?:through|to) ([12][0-9]{3})$", text, perl = TRUE))[[1]]
    if (length(parts) != 4L || !matches_entity(parts[[2]], plan$entity)) return(FALSE)
    from <- as.integer(parts[[3]]); to <- as.integer(parts[[4]])
    if (from > to || to - from >= 10L || seasons[[1]] != from || tail(seasons, 1L) != to) return(FALSE)
    requested <- seq.int(from, to)
    available <- sort(unique(as.integer(catalog$seasons[catalog$seasons >= from & catalog$seasons <= to])))
    return(identical(as.integer(seasons), requested) || identical(as.integer(seasons), available))
  }
  if (!identical(plan$shape, "comparison") || !identical(plan$measure, "team_match_score") ||
      !identical(plan$grain, "season") ||
      !is.list(plan$entities) || length(plan$entities) != 2L ||
      !all(vapply(plan$entities, valid_entity, logical(1))) ||
      plan$entities[[1]]$id == plan$entities[[2]]$id || !valid_entity(plan$entity) ||
      !identical(plan$entity, plan$entities[[1]]) ||
      !is.character(plan$competition) || length(plan$competition) != 1L || is.na(plan$competition) ||
      !is.character(catalog$competitions) || !plan$competition %in% catalog$competitions || length(seasons) != 1L) return(FALSE)
  parts <- regmatches(text, regexec("^compare (?:the )?(.+?) (?:and|with) (?:the )?(.+?) (?:match scores?|scores?) in (?:the )?([12][0-9]{3}) (.+)$", text, perl = TRUE))[[1]]
  if (length(parts) != 5L || !matches_entity(parts[[2]], plan$entities[[1]]) ||
      !matches_entity(parts[[3]], plan$entities[[2]]) || as.integer(parts[[4]]) != seasons[[1]]) return(FALSE)
  matches <- catalog$competitions[vapply(catalog$competitions, function(name) {
    if (is.na(name)) return(FALSE)
    parts[[5]] %in% vapply(c(name, sub("^Netball ", "", name, ignore.case = TRUE)), ask_stats_normalize_text, character(1))
  }, logical(1))]
  length(matches) == 1L && identical(matches[[1]], plan$competition)
}

# Typed plans have no original wording; validate every execution field independently.
ask_stats_international_typed_team_valid <- function(entity, teams) {
  if (!is.data.frame(teams) || !all(c("id", "name", "aliases") %in% names(teams)) ||
      !is.numeric(teams$id) || !is.character(teams$name) || !is.list(teams$aliases) ||
      !is.list(entity) || is.null(names(entity)) || anyDuplicated(names(entity)) ||
      !setequal(names(entity), c("type", "id", "name")) || !identical(entity$type, "team") ||
      !is.numeric(entity$id) || length(entity$id) != 1L || !is.finite(entity$id) ||
      entity$id < 1 || entity$id > .Machine$integer.max || entity$id != floor(entity$id) ||
      !is.character(entity$name) || length(entity$name) != 1L || is.na(entity$name) || !nzchar(trimws(entity$name))) return(FALSE)
  matches <- which(vapply(seq_len(nrow(teams)), function(i) {
    aliases <- c(teams$name[[i]], teams$aliases[[i]])
    is.character(aliases) && any(!is.na(aliases) & tolower(aliases) == tolower(entity$name))
  }, logical(1)))
  length(matches) == 1L && identical(teams$name[[matches]], entity$name) &&
    !is.na(teams$id[[matches]]) && teams$id[[matches]] == entity$id &&
    sum(!is.na(teams$id) & teams$id == entity$id) == 1L
}

ask_stats_international_typed_seasons_valid <- function(seasons, catalog, maximum) {
  is.numeric(catalog$seasons) && length(catalog$seasons) > 0L &&
    all(is.finite(catalog$seasons) & catalog$seasons >= 1 & catalog$seasons <= .Machine$integer.max & catalog$seasons == floor(catalog$seasons)) &&
    is.numeric(seasons) && length(seasons) > 0L && length(seasons) <= maximum &&
    all(is.finite(seasons) & seasons >= 1 & seasons <= .Machine$integer.max & seasons == floor(seasons)) &&
    !anyDuplicated(seasons) && identical(as.integer(seasons), sort(as.integer(seasons))) && all(seasons %in% catalog$seasons)
}

ask_stats_international_typed_trend_supported <- function(plan, catalog) {
  fields <- c("shape", "entity", "entities", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent")
  is.list(plan) && !is.null(names(plan)) && !anyDuplicated(names(plan)) && setequal(names(plan), fields) &&
    identical(plan$shape, "trend") && identical(plan$measure, "intercepts") && identical(plan$grain, "season") &&
    all(vapply(plan[c("entities", "ranking", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "opponent")], is.null, logical(1))) &&
    is.list(catalog) && ask_stats_international_typed_seasons_valid(plan$seasons, catalog, 10L) &&
    ask_stats_international_typed_team_valid(plan$entity, catalog$teams)
}

ask_stats_international_typed_wins_supported <- function(plan, catalog) {
  fields <- c("shape", "entity", "entities", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent")
  if (!is.list(plan) || is.null(names(plan)) || anyDuplicated(names(plan)) || !setequal(names(plan), fields) ||
      !identical(plan$shape, "team_wins") || !identical(plan$ranking, "highest") ||
      !all(vapply(plan[c("entities", "season_window", "comparator", "threshold", "conditions", "team_filter", "grain")], is.null, logical(1))) ||
      !is.list(catalog) || !ask_stats_international_typed_seasons_valid(plan$seasons, catalog, 20L) ||
      !ask_stats_international_typed_team_valid(plan$entity, catalog$teams) ||
      !ask_stats_international_typed_team_valid(plan$opponent, catalog$teams) || plan$entity$id == plan$opponent$id) return(FALSE)
  if (!is.null(plan$competition) && (!is.character(plan$competition) || length(plan$competition) != 1L || is.na(plan$competition) ||
      !is.character(catalog$competitions) || anyNA(catalog$competitions) ||
      sum(tolower(catalog$competitions) == tolower(plan$competition)) != 1L || !plan$competition %in% catalog$competitions)) return(FALSE)
  ask_stats_team_count_plan("international", plan, catalog)
}

ask_stats_international_typed_comparison_supported <- function(plan, catalog) {
  fields <- c("shape", "entity", "entities", "measure", "ranking", "seasons", "season_window",
    "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent", "aggregation")
  if (!is.list(plan) || is.null(names(plan)) || anyDuplicated(names(plan)) ||
      !setequal(names(plan), fields) || !identical(plan$shape, "comparison") ||
      !identical(plan$measure, "team_match_score") || !identical(plan$grain, "season") ||
      !is.character(plan$aggregation) || length(plan$aggregation) != 1L || is.na(plan$aggregation) ||
      !plan$aggregation %in% c("total", "average") ||
      any(!vapply(plan[c("ranking", "season_window", "comparator", "threshold", "conditions", "team_filter", "opponent")], is.null, logical(1))) ||
      !is.list(catalog) || !is.data.frame(catalog$teams) ||
      !all(c("id", "name", "aliases") %in% names(catalog$teams)) ||
      !is.numeric(catalog$teams$id) || !is.character(catalog$teams$name) || !is.list(catalog$teams$aliases) ||
      !is.numeric(catalog$seasons) || any(!is.finite(catalog$seasons)) ||
      !is.numeric(plan$seasons) || length(plan$seasons) != 1L || !is.finite(plan$seasons) ||
      plan$seasons < 1 || plan$seasons > .Machine$integer.max || plan$seasons != floor(plan$seasons) ||
      !plan$seasons %in% catalog$seasons || !is.character(plan$competition) || length(plan$competition) != 1L ||
      is.na(plan$competition) || !is.character(catalog$competitions) || anyNA(catalog$competitions) ||
      sum(tolower(catalog$competitions) == tolower(plan$competition)) != 1L ||
      !plan$competition %in% catalog$competitions || !is.list(plan$entities) ||
      !is.null(names(plan$entities)) || length(plan$entities) != 2L) return(FALSE)
  all(vapply(plan$entities, ask_stats_international_typed_team_valid, logical(1), teams = catalog$teams)) &&
    plan$entities[[1]]$id != plan$entities[[2]]$id && identical(plan$entity, plan$entities[[1]])
}

# Caller must run the appropriate question or typed-plan preflight before calling this.
ask_stats_international_seasonal_response <- function(conn, plan, catalog, context = NULL) {
  entities <- if (identical(plan$shape, "trend")) list(plan$entity) else plan$entities
  ids <- vapply(entities, function(entity) as.integer(entity$id), integer(1))
  score <- identical(plan$measure, "team_match_score")
  seasons <- as.integer(plan$seasons)
  if (score) {
    query <- paste("WITH source_rows AS (",
      "SELECT scope_home_id AS entity_id,", ask_stats_nation_label("m.scope_home_id"), "AS entity_name, scope_away_id AS opponent_id,", ask_stats_nation_label("m.scope_away_id"), "AS opponent_name, season, round_number, match_id, local_start_time, utc_start_time, competition_name, home_score AS total_value FROM", international_public_matches_sql("m"), "WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
      "UNION ALL SELECT scope_away_id,", ask_stats_nation_label("m.scope_away_id"), ", scope_home_id,", ask_stats_nation_label("m.scope_home_id"), ", season, round_number, match_id, local_start_time, utc_start_time, competition_name, away_score FROM", international_public_matches_sql("m"), "WHERE match_status = 'complete' AND home_score IS NOT NULL AND away_score IS NOT NULL",
      ") SELECT * FROM source_rows WHERE competition_name = ?competition")
    params <- list(competition = plan$competition)
    id_column <- "entity_id"; season_column <- "season"
  } else {
    query <- paste("SELECT subject.entity_id,", ask_stats_nation_label("subject.entity_id"), "AS entity_name,",
      "CASE WHEN subject.entity_id = m.scope_home_id THEN m.scope_away_id ELSE m.scope_home_id END AS opponent_id,",
      ask_stats_nation_label("CASE WHEN subject.entity_id = m.scope_home_id THEN m.scope_away_id ELSE m.scope_home_id END"), "AS opponent_name,",
      "m.season, m.round_number, m.match_id, m.local_start_time, m.utc_start_time, m.competition_name, s.match_value AS total_value,",
      "COALESCE(to_jsonb(m)->>'stats_source' = 'teamStats', FALSE) AS trusted",
      "FROM", international_public_matches_sql("m"), "CROSS JOIN (SELECT ?subject AS entity_id) subject",
      "LEFT JOIN international_team_match_stats s ON s.match_id = m.match_id AND s.season = m.season",
      "AND s.squad_id = CASE WHEN subject.entity_id = m.scope_home_id THEN m.home_squad_id ELSE m.away_squad_id END AND s.stat = ?stat AND to_jsonb(m)->>'stats_source' = 'teamStats'",
      "WHERE m.match_status = 'complete' AND subject.entity_id IN (m.scope_home_id, m.scope_away_id)")
    params <- list(subject = ids[[1]], stat = plan$measure)
    id_column <- "subject.entity_id"; season_column <- "m.season"
  }
  filtered <- append_integer_in_filter(query, params, id_column, ids, "seasonal_entity")
  filtered <- append_integer_in_filter(filtered$query, filtered$params, season_column, seasons, "seasonal_season")
  result <- ask_stats_evidence_rows(conn, paste("WITH per_match AS (", filtered$query, ")",
    "SELECT COALESCE((SELECT json_agg(t) FROM (SELECT entity_id, season, SUM(total_value) AS total_value, COUNT(*) AS matches_played FROM per_match WHERE total_value IS NOT NULL GROUP BY entity_id, season ORDER BY entity_id, season) t), '[]'::json) AS totals_json,",
    "COALESCE((SELECT json_agg(e) FROM (SELECT entity_id, entity_name, opponent_id, opponent_name, season, round_number, match_id, local_start_time, utc_start_time, competition_name, total_value",
    "FROM (SELECT per_match.*, ROW_NUMBER() OVER (PARTITION BY entity_id, season ORDER BY local_start_time DESC NULLS LAST, match_id DESC) AS evidence_rank FROM per_match WHERE total_value IS NOT NULL) ranked",
    "ORDER BY evidence_rank, entity_id, season DESC LIMIT 20) e), '[]'::json) AS rows_json",
    if (!score) paste(", COALESCE((SELECT json_agg(c) FROM (SELECT entity_id, season, COUNT(*) AS completed,",
      "COUNT(total_value) AS recorded, COUNT(*) FILTER (WHERE NOT trusted) AS untrusted",
      "FROM per_match GROUP BY entity_id, season ORDER BY entity_id, season) c), '[]'::json) AS coverage_json") else ""), filtered$params, context)
  totals <- jsonlite::fromJSON(as.character(result$totals_json[[1]]))
  rows <- jsonlite::fromJSON(as.character(result$rows_json[[1]]))
  coverage <- if (score) data.frame() else jsonlite::fromJSON(as.character(result$coverage_json[[1]]))
  if (!length(coverage)) coverage <- data.frame()
  if (!length(totals)) totals <- data.frame()
  if (!length(rows)) rows <- data.frame()
  count <- if (nrow(totals)) sum(as.integer(totals$matches_played)) else 0L
  if (nrow(totals)) {
    totals$entity_name <- vapply(entities, `[[`, character(1), "name")[match(totals$entity_id, ids)]
    totals$average_per_match <- totals$total_value / totals$matches_played
  }
  details <- unlist(lapply(entities, function(entity) vapply(seasons, function(season) {
    selected <- if (nrow(totals)) totals[totals$entity_id == entity$id & totals$season == season, , drop = FALSE] else totals
    detail <- if (!nrow(selected)) sprintf("%s %s: no recorded data", entity$name, season) else {
      n <- selected$matches_played[[1]]; total <- selected$total_value[[1]]
      sprintf("%s %s: total %s in %d recorded match%s (average %s per match)", entity$name, season,
        format(total, trim = TRUE, scientific = FALSE), n, if (n == 1L) "" else "es",
        format(round(total / n, 2), trim = TRUE, scientific = FALSE))
    }
    if (!score) {
      c <- if (nrow(coverage)) coverage[coverage$entity_id == entity$id & coverage$season == season, , drop = FALSE] else coverage
      completed <- if (nrow(c)) c$completed[[1]] else 0L
      recorded <- if (nrow(c)) c$recorded[[1]] else 0L
      untrusted <- if (nrow(c)) c$untrusted[[1]] else 0L
      detail <- paste0(detail, sprintf("; %d of %d completed matches have trusted recorded data (%d lack trusted teamStats provenance; %d have trusted provenance but no recorded stat)",
        recorded, completed, untrusted, completed - untrusted - recorded))
    }
    detail
  }, character(1))))
  label <- if (score) "Points" else query_stat_label(plan$measure)
  answer <- paste0("Recorded ", if (score) "match scores" else label, " by season: ", paste(details, collapse = "; "),
    ". Missing data is not zero; averages cover recorded matches only and are rounded to two decimal places.",
    if (length(entities) > 1L) " Match counts are per subject, so shared fixtures can appear twice." else "",
    if (count > nrow(rows)) sprintf(" Showing %d of %d matching subject-match records.", nrow(rows), count) else "",
    " The senior women's national team archive covers selected catalogues, not every international fixture.")
  names(rows)[names(rows) == "entity_id"] <- "squad_id"
  names(rows)[names(rows) == "entity_name"] <- "squad_name"
  names(rows)[names(rows) == "opponent_name"] <- "opponent"
  rows$measure <- rep(plan$measure, nrow(rows))
  rows$stat_label <- rep(label, nrow(rows))
  list(action = jsonlite::unbox("answer"), status = jsonlite::unbox("supported"), answer = jsonlite::unbox(answer),
    parsed = list(intent_type = jsonlite::unbox(plan$shape), subject_type = jsonlite::unbox("team"),
      subject_label = jsonlite::unbox(paste(vapply(entities, `[[`, character(1), "name"), collapse = " vs ")),
      team_name = if (length(entities) == 1L) jsonlite::unbox(entities[[1]]$name) else NULL,
      stat = jsonlite::unbox(if (score) "points" else plan$measure), stat_label = jsonlite::unbox(label),
      seasons = as.list(seasons), competition = if (is.null(plan$competition) || !score) NULL else jsonlite::unbox(plan$competition)),
    summary = list(question_type = jsonlite::unbox(plan$shape), match_count = jsonlite::unbox(count),
      evidence_count = jsonlite::unbox(nrow(rows)), evidence_truncated = jsonlite::unbox(count > nrow(rows)), stat_label = jsonlite::unbox(label)),
    scope = list(domain = jsonlite::unbox("international"), seasons = as.list(seasons),
      season_range = jsonlite::unbox(paste(range(seasons), collapse = "–")),
      competition = if (is.null(plan$competition) || !score) NULL else jsonlite::unbox(plan$competition),
      coverage = jsonlite::unbox(paste0("Available senior women's national team catalogues only; not every international fixture is covered. Only matches marked complete are included; ",
        if (score) "both final scores must be recorded." else "only recorded teamStats match totals with trusted provenance are included; coverage counts include all completed subject matches."))),
    query_budget = list(used = jsonlite::unbox(2L), maximum = jsonlite::unbox(3L)),
    seasonal_results = rows_to_records(totals), rows = rows_to_records(rows))
}
