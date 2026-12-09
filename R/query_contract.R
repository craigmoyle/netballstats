# Shared, validated intermediate representation for Ask the Stats requests.
# Raw question text deliberately never enters this object.

QUERY_CONTRACT_VERSION <- "1"
QUERY_CONTRACT_DOMESTIC_SHAPES <- c("count", "list", "record", "comparison", "trend", "combination")
QUERY_CONTRACT_INTERNATIONAL_SHAPES <- c("player_leaders", "team_leaders", "player_record", "team_wins")
QUERY_CONTRACT_FIELDS <- c(
  "contract_version", "domain", "shape", "subject_type", "subjects",
  "subject_id", "team_id", "opponent_id", "opponent_name", "stat",
  "ranking", "comparison", "threshold", "seasons", "filters",
  "logical_operator", "scope", "limit"
)

query_contract_is_percentage_stat <- function(stat) {
  stat <- as.character(stat)
  !is.na(stat) & (grepl("perc", stat, ignore.case = TRUE) | stat %in% c("timeInPossession", "missedShotConversion"))
}

query_contract_is_percentage_question <- function(question) {
  if (!is.character(question) || length(question) != 1L || is.na(question)) return(FALSE)
  text <- tolower(question)
  grepl("[%％]", text, perl = TRUE) ||
    grepl("\\b(per[[:space:]-]*cent(?:age)?s?|percent(?:age)?s?|proportions?|ratios?|fractions?|accuracy|conversion|goalshootingpercentage)\\b", text, perl = TRUE) ||
    (grepl("\\brate\\b", text) && grepl("\\b(shooting|scoring|goals?|gains?|turnovers?|wins?)\\b", text))
}

query_contract_error <- function(reason) {
  structure(
    list(status = "unsupported", reason = as.character(reason)[[1]]),
    class = "query_contract_error"
  )
}

query_contract_scalar <- function(value) {
  if (is.null(value) || !length(value) || all(is.na(value))) return(NULL)
  as.character(value[[1]])
}

query_contract_seasons <- function(seasons) {
  if (is.null(seasons) || !length(seasons) || all(is.na(seasons))) return(integer())
  values <- suppressWarnings(as.integer(seasons))
  sort(unique(values[!is.na(values)]))
}

query_contract_normalize_comparison <- function(value) {
  if (is.null(value) || !length(value) || is.na(value[[1]])) return(NULL)
  mapping <- c(gte = ">=", gt = ">", lte = "<=", lt = "<", eq = "=")
  raw <- as.character(value[[1]])
  if (raw %in% names(mapping)) unname(mapping[[raw]]) else raw
}

query_contract_filters <- function(filters) {
  if (is.null(filters) || !length(filters)) return(list())
  lapply(filters, function(filter) {
    if (!is.list(filter)) return(list())
    list(
      stat = query_contract_scalar(filter$stat),
      operator = query_contract_normalize_comparison(filter$operator),
      threshold = if (is.null(filter$threshold)) NULL else suppressWarnings(as.numeric(filter$threshold[[1]]))
    )
  })
}

query_contract <- function(
  domain, shape, subject_type = NULL, subjects = character(), subject_id = NULL,
  team_id = NULL, opponent_id = NULL, opponent_name = NULL, stat = NULL,
  ranking = "highest", comparison = NULL, threshold = NULL, seasons = integer(),
  filters = list(), logical_operator = NULL, scope = NULL, limit = 12L
) {
  value <- list(
    contract_version = QUERY_CONTRACT_VERSION,
    domain = query_contract_scalar(domain),
    shape = query_contract_scalar(shape),
    subject_type = query_contract_scalar(subject_type),
    subjects = unique(trimws(as.character(subjects)[!is.na(subjects) & nzchar(trimws(as.character(subjects)))])),
    subject_id = if (is.null(subject_id)) NULL else as.integer(subject_id[[1]]),
    team_id = if (is.null(team_id)) NULL else as.integer(team_id[[1]]),
    opponent_id = if (is.null(opponent_id)) NULL else as.integer(opponent_id[[1]]),
    opponent_name = query_contract_scalar(opponent_name),
    stat = query_contract_scalar(stat),
    ranking = query_contract_scalar(ranking) %||% "highest",
    comparison = query_contract_normalize_comparison(comparison),
    threshold = if (is.null(threshold)) NULL else suppressWarnings(as.numeric(threshold[[1]])),
    seasons = query_contract_seasons(seasons),
    filters = query_contract_filters(filters),
    logical_operator = if (is.null(logical_operator)) NULL else toupper(query_contract_scalar(logical_operator)),
    scope = query_contract_scalar(scope),
    limit = suppressWarnings(as.integer(limit[[1]]))
  )
  class(value) <- "query_contract"

  tryCatch({
    validate_query_contract(value)
    value
  }, error = function(error) query_contract_error(conditionMessage(error)))
}

validate_query_contract <- function(contract) {
  if (!is.list(contract) || !identical(class(contract), "query_contract")) {
    stop("Query contract must be created by query_contract().", call. = FALSE)
  }
  if (!setequal(names(contract), QUERY_CONTRACT_FIELDS)) {
    stop("Query contract fields are incomplete or unsupported.", call. = FALSE)
  }
  if (!identical(contract$contract_version, QUERY_CONTRACT_VERSION)) {
    stop("Unsupported query contract version.", call. = FALSE)
  }
  if (!contract$domain %in% c("domestic", "international")) {
    stop("Query domain must be domestic or international.", call. = FALSE)
  }
  allowed_shapes <- if (identical(contract$domain, "domestic")) {
    QUERY_CONTRACT_DOMESTIC_SHAPES
  } else {
    QUERY_CONTRACT_INTERNATIONAL_SHAPES
  }
  if (is.null(contract$shape)) stop("Shape is required.", call. = FALSE)
  if (!contract$shape %in% allowed_shapes) {
    stop("That question shape is not supported for this archive.", call. = FALSE)
  }
  if (!is.null(contract$stat) && !nzchar(contract$stat)) {
    stop("Stat is required.", call. = FALSE)
  }
  if (identical(contract$domain, "domestic") &&
      (any(query_contract_is_percentage_stat(contract$stat)) ||
       any(vapply(contract$filters, function(filter) any(query_contract_is_percentage_stat(filter$stat)), logical(1))))) {
    stop("Percentage statistics need a verified aggregation.", call. = FALSE)
  }
  if (!contract$ranking %in% c("highest", "lowest")) {
    stop("Ranking must be highest or lowest.", call. = FALSE)
  }
  if (length(contract$seasons) && any(contract$seasons < 2008L | contract$seasons > 2100L)) {
    stop("Seasons must be between 2008 and 2100.", call. = FALSE)
  }
  if (is.na(contract$limit) || contract$limit < 1L || contract$limit > 100L) {
    stop("Limit must be between 1 and 100.", call. = FALSE)
  }
  if (!is.null(contract$threshold) && is.na(contract$threshold)) {
    stop("Threshold must be numeric.", call. = FALSE)
  }
  if (xor(is.null(contract$comparison), is.null(contract$threshold))) {
    stop("A threshold requires a comparison and vice versa.", call. = FALSE)
  }
  if (!is.null(contract$comparison) && !contract$comparison %in% c(">=", ">", "<=", "<", "=")) {
    stop("Unsupported comparison operator.", call. = FALSE)
  }

  if (identical(contract$domain, "domestic")) {
    if (contract$shape %in% c("count", "list", "record")) {
      if (is.null(contract$stat)) stop("This domestic question needs a stat.", call. = FALSE)
      if (!contract$subject_type %in% c("player", "team", "players", "teams", "entity")) {
        stop("This domestic question needs a subject type.", call. = FALSE)
      }
      if (identical(contract$shape, "count") && is.null(contract$threshold) &&
          !contract$stat %in% c("wins", "losses", "draws", "ladderPosition")) {
        stop("Count questions need a numeric threshold.", call. = FALSE)
      }
      if (identical(contract$shape, "list") && is.null(contract$threshold) &&
          is.null(contract$opponent_id) && !length(contract$seasons)) {
        stop("List questions need a threshold, opponent, or season filter.", call. = FALSE)
      }
      if (identical(contract$shape, "record") && !contract$scope %in% c("match", "all_time", "season")) {
        stop("Record scope must be match, all_time, or season.", call. = FALSE)
      }
    } else if (identical(contract$shape, "comparison")) {
      if (length(contract$subjects) != 2L || is.null(contract$stat) || length(contract$seasons) != 1L) {
        stop("Comparison needs two subjects, one stat, and one season.", call. = FALSE)
      }
    } else if (identical(contract$shape, "trend")) {
      if (length(contract$subjects) != 1L || is.null(contract$stat)) {
        stop("Trend needs one subject and one stat.", call. = FALSE)
      }
    } else if (identical(contract$shape, "record")) {
      if (is.null(contract$stat)) stop("Record needs a stat.", call. = FALSE)
    } else if (identical(contract$shape, "combination")) {
      if (!length(contract$filters) || !contract$logical_operator %in% c("AND", "OR")) {
        stop("Combination needs filters and AND/OR logic.", call. = FALSE)
      }
      if (length(contract$seasons) > 1L) stop("Combination supports one season.", call. = FALSE)
      for (filter in contract$filters) {
        if (is.null(filter$stat) || is.null(filter$operator) || is.null(filter$threshold) ||
            !filter$operator %in% c(">=", ">", "<=", "<", "=") || is.na(filter$threshold)) {
          stop("Each combination filter needs a stat, comparison, and numeric threshold.", call. = FALSE)
        }
      }
    }
  } else {
    if (identical(contract$shape, "player_leaders")) {
      if (is.null(contract$stat)) stop("Player leaders needs a stat.", call. = FALSE)
    } else if (identical(contract$shape, "team_leaders")) {
      if (is.null(contract$stat)) stop("Team leaders needs a stat.", call. = FALSE)
    } else if (identical(contract$shape, "player_record")) {
      if (is.null(contract$stat) || is.na(contract$subject_id)) stop("Player record needs a player and stat.", call. = FALSE)
    } else if (identical(contract$shape, "team_wins")) {
      if (is.na(contract$opponent_id)) stop("Team wins needs an identified opponent.", call. = FALSE)
    }
  }

  invisible(TRUE)
}

query_contract_from_domestic_preview <- function(preview, limit = 12L) {
  parsed <- preview$parsed %||% list()
  shape <- query_contract_scalar(preview$shape)
  legacy_ranked_list <- identical(shape, "list") && !is.null(parsed$ranking)
  named_record <- identical(shape, "record") && length(parsed$subjects)
  if (isTRUE(shape %in% c("highest", "lowest")) || legacy_ranked_list || named_record) {
    shape <- "record"
    scope <- "match"
  } else {
    scope <- if (identical(shape, "record")) parsed$scope %||% if (length(parsed$seasons)) "season" else "all_time" else NULL
  }

  subject <- query_contract_scalar(parsed$subject)
  subjects <- if (length(parsed$subjects)) as.character(unlist(parsed$subjects)) else if (!is.null(parsed$subject)) as.character(parsed$subject) else character()
  subject_type <- if (identical(subject, "players")) "players" else if (identical(subject, "teams")) "teams" else if (!is.null(subject) || (identical(shape, "record") && length(subjects))) "entity" else if (identical(shape, "record")) "players" else NULL
  seasons <- if (!is.null(parsed$seasons)) parsed$seasons else parsed$season
  comparison <- if (!is.null(parsed$comparison)) parsed$comparison else NULL
  threshold <- parsed$threshold %||% NULL
  ranking <- if (identical(preview$shape, "lowest") || identical(parsed$operator, "lowest") || identical(parsed$ranking, "lowest")) "lowest" else "highest"

  query_contract(
    domain = "domestic",
    shape = shape,
    subject_type = subject_type,
    subjects = subjects,
    stat = parsed$stat,
    ranking = ranking,
    comparison = comparison,
    threshold = threshold,
    seasons = seasons,
    filters = parsed$filters,
    logical_operator = parsed$logical_operator %||% if (length(parsed$filters)) "AND" else NULL,
    scope = scope,
    limit = limit
  )
}

query_contract_from_domestic_builder <- function(body, limit = 12L) {
  shape <- query_contract_scalar(body$shape)
  ranking <- if (identical(shape, "lowest")) "lowest" else "highest"
  if (isTRUE(shape %in% c("highest", "lowest"))) shape <- "record"
  subjects <- if (is.null(body$subjects) || !length(body$subjects) || all(is.na(body$subjects))) {
    character()
  } else {
    as.character(unlist(body$subjects))
  }
  subject <- query_contract_scalar(body$subject)
  if (!length(subjects) && !is.null(subject)) subjects <- subject
  seasons <- if (is.null(body$seasons) || !length(body$seasons) || all(is.na(body$seasons))) {
    integer()
  } else {
    body$seasons
  }
  scope <- if (identical(shape, "record")) {
    if (length(subjects)) "match" else if (length(seasons) == 1L) "season" else "all_time"
  } else NULL
  subject_type <- query_contract_scalar(body$subject_type)
  if (is.null(subject_type)) {
    subject_type <- if (isTRUE(shape %in% c("count", "list", "record", "comparison", "trend")) && length(subjects)) "entity" else if (identical(shape, "list")) "players" else if (identical(shape, "record")) "player" else NULL
  }

  query_contract(
    domain = "domestic",
    shape = shape,
    subject_type = subject_type,
    subjects = subjects,
    stat = body$stat,
    ranking = ranking,
    seasons = seasons,
    filters = body$filters,
    logical_operator = body$logical_operator,
    scope = scope,
    limit = body$limit %||% limit
  )
}

query_contract_from_simple_intent <- function(intent, limit = NULL) {
  shape <- if (intent$intent_type %in% c("highest", "lowest")) "record" else intent$intent_type
  query_contract(
    domain = "domestic",
    shape = shape,
    subject_type = intent$subject_type,
    subjects = intent$player_name %||% intent$team_name %||% character(),
    subject_id = intent$player_id,
    team_id = intent$team_id,
    opponent_id = intent$opponent_id,
    opponent_name = intent$opponent_name,
    stat = intent$stat,
    ranking = if (identical(intent$intent_type, "lowest")) "lowest" else "highest",
    comparison = intent$comparison,
    threshold = intent$threshold,
    seasons = intent$seasons,
    scope = if (identical(shape, "record")) "match" else NULL,
    limit = limit %||% intent$limit %||% 12L
  )
}

resolve_query_contract_subject <- function(conn, contract) {
  if (inherits(contract, "query_contract_error") || !identical(contract$subject_type, "entity") || !length(contract$subjects)) {
    return(contract)
  }
  resolved <- resolve_query_subject(conn, contract$subjects[[1]])
  if (!is.list(resolved) || !identical(resolved$status, "supported")) {
    return(query_contract_error(resolved$reason %||% "I could not confidently resolve that subject."))
  }

  query_contract(
    domain = contract$domain,
    shape = contract$shape,
    subject_type = resolved$subject_type,
    subjects = resolved$player_name %||% resolved$team_name %||% character(),
    subject_id = resolved$player_id,
    team_id = resolved$team_id,
    opponent_id = contract$opponent_id,
    opponent_name = contract$opponent_name,
    stat = contract$stat,
    ranking = contract$ranking,
    comparison = contract$comparison,
    threshold = contract$threshold,
    seasons = contract$seasons,
    filters = contract$filters,
    logical_operator = contract$logical_operator,
    scope = contract$scope,
    limit = contract$limit
  )
}

query_contract_to_simple_intent <- function(contract, question = "") {
  if (inherits(contract, "query_contract_error")) return(contract)
  intent_type <- if (identical(contract$shape, "record")) contract$ranking else contract$shape
  query_stat <- if (isTRUE(exists("query_stat_label", mode = "function"))) query_stat_label(contract$stat) else contract$stat
  comparison <- if (is.null(contract$comparison)) NULL else names(c(gte = ">=", gt = ">", lte = "<=", lt = "<", eq = "="))[match(contract$comparison, c(">=", ">", "<=", "<", "="))]
  list(
    status = "supported",
    question = question,
    intent_type = intent_type,
    subject_type = contract$subject_type,
    player_id = if (contract$subject_type %in% c("player", "players")) contract$subject_id else NULL,
    player_name = if (identical(contract$subject_type, "player") && length(contract$subjects)) contract$subjects[[1]] else NULL,
    team_id = contract$team_id,
    team_name = if (identical(contract$subject_type, "team") && length(contract$subjects)) contract$subjects[[1]] else NULL,
    stat = contract$stat,
    stat_label = query_stat,
    comparison = comparison,
    comparison_label = if (is.null(comparison)) NULL else query_comparison_label(comparison),
    threshold = contract$threshold,
    opponent_id = contract$opponent_id,
    opponent_name = contract$opponent_name,
    seasons = contract$seasons,
    season = if (length(contract$seasons) == 1L) contract$seasons[[1]] else NULL,
    limit = contract$limit
  )
}
