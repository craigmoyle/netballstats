ask_stats_normalize_text <- function(value) {
  value <- tolower(trimws(as.character(value %||% "")[[1]]))
  value <- gsub("'s\\b", "", value, perl = TRUE)
  value <- gsub("<=", " at most ", value, fixed = TRUE)
  value <- gsub(">=", " at least ", value, fixed = TRUE)
  value <- gsub("<", " less than ", value, fixed = TRUE)
  value <- gsub(">", " more than ", value, fixed = TRUE)
  value <- gsub("=", " exactly ", value, fixed = TRUE)
  value <- gsub("(?<=\\d)\\s*\\+", " or more ", value, perl = TRUE)
  value <- gsub("(?<=\\d)[–—-](?=\\d)", " through ", value, perl = TRUE)
  value <- gsub("[^a-z0-9]+", " ", value)
  trimws(gsub("\\s+", " ", value))
}

ask_stats_contains_phrase <- function(text, phrase) {
  phrase <- ask_stats_normalize_text(phrase)
  if (!nzchar(phrase)) return(FALSE)
  grepl(paste0("(^| )", gsub(" ", " +", phrase, fixed = TRUE), "($| )"), text, perl = TRUE)
}

ask_stats_match_catalog_entities <- function(text, rows, type, exact = FALSE) {
  if (is.null(rows) || !is.data.frame(rows) || !nrow(rows)) return(list())
  if (exact) text <- sub("^the ", "", trimws(text))
  matches <- list()
  for (index in seq_len(nrow(rows))) {
    name <- as.character(rows$name[[index]])
    aliases <- unique(c(name, rows$aliases[[index]]))
    aliases <- unique(vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1)))
    for (alias in aliases[nzchar(aliases)]) {
      pattern <- if (exact) paste0("^", gsub(" ", " +", alias, fixed = TRUE), "$") else paste0("(?<![a-z0-9])", gsub(" ", " +", alias, fixed = TRUE), "(?![a-z0-9])")
      positions <- gregexpr(pattern, text, perl = TRUE)[[1]]
      if (positions[[1]] < 0L) next
      for (i in seq_along(positions)) {
        matches[[length(matches) + 1L]] <- list(
          entity = list(type = type, id = as.integer(rows$id[[index]]), name = name),
          position = as.integer(positions[[i]]), end = as.integer(positions[[i]] + attr(positions, "match.length")[[i]] - 1L)
        )
      }
    }
  }
  if (!length(matches)) return(list())
  # A shorter alias inside a longer name is not a separate subject; equal spans remain ambiguous.
  contained <- vapply(matches, function(hit) any(vapply(matches, function(other) {
    other$position <= hit$position && other$end >= hit$end &&
      (other$position < hit$position || other$end > hit$end)
  }, logical(1))), logical(1))
  matches <- matches[!contained]
  matches <- matches[order(vapply(matches, `[[`, integer(1), "position"))]
  unique_ids <- !duplicated(vapply(matches, function(candidate) candidate$entity$id, integer(1)))
  lapply(matches[unique_ids], `[[`, "entity")
}

ask_stats_comparison_ambiguity <- function(text, catalog) {
  versus <- regmatches(text, regexec("^(?:compare |was )?(.+?)\\s+(?:versus|vs|better than)\\s+(.+?)(?:\\s+(?:in|on|across|for|by|during)\\b|$)", text, perl = TRUE))[[1]]
  comparison <- regmatches(text, regexec("^compare (.+?)(?:\\s+(?:in|on|across|for|by|during)\\b|$)", text, perl = TRUE))[[1]]
  parts <- if (length(versus) > 2L) versus[2:3] else if (length(comparison) > 1L) {
    # Try each separator as the subject boundary; a name can itself contain "and" or "with".
    starts <- gregexpr("\\s+(?:and|with)\\s+", comparison[[2]], perl = TRUE)[[1]]
    if (starts[[1]] < 0L) comparison[[2]] else c(comparison[[2]], unlist(lapply(seq_along(starts), function(i) {
      c(substr(comparison[[2]], 1L, starts[[i]] - 1L),
        substring(comparison[[2]], starts[[i]] + attr(starts, "match.length")[[i]]))
    })))
  } else character()
  stripped <- sub("\\s+(?:(?:average|highest|lowest|total|match|game)\\s+)*(?:net ?points|points|goals|scores?|intercepts|gains?|feeds|goal assists)\\b.*$", "", parts, perl = TRUE)
  rows <- catalog$players
  if (is.null(rows) || !is.data.frame(rows) || !nrow(rows)) return(list())
  aliases <- lapply(seq_len(nrow(rows)), function(i) unique(c(as.character(rows$name[[i]]), rows$aliases[[i]])))
  values <- unlist(aliases, use.names = FALSE)
  owners <- rep(seq_len(nrow(rows)), lengths(aliases))
  keep <- !is.na(values) & nzchar(values)
  values <- vapply(values[keep], ask_stats_normalize_text, character(1))
  owners <- owners[keep]
  for (part in unique(c(parts, stripped))) {
    indices <- unique(owners[values == sub("^the ", "", trimws(part))])
    if (length(indices) < 2L) next
    matches <- ask_stats_match_catalog_entities(part, rows[indices, , drop = FALSE], "player", exact = TRUE)
    if (length(matches) > 1L) return(matches)
  }
  list()
}

ask_stats_find_entities <- function(text, catalog) {
  players <- ask_stats_match_catalog_entities(text, catalog$players, "player")
  teams <- ask_stats_match_catalog_entities(text, catalog$teams, "team")
  group_text <- text
  for (rows in list(catalog$players, catalog$teams)) {
    if (is.null(rows) || !is.data.frame(rows) || !nrow(rows)) next
    aliases <- unique(c(as.character(rows$name), unlist(rows$aliases, use.names = FALSE)))
    aliases <- aliases[!is.na(aliases) & grepl("\\b(?:players?|teams?)\\b", aliases, ignore.case = TRUE, perl = TRUE)]
    aliases <- vapply(aliases, ask_stats_normalize_text, character(1))
    aliases <- aliases[grepl(" ", aliases, fixed = TRUE)]
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      group_text <- gsub(paste0("\\b", ask_stats_escape_regex(alias), "\\b"), " ", group_text, perl = TRUE)
    }
  }
  group_type <- if (ask_stats_contains_phrase(group_text, "players") || ask_stats_contains_phrase(group_text, "player")) {
    "players"
  } else if (ask_stats_contains_phrase(group_text, "teams") || ask_stats_contains_phrase(group_text, "team")) {
    "teams"
  } else if (grepl("^who\\b", text)) {
    "players"
  } else {
    NULL
  }

  comparison <- grepl("\\b(compare|versus|vs|better than)\\b", text)
  if (comparison) {
    ambiguous <- ask_stats_comparison_ambiguity(text, catalog)
    if (length(ambiguous)) return(list(ambiguous = TRUE, candidates = ambiguous))
  }
  relation <- grepl("\\b(against|beat|beats|beating)\\b", text) && !comparison
  if (relation) {
    subject_text <- sub("\\b(?:against|beat|beats|beating)\\b.*$", "", text)
    opponent_text <- sub("^.*?\\b(?:against|beat|beats|beating)\\s+", "", text)
    subjects <- c(ask_stats_match_catalog_entities(subject_text, catalog$players, "player"),
                  ask_stats_match_catalog_entities(subject_text, catalog$teams, "team"))
    opponent_text <- sub("\\s+(?:in|from|across|during|by|for|with|when|where)\\b.*$", "", opponent_text, perl = TRUE)
    opponents <- ask_stats_match_catalog_entities(opponent_text, catalog$teams, "team", exact = TRUE)
    if (length(subjects) > 1L) return(list(ambiguous = TRUE, candidates = subjects))
    if (length(opponents) > 1L) return(list(ambiguous = TRUE, candidates = opponents))
    return(list(entity = if (length(subjects)) subjects[[1]] else NULL, entities = subjects,
                group_type = group_type, opponent = if (length(opponents)) opponents[[1]] else NULL,
                unresolved_opponent = !length(opponents)))
  }

  if (comparison && length(teams) && identical(group_type, "players")) {
    return(list(entity = NULL, entities = list(), group_type = "players", team_filter = teams[[1]]))
  }
  matches <- c(players, teams)
  if (length(matches) > 1L && !comparison) {
    return(list(ambiguous = TRUE, candidates = matches, entities = matches, group_type = group_type))
  }

  list(
    entity = if (length(matches)) matches[[1]] else NULL,
    entities = matches,
    group_type = group_type,
    team_filter = if (identical(group_type, "players") && length(teams)) teams[[1]] else NULL
  )
}

ask_stats_find_measure <- function(text, domain, entity, group_type, catalog) {
  if (grepl("\\b(wins?|won|beat|beats|beating|victories)\\b", text)) return("wins")
  if (ask_stats_contains_phrase(text, "netpoints") || ask_stats_contains_phrase(text, "net points") || ask_stats_contains_phrase(text, "net point")) return("netPoints")
  if (ask_stats_contains_phrase(text, "general play turnovers") || ask_stats_contains_phrase(text, "turnovers")) return("generalPlayTurnovers")
  if (ask_stats_contains_phrase(text, "goal assists") || ask_stats_contains_phrase(text, "assists")) return("goalAssists")
  if (ask_stats_contains_phrase(text, "intercepts") || ask_stats_contains_phrase(text, "interceptions")) return("intercepts")
  if (ask_stats_contains_phrase(text, "feeds")) return("feeds")
  if (ask_stats_contains_phrase(text, "gains") || ask_stats_contains_phrase(text, "gain")) return("gain")
  if (ask_stats_contains_phrase(text, "winning margin") || ask_stats_contains_phrase(text, "margin") || grepl("\\bdecided by\\b", text)) return("winning_margin")

  says_goals <- grepl("\\bgoals?\\b", text)
  says_score <- grepl("\\bscores?\\b|\\bpoints?\\b|\\bscored\\b", text)
  if (!says_goals && !says_score) return(NULL)

  is_team <- !is.null(entity) && identical(entity$type, "team") || identical(group_type, "teams")
  if (says_goals) return("goals")
  if (is_team) return("team_match_score")
  if (!is.null(entity) && identical(entity$type, "player") || identical(group_type, "players")) return("points")
  NULL
}

ask_stats_relative_season_window <- function(text) {
  if (ask_stats_contains_phrase(text, "latest season") || ask_stats_contains_phrase(text, "last season") ||
      ask_stats_contains_phrase(text, "latest available season")) {
    return(list(kind = "latest_available", count = 1L))
  }
  relative <- regmatches(text, regexec("\\b(?:past|last|latest)\\s+(one|two|three|four|five|six|seven|eight|nine|ten|[0-9]+)\\s+(?:years?|seasons?)\\b", text, perl = TRUE))[[1]]
  if (length(relative) < 2L) return(NULL)
  words <- c(one = 1L, two = 2L, three = 3L, four = 4L, five = 5L, six = 6L, seven = 7L, eight = 8L, nine = 9L, ten = 10L)
  count <- if (relative[[2]] %in% names(words)) words[[relative[[2]]]] else suppressWarnings(as.integer(relative[[2]]))
  if (is.na(count) || count < 1L || count > 20L) return(NULL)
  list(kind = "latest_available", count = count)
}

ask_stats_seasons <- function(text, available_seasons, competition = NULL, competition_seasons = NULL) {
  available <- sort(unique(as.integer(available_seasons)))
  available <- available[!is.na(available)]
  relative <- ask_stats_relative_season_window(text)
  explicit <- regmatches(text, gregexpr("\\b[12][0-9]{3}\\b", text, perl = TRUE))[[1]]
  requested <- sort(unique(as.integer(explicit)))
  calendar_year <- grepl("\\b(?:last|previous) year\\b", text)
  relative_text <- gsub("\\b(?:last|previous) year\\b", " ", text)
  has_relative <- grepl("\\b(past|last|latest)\\b.*\\b(years?|seasons?)\\b", relative_text)
  if (calendar_year && (length(requested) || !is.null(relative))) return(list(error = "season_not_in_archive"))
  if (has_relative && is.null(relative)) return(list(error = "season_not_in_archive"))
  if (length(requested) && !is.null(relative)) return(list(error = "season_not_in_archive"))
  if (length(requested) && any(!requested %in% available)) return(list(error = "season_not_in_archive"))

  if (!is.null(relative)) {
    if (!is.null(competition) && !is.null(competition_seasons[[competition]])) {
      available <- intersect(available, as.integer(competition_seasons[[competition]]))
    } else if (!is.null(competition)) {
      return(list(error = "competition_seasons_unavailable"))
    }
    if (!length(available)) return(list(error = "season_not_in_archive"))
    return(list(seasons = tail(available, relative$count)))
  }
  if (length(requested)) {
    if (grepl("\\b(before|after|until)\\b|\\b[12][0-9]{3}\\s+(?:to|through)\\s+[0-9]{1,3}\\b", text, perl = TRUE)) return(list(error = "season_not_in_archive"))
    range <- regmatches(text, regexec("\\b([12][0-9]{3})\\s+(?:to|through|and)\\s+([12][0-9]{3})\\b", text, perl = TRUE))[[1]]
    is_range <- length(range) > 2L && (grepl("\\b(?:from|between)\\s+[12][0-9]{3}", text) || grepl("\\b[12][0-9]{3}\\s+(?:to|through)\\s+[12][0-9]{3}", text))
    is_since <- grepl("\\b(?:since|from)\\s+[12][0-9]{3}\\b.*\\b(?:onward|onwards|on)\\b|\\bsince\\s+[12][0-9]{3}\\b|\\b[12][0-9]{3}\\s+(?:onward|onwards)\\b", text, perl = TRUE)
    if (is_range && (length(requested) != 2L || as.integer(range[[2]]) > as.integer(range[[3]])) || is_since && length(requested) != 1L) return(list(error = "season_not_in_archive"))
    if (is_range) requested <- available[available >= min(requested) & available <= max(requested)]
    if (is_since) requested <- available[available >= requested[[1]]]
    if (!length(requested) || any(!requested %in% available)) return(list(error = "season_not_in_archive"))
    return(list(seasons = requested))
  }
  list(seasons = integer())
}

ask_stats_escape_regex <- function(value) {
  gsub("([][{}()+*^$|\\\\?.])", "\\\\\\\\1", value, perl = TRUE)
}

ask_stats_comparator_pattern <- paste(
  "no more than|not more than|less than or equal to|fewer than or equal to|",
  "no fewer than|not fewer than|no less than|not less than|greater than or equal to|more than or equal to|",
  "more than|over|above|at least|at most|up to|less than|fewer than|under|exactly", sep = ""
)

ask_stats_comparator <- function(phrase = "", suffix = "") {
  value <- paste(phrase, suffix)
  if (grepl("no more than|not more than|less than or equal to|fewer than or equal to|at most|up to|or fewer|or less", value)) return("<=")
  if (grepl("no fewer than|not fewer than|no less than|not less than|greater than or equal to|more than or equal to|at least|or more", value)) return(">=")
  if (grepl("more than|over|above", value)) return(">")
  if (grepl("less than|fewer than|under", value)) return("<")
  if (grepl("exactly", value)) return("=")
  ">="
}

if (!exists("STAT_ALIAS_DEFINITIONS", inherits = TRUE)) {
  alias_candidates <- c(file.path("R", "stat_aliases.R"), file.path("..", "R", "stat_aliases.R"))
  alias_path <- alias_candidates[file.exists(alias_candidates)][1]
  if (!is.na(alias_path)) source(alias_path, local = TRUE)
}

# Ask keeps a narrower threshold vocabulary because extra modifiers are treated as constraints.
ask_stats_stat_aliases <- list(
  netPoints = c("net points", "net point", "netpoints"),
  generalPlayTurnovers = c("general play turnovers", "turnovers"),
  goalAssists = c("goal assists", "goalassists", "assists"),
  intercepts = c("intercepts", "interceptions"),
  feeds = c("feeds"),
  gain = c("gains", "gain"),
  goals = c("goals", "goal"),
  points = c("points", "point", "pts", "score", "scores", "scored")
)
shared_aliases <- unique(unlist(lapply(STAT_ALIAS_DEFINITIONS, function(definition) definition$aliases %||% character()), use.names = FALSE))
if (!all(unlist(ask_stats_stat_aliases, use.names = FALSE) %in% shared_aliases)) {
  stop("Ask aliases must come from the shared stat alias table.", call. = FALSE)
}

ask_stats_threshold_conditions <- function(text, domain, entity, group_type, catalog) {
  stat_aliases <- ask_stats_stat_aliases
  found <- list()
  team_question <- (!is.null(entity) && identical(entity$type, "team")) || identical(group_type, "teams")

  for (stat in names(stat_aliases)) {
    if (!stat %in% catalog$stats && !(identical(stat, "points") && team_question)) next
    for (alias in stat_aliases[[stat]]) {
      if (alias %in% c("score", "scores", "scored")) next
      escaped <- ask_stats_escape_regex(alias)
      if (alias %in% c("point", "points")) escaped <- paste0("(?<!net )", escaped)
      number_pattern <- "[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten"
      patterns <- c(
        paste0("(?:\\b(", ask_stats_comparator_pattern, ")\\s+)?(", number_pattern, ")\\s*(\\+|or more|or fewer|or less)?\\s+", escaped, "\\b"),
        paste0("\\b", escaped, "\\s+(?:\\b(", ask_stats_comparator_pattern, ")\\s+)?(", number_pattern, ")(?:\\s+(or more|or fewer|or less))?\\b")
      )
      for (pattern_index in seq_along(patterns)) {
        starts <- gregexpr(patterns[[pattern_index]], text, perl = TRUE)[[1]]
        if (starts[[1]] < 0L) next
        lengths <- attr(starts, "match.length")
        for (i in seq_along(starts)) {
          start <- starts[[i]]
          matched_text <- substr(text, start, start + lengths[[i]] - 1L)
          match <- regmatches(matched_text, regexec(patterns[[pattern_index]], matched_text, perl = TRUE))[[1]]
          prefix <- match[[2]]
          number <- match[[3]]
          suffix <- match[[4]]
          if (pattern_index == 1L && !nzchar(suffix)) {
            after_match <- substring(text, start + lengths[[i]])
            trailing <- regmatches(after_match, regexec("^\\s+(or more|or fewer|or less)\\b", after_match, perl = TRUE))[[1]]
            if (length(trailing) > 1L) suffix <- trailing[[2]]
          }
          words <- c(zero = 0, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10)
          threshold <- if (number %in% names(words)) unname(words[[number]]) else suppressWarnings(as.numeric(number))
          mapped_stat <- if (identical(stat, "points") && team_question) "team_match_score" else stat
          comparator <- if (!nzchar(prefix) && !nzchar(suffix) || nzchar(prefix) && nzchar(suffix) && ask_stats_comparator(prefix) != ask_stats_comparator(suffix)) NA_character_ else ask_stats_comparator(prefix, suffix)
          candidate <- list(position = start, end = start + lengths[[i]] - 1L, measure = mapped_stat, comparator = comparator, threshold = threshold)
          duplicate <- any(vapply(found, function(other) identical(other$measure, candidate$measure) &&
            identical(other$comparator, candidate$comparator) && identical(other$threshold, candidate$threshold) &&
            other$position <= candidate$end && candidate$position <= other$end, logical(1)))
          if (!duplicate) found[[length(found) + 1L]] <- candidate
        }
      }
    }
  }
  if (!length(found)) return(list())
  contained <- vapply(seq_along(found), function(i) {
    any(vapply(seq_along(found), function(j) {
      i != j && found[[i]]$measure != found[[j]]$measure &&
        found[[j]]$position <= found[[i]]$position && found[[j]]$end > found[[i]]$end
    }, logical(1)))
  }, logical(1))
  found <- found[!contained]
  found[order(vapply(found, `[[`, integer(1), "position"))]
}

ask_stats_mentioned_measures <- function(text, catalog, measure, entity, group_type) {
  aliases <- c(ask_stats_stat_aliases, list(wins = c("wins", "win", "won", "beat", "beats", "beating", "victories"),
    winning_margin = c("winning margin", "margin", "decided by")))
  for (stat in unique(c(catalog$stats, "penalties", "deflections", "rebounds", "pickups"))) {
    if (stat %in% names(aliases)) next
    spaced <- tolower(gsub("([a-z0-9])([A-Z])", "\\1 \\2", gsub("_", " ", stat), perl = TRUE))
    singular <- if (grepl("ies$", spaced)) sub("ies$", "y", spaced) else sub("s$", "", spaced)
    aliases[[stat]] <- unique(c(tolower(stat), spaced, singular, paste0(spaced, "s")))
  }
  phrases <- unlist(aliases, use.names = FALSE)
  measures <- rep(names(aliases), lengths(aliases))
  order <- order(nchar(phrases), decreasing = TRUE)
  phrases <- phrases[order]
  measures <- measures[order]
  pattern <- paste0("\\b(?:", paste(vapply(phrases, ask_stats_escape_regex, character(1)), collapse = "|"), ")\\b")
  matches <- regmatches(text, gregexpr(pattern, text, perl = TRUE))[[1]]
  mentioned <- unique(measures[match(matches, phrases)])
  team_question <- (!is.null(entity) && identical(entity$type, "team")) || identical(group_type, "teams")
  if (team_question) mentioned[mentioned == "points"] <- "team_match_score"
  if (identical(measure, "winning_margin")) mentioned[mentioned %in% c("points", "team_match_score")] <- "winning_margin"
  unique(mentioned)
}

ask_stats_threshold <- function(text) {
  number <- "zero|one|two|three|four|five|six|seven|eight|nine|ten|[0-9]+"
  pattern <- paste0("\\b(", ask_stats_comparator_pattern, ")\\s+(", number, ")|\\b(", number, ")\\s*(or more|or fewer|or less)")
  matches <- regmatches(text, regexec(pattern, text, perl = TRUE))[[1]]
  if (length(matches) < 2L) return(NULL)
  phrase <- if (nzchar(matches[[2]])) matches[[2]] else matches[[5]]
  token <- if (nzchar(matches[[3]])) matches[[3]] else matches[[4]]
  words <- c(zero = 0, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10)
  value <- if (token %in% names(words)) unname(words[[token]]) else suppressWarnings(as.numeric(token))
  list(comparator = ask_stats_comparator(phrase), threshold = value)
}

ask_stats_find_competition <- function(text, competitions = character()) {
  if (is.null(competitions) || !length(competitions)) return(NULL)
  matches <- unique(Filter(function(name) {
    aliases <- c(name, sub("^Netball ", "", name, ignore.case = TRUE))
    any(vapply(aliases, function(alias) ask_stats_contains_phrase(text, alias), logical(1)))
  }, competitions))
  if (length(matches) == 1L) matches[[1]] else NULL
}

ask_stats_unsupported_reason <- function(text) {
  if (grepl("\\b(predict|will win|tomorrow|next season)\\b", text)) {
    if (grepl("\\bpredict\\b", text) && grepl("\\b(against|versus|vs)\\b", text) &&
        grepl("\\b(tomorrow|next season)\\b", text)) return("future_fixture_prediction_not_in_archive")
    return("prediction_not_in_archive")
  }
  if (grepl("\\b(why did|caused|cause|because of)\\b", text)) return("causation_not_established")
  if (grepl("\\bunfair\\b", text)) return("judgement_not_in_archive")
  if (grepl("\\binjury\\b", text)) return("live_medical_data_not_in_archive")
  if (grepl("\\binstagram\\b", text)) return("external_source_not_in_archive")
  if (grepl("\\bculture\\b", text)) return("subjective_concept_not_in_archive")
  NULL
}

ask_stats_unresolved_subject <- function(question, text, catalog) {
  has_entity <- function(part) {
    length(ask_stats_match_catalog_entities(part, catalog$players, "player", exact = TRUE)) +
      length(ask_stats_match_catalog_entities(part, catalog$teams, "team", exact = TRUE)) > 0L
  }
  possessive <- gsub("(?<=s)'|(?:'s\\b)", " possessive ", tolower(question), perl = TRUE)
  possessive <- ask_stats_normalize_text(possessive)
  if (grepl("\\bpossessive\\b", possessive)) {
    subject <- trimws(sub("\\bpossessive\\b.*$", "", possessive))
    subject <- sub("^(?:what (?:was|is|were)|show|compare|break down)\\s+", "", subject, perl = TRUE)
    if (!has_entity(subject) && !grepl("\\b(player|players|team|teams)\\s*$", subject)) return(TRUE)
  }
  subject <- regmatches(text, regexec("\\bdid\\s+(.+?)\\s+(?:record|recorded|score|scored|have|had|beat|beats|win|make|get)\\b", text, perl = TRUE))[[1]]
  if (length(subject) > 1L && !has_entity(subject[[2]]) &&
      !grepl("^(?:the )?(?:players?|teams?)$", subject[[2]])) return(TRUE)
  subject <- regmatches(text, regexec("^what was (.+?) (?:highest|lowest|most|fewest|best)\\b", text, perl = TRUE))[[1]]
  if (!grepl("\\bpossessive\\b", possessive) && length(subject) > 1L && !subject[[2]] %in% c("the", "a") && !has_entity(subject[[2]])) return(TRUE)
  filter <- regmatches(text, regexec("\\b(?:for|from)\\s+(.+?)(?:\\s+(?:in|from|across|against|by|during|had|have|has)\\b|$)", text, perl = TRUE))[[1]]
  if (length(filter) > 1L && !has_entity(filter[[2]]) &&
      !grepl("^(?:the )?(?:season|year|last|latest|past|all|each|every|[0-9]+)\\b", filter[[2]])) return(TRUE)
  by_subject <- regmatches(text, regexec("\\bby\\s+(.+?)(?:\\s+(?:in|from|across|against|during|for)\\b|$)", text, perl = TRUE))[[1]]
  if (length(by_subject) > 1L && !has_entity(by_subject[[2]]) &&
      (length(ask_stats_match_catalog_entities(by_subject[[2]], catalog$players, "player")) ||
       length(ask_stats_match_catalog_entities(by_subject[[2]], catalog$teams, "team")))) return(TRUE)
  shown <- regmatches(text, regexec("^show\\s+(.+?)\\s+(?:(?:highest|lowest|most|fewest|average|total|match|game)\\s+)*(?:net ?points|points|goals|scores?|intercepts|gains?|feeds|goal assists)\\b", text, perl = TRUE))[[1]]
  if (length(shown) > 1L && !grepl("\\b(?:and|with)\\b", shown[[2]]) && !has_entity(shown[[2]]) &&
      (length(ask_stats_match_catalog_entities(shown[[2]], catalog$players, "player")) ||
       length(ask_stats_match_catalog_entities(shown[[2]], catalog$teams, "team")))) return(TRUE)
  versus <- regmatches(text, regexec("^(?:compare |was )?(.+?)\\s+(?:versus|vs|better than)\\s+(.+?)(?:\\s+(?:in|on|across|for|by|during)\\b|$)", text, perl = TRUE))[[1]]
  if (length(versus) > 2L && (!has_entity(versus[[2]]) ||
      !(has_entity(versus[[3]]) || has_entity(sub("\\s+(?:all time|ever|last year|previous year)$", "", versus[[3]], perl = TRUE))))) return(TRUE)
  comparison <- regmatches(text, regexec("^compare (.+?)(?:\\s+(?:in|on|across|for|by|during)\\b|$)", text, perl = TRUE))[[1]]
  if (length(comparison) > 1L && grepl("\\s+(?:and|with)\\s+", comparison[[2]], perl = TRUE)) {
    part <- sub("\\s+(?:(?:average|highest|lowest|total|match|game)\\s+)*(?:net ?points|points|goals|scores?|intercepts|gains?|feeds|goal assists)\\b.*$", "", comparison[[2]], perl = TRUE)
    resolved <- function(value) has_entity(value) || has_entity(sub("\\s+(?:(?:last|previous|this) year|all time|ever)$", "", value, perl = TRUE))
    starts <- gregexpr("\\s+(?:and|with)\\s+", part, perl = TRUE)[[1]]
    split_resolved <- starts[[1]] > 0L && any(vapply(seq_along(starts), function(i) {
      resolved(substr(part, 1L, starts[[i]] - 1L)) &&
        resolved(substring(part, starts[[i]] + attr(starts, "match.length")[[i]]))
    }, logical(1)))
    if (!resolved(part) && !split_resolved) return(TRUE)
  }
  FALSE
}

# Match-record and named-player threshold execution has no route-level wording preflight.
# Accept only complete, represented phrases; other shapes have their own route preflights.
ask_stats_direct_wording_supported <- function(text, plan, catalog) {
  for (entity in list(plan$entity, plan$opponent, plan$team_filter)) {
    if (is.null(entity$id)) next
    rows <- if (identical(entity$type, "player")) catalog$players else catalog$teams
    index <- which(rows$id == entity$id)
    if (length(index) != 1L) return(FALSE)
    aliases <- unique(c(as.character(rows$name[[index]]), rows$aliases[[index]]))
    aliases <- vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1))
    found <- FALSE
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(alias), "\\b")
      if (grepl(pattern, text, perl = TRUE)) {
        text <- sub(pattern, "subject", text, perl = TRUE)
        found <- TRUE
        break
      }
    }
    if (!found) return(FALSE)
  }
  if (!is.null(plan$competition)) {
    aliases <- c(plan$competition, sub("^Netball ", "", plan$competition, ignore.case = TRUE))
    aliases <- vapply(aliases, ask_stats_normalize_text, character(1))
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      pattern <- paste0("\\b", ask_stats_escape_regex(alias), "\\b")
      if (grepl(pattern, text, perl = TRUE)) { text <- sub(pattern, "competition", text, perl = TRUE); break }
    }
  }
  stat_key <- if (identical(plan$measure, "team_match_score")) "points" else plan$measure
  aliases <- ask_stats_stat_aliases[[stat_key]]
  if (is.null(aliases)) return(FALSE)
  stat <- paste0("(?:", paste(vapply(aliases, ask_stats_escape_regex, character(1)), collapse = "|"), ")")
  number <- "(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)"
  comp <- paste0("(?:", ask_stats_comparator_pattern, ")")
  condition <- paste0("(?:", comp, " ", number, " ", stat, "|", number, " or (?:more|fewer|less) ", stat,
    "|", number, " ", stat, " or (?:more|fewer|less)|", stat, " ", comp, " ", number,
    "|", stat, " ", number, " or (?:more|fewer|less))")
  years <- "[12][0-9]{3}(?:(?: (?:and|to|through))? [12][0-9]{3})*"
  relative <- paste0("(?:(?:past|last|latest) ", number, " (?:years?|seasons?)|(?:latest available|latest|last) season)")
  period <- paste0("(?: (?:in|during|from|across|since|between|for) (?:the )?(?:(?:seasons? |years? )?", years,
    "|", relative, ")(?: (?:of the )?competition)?| (?:in )?(?:all time|ever))")
  competition <- if (is.null(plan$competition)) "" else "(?: in (?:the )?competition)?"
  scope <- "(?: in (?:a |an |one |a single )?(?:international )?(?:game|match))"
  opponent <- if (is.null(plan$opponent)) "" else " against (?:the )?subject"
  team <- if (is.null(plan$team_filter)) "" else " for (?:the )?subject"
  scope <- paste0("(?:", scope, ")?")
  period <- paste0(competition, "(?:", period, ")?", competition)
  suffix <- paste0("(?:", paste(c(paste0(scope, opponent, period), paste0(scope, period, opponent),
    paste0(opponent, scope, period), paste0(opponent, period, scope),
    paste0(period, scope, opponent), paste0(period, opponent, scope)), collapse = "|"), ")", competition)
  if (identical(plan$shape, "threshold_count")) {
    pattern <- paste0("^how many (?:times|matches|games) did (?:the )?subject (?:record|recorded|have|had|score|scored|get|make) ",
      condition, team, suffix, "$")
  } else {
    rank <- "(?:highest|lowest|most|fewest|best|biggest|largest)"
    measure <- paste0("(?:(?:final|team|match|single game) )?(?:match )?", stat, "(?: total)?(?: (?:game|match|record))?")
    prefix <- paste0("(?:what (?:was|is) (?:the )?subject ", rank, " ", measure,
      "|what (?:was|is) (?:the )?subject ", measure,
      if (is.null(plan$competition)) "" else "(?: in (?:the )?competition)?", " ", rank,
      "|(?:who (?:had|holds)|which (?:player|team) (?:had|has)) the ", rank, " ", measure,
      "|", rank, " ", measure, ")")
    group_team_prefix <- if (identical(plan$entity$type, "players") && !is.null(plan$team_filter)) {
      paste0("|which players", team, " had the ", rank, " ", measure)
    } else ""
    pattern <- paste0("^(?:", prefix, team, group_team_prefix, ")", suffix, "$")
  }
  grepl(pattern, text, perl = TRUE)
}

interpret_ask_stats_question <- function(question, domain, catalog) {
  if (!is.character(question) || length(question) != 1L || is.na(question) || !nzchar(trimws(question))) {
    return(list(action = "clarify", missing = "question", plan = NULL))
  }
  if (nchar(question) > 500L) return(list(action = "unsupported", reason = "question_too_long", plan = NULL))
  if (!domain %in% c("domestic", "international")) return(list(action = "unsupported", reason = "unknown_archive", plan = NULL))
  if (grepl("!\\s*=", question, perl = TRUE)) return(list(action = "clarify", missing = "comparator", plan = NULL))

  text <- ask_stats_normalize_text(question)
  unsupported <- ask_stats_unsupported_reason(text)
  if (!is.null(unsupported)) return(list(action = "unsupported", reason = unsupported, plan = NULL))
  if (grepl("[%％]", question, perl = TRUE) ||
      grepl("\\b(per[[:space:]-]*cent(?:age)?s?|percent(?:age)?s?|proportions?|ratios?|fractions?|accuracy|conversion|goalshootingpercentage)\\b", text, perl = TRUE) ||
      (grepl("\\brate\\b", text) && grepl("\\b(shooting|scoring|goals?|gains?|turnovers?|wins?)\\b", text))) {
    return(list(action = "unsupported", reason = "percentage_not_supported_in_ask", plan = NULL))
  }

  day_pattern <- "\\b(?:mondays?|tuesdays?|wednesdays?|thursdays?|fridays?|saturdays?|sundays?|week ?ends?|week ?days?|days? of (?:the )?week)\\b|\\b(?:on|every|each|by|this|last) (?:the |a )?(?:mon|tue|tues|wed|weds|thu|thur|thurs|fri|sat|sun)\\b"
  day_text <- text
  # A weekday inside a multiword entity name is not itself a date filter.
  for (rows in list(catalog$players, catalog$teams)) {
    if (is.null(rows) || !is.data.frame(rows) || !nrow(rows)) next
    aliases <- unique(c(as.character(rows$name), unlist(rows$aliases, use.names = FALSE)))
    aliases <- vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1))
    aliases <- aliases[grepl(" ", aliases, fixed = TRUE) & grepl(day_pattern, aliases, perl = TRUE)]
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      day_text <- gsub(paste0("\\b", ask_stats_escape_regex(alias), "\\b"), " ", day_text, perl = TRUE)
    }
  }
  day_requested <- grepl(day_pattern, day_text, perl = TRUE)
  # Negated filters cannot be represented by the executor or safely prefilled as positive filters.
  positive_comparators_removed <- gsub("\\b(?:not|no) (?:more|fewer|less) than(?= (?:[0-9]|one\\b|two\\b|three\\b|four\\b|five\\b|six\\b|seven\\b|eight\\b|nine\\b|ten\\b))", "", text, perl = TRUE)
  negative_pattern <- "\\b(?:not|no|never|neither|nor|cannot|except|excepting|excluding|exclude|excluded|without|non)\\b|\\b(?:other than|apart from|rather than|all but)\\b|\\b(?:can|don|doesn|didn|isn|wasn|weren|aren|haven|hasn|hadn|won|wouldn|couldn|shouldn|mightn|mustn|needn) t\\b"
  negated <- grepl(negative_pattern, positive_comparators_removed, perl = TRUE)
  negative_opponent_only <- negated && grepl("\\bnot against\\b", text) &&
    !grepl(negative_pattern, sub("\\bnot against\\b", "", positive_comparators_removed), perl = TRUE)
  if (negated && !negative_opponent_only) return(list(action = "builder", prefill = list(domain = domain),
                                                      unresolved = c(if (day_requested) list("day_of_week"), list("negation")), reason = "request_exceeds_supported_scope", plan = NULL))
  round_requested <- grepl("\\b(?:rounds?|rnds?|rds?|(?:r|rds?|rnds?)\\s*[0-9]+)\\b", text, perl = TRUE)
  finals_requested <- grepl("\\b(?:finals|semifinals?|(?:grand|semi|preliminary|qualifying|elimination) final|final(?!\\s+(?:score|scores|result|results)\\b))\\b", text, perl = TRUE)
  quarter_requested <- grepl("\\b(?:quarters?|q\\s*[1-4]|[1-4]q)\\b", text, perl = TRUE)
  result_requested <- grepl("\\b(?:match|game) (?:outcomes?|results?)\\b|\\b(?:won|lost|drawn|tied|winning|losing) (?:matches|games)\\b|\\b(?:in|during) (?:a |the )?(?:wins?|losses|draws?|ties|victor(?:y|ies)|defeats?)\\b|\\b(?:in|during) (?:a |the )?(?:matches?|games?)\\b.*?\\b(?:won|lost|drew|tied|winning|losing|beat|beats|defeated)\\b|\\b(?:when|where) (?:[a-z]+ ){0,4}(?:won|lost|drew|tied|win|lose|draw|winning|losing|beat|beats|defeated)\\b|\\b(?:that|which|matches|games) (?:they |she |he |we |the team )?(?:won|lost|drew|tied|win|lose|draw|winning|losing|beat|beats|defeated)\\b", text, perl = TRUE)
  ordinal_requested <- grepl("\\b(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|thirtieth|fortieth|fiftieth|hundredth|[0-9]+(?:st|nd|rd|th))\\s+(?:highest|lowest|most|fewest|best|biggest|largest)\\b", text, perl = TRUE)
  decimal_text <- question
  season_lists <- gregexpr("\\b(?:(?:in|from|across|during|for)\\s+(?:(?:the\\s+)?(?:seasons?|years?)\\s+)?|(?:seasons?|years?)\\s+)(?:[12][0-9]{3}\\s*,\\s*)+[12][0-9]{3}\\b|\\b(?:[12][0-9]{3}\\s*,\\s*)+[12][0-9]{3}\\s+(?:seasons?|years?)\\b", question, ignore.case = TRUE, perl = TRUE)
  regmatches(decimal_text, season_lists) <- lapply(regmatches(question, season_lists), function(matches) gsub(",", " ", matches, fixed = TRUE))
  decimal_requested <- grepl("(?<![[:alnum:].,])(?:[0-9]+\\s*[.,]\\s*[0-9]+|\\.[0-9]+)", decimal_text, perl = TRUE)
  signed_text <- gsub("(?<![0-9])[12][0-9]{3}\\s*[-–—]\\s*[12][0-9]{3}(?![0-9])", "range", question, perl = TRUE)
  signed_requested <- grepl("(?<![[:alnum:]])[-−–—]\\s*[0-9]+|\\b(?:minus|negative)\\s+(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)\\b", signed_text, ignore.case = TRUE, perl = TRUE)

  entities <- ask_stats_find_entities(text, catalog)
  if (isTRUE(entities$ambiguous)) {
    if (round_requested || finals_requested || quarter_requested || result_requested || ordinal_requested || negated || day_requested) return(list(action = "builder", prefill = list(domain = domain),
      unresolved = c(if (round_requested || finals_requested) list("round"), if (quarter_requested) list("quarter"), if (result_requested) list("match_result"), if (ordinal_requested) list("ranking"), if (day_requested) list("day_of_week"), if (negated) list("negation")),
      reason = "request_exceeds_supported_scope", plan = NULL))
    return(list(action = "clarify", missing = "entity", candidates = entities$candidates, plan = NULL))
  }
  entity <- entities$entity
  group_type <- entities$group_type
  # The existing domestic starter is defined as an archive-wide player record.
  if (identical(domain, "domestic") && is.null(entity) && is.null(group_type) &&
      identical(text, "highest single game intercepts all time")) group_type <- "players"
  team_filter <- entities$team_filter
  if (identical(group_type, "players") && !is.null(entity) && identical(entity$type, "team")) {
    team_filter <- entity
    entity <- NULL
  }
  measure_text <- if (result_requested) gsub("\\b(?:wins?|won|winning|lost|loss(?:es)?|losing|draws?|drawn|drew|ties?|tied|victor(?:y|ies)|defeats?|defeated|beat|beats|beating)\\b", " ", text, perl = TRUE) else text
  measure <- ask_stats_find_measure(measure_text, domain, entity, group_type, catalog)
  unresolved_subject <- ask_stats_unresolved_subject(question, text, catalog)
  cross_archive <- grepl("\\b(compare|versus|vs)\\b", text) &&
    ((identical(domain, "international") && grepl("\\bsuper netball\\b", text)) ||
     (identical(domain, "domestic") && grepl("\\binternational\\b", text)))
  group_match <- regmatches(text, regexec("\\b(?:every|each)\\s+(.+?)\\s+players?\\b", text, perl = TRUE))[[1]]
  cross_teams <- if (cross_archive && length(group_match) > 1L) ask_stats_match_catalog_entities(group_match[[2]], catalog$teams, "team", exact = TRUE) else list()
  group_comparison <- identical(domain, "international") && length(cross_teams) == 1L &&
    grepl(paste0("\\bcompare (?:every|each) ", ask_stats_escape_regex(group_match[[2]]),
      " players? (?:with|and|versus|vs) (?:every|each) super netball players?(?:\\s+(?:on|by|since|from|in|across)\\b|$)"), text, perl = TRUE)
  if (group_comparison) unresolved_subject <- FALSE
  if (unresolved_subject && !is.null(entity) && !cross_archive) {
    if (day_requested) return(list(action = "builder", prefill = list(domain = domain, measure = measure),
                                   unresolved = list("entity", "day_of_week"), reason = "request_exceeds_supported_scope", plan = NULL))
    return(list(action = "clarify", missing = if (is.null(measure)) c("entity", "measure") else "entity", understood = list(domain = domain, measure = measure), plan = NULL))
  }
  if ((decimal_requested || signed_requested) && !round_requested && !finals_requested && !quarter_requested && !result_requested && !ordinal_requested && !negated && !day_requested) {
    return(list(action = "clarify", missing = "threshold", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }
  # A round number or unsupported numeric fragment must not become a threshold in the handoff.
  skip_threshold <- round_requested || finals_requested || quarter_requested || decimal_requested || signed_requested
  conditions <- if (skip_threshold) list() else ask_stats_threshold_conditions(text, domain, entity, group_type, catalog)
  if (identical(measure, "winning_margin") && !skip_threshold) {
    score_conditions <- Filter(function(condition) condition$measure %in% c("points", "team_match_score"), conditions)
    if (length(score_conditions)) {
      conditions <- lapply(score_conditions, function(condition) modifyList(condition, list(measure = "winning_margin")))
    } else {
      threshold_value <- ask_stats_threshold(text)
      conditions <- if (is.null(threshold_value)) list() else list(modifyList(threshold_value, list(measure = "winning_margin")))
    }
  }
  threshold <- if (skip_threshold) NULL else if (length(conditions) == 1L) list(comparator = conditions[[1]]$comparator, threshold = conditions[[1]]$threshold) else ask_stats_threshold(text)
  season_window <- ask_stats_relative_season_window(text)
  calendar_year_requested <- grepl("\\b(?:last|previous) year\\b", text)
  if (calendar_year_requested) season_window <- list(kind = "previous_calendar_year")
  competition <- ask_stats_find_competition(text, catalog$competitions)
  season_scope <- ask_stats_seasons(text, catalog$seasons, competition, catalog$competition_seasons)
  seasons <- season_scope$seasons %||% integer()
  lowest <- grepl("\\b(low|lowest|fewest|least)\\b", gsub("\\bat least\\b", "", text))
  ranking <- if (lowest) "lowest" else "highest"
  disjunction <- FALSE
  if (length(conditions) > 1L) {
    positions <- vapply(conditions, `[[`, integer(1), "position")
    between <- vapply(seq_len(length(positions) - 1L), function(i) substr(text, positions[[i]], positions[[i + 1L]] - 1L), character(1))
    disjunction <- any(grepl("\\bor\\b", gsub("\\bor (?:more|fewer|less)\\b", "", between, perl = TRUE)))
  }
  bounded_range <- grepl("\\bbetween\\s+[0-9]{1,3}\\s+and\\s+[0-9]{1,3}\\b|\\b[0-9]{1,3}\\s+through\\s+[0-9]{1,3}\\b", text, perl = TRUE) ||
    grepl(paste0("\\b(?:", ask_stats_comparator_pattern, ")\\s+[0-9]+\\s+and\\s+(?:", ask_stats_comparator_pattern, ")\\s+[0-9]+\\b"), text, perl = TRUE)
  mentioned_measures <- ask_stats_mentioned_measures(measure_text, catalog, measure, entity, group_type)
  bare_score <- regmatches(text, regexec(paste0("\\bscore(?:d)?\\s+(?:(", ask_stats_comparator_pattern, ")\\s+)?([0-9]+)\\b(?!\\s*(?:points?|goals?))"), text, perl = TRUE))[[1]]
  ambiguous_score <- grepl("\\bhow many times\\b", text) && length(bare_score) > 2L &&
    length(mentioned_measures) == 1L && identical(mentioned_measures[[1]], "points")
  condition_measures <- vapply(conditions, `[[`, character(1), "measure")
  repeated_bounds <- anyDuplicated(condition_measures) > 0L
  unparsed_stats <- length(mentioned_measures) > 1L &&
    (length(conditions) == 0L || any(!mentioned_measures %in% condition_measures))
  stat_phrases <- unlist(ask_stats_stat_aliases, use.names = FALSE)
  extra_stat_pattern <- paste0("\\b(?:", paste(vapply(stat_phrases, ask_stats_escape_regex, character(1)), collapse = "|"),
    ")\\s+(?:and|or|plus|with)\\s+(?:a\\s+|an\\s+)?([a-z][a-z0-9]*)\\b")
  extras <- gregexpr(extra_stat_pattern, text, perl = TRUE)[[1]]
  if (extras[[1]] > 0L) {
    extra_lengths <- attr(extras, "match.length")
    unparsed_stats <- unparsed_stats || any(vapply(seq_along(extras), function(i) {
      fragment <- substr(text, extras[[i]], extras[[i]] + extra_lengths[[i]] - 1L)
      match <- regexec(extra_stat_pattern, fragment, perl = TRUE)[[1]]
      word <- substr(fragment, match[[2]], match[[2]] + attr(match, "match.length")[[2]] - 1L)
      position <- extras[[i]] + match[[2]] - 1L
      !word %in% c("at", "up", "no", "not", "more", "fewer", "less", "greater", "over", "above", "under", "exactly") &&
        !any(vapply(conditions, function(condition) !is.null(condition$position) && condition$position <= position && condition$end >= position, logical(1)))
    }, logical(1)))
  }
  invalid_comparator <- any(vapply(conditions, function(condition) is.na(condition$comparator), logical(1)))
  number_pattern <- "(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)"
  markers <- gregexpr(paste0("\\b(?:", ask_stats_comparator_pattern, ")\\s+", number_pattern,
                             "\\b|\\b", number_pattern, "\\s+or (?:more|fewer|less)\\b"), text, perl = TRUE)[[1]]
  marker_count <- if (markers[[1]] < 0L) 0L else length(markers)
  extra_numbers <- gregexpr(paste0("\\b(?:and|or|plus|with)\\s+(?:(?:", ask_stats_comparator_pattern,
    ")\\s+)?(?!(?:[12][0-9]{3})\\b)", number_pattern, "\\s+(?:or (?:more|fewer|less)\\s+)?[a-z]"), text, perl = TRUE)[[1]]
  unparsed_numbers <- if (extra_numbers[[1]] < 0L) FALSE else any(vapply(seq_along(extra_numbers), function(i) {
    start <- extra_numbers[[i]]
    end <- start + attr(extra_numbers, "match.length")[[i]] - 1L
    !any(vapply(conditions, function(condition) !is.null(condition$position) && condition$position <= end && condition$end >= start, logical(1)))
  }, logical(1)))
  extra_bounds <- !skip_threshold && !ambiguous_score && (marker_count > length(conditions) || unparsed_numbers)
  if (repeated_bounds || unparsed_stats || extra_bounds || disjunction || bounded_range || length(conditions) > 3L || invalid_comparator) threshold <- NULL
  conditions <- lapply(conditions, function(condition) { condition$end <- NULL; condition })
  in_clauses <- regmatches(text, gregexpr("\\bin\\s+.+?(?=\\s+(?:in|from|across|during|against|by|for)\\b|$)", text, perl = TRUE))[[1]]
  unknown_location <- any(vapply(in_clauses, function(clause) {
    part <- sub("^in (?:the )?", "", clause, perl = TRUE)
    !grepl("^(?:[0-9]|a\\b|an\\b|single\\b|past\\b|last\\b|latest\\b|each\\b|every\\b|all\\b|during\\b|domestic\\b|international\\b|season\\b|match\\b|game\\b)", part, perl = TRUE) &&
      is.null(ask_stats_find_competition(part, catalog$competitions)) &&
      is.null(ask_stats_find_measure(part, domain, entity, group_type, catalog))
  }, logical(1)))

  broad_request <- grepl("\\b(every|each|all players|all teams|all stats|every player|every team)\\b", text) ||
    grepl("\\b(home|away|venue)\\b|\\bat (?!least\\b|most\\b)[a-z]", text, perl = TRUE) ||
    grepl("\\b(explain the biggest change|all match evidence|every match|matches behind|improvement|improved|improve|split by competition)\\b", text) ||
    grepl("\\bthen (?:show|compare|find|rank)\\b", text) ||
    (is.null(season_window) && grepl("\\b(?:last|latest|past)\\b.*\\b(?:cups?|trophy|trophies|championships?)\\b", text)) ||
    length(conditions) > 3L || repeated_bounds || unparsed_stats || extra_bounds || disjunction || bounded_range || unknown_location || round_requested || finals_requested || quarter_requested || result_requested || ordinal_requested || negated || day_requested || cross_archive ||
    (calendar_year_requested && !is.null(measure)) || identical(season_scope$error, "competition_seasons_unavailable")
  if (broad_request) {
    since <- regmatches(text, regexec("\\b(?:since ([12][0-9]{3})|from ([12][0-9]{3}) (?:onward|onwards|on))\\b", text, perl = TRUE))[[1]]
    years <- regmatches(text, gregexpr("\\b[12][0-9]{3}\\b", text, perl = TRUE))[[1]]
    if (is.null(season_window) && length(since) > 2L && length(years) == 1L) {
      season_window <- list(kind = "since", from = as.integer(years[[1]]))
    }
    if (is.null(season_window) && grepl("\\b(?:every|each|all) seasons?\\b", text)) season_window <- list(kind = "all_available")
    builder_measures <- if (ambiguous_score) character() else mentioned_measures
    if (!length(builder_measures) && !is.null(measure) && !ambiguous_score) builder_measures <- measure
    builder_measure <- if (length(builder_measures)) builder_measures[[1]] else NULL
    all_stats <- grepl("\\b(?:every|all|each) stats?\\b", text)
    venue_split <- grepl("\\bvenue\\b", text)
    opponent_split <- grepl("\\bopponent\\b", text) && is.null(entities$opponent)
    quarter_split <- grepl("\\bby quarters?\\b|\\bquarters? split\\b", text)
    improvement <- grepl("\\b(improvement|improved|improve)\\b", text)
    home_away <- grepl("\\bhome\\b", text) && grepl("\\baway\\b", text)
    evidence_matches <- grepl("\\bmatches behind\\b", text)
    all_evidence <- grepl("\\ball match evidence\\b|\\bevery match evidence\\b", text)
    competition_split <- grepl("\\bsplit by competition\\b|\\bby competition and season\\b", text)
    season_split <- grepl("\\bsplit by (?:competition and )?season\\b", text)
    over_budget <- improvement && grepl("\\b(?:each|every) year\\b", text) &&
      grepl("\\bcompare\\b", text) && grepl("\\b(?:each|every) player\\b.*\\bbest matches\\b", text)
    evidence <- regmatches(text, regexec("\\b(?:each|every) player\\s+(one|two|three|four|five|six|seven|eight|nine|ten|[0-9]+) best matches\\b", text, perl = TRUE))[[1]]
    evidence_words <- c(one = 1L, two = 2L, three = 3L, four = 4L, five = 5L, six = 6L, seven = 7L, eight = 8L, nine = 9L, ten = 10L)
    evidence_limit <- if (length(evidence) < 2L) NULL else if (evidence[[2]] %in% names(evidence_words)) unname(evidence_words[[evidence[[2]]]]) else suppressWarnings(as.integer(evidence[[2]]))
    if (!is.null(evidence_limit) && is.na(evidence_limit)) evidence_limit <- NULL
    multi_step <- grepl("\\bthen (?:show|compare|find|rank)\\b", text)
    explicit_ranking <- grepl("\\b(highest|lowest|most|fewest|low|least)\\b", gsub("\\bat (?:least|most)\\b", "", text))
    return(list(
      action = "builder",
      prefill = list(domain = domain, entity = if (unresolved_subject) NULL else entity,
        entities = if (!unresolved_subject && !cross_archive && length(entities$entities) > 1L) entities$entities else NULL,
        mentioned_entities = if (cross_archive && length(cross_teams) == 1L) cross_teams else NULL,
        entity_groups = if (group_comparison) list(list(type = "players", team = cross_teams[[1]], domain = "international"), list(type = "players", domain = "domestic")) else NULL,
        team_filter = if (unresolved_subject || cross_archive) NULL else team_filter, group_type = group_type,
        measure = builder_measure, secondary_measure = if (length(builder_measures) > 1L) builder_measures[[2]] else NULL,
        measures = builder_measures, aggregation = if (grepl("\\baverage\\b", text)) "average" else NULL,
        match_evidence = if (!is.null(evidence_limit)) list(per_entity = TRUE, limit = evidence_limit, ranking = "best") else NULL,
        ranking = if (ordinal_requested || !explicit_ranking) NULL else ranking, seasons = seasons, season_window = season_window,
        threshold = if (identical(builder_measure, measure)) threshold else NULL, competition = competition,
        opponent = if (!negated) entities$opponent else NULL),
      unresolved = c(if (unresolved_subject) list("entity"), if (cross_archive) list("cross_archive_comparison"),
        if (all_stats || ambiguous_score) list("measure"), if (ambiguous_score && !nzchar(bare_score[[2]])) list("comparator"),
        if (venue_split) list("venue"), if (opponent_split) list("opponent"),
        if (round_requested || finals_requested) list("round"), if (quarter_requested) list("quarter"), if (quarter_split) list("quarter_split"),
        if (grepl("\\bexplain the biggest change\\b", text)) list("multi_step_explanation"), if (multi_step) list("multi_step"),
        if (improvement) list("improvement_definition"), if (home_away) list("home_away_split"),
        if (evidence_matches || !is.null(evidence_limit)) list("evidence_matches"), if (all_evidence) list("evidence_limit"),
        if (competition_split) list("competition"), if (season_split || calendar_year_requested || !is.null(season_scope$error)) list("seasons"),
        if (result_requested) list("match_result"), if (ordinal_requested) list("ranking"), if (day_requested) list("day_of_week"), if (repeated_bounds || unparsed_stats || extra_bounds || disjunction || bounded_range || length(conditions) > 3L) list("conditions"), if (invalid_comparator) list("comparator"), if (negated) list("negation"), if (decimal_requested || signed_requested) list("threshold")),
      reason = if (over_budget) "plan_exceeds_three_database_operations" else "request_exceeds_supported_scope",
      plan = NULL
    ))
  }

  if (unresolved_subject ||
      (grepl("\\b(?:beat|beats|beating)\\b", text) && is.null(entity))) {
    return(list(action = "clarify", missing = if (is.null(measure)) c("entity", "measure") else "entity", understood = list(domain = domain, measure = measure), plan = NULL))
  }
  if (isTRUE(entities$unresolved_opponent)) {
    return(list(action = "clarify", missing = "opponent", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }
  if (grepl("\\b(?:versus|vs|better than)\\b", text) && length(entities$entities) < 2L) {
    return(list(action = "clarify", missing = "comparison_entity_or_period", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }
  if (is.null(competition) && grepl("\\b(?:cup|trophy|championship)\\b", text)) {
    return(list(action = "clarify", missing = "competition", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }
  if (!is.null(season_scope$error)) {
    understood <- list(entity = entity, measure = measure)
    if (identical(domain, "domestic") && identical(season_scope$error, "season_not_in_archive")) {
      raw <- sub("[?!.]+\\s*$", "", trimws(question), perl = TRUE)
      wins_parts <- if (!grepl("[^a-zA-Z0-9[:space:]]", raw)) {
        regmatches(text, regexec("^how many times did (.+) in ([12][0-9]{3})$", text, perl = TRUE))[[1]]
      } else character()
      if (length(wins_parts)) {
        splits <- gregexpr("(?= beat )", wins_parts[[2]], perl = TRUE)[[1]]
        pairs <- list()
        if (splits[[1]] > 0L) for (split in splits) {
          subjects <- c(substr(wins_parts[[2]], 1L, split - 1L), substring(wins_parts[[2]], split + 6L))
          resolved <- lapply(subjects, function(subject) c(
            ask_stats_match_catalog_entities(subject, catalog$players, "player", exact = TRUE),
            ask_stats_match_catalog_entities(subject, catalog$teams, "team", exact = TRUE)))
          if (all(lengths(resolved) > 0L)) pairs[[length(pairs) + 1L]] <- resolved
        }
        if (length(pairs) == 1L && all(lengths(pairs[[1]]) == 1L)) {
          teams <- lapply(pairs[[1]], `[[`, 1L)
          if (all(vapply(teams, function(team) identical(team$type, "team"), logical(1))) && teams[[1]]$id != teams[[2]]$id) {
            understood <- list(domain = domain, shape = "team_wins", entity = teams[[1]], opponent = teams[[2]],
              measure = "wins", ranking = "highest", seasons = integer())
          }
        }
      }
      aliases <- ask_stats_stat_aliases[names(ask_stats_stat_aliases) %in% catalog$stats]
      stat <- paste(vapply(unlist(aliases, use.names = FALSE), ask_stats_escape_regex, character(1)), collapse = "|")
      parts <- if (nzchar(stat) && !grepl("[^a-zA-Z0-9[:space:]]", raw)) {
        regmatches(text, regexec(paste0("^compare (.+) (?:on|in) (?:(average|total) )?(", stat, ") in (?:the )?[12][0-9]{3}$"), text, perl = TRUE))[[1]]
      } else character()
      if (length(parts)) {
        starts <- gregexpr("\\s+(?:and|with)\\s+", parts[[2]], perl = TRUE)[[1]]
        pairs <- list()
        if (starts[[1]] > 0L) for (i in seq_along(starts)) {
          subjects <- c(substr(parts[[2]], 1L, starts[[i]] - 1L),
            substring(parts[[2]], starts[[i]] + attr(starts, "match.length")[[i]]))
          resolved <- lapply(subjects, function(subject) c(
            ask_stats_match_catalog_entities(subject, catalog$players, "player", exact = TRUE),
            ask_stats_match_catalog_entities(subject, catalog$teams, "team", exact = TRUE)))
          if (all(lengths(resolved) > 0L)) pairs[[length(pairs) + 1L]] <- resolved
        }
        if (length(pairs) == 1L && all(lengths(pairs[[1]]) == 1L)) {
          players <- lapply(pairs[[1]], `[[`, 1L)
          if (all(vapply(players, function(player) identical(player$type, "player"), logical(1))) &&
              players[[1]]$id != players[[2]]$id) {
            stat_key <- names(aliases)[vapply(aliases, function(values) parts[[4]] %in% values, logical(1))]
            if (length(stat_key) == 1L) {
              understood <- list(domain = domain, shape = "comparison", entity = players[[1]], entities = players,
                measure = stat_key, ranking = "highest", seasons = integer(), grain = "season")
              if (nzchar(parts[[3]])) understood$aggregation <- parts[[3]]
            }
          }
        }
      }
    }
    if (identical(domain, "international") && identical(season_scope$error, "season_not_in_archive") && !is.null(competition)) {
      raw <- sub("[?!.]+\\s*$", "", trimws(question), perl = TRUE)
      parts <- if (!grepl("[^a-zA-Z0-9[:space:]]", raw)) {
        regmatches(text, regexec("^compare (.+) match scores? in (?:the )?[12][0-9]{3} (.+)$", text, perl = TRUE))[[1]]
      } else character()
      if (length(parts)) {
        competitions <- unique(Filter(function(name) {
          aliases <- c(name, sub("^Netball ", "", name, ignore.case = TRUE))
          parts[[3]] %in% vapply(aliases, ask_stats_normalize_text, character(1))
        }, catalog$competitions))
        subjects <- parts[[2]]
        aggregation <- regmatches(subjects, regexec(" (average|total)$", subjects, perl = TRUE))[[1]]
        variants <- list(list(text = subjects, aggregation = NULL))
        if (length(aggregation)) variants[[2]] <- list(text = sub(" (average|total)$", "", subjects), aggregation = aggregation[[2]])
        pairs <- list()
        for (variant in variants) {
          starts <- gregexpr("\\s+(?:and|with)\\s+", variant$text, perl = TRUE)[[1]]
          if (starts[[1]] < 0L) next
          for (i in seq_along(starts)) {
            names <- c(substr(variant$text, 1L, starts[[i]] - 1L),
              substring(variant$text, starts[[i]] + attr(starts, "match.length")[[i]]))
            resolved <- lapply(names, function(name) c(
              ask_stats_match_catalog_entities(name, catalog$players, "player", exact = TRUE),
              ask_stats_match_catalog_entities(name, catalog$teams, "team", exact = TRUE)))
            if (all(lengths(resolved) > 0L)) pairs[[length(pairs) + 1L]] <- list(entities = resolved, aggregation = variant$aggregation)
          }
        }
        if (length(competitions) == 1L && identical(competitions[[1]], competition) &&
            length(pairs) == 1L && all(lengths(pairs[[1]]$entities) == 1L)) {
          teams <- lapply(pairs[[1]]$entities, `[[`, 1L)
          if (all(vapply(teams, function(team) identical(team$type, "team"), logical(1))) && teams[[1]]$id != teams[[2]]$id) {
            understood <- list(domain = domain, shape = "comparison", entity = teams[[1]], entities = teams,
              measure = "team_match_score", ranking = "highest", seasons = integer(), grain = "season", competition = competition)
            if (!is.null(pairs[[1]]$aggregation)) understood$aggregation <- pairs[[1]]$aggregation
          }
        }
      }
    }
    if (identical(season_scope$error, "season_not_in_archive") && identical(group_type, "players") &&
        is.null(entity) && is.null(team_filter) && is.null(entities$opponent) && is.null(competition) &&
        length(conditions) == 1L && !is.null(threshold) && is.finite(threshold$threshold) &&
        identical(conditions[[1]]$measure, measure)) {
      aliases <- setdiff(ask_stats_stat_aliases[[measure]], c("score", "scores", "scored"))
      stat <- paste0("(?:", paste(vapply(aliases, ask_stats_escape_regex, character(1)), collapse = "|"), ")")
      number <- "(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten)"
      comp <- paste0("(?:", ask_stats_comparator_pattern, ")")
      condition <- paste0("(?:", comp, " ", number, " ", stat, "|", number, " or (?:more|fewer|less) ", stat,
        "|", number, " ", stat, " or (?:more|fewer|less)|", stat, " ", comp, " ", number, ")")
      pattern <- paste0("^which players? (?:had|recorded) ", condition,
        "(?: in (?:a |one |a single )?(?:match|game))? in (?:the )?[12][0-9]{3}$")
      # Normalization discards punctuation, so reject anything it could silently erase.
      raw <- sub("[?!.]+\\s*$", "", trimws(question), perl = TRUE)
      valid_plus <- !grepl("\\+", gsub("(?<=[0-9])\\s*\\+(?!\\+)", "", raw, perl = TRUE))
      if (!grepl("[^a-zA-Z0-9[:space:]<>=+]", raw) && valid_plus && grepl(pattern, text, perl = TRUE)) {
        understood <- list(domain = domain, shape = "threshold_count", entity = list(type = "players"),
          measure = measure, comparator = threshold$comparator, threshold = threshold$threshold,
          ranking = "highest", seasons = integer(), grain = "match")
      }
    }
    return(list(action = "clarify", missing = season_scope$error, understood = understood, plan = NULL))
  }
  if (is.null(measure)) {
    missing <- if (is.null(entity) && is.null(group_type)) c("entity", "measure") else "measure"
    if (grepl("\\bbetter than\\b", text) && length(entities$entities) > 1L && !length(seasons) && is.null(season_window) &&
        !grepl("\\b(all time|ever)\\b", text)) missing <- c(missing, "seasons")
    return(list(action = "clarify", missing = missing, understood = list(domain = domain, entity = entity,
      entities = if (length(entities$entities) > 1L) entities$entities else NULL,
      group_type = group_type, seasons = seasons, season_window = season_window), plan = NULL))
  }
  if (ambiguous_score) {
    return(list(action = "clarify", missing = c("measure", if (!nzchar(bare_score[[2]])) "comparator"),
      understood = list(domain = domain, entity = entity, measure = NULL, threshold = as.numeric(bare_score[[3]]),
        comparator = if (nzchar(bare_score[[2]])) ask_stats_comparator(bare_score[[2]]) else NULL), plan = NULL))
  }
  if (is.null(entity) && is.null(group_type)) {
    return(list(action = "clarify", missing = "entity", understood = list(domain = domain, measure = measure), plan = NULL))
  }
  if (identical(measure, "goals") && ((!is.null(entity) && identical(entity$type, "team")) || identical(group_type, "teams") || !"goals" %in% catalog$stats)) {
    return(list(action = "clarify", missing = "measure", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }
  if (grepl("\\b(?:not exactly|about|around|approximately|roughly)\\s+[0-9]+\\b", text) ||
      invalid_comparator) {
    return(list(action = "clarify", missing = "comparator", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }

  is_comparison <- grepl("\\b(compare|versus|vs|better than)\\b", text)
  if (!is.null(entity) && identical(entity$type, "player") && measure %in% c("points", "netPoints", "goals") &&
      is.null(threshold) && !(length(seasons) > 0L && !length(conditions) &&
        (is_comparison || grepl("\\btrend\\b", text))) &&
      !grepl("\\b(highest|lowest|most|fewest|record|game|match|career|season|total|all time|ever)\\b", text)) {
    return(list(action = "clarify", missing = "scope", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }

  threshold_token <- regmatches(text, regexec("\\b([0-9]{1,3})\\b", text, perl = TRUE))[[1]]
  if (is.null(threshold) && grepl("\\bhow many times\\b", text) && length(threshold_token) > 1L) {
    return(list(action = "clarify", missing = "comparator", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  }

  match_scope <- grepl("\\b(game|match|single game|single-game|record)\\b", text) || identical(measure, "team_match_score")
  shape <- if (grepl("\\b(wins|win|won|beat|beats|beating)\\b", text) && (!is.null(entities$opponent) || grepl("\\bagainst\\b", text))) {
    "team_wins"
  } else if (length(conditions) > 1L && length(conditions) <= 3L) {
    "combination"
  } else if (is_comparison) {
    "comparison"
  } else if (grepl("\\b(trend|across|by season|each year)\\b", text)) {
    "trend"
  } else if (length(conditions) == 1L || !is.null(threshold)) {
    "threshold_count"
  } else if (!match_scope && !is.null(group_type) && grepl("\\b(which|who|most|fewest|highest|lowest|leads?)\\b", text)) {
    "leaderboard"
  } else if (match_scope && grepl("\\b(highest|lowest|most|fewest|record|biggest|largest)\\b", text)) {
    "match_record"
  } else if (!is.null(group_type)) {
    "leaderboard"
  } else NULL

  if (is.null(shape)) return(list(action = "clarify", missing = "query_shape", understood = list(domain = domain, entity = entity, measure = measure), plan = NULL))
  if (identical(shape, "comparison") && length(entities$entities) < 2L && length(seasons) < 2L) {
    return(list(action = "clarify", missing = "comparison_entity_or_period", understood = list(domain = domain, entity = entity, measure = measure, seasons = seasons), plan = NULL))
  }

  aggregation <- NULL
  if (identical(shape, "comparison") && length(entities$entities) == 1L && grepl("^compare\\b", text)) {
    rows <- if (identical(entity$type, "team")) catalog$teams else catalog$players
    index <- which(rows$id == entity$id)
    aliases <- if (length(index) == 1L) unique(c(as.character(rows$name[[index]]), rows$aliases[[index]])) else character()
    aliases <- vapply(aliases[!is.na(aliases) & nzchar(aliases)], ask_stats_normalize_text, character(1))
    remainder <- NULL
    for (alias in aliases[order(nchar(aliases), decreasing = TRUE)]) {
      prefix <- paste0("^compare (?:the )?", ask_stats_escape_regex(alias), " ")
      if (grepl(prefix, text, perl = TRUE)) {
        remainder <- sub(prefix, "", text, perl = TRUE)
        break
      }
    }
    stat <- switch(measure,
      team_match_score = "(?:match scores?|scores?|points)",
      netPoints = "(?:netpoints|net points)", generalPlayTurnovers = "(?:general play turnovers|turnovers)",
      goalAssists = "(?:goal assists|assists)", intercepts = "(?:intercepts|interceptions)",
      feeds = "feeds", gain = "gains?", goals = "goals?", points = "(?:points?|scores?)", NULL
    )
    years <- "[12][0-9]{3}(?: (?:and|to|through) [12][0-9]{3})?"
    relative <- "(?:the )?(?:past|last|latest) (?:one|two|three|four|five|six|seven|eight|nine|ten|[0-9]+) (?:years?|seasons?)|(?:the )?(?:last|latest)(?: available)? season"
    period <- paste0("(?:(?:in|across|for|during) (?:the )?(?:", years, "|", relative, ")|from ", years, "|between [12][0-9]{3} and [12][0-9]{3}|since [12][0-9]{3})")
    pattern <- paste0("^(?:(average|total) )?", stat, " ", period, "(?: seasons?)?$")
    parts <- if (!is.null(remainder) && !is.null(stat)) regmatches(remainder, regexec(pattern, remainder, perl = TRUE))[[1]] else character()
    if (!length(parts)) {
      return(list(action = "builder", prefill = list(domain = domain, entity = entity), unresolved = list("wording"),
                  reason = "request_exceeds_supported_scope", plan = NULL))
    }
    if (nzchar(parts[[2]])) aggregation <- parts[[2]]
  }

  opponent <- entities$opponent %||% NULL
  if (identical(shape, "team_wins") && is.null(opponent)) {
    opponent_text <- sub("^.*?\\b(?:against|beat|beats|beating)\\s+", "", text)
    opponent_matches <- ask_stats_match_catalog_entities(opponent_text, catalog$teams, "team")
    opponent <- if (length(opponent_matches)) opponent_matches[[1]] else NULL
    if (is.null(opponent)) return(list(action = "clarify", missing = "opponent", understood = list(domain = domain, entity = entity, measure = "wins", seasons = seasons), plan = NULL))
  }

  plan_step <- list(
    shape = shape,
    entity = entity %||% list(type = group_type),
    entities = if (identical(shape, "comparison")) entities$entities else NULL,
    measure = measure,
    ranking = ranking,
    seasons = seasons,
    season_window = season_window,
    comparator = if (is.null(threshold)) NULL else threshold$comparator,
    threshold = if (is.null(threshold)) NULL else threshold$threshold,
    conditions = if (identical(shape, "combination")) conditions else NULL,
    team_filter = team_filter,
    competition = competition,
    grain = if (shape %in% c("comparison", "trend")) "season" else if (shape %in% c("threshold_count", "combination") || identical(measure, "team_match_score")) "match" else NULL,
    opponent = opponent
  )
  if (!is.null(aggregation)) plan_step$aggregation <- aggregation
  if (identical(domain, "domestic") && shape %in% c("comparison", "trend")) {
    # Keep catalog aliases available to preflight without adding public plan fields.
    subjects <- if (identical(shape, "comparison")) plan_step$entities else list(plan_step$entity)
    alias_rows <- do.call(rbind, lapply(c("player", "team"), function(type) {
      rows <- if (identical(type, "player")) catalog$players else catalog$teams
      if (is.null(rows) || !nrow(rows)) return(NULL)
      aliases <- lapply(seq_len(nrow(rows)), function(i) unique(c(as.character(rows$name[[i]]), rows$aliases[[i]])))
      values <- unlist(aliases, use.names = FALSE)
      owners <- rep(paste(type, rows$id), lengths(aliases))
      keep <- !is.na(values) & nzchar(values)
      data.frame(alias = vapply(values[keep], ask_stats_normalize_text, character(1)), owner = owners[keep])
    }))
    alias_rows <- unique(alias_rows)
    ambiguous <- alias_rows$alias[duplicated(alias_rows$alias) | duplicated(alias_rows$alias, fromLast = TRUE)]
    attr(plan_step, "seasonal_aliases") <- lapply(subjects, function(subject) {
      alias_rows$alias[alias_rows$owner == paste(subject$type, subject$id) & !alias_rows$alias %in% ambiguous]
    })
  }
  # Named-player counts bypass the rankings executor, so validate their own stat catalog here.
  if (identical(shape, "threshold_count") && identical(plan_step$entity$type, "player") &&
      (!is.character(catalog$player_stats) || anyNA(catalog$player_stats) || !measure %in% catalog$player_stats)) {
    return(list(action = "clarify", missing = "measure", understood = list(domain = domain, entity = entity), plan = NULL))
  }
  if ((identical(shape, "match_record") ||
       (identical(shape, "threshold_count") && identical(plan_step$entity$type, "player"))) &&
      !ask_stats_direct_wording_supported(text, plan_step, catalog)) {
    return(list(action = "builder", prefill = list(domain = domain, entity = entity), unresolved = list("wording"),
                reason = "request_exceeds_supported_scope", plan = NULL))
  }
  list(action = "answer", plan = list(plan_step))
}
