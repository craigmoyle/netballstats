# Natural-language callers must run the wording preflight before the response seam.
ask_stats_rankings_plan_valid_inner <- function(domain, plan, catalog) {
  scalar <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
  integer_values <- function(x) is.numeric(x) && all(is.finite(x) & x > 0 & x <= .Machine$integer.max & x == floor(x)) && !anyDuplicated(x)
  if (!scalar(domain) || !domain %in% c("domestic", "international") || !is.list(plan) ||
      is.null(names(plan)) || anyDuplicated(names(plan)) || !is.list(catalog)) return(FALSE)
  allowed <- c("shape", "entity", "entities", "group_type", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent")
  if (length(setdiff(names(plan), allowed)) || !scalar(plan$shape) ||
      !plan$shape %in% c("threshold_count", "combination", "leaderboard") ||
      !is.null(plan$entities) || !is.null(plan$group_type) || !is.null(plan$competition) || !is.null(plan$opponent)) return(FALSE)
  if (!is.list(plan$entity) || is.null(names(plan$entity)) || anyDuplicated(names(plan$entity)) ||
      length(setdiff(names(plan$entity), c("type", "id", "name"))) || !scalar(plan$entity$type)) return(FALSE)
  type <- plan$entity$type
  if (!type %in% c("player", "players", "teams") || (type == "teams" && plan$shape != "leaderboard")) return(FALSE)
  valid_entity <- function(entity, rows, type) {
    is.list(entity) && !is.null(names(entity)) && !anyDuplicated(names(entity)) &&
      !length(setdiff(names(entity), c("type", "id", "name"))) && identical(entity$type, type) &&
      length(entity$id) == 1L && integer_values(entity$id) && scalar(entity$name) &&
      is.data.frame(rows) && all(c("id", "name", "aliases") %in% names(rows)) &&
      sum(!is.na(rows$id) & rows$id == entity$id & !is.na(rows$name) & rows$name == entity$name) == 1L
  }
  if (type == "player") {
    if (plan$shape == "leaderboard" || !valid_entity(plan$entity, catalog$players, "player")) return(FALSE)
  } else if (!is.null(plan$entity$id) || !is.null(plan$entity$name)) return(FALSE)
  if (!is.null(plan$team_filter) && (type == "teams" || !valid_entity(plan$team_filter, catalog$teams, "team"))) return(FALSE)
  if (!integer_values(catalog$seasons) || !length(catalog$seasons) ||
      (length(plan$seasons) && (!integer_values(plan$seasons) || length(plan$seasons) > 20L || any(!plan$seasons %in% catalog$seasons)))) return(FALSE)
  if (!is.null(plan$season_window)) {
    w <- plan$season_window
    if (!is.list(w) || !setequal(names(w), c("kind", "count")) || !identical(w$kind, "latest_available") ||
        length(w$count) != 1L || !integer_values(w$count) || w$count > 20L ||
        !setequal(plan$seasons, tail(sort(catalog$seasons), w$count))) return(FALSE)
  }
  if (!scalar(plan$ranking) || !plan$ranking %in% c("highest", "lowest") || !scalar(plan$measure) ||
      !is.character(catalog$stats)) return(FALSE)
  stats <- c("gain", "feeds", "goalAssists", "intercepts", "netPoints", "generalPlayTurnovers", "goals", "points")
  observed <- if (type == "teams") catalog$team_stats else catalog$player_stats
  if (!is.character(observed) || anyNA(observed)) return(FALSE)
  stat_valid <- function(x) scalar(x) && x %in% stats && x %in% catalog$stats && x %in% observed && !(x == "points" && domain == "international")
  valid_condition <- function(x) is.list(x) && !is.null(names(x)) && !anyDuplicated(names(x)) &&
    !length(setdiff(names(x), c("measure", "comparator", "threshold", "position"))) &&
    stat_valid(x$measure) && scalar(x$comparator) && x$comparator %in% c(">", ">=", "<", "<=", "=") &&
    is.numeric(x$threshold) && length(x$threshold) == 1L && is.finite(x$threshold) && x$threshold >= 0 && x$threshold <= 2^53 - 1
  if (!stat_valid(plan$measure)) return(FALSE)
  if (plan$shape == "leaderboard") return(type %in% c("players", "teams") && length(plan$seasons) == 1L &&
    is.null(plan$grain) && is.null(plan$comparator) && is.null(plan$threshold) && !length(plan$conditions) &&
    !(type == "teams" && (domain == "international" || plan$measure %in% c("points", "goals"))))
  if (!identical(plan$grain, "match") || !type %in% c("player", "players")) return(FALSE)
  if (plan$shape == "threshold_count") return(!length(plan$conditions) && valid_condition(list(measure = plan$measure, comparator = plan$comparator, threshold = plan$threshold)))
  if (!is.list(plan$conditions) || length(plan$conditions) < 2L || length(plan$conditions) > 3L ||
      !all(vapply(plan$conditions, valid_condition, logical(1)))) return(FALSE)
  measures <- vapply(plan$conditions, `[[`, character(1), "measure")
  !anyDuplicated(measures) && plan$measure %in% measures &&
    identical(plan$comparator, plan$conditions[[1]]$comparator) && identical(as.numeric(plan$threshold), as.numeric(plan$conditions[[1]]$threshold))
}

ask_stats_rankings_plan_valid <- function(domain, plan, catalog) {
  isTRUE(tryCatch(ask_stats_rankings_plan_valid_inner(domain, plan, catalog), error = function(e) FALSE))
}

# Typed group drafts have narrower semantics than natural-language rankings.
ask_stats_typed_group_threshold_valid <- function(domain, plan, catalog) {
  isTRUE(tryCatch({
    ask_stats_rankings_plan_valid(domain, plan, catalog) &&
      identical(plan$shape, "threshold_count") && identical(plan$entity, list(type = "players")) &&
      identical(plan$ranking, "highest") && length(plan$seasons) >= 1L &&
      is.null(plan$season_window) && is.null(plan$team_filter) &&
      is.numeric(plan$threshold) && length(plan$threshold) == 1L && plan$threshold <= 1000000 && plan$threshold == floor(plan$threshold) &&
      is.character(catalog$player_stats) && plan$measure %in% catalog$player_stats &&
      plan$measure %in% DEFAULT_PLAYER_STATS
  }, error = function(e) FALSE))
}

# This guard is also applied after compilation, before bypassing wording preflight.
ask_stats_typed_rankings_valid <- function(domain, plan, catalog) {
  isTRUE(tryCatch({
    ask_stats_rankings_plan_valid(domain, plan, catalog) &&
      plan$shape %in% c("leaderboard", "combination") &&
      identical(names(plan$entity), "type") &&
      plan$entity$type %in% (if (plan$shape == "leaderboard") c("players", "teams") else "players") &&
      length(plan$seasons) >= 1L && is.null(plan$season_window) &&
      (plan$shape != "combination" || (identical(plan$ranking, "highest") &&
        identical(plan$measure, plan$conditions[[1]]$measure) &&
        all(vapply(plan$conditions, function(x) setequal(names(x), c("measure", "comparator", "threshold")) &&
          x$threshold == floor(x$threshold), logical(1))))) &&
      {
        stats <- if (plan$shape == "combination") vapply(plan$conditions, `[[`, character(1), "measure") else plan$measure
        observed <- if (plan$entity$type == "teams") catalog$team_stats else catalog$player_stats
        is.character(observed) && !anyNA(observed) && all(stats %in% observed) &&
          (plan$entity$type == "teams" || all(stats %in% DEFAULT_PLAYER_STATS))
      }
  }, error = function(e) FALSE))
}

ask_stats_rankings_supported_inner <- function(domain, plan, question, catalog) {
  if (!ask_stats_rankings_plan_valid(domain, plan, catalog) || !is.character(question) ||
      length(question) != 1L || is.na(question) || !nzchar(trimws(question)) || nchar(question) > 500L) return(FALSE)
  if (plan$shape == "threshold_count" && plan$threshold > 1000000) return(FALSE)
  if (plan$shape == "combination" && any(vapply(plan$conditions, function(x) x$threshold > 1000000, logical(1)))) return(FALSE)
  # Reinterpretation binds every plan value to the original request, including the resolved IDs.
  interpreted <- tryCatch(interpret_ask_stats_question(question, domain, catalog), error = function(e) NULL)
  if (is.null(interpreted) || !identical(interpreted$action, "answer") || length(interpreted$plan) != 1L ||
      !identical(interpreted$plan[[1]], plan)) return(FALSE)
  text <- ask_stats_normalize_text(question)
  for (item in list(list(plan$entity, catalog$players, "subject"), list(plan$team_filter, catalog$teams, "teamfilter"))) {
    entity <- item[[1]]
    if (is.null(entity) || is.null(entity$id)) next
    rows <- item[[2]]; index <- which(rows$id == entity$id & rows$name == entity$name)
    if (length(index) != 1L) return(FALSE)
    aliases <- unique(c(rows$name[[index]], rows$aliases[[index]]))
    aliases <- vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1))
    found <- FALSE
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(alias), "\\b")
      if (grepl(pattern, text, perl = TRUE)) { text <- sub(pattern, item[[3]], text, perl = TRUE); found <- TRUE; break }
    }
    if (!found) return(FALSE)
  }
  stat <- "(?:net ?points|general play turnovers|turnovers|goal assists|goalassists|assists|intercepts|interceptions|feeds|gains?|goals?|points?|pts)"
  num <- "(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)"
  comp <- paste0("(?:", ask_stats_comparator_pattern, ")")
  condition <- paste0("(?:", comp, " ", num, " ", stat, "|", num, " or (?:more|fewer|less) ", stat,
    "|", num, " ", stat, " or (?:more|fewer|less)|", stat, " ", comp, " ", num, ")")
  period <- "(?: in (?:the )?(?:[12][0-9]{3}|latest available season|latest season|last season))?"
  team <- if (is.null(plan$team_filter)) "" else " for (?:the )?teamfilter"
  pattern <- if (plan$shape == "leaderboard") {
    paste0("^(?:which (?:player|players|team|teams)|who) (?:had|recorded) the (?:most|fewest|highest|lowest) ", stat, team, period, "$")
  } else {
    prefix <- if (plan$entity$type == "player") "how many (?:times|matches|games) did subject (?:record|have|score) " else "which players? (?:had|recorded) "
    suffix <- if (plan$shape == "combination") paste0("(?: and ", condition, "){1,2}") else ""
    paste0("^", prefix, condition, suffix, team, "(?: in (?:a |one |a single )?(?:match|game))?", period, "$")
  }
  grepl(pattern, text, perl = TRUE)
}

ask_stats_rankings_supported <- function(domain, plan, question, catalog) {
  isTRUE(tryCatch(ask_stats_rankings_supported_inner(domain, plan, question, catalog), error = function(e) FALSE))
}

ask_stats_rankings_response <- function(conn, domain, plan, catalog, context = NULL, typed = FALSE) {
  if (!ask_stats_rankings_plan_valid(domain, plan, catalog) ||
      (typed && !ask_stats_typed_rankings_valid(domain, plan, catalog) && !ask_stats_typed_group_threshold_valid(domain, plan, catalog))) return(NULL)
  leaderboard <- plan$shape == "leaderboard"
  team <- plan$entity$type == "teams"
  international <- domain == "international"
  conditions <- if (plan$shape == "combination") plan$conditions else list(list(measure = plan$measure, comparator = plan$comparator, threshold = plan$threshold))
  stats <- vapply(conditions, `[[`, character(1), "measure")
  table <- if (international) "international_player_match_stats" else if (team) "team_match_stats" else "player_match_stats"
  matches <- if (international) "international_matches" else "matches"
  match_relation <- if (international) international_public_matches_sql("m") else "matches m"
  participation <- if (international) "international_player_match_participation" else "player_match_participation"
  entities <- if (international) international_public_players_sql("ip") else "players"
  id <- if (team) "s.squad_id" else "s.player_id"
  team_name <- if (international) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = s.squad_id THEN m.scope_home_id ELSE m.scope_away_id END"), ")") else "MAX(s.squad_name)"
  opponent_name <- if (international) paste0("MAX(", ask_stats_nation_label("CASE WHEN m.home_squad_id = s.squad_id THEN m.scope_away_id ELSE m.scope_home_id END"), ")") else "MAX(CASE WHEN m.home_squad_id=s.squad_id THEN m.away_squad_name ELSE m.home_squad_name END)"
  name <- if (team) team_name else "MAX(p.entity_name)"
  join <- if (team) "" else paste("JOIN (SELECT player_id, MIN(canonical_name) AS entity_name FROM", entities, "GROUP BY player_id) p ON p.player_id = s.player_id")
  params <- list()
  stat_params <- character(length(stats)); values <- character(length(stats))
  for (i in seq_along(stats)) {
    params[[paste0("stat", i)]] <- stats[[i]]
    stat_params[[i]] <- paste0("?stat", i)
    # These are already match totals; duplicate source rows must not multiply them.
    values[[i]] <- paste0("MAX(s.match_value) FILTER (WHERE s.stat = ?stat", i, ") AS value", i)
    if (!leaderboard) params[[paste0("threshold", i)]] <- if (typed) format(conditions[[i]]$threshold, digits = 22, scientific = FALSE, trim = TRUE) else as.numeric(conditions[[i]]$threshold)
  }
  query <- paste("WITH per_match AS (SELECT", id, "AS entity_id,", name, "AS entity_name,", team_name, "AS team_name,",
    opponent_name, "AS opponent_name,",
    "s.season, s.match_id, MAX(m.round_number) AS round_number, MAX(m.local_start_time) AS local_start_time,",
    if (international) "MAX(m.utc_start_time) AS utc_start_time, MAX(m.competition_name) AS competition_name," else "",
    paste(values, collapse = ", "), "FROM", table, "s", join,
    "JOIN", match_relation, "ON m.match_id=s.match_id AND m.season=s.season",
    "WHERE to_jsonb(m)->>'match_status'='complete' AND m.home_score IS NOT NULL AND m.away_score IS NOT NULL",
    if (international) "AND to_jsonb(m)->>'player_stats_source' = 'playerStats'" else "",
    "AND (s.squad_id=m.home_squad_id OR s.squad_id=m.away_squad_id)",
    "AND s.match_value IS NOT NULL AND s.stat IN (", paste(stat_params, collapse = ","), ")",
    if (!team) paste("AND EXISTS (SELECT 1 FROM", participation, "part WHERE part.player_id=s.player_id AND part.match_id=s.match_id AND part.season=s.season AND part.squad_id=s.squad_id", if (international) "AND (part.minutes_played > 0 OR part.quarters_played > 0)" else "", ")") else "")
  if (plan$entity$type == "player") { query <- paste(query, "AND s.player_id = ?player_id"); params$player_id <- as.integer(plan$entity$id) }
  if (!is.null(plan$team_filter)) {
    query <- paste(query, if (international) "AND ((s.squad_id = m.home_squad_id AND m.scope_home_id = ?team_id) OR (s.squad_id = m.away_squad_id AND m.scope_away_id = ?team_id))" else "AND s.squad_id = ?team_id")
    params$team_id <- as.integer(plan$team_filter$id)
  }
  filtered <- ask_stats_add_season_filter(query, params, plan$seasons, "s.season")
  query <- paste(filtered$query, "GROUP BY", id, ", s.season, s.match_id)")
  predicate <- if (leaderboard) "value1 IS NOT NULL" else paste(vapply(seq_along(stats), function(i) paste0("value", i, " ", conditions[[i]]$comparator,
    if (typed) paste0(" CAST(?threshold", i, " AS NUMERIC)") else paste0(" ?threshold", i)), character(1)), collapse = " AND ")
  query <- paste(query, ", eligible AS (SELECT * FROM per_match WHERE", predicate, ")")
  if (leaderboard) {
    direction <- if (plan$ranking == "lowest") "ASC" else "DESC"
    query <- paste(query, ", totals AS (SELECT entity_id, MAX(entity_name) AS entity_name, SUM(value1) AS total_value, COUNT(*) AS matches_played FROM eligible GROUP BY entity_id),",
      "ranked AS (SELECT *, RANK() OVER (ORDER BY total_value", direction, ") AS result_rank FROM totals),",
      "evidence AS (SELECT e.*, r.result_rank, ROW_NUMBER() OVER (PARTITION BY e.entity_id ORDER BY e.local_start_time DESC NULLS LAST, e.match_id DESC) AS evidence_order FROM eligible e JOIN ranked r ON r.entity_id=e.entity_id ORDER BY r.result_rank, evidence_order, e.entity_id LIMIT 20),",
      "leaders AS (SELECT * FROM ranked ORDER BY result_rank, entity_id LIMIT 20)",
      "SELECT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid =", paste0("'", matches, "'::regclass"), "AND attname='match_status' AND NOT attisdropped) AS status_available,",
      "(SELECT COUNT(DISTINCT match_id) FROM eligible) AS match_count, (SELECT COUNT(*) FROM eligible) AS performance_count,",
      "(SELECT COUNT(DISTINCT match_id) FROM per_match) AS recorded_count, (SELECT COUNT(*) FROM per_match) AS recorded_performances, (SELECT COUNT(*) FROM ranked) AS result_count,",
      "(SELECT COUNT(*) FROM ranked WHERE result_rank=1) AS leader_count,",
      "COALESCE((SELECT json_agg(leaders ORDER BY result_rank, entity_id) FROM leaders), '[]'::json) AS results_json,",
      "COALESCE((SELECT json_agg(evidence ORDER BY result_rank, evidence_order, entity_id) FROM evidence), '[]'::json) AS rows_json")
  } else {
    query <- paste(query, ", evidence AS (SELECT * FROM eligible ORDER BY season DESC, local_start_time DESC NULLS LAST, match_id DESC, entity_id ASC LIMIT 20)",
      "SELECT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid =", paste0("'", matches, "'::regclass"), "AND attname='match_status' AND NOT attisdropped) AS status_available,",
      "(SELECT COUNT(DISTINCT match_id) FROM eligible) AS match_count, (SELECT COUNT(*) FROM eligible) AS performance_count,",
      "(SELECT COUNT(DISTINCT match_id) FROM per_match WHERE", paste(paste0("value", seq_along(stats), " IS NOT NULL"), collapse = " AND "), ") AS recorded_count,",
      "(SELECT COUNT(*) FROM per_match WHERE", paste(paste0("value", seq_along(stats), " IS NOT NULL"), collapse = " AND "), ") AS recorded_performances, 0 AS result_count,",
      "'[]'::json AS results_json, COALESCE((SELECT json_agg(evidence ORDER BY season DESC, local_start_time DESC NULLS LAST, match_id DESC, entity_id ASC) FROM evidence), '[]'::json) AS rows_json")
  }
  result <- ask_stats_evidence_rows(conn, query, filtered$params, context)
  if (!isTRUE(result$status_available[[1]])) return(list(
    action = jsonlite::unbox("builder"), status = jsonlite::unbox("parse_help_needed"),
    reason = jsonlite::unbox("This archive cannot confirm match completion status."),
    builder_prefill = ask_stats_handoff_prefill(plan, domain, NULL),
    query_budget = list(used = jsonlite::unbox(2L), maximum = jsonlite::unbox(3L)), rows = list()))
  decode <- function(x) { data <- jsonlite::fromJSON(as.character(x)); if (!length(data)) data.frame() else data }
  rows <- decode(result$rows_json[[1]]); leaders <- decode(result$results_json[[1]])
  rename <- function(data) {
    names(data)[names(data) == "entity_id"] <- if (team) "squad_id" else "player_id"
    names(data)[names(data) == "entity_name"] <- if (team) "squad_name" else "player_name"
    names(data)[names(data) == "opponent_name"] <- "opponent"
    data
  }
  rows <- rename(rows); leaders <- rename(leaders)
  if (nrow(rows)) {
    rows$total_value <- rows[[paste0("value", match(plan$measure, stats))]]
    for (i in seq_along(stats)) { rows[[stats[[i]]]] <- rows[[paste0("value", i)]]; rows[[paste0("value", i)]] <- NULL }
    rows$measure <- plan$measure; rows$stat_label <- query_stat_label(plan$measure)
    rows$evidence_order <- NULL
  }
  count <- as.integer(result$match_count[[1]]); recorded <- as.integer(result$recorded_count[[1]])
  performances <- as.integer(result$performance_count[[1]]); recorded_performances <- as.integer(result$recorded_performances[[1]])
  result_count <- as.integer(result$result_count[[1]])
  seasons <- if (length(plan$seasons)) as.integer(plan$seasons) else sort(as.integer(catalog$seasons))
  label <- query_stat_label(plan$measure)
  answer <- if (leaderboard && nrow(leaders)) {
    leader_count <- as.integer(result$leader_count[[1]])
    if (leader_count > 1L) sprintf("%d %s tied for the %s recorded %s total: %s.", leader_count,
      if (team) "teams" else "players", plan$ranking, label, format(leaders$total_value[[1]], trim = TRUE)) else
      sprintf("%s had the %s recorded %s total: %s in %d recorded match%s.", leaders[[if (team) "squad_name" else "player_name"]][[1]], plan$ranking, label, format(leaders$total_value[[1]], trim = TRUE), leaders$matches_played[[1]], if (leaders$matches_played[[1]] == 1L) "" else "es")
  } else if (leaderboard) sprintf("No recorded %s data was found in the selected season.", label) else if (!recorded) "No recorded data was found for the requested match stats." else sprintf("%d of %d recorded performances met the requested %s, across %d matching matches.", performances, recorded_performances, if (plan$shape == "combination") "conditions" else "threshold", count)
  if (leaderboard && result_count > nrow(leaders)) answer <- paste0(answer, sprintf(" Showing %d of %d ranked subjects.", nrow(leaders), result_count))
  if (performances > nrow(rows)) answer <- paste0(answer, sprintf(" Showing %d of %d matching performances.", nrow(rows), performances))
  condition_records <- lapply(conditions, function(x) list(measure = jsonlite::unbox(x$measure), comparator = jsonlite::unbox(x$comparator), threshold = jsonlite::unbox(x$threshold)))
  parsed <- list(intent_type = jsonlite::unbox(if (leaderboard) "leaderboard" else if (plan$shape == "combination") "combination" else "count"),
    subject_type = jsonlite::unbox(if (team) "team" else "player"), stat = jsonlite::unbox(plan$measure), stat_label = jsonlite::unbox(label),
    ranking = if (leaderboard) jsonlite::unbox(plan$ranking) else NULL, seasons = as.list(seasons),
    threshold = if (plan$shape == "threshold_count") jsonlite::unbox(plan$threshold) else NULL,
    comparison = if (plan$shape == "threshold_count") jsonlite::unbox(plan$comparator) else NULL,
    conditions = if (plan$shape == "combination") condition_records else NULL, logic = if (plan$shape == "combination") jsonlite::unbox("AND") else NULL,
    player_name = if (plan$entity$type == "player") jsonlite::unbox(plan$entity$name) else NULL,
    team_filter = if (!is.null(plan$team_filter)) jsonlite::unbox(plan$team_filter$name) else NULL)
  list(action = jsonlite::unbox("answer"), status = jsonlite::unbox("supported"), answer = jsonlite::unbox(answer), parsed = parsed,
    summary = list(question_type = jsonlite::unbox(plan$shape), match_count = jsonlite::unbox(count), recorded_match_count = jsonlite::unbox(recorded),
      performance_count = jsonlite::unbox(performances), recorded_performance_count = jsonlite::unbox(recorded_performances),
      result_count = if (leaderboard) jsonlite::unbox(result_count) else NULL,
      results_truncated = if (leaderboard) jsonlite::unbox(result_count > nrow(leaders)) else NULL,
      evidence_count = jsonlite::unbox(nrow(rows)), evidence_truncated = jsonlite::unbox(performances > nrow(rows)), stat_label = jsonlite::unbox(label)),
    scope = list(domain = jsonlite::unbox(domain), seasons = as.list(seasons), season_range = jsonlite::unbox(paste(range(seasons), collapse = "–")),
      team = if (!is.null(plan$team_filter)) jsonlite::unbox(plan$team_filter$name) else NULL,
      competition = NULL, opponent = NULL, coverage = jsonlite::unbox(if (international) "Available senior women's national team catalogues only; not every international fixture is covered. Only matches marked playerStats are included; legacy and other unverified player stats are excluded. Participation metadata may be incomplete; only positive recorded minutes or quarters are included." else "Available domestic archive records; only confirmed complete matches are included.")),
    query_budget = list(used = jsonlite::unbox(2L), maximum = jsonlite::unbox(3L)), results = if (leaderboard) rows_to_records(leaders) else NULL, rows = rows_to_records(rows))
}
