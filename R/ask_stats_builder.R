# Compile explicit typed drafts against the caller's trusted catalogue snapshot.
compile_ask_stats_builder <- function(draft, domain, catalog) {
  error <- function(code, field) list(status = "error", code = code, field = field)
  object_error <- function(value, allowed, field) {
    if (!is.list(value) || is.data.frame(value) || is.null(names(value))) return(error("invalid_type", field))
    n <- names(value)
    path <- function(key) if (identical(field, "draft")) key else paste0(field, ".", key)
    if (anyDuplicated(n)) return(error("duplicate_field", path(n[anyDuplicated(n)])))
    unknown <- n[!n %in% allowed]
    if (length(unknown)) return(error("unknown_field", path(unknown[[1]])))
    nulls <- n[vapply(value, is.null, logical(1))]
    if (length(nulls)) return(error("null_field", path(nulls[[1]])))
    NULL
  }
  get <- function(value, key) value[[key, exact = TRUE]]
  string <- function(value) is.character(value) && length(value) == 1L && !is.na(value)
  integer_in <- function(value, min, max) {
    is.numeric(value) && length(value) == 1L && is.finite(value) &&
      value >= min && value <= max && value == floor(value)
  }
  if (!string(domain)) return(error("invalid_type", "domain"))
  if (!domain %in% c("domestic", "international")) return(error("invalid_value", "domain"))
  allowed <- c("shape", "entity", "entities", "measure", "ranking", "comparator", "threshold", "grain", "seasons", "season_window", "opponent", "competition", "aggregation")
  if (is.list(draft) && (identical(get(draft, "shape"), "leaderboard") || identical(get(draft, "shape"), "combination"))) {
    allowed <- c(allowed, "conditions", "logic", "team_filter")
  }
  problem <- object_error(draft, allowed, "draft")
  if (!is.null(problem)) return(problem)
  if (!"shape" %in% names(draft)) return(error("missing_field", "shape"))
  shape <- get(draft, "shape")
  if (!string(shape)) return(error("invalid_type", "shape"))
  if (!shape %in% c("match_record", "threshold_count", "trend", "comparison", "team_wins", "leaderboard", "combination")) return(error("invalid_value", "shape"))
  if (shape %in% c("leaderboard", "combination")) {
    leaderboard <- identical(shape, "leaderboard")
    fields <- c("shape", "entity", "seasons", "team_filter", if (leaderboard) c("measure", "ranking") else c("conditions", "logic", "grain"))
    incompatible <- setdiff(names(draft), fields)
    if (length(incompatible)) return(error("invalid_value", incompatible[[1]]))
    for (field in setdiff(fields, "team_filter")) if (!field %in% names(draft)) return(error("missing_field", field))
    entity <- get(draft, "entity")
    problem <- object_error(entity, "type", "entity")
    if (!is.null(problem)) return(problem)
    if (!"type" %in% names(entity)) return(error("missing_field", "entity.type"))
    type <- get(entity, "type")
    if (!string(type) || !type %in% (if (leaderboard) c("players", "teams") else "players")) return(error("invalid_value", "entity.type"))
    if (identical(type, "teams") && !identical(domain, "domestic")) return(error("invalid_value", "domain"))
    if (!is.list(catalog)) return(error("invalid_catalog", "catalog"))
    team_filter <- NULL
    if ("team_filter" %in% names(draft)) {
      if (identical(type, "teams")) return(error("invalid_value", "team_filter"))
      team <- get(draft, "team_filter")
      problem <- object_error(team, c("type", "name"), "team_filter")
      if (!is.null(problem)) return(problem)
      for (key in c("type", "name")) if (!key %in% names(team)) return(error("missing_field", paste0("team_filter.", key)))
      if (!identical(get(team, "type"), "team")) return(error("invalid_value", "team_filter.type"))
      if (!string(get(team, "name"))) return(error("invalid_type", "team_filter.name"))
      teams <- get(catalog, "teams")
      if (!is.data.frame(teams) || !all(c("id", "name") %in% names(teams)) || !is.numeric(teams$id) || !is.character(teams$name)) return(error("invalid_catalog", "catalog.teams"))
      matches <- which(!is.na(teams$name) & teams$name == get(team, "name"))
      if (!length(matches)) return(error("unavailable", "team_filter.name"))
      if (length(matches) != 1L) return(error("ambiguous", "team_filter.name"))
      id <- teams$id[[matches]]
      if (!integer_in(id, 1, .Machine$integer.max)) return(error("invalid_catalog", "catalog.teams"))
      team_filter <- list(type = "team", id = as.integer(id), name = teams$name[[matches]])
    }
    stat_field <- if (type == "teams") "team_stats" else "player_stats"
    observed <- get(catalog, stat_field)
    if (!is.character(observed) || anyNA(observed) || !is.character(get(catalog, "stats")) || anyNA(get(catalog, "stats"))) return(error("invalid_catalog", paste0("catalog.", stat_field)))
    valid_stat <- function(stat) string(stat) && stat %in% c("gain", "feeds", "goalAssists", "intercepts", "netPoints", "generalPlayTurnovers", "goals", "points") &&
      stat %in% observed && stat %in% get(catalog, "stats") &&
      (type == "teams" || stat %in% DEFAULT_PLAYER_STATS) &&
      !(type == "teams" && stat %in% c("points", "goals")) && !(domain == "international" && stat == "points")
    conditions <- NULL
    if (leaderboard) {
      measure <- get(draft, "measure")
      if (!valid_stat(measure)) return(error("unavailable", "measure"))
      ranking <- get(draft, "ranking")
      if (!string(ranking) || !ranking %in% c("highest", "lowest")) return(error("invalid_value", "ranking"))
      comparator <- threshold <- NULL
    } else {
      if (!identical(get(draft, "logic"), "AND")) return(error("invalid_value", "logic"))
      if (!identical(get(draft, "grain"), "match")) return(error("invalid_value", "grain"))
      conditions <- get(draft, "conditions")
      if (!is.list(conditions) || !is.null(names(conditions)) || length(conditions) < 2L || length(conditions) > 3L) return(error("invalid_value", "conditions"))
      for (i in seq_along(conditions)) {
        condition <- conditions[[i]]; field <- paste0("conditions.", i)
        problem <- object_error(condition, c("measure", "comparator", "threshold"), field)
        if (!is.null(problem)) return(problem)
        for (key in c("measure", "comparator", "threshold")) if (!key %in% names(condition)) return(error("missing_field", paste0(field, ".", key)))
        if (!valid_stat(get(condition, "measure"))) return(error("unavailable", paste0(field, ".measure")))
        if (!string(get(condition, "comparator")) || !get(condition, "comparator") %in% c(">", ">=", "<", "<=", "=")) return(error("invalid_value", paste0(field, ".comparator")))
        # JSON numbers beyond the interoperable integer range cannot be compared reliably.
        if (!integer_in(get(condition, "threshold"), 0, 2^53 - 1)) return(error("invalid_value", paste0(field, ".threshold")))
      }
      if (anyDuplicated(vapply(conditions, `[[`, character(1), "measure"))) return(error("invalid_value", "conditions"))
      measure <- conditions[[1]]$measure; comparator <- conditions[[1]]$comparator; threshold <- conditions[[1]]$threshold; ranking <- "highest"
    }
    available <- get(catalog, "seasons")
    if (!is.numeric(available) || !length(available) || !all(vapply(as.list(available), integer_in, logical(1), min = 1, max = .Machine$integer.max))) return(error("invalid_catalog", "catalog.seasons"))
    selection <- get(draft, "seasons")
    if (!is.list(selection) || !is.null(names(selection))) return(error("invalid_value", "seasons"))
    if (!length(selection) || length(selection) > (if (leaderboard) 1L else 20L) || !all(vapply(selection, integer_in, logical(1), min = 1, max = .Machine$integer.max))) return(error("invalid_value", "seasons"))
    seasons <- sort(vapply(selection, as.integer, integer(1)))
    if (anyDuplicated(seasons)) return(error("invalid_value", "seasons"))
    if (any(!seasons %in% available)) return(error("unavailable", "seasons"))
    return(list(status = "ok", plan = list(shape = shape, entity = list(type = type), entities = NULL,
      measure = measure, ranking = ranking, seasons = seasons, season_window = NULL,
      comparator = comparator, threshold = threshold, conditions = conditions, team_filter = team_filter,
      competition = NULL, grain = if (leaderboard) NULL else "match", opponent = NULL)))
  }
  wins <- identical(shape, "team_wins")
  if (wins) {
    incompatible <- setdiff(names(draft), c("shape", "entity", "opponent", "measure", "seasons", if (domain == "international") "competition"))
    if (length(incompatible)) return(error("invalid_value", incompatible[[1]]))
    for (field in c("entity", "opponent", "measure", "seasons")) {
      if (!field %in% names(draft)) return(error("missing_field", field))
    }
  }
  seasonal <- shape %in% c("trend", "comparison")
  group_threshold <- identical(shape, "threshold_count") && is.list(get(draft, "entity")) &&
    identical(get(get(draft, "entity"), "type"), "players")
  if (group_threshold) {
    incompatible <- setdiff(names(draft), c("shape", "entity", "measure", "comparator", "threshold", "grain", "seasons"))
    if (length(incompatible)) return(error("invalid_value", incompatible[[1]]))
    problem <- object_error(get(draft, "entity"), "type", "entity")
    if (!is.null(problem)) return(problem)
  }
  subject_field <- if (identical(shape, "comparison")) "entities" else "entity"
  for (field in c(subject_field, "measure")) {
    if (!field %in% names(draft)) return(error("missing_field", field))
  }
  if (seasonal) {
    international_comparison <- identical(domain, "international") && identical(shape, "comparison")
    permitted <- c("shape", subject_field, "measure", "seasons", "grain", if (shape == "comparison") "aggregation", if (international_comparison) "competition")
    incompatible <- setdiff(names(draft), permitted)
    if (length(incompatible)) return(error("invalid_value", incompatible[[1]]))
    for (field in c("seasons", "grain", if (shape == "comparison") "aggregation", if (international_comparison) "competition")) {
      if (!field %in% names(draft)) return(error("missing_field", field))
    }
    if (!identical(get(draft, "grain"), "season")) return(error("invalid_value", "grain"))
    aggregation <- if (shape == "comparison") get(draft, "aggregation") else NULL
    if (shape == "comparison" && (!string(aggregation) || !aggregation %in% c("total", "average"))) return(error("invalid_value", "aggregation"))
    ranking <- comparator <- threshold <- NULL
  } else if (wins) {
    ranking <- "highest"
    comparator <- threshold <- NULL
  } else if (identical(shape, "match_record")) {
    for (field in c("comparator", "threshold", "grain")) {
      if (field %in% names(draft)) return(error("invalid_value", field))
    }
    if (!"ranking" %in% names(draft)) return(error("missing_field", "ranking"))
    ranking <- get(draft, "ranking")
    if (!string(ranking)) return(error("invalid_type", "ranking"))
    if (!ranking %in% c("highest", "lowest")) return(error("invalid_value", "ranking"))
    comparator <- threshold <- NULL
  } else {
    if ("ranking" %in% names(draft)) return(error("invalid_value", "ranking"))
    for (field in c("comparator", "threshold", "grain")) {
      if (!field %in% names(draft)) return(error("missing_field", field))
    }
    comparator <- get(draft, "comparator")
    if (!string(comparator) || !comparator %in% c(">", ">=", "<", "<=", "=")) return(error("invalid_value", "comparator"))
    threshold <- get(draft, "threshold")
    if (!integer_in(threshold, 0, 1000000)) return(error("invalid_value", "threshold"))
    if (!identical(get(draft, "grain"), "match")) return(error("invalid_value", "grain"))
    ranking <- "highest"
  }
  if (!seasonal) {
    for (field in c("entities", "aggregation")) if (field %in% names(draft)) return(error("invalid_value", field))
    aggregation <- NULL
  }
  if (!is.list(catalog)) return(error("invalid_catalog", "catalog"))
  resolve_entity <- function(value, field, types) {
    problem <- object_error(value, c("type", "name"), field)
    if (!is.null(problem)) return(problem)
    for (key in c("type", "name")) {
      if (!key %in% names(value)) return(error("missing_field", paste0(field, ".", key)))
    }
    type <- get(value, "type")
    name <- get(value, "name")
    if (!string(type)) return(error("invalid_type", paste0(field, ".type")))
    if (!type %in% types) return(error("invalid_value", paste0(field, ".type")))
    if (!string(name)) return(error("invalid_type", paste0(field, ".name")))
    if (!nzchar(trimws(name))) return(error("invalid_value", paste0(field, ".name")))
    key <- if (identical(type, "player")) "players" else "teams"
    rows <- get(catalog, key)
    if (!is.data.frame(rows) || !all(c("id", "name", "aliases") %in% names(rows)) ||
        !is.character(rows[["name"]]) || !is.list(rows[["aliases"]]) || !is.numeric(rows[["id"]])) {
      return(error("invalid_catalog", paste0("catalog.", key)))
    }
    matches <- which(vapply(seq_len(nrow(rows)), function(i) {
      aliases <- c(rows[["name"]][[i]], rows[["aliases"]][[i]])
      is.character(aliases) && any(!is.na(aliases) & tolower(aliases) == tolower(name))
    }, logical(1)))
    if (!length(matches)) return(error("unavailable", paste0(field, ".name")))
    if (length(matches) > 1L) return(error("ambiguous", paste0(field, ".name")))
    i <- matches[[1]]
    id <- rows[["id"]][[i]]
    canonical <- rows[["name"]][[i]]
    if (!integer_in(id, 1, .Machine$integer.max) || !string(canonical) || !nzchar(trimws(canonical))) {
      return(error("invalid_catalog", paste0("catalog.", key)))
    }
    list(type = type, id = as.integer(id), name = canonical)
  }
  entities <- NULL
  if (identical(shape, "comparison")) {
    values <- get(draft, "entities")
    if (!is.list(values) || !is.null(names(values))) return(error("invalid_type", "entities"))
    if (!length(values) || length(values) > 2L || (international_comparison && length(values) != 2L)) return(error("invalid_value", "entities"))
    entities <- lapply(seq_along(values), function(i) resolve_entity(values[[i]], paste0("entities.", i), if (international_comparison) "team" else c("player", "team")))
    for (value in entities) if (!is.null(value$status)) return(value)
    if (length(unique(vapply(entities, `[[`, character(1), "type"))) != 1L ||
        anyDuplicated(vapply(entities, `[[`, integer(1), "id"))) return(error("invalid_value", "entities"))
    entity <- entities[[1]]
  } else if (group_threshold) {
    entity <- list(type = "players")
  } else {
    entity <- resolve_entity(get(draft, "entity"), "entity", if (wins || (seasonal && domain == "international")) "team" else if (shape == "threshold_count") "player" else c("player", "team"))
    if (!is.null(entity$status)) return(entity)
  }
  opponent <- NULL
  if ("opponent" %in% names(draft)) {
    opponent <- resolve_entity(get(draft, "opponent"), "opponent", "team")
    if (!is.null(opponent$status)) return(opponent)
    if (identical(entity$type, "team") && entity$id == opponent$id) return(error("conflicting_fields", "opponent"))
  }
  measure <- get(draft, "measure")
  if (!string(measure)) return(error("invalid_type", "measure"))
  if (!nzchar(trimws(measure))) return(error("invalid_value", "measure"))
  if (identical(entity$type, "team")) {
    if (!identical(measure, if (wins) "wins" else if (seasonal && domain == "international" && shape == "trend") "intercepts" else "team_match_score")) return(error("invalid_value", "measure"))
  } else {
    if (measure %in% c("team_match_score", "winning_margin", "wins")) return(error("invalid_value", "measure"))
    stats <- get(catalog, "player_stats")
    if (!is.character(stats) || anyNA(stats)) return(error("invalid_catalog", "catalog.player_stats"))
    if (group_threshold && (!measure %in% c("gain", "feeds", "goalAssists", "intercepts", "netPoints", "generalPlayTurnovers", "goals", "points") ||
        !is.character(get(catalog, "stats")) || !measure %in% get(catalog, "stats"))) return(error("unavailable", "measure"))
    if (!measure %in% c("points", "goals", "netPoints", "goalAssists", "feeds", "gain",
                        "deflections", "intercepts", "generalPlayTurnovers", "penalties") ||
        !measure %in% DEFAULT_PLAYER_STATS || !measure %in% stats ||
        (identical(measure, "points") && identical(domain, "international"))) {
      return(error("unavailable", "measure"))
    }
  }
  competition <- NULL
  if ("competition" %in% names(draft)) {
    value <- get(draft, "competition")
    if (!string(value)) return(error("invalid_type", "competition"))
    if (!nzchar(trimws(value)) || !identical(domain, "international")) return(error("invalid_value", "competition"))
    choices <- get(catalog, "competitions")
    if (!is.character(choices) || anyNA(choices)) return(error("invalid_catalog", "catalog.competitions"))
    matches <- which(tolower(choices) == tolower(value))
    if (!length(matches)) return(error("unavailable", "competition"))
    if (length(matches) > 1L) return(error("ambiguous", "competition"))
    competition <- choices[[matches]]
    if ((seasonal || wins) && !identical(value, competition)) return(error("unavailable", "competition"))
  }
  has_seasons <- "seasons" %in% names(draft)
  has_window <- "season_window" %in% names(draft)
  if (has_seasons && has_window) return(error("conflicting_fields", "season_window"))
  if (!has_seasons && !has_window) return(error("missing_field", "seasons"))
  valid_available <- function(x) is.numeric(x) && length(x) > 0L &&
    all(is.finite(x) & x >= 1 & x <= .Machine$integer.max & x == floor(x))
  available <- get(catalog, "seasons")
  if (!valid_available(available)) return(error("invalid_catalog", "catalog.seasons"))
  available <- sort(unique(as.integer(available)))
  archive_seasons <- available
  if (!is.null(competition)) {
    by_competition <- get(catalog, "competition_seasons")
    scoped <- if (is.list(by_competition)) get(by_competition, competition) else NULL
    if (!valid_available(scoped) || any(!scoped %in% available)) return(error("invalid_catalog", "catalog.competition_seasons"))
    available <- sort(unique(as.integer(scoped)))
  }
  season_window <- NULL
  scope <- NULL
  if (has_window) {
    window <- get(draft, "season_window")
    problem <- object_error(window, c("kind", "count"), "season_window")
    if (!is.null(problem)) return(problem)
    for (key in c("kind", "count")) {
      if (!key %in% names(window)) return(error("missing_field", paste0("season_window.", key)))
    }
    if (!identical(get(window, "kind"), "latest_available")) return(error("invalid_value", "season_window.kind"))
    count <- get(window, "count")
    if (!integer_in(count, 1, 20)) return(error("invalid_value", "season_window.count"))
    season_window <- list(kind = "latest_available", count = as.integer(count))
    seasons <- tail(available, as.integer(count))
  } else {
    selection <- get(draft, "seasons")
    if (is.list(selection) && !is.null(names(selection))) {
      if (seasonal || group_threshold || wins) return(error("invalid_value", "seasons"))
      problem <- object_error(selection, "kind", "seasons")
      if (!is.null(problem)) return(problem)
      if (!"kind" %in% names(selection)) return(error("missing_field", "seasons.kind"))
      if (!identical(get(selection, "kind"), "all_available")) return(error("invalid_value", "seasons.kind"))
      seasons <- available
      scope <- "all_available"
    } else {
      if (!is.list(selection)) return(error("invalid_type", "seasons"))
      if (!length(selection) || (seasonal && international_comparison && length(selection) != 1L) ||
          length(selection) > (if (seasonal) 10L else 20L) ||
          !all(vapply(selection, integer_in, logical(1), min = 1, max = .Machine$integer.max))) return(error("invalid_value", "seasons"))
      seasons <- sort(vapply(selection, as.integer, integer(1)))
      if (anyDuplicated(seasons)) return(error("invalid_value", "seasons"))
      if (any(!seasons %in% archive_seasons)) return(error("unavailable", "seasons"))
    }
  }
  if (identical(shape, "comparison") && length(entities) == 1L && length(seasons) < 2L) return(error("invalid_value", "seasons"))
  plan <- list(shape = shape, entity = entity, entities = entities, measure = measure, ranking = ranking,
    seasons = seasons, season_window = season_window, comparator = comparator, threshold = threshold,
    conditions = NULL, team_filter = NULL, competition = competition,
    grain = if (seasonal) "season" else if (wins) NULL else "match", opponent = opponent)
  if (!is.null(aggregation)) plan$aggregation <- aggregation
  if (!is.null(scope)) plan$scope <- scope
  list(status = "ok", plan = plan)
}
