MODERN_PLAYER_SCORING_FROM <- 2020L

calculate_player_fantasy_scoring_points <- function(points, goal2) {
  as.numeric(points) * 2.0 + as.numeric(goal2) * 4.0
}

# Return per-match points from one player's scoring components. Missing modern
# components contribute zero; a wholly missing era-specific score stays NA.
calculate_player_match_points <- function(season,
                                          goals = NA_real_,
                                          goal1 = NA_real_,
                                          goal2 = NA_real_,
                                          native_points = NA_real_,
                                          modern_from = MODERN_PLAYER_SCORING_FROM) {
  values <- list(
    season = season,
    goals = goals,
    goal1 = goal1,
    goal2 = goal2,
    native_points = native_points
  )
  value_lengths <- lengths(values)
  if (all(value_lengths == 0L)) {
    return(numeric())
  }
  size <- max(value_lengths)
  if (any(value_lengths != 1L & value_lengths != size)) {
    stop("season and scoring components must be scalar or the same length.", call. = FALSE)
  }
  values <- lapply(values, function(value) rep_len(as.numeric(value), size))

  calculated <- ifelse(
    values$season >= modern_from,
    ifelse(
      is.na(values$goal1) & is.na(values$goal2),
      NA_real_,
      replace(values$goal1, is.na(values$goal1), 0) +
        2 * replace(values$goal2, is.na(values$goal2), 0)
    ),
    values$goals
  )

  ifelse(is.na(values$native_points), calculated, values$native_points)
}

# Aggregate period scoring rows to one authoritative points row per match.
# Native points win; otherwise 2008-2019 uses goals and 2020+ uses goal1/goal2.
build_player_match_points <- function(player_period_stats,
                                      modern_from = MODERN_PLAYER_SCORING_FROM) {
  required <- c(
    "player_id", "match_id", "season", "round_number", "squad_id",
    "squad_name", "stat", "value_number"
  )
  missing <- setdiff(required, names(player_period_stats))
  if (length(missing)) {
    stop(
      "player_period_stats is missing scoring columns: ",
      paste(missing, collapse = ", "),
      call. = FALSE
    )
  }

  scoring_rows <- player_period_stats[
    player_period_stats$stat %in% c("points", "goals", "goal1", "goal2"),
    ,
    drop = FALSE
  ]
  if (!nrow(scoring_rows)) {
    return(data.frame(
      player_id = integer(),
      match_id = integer(),
      season = integer(),
      round_number = integer(),
      squad_id = integer(),
      squad_name = character(),
      stat = character(),
      match_value = numeric(),
      stringsAsFactors = FALSE
    ))
  }

  sum_observed <- function(values) {
    values <- as.numeric(values)
    if (all(is.na(values))) NA_real_ else sum(values, na.rm = TRUE)
  }
  group_keys <- paste(
    scoring_rows$player_id,
    scoring_rows$match_id,
    scoring_rows$season,
    scoring_rows$round_number,
    scoring_rows$squad_id,
    sep = "\r"
  )
  match_rows <- lapply(split(seq_len(nrow(scoring_rows)), group_keys), function(rows) {
    values <- scoring_rows[rows, , drop = FALSE]
    data.frame(
      player_id = values$player_id[[1]],
      match_id = values$match_id[[1]],
      season = values$season[[1]],
      round_number = values$round_number[[1]],
      squad_id = values$squad_id[[1]],
      squad_name = values$squad_name[[1]],
      stat = "points",
      match_value = calculate_player_match_points(
        values$season[[1]],
        goals = sum_observed(values$value_number[values$stat == "goals"]),
        goal1 = sum_observed(values$value_number[values$stat == "goal1"]),
        goal2 = sum_observed(values$value_number[values$stat == "goal2"]),
        native_points = sum_observed(values$value_number[values$stat == "points"]),
        modern_from = modern_from
      ),
      stringsAsFactors = FALSE
    )
  })

  result <- do.call(rbind, match_rows)
  result[!is.na(result$match_value), , drop = FALSE]
}
