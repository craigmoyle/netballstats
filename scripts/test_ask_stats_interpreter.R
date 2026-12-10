#!/usr/bin/env Rscript

source("R/database.R")
source("R/ask_stats_interpreter.R")

assert_equal <- function(actual, expected, label) {
  same <- if (is.numeric(actual) && is.numeric(expected)) {
    isTRUE(all.equal(actual, expected))
  } else {
    identical(actual, expected)
  }
  if (!same) {
    stop(label, "\nactual: ", paste(capture.output(str(actual)), collapse = " "),
         "\nexpected: ", paste(capture.output(str(expected)), collapse = " "), call. = FALSE)
  }
}

catalog <- list(
  seasons = 2022L:2026L,
  players = data.frame(
    id = c(1L, 2L),
    name = c("Liz Watson", "Grace Nweke"),
    aliases = I(list(c("Liz Watson"), c("Grace Nweke"))),
    stringsAsFactors = FALSE
  ),
  teams = data.frame(
    id = c(10L, 11L, 12L, 13L),
    name = c("Melbourne Vixens", "NSW Swifts", "Australian Diamonds", "Sunshine Coast Lightning"),
    aliases = I(list(c("Vixens"), c("Swifts"), c("Australia", "Diamonds"), c("Lightning"))),
    stringsAsFactors = FALSE
  ),
  stats = c("points", "netPoints", "goals", "gain", "intercepts", "feeds", "goalAssists", "generalPlayTurnovers"),
  player_stats = c("points", "netPoints", "goals", "gain", "intercepts", "feeds", "goalAssists", "generalPlayTurnovers"),
  team_stats = c("netPoints", "gain", "intercepts", "feeds", "goalAssists", "generalPlayTurnovers"),
  competitions = c("Netball World Cup", "Constellation Cup"),
  competition_seasons = list(`Netball World Cup` = c(2022L, 2025L), `Constellation Cup` = 2023L:2026L)
)

# Percentage questions must not be reinterpreted as additive counts in Ask.
for (question in c("Which team has the highest goal shooting percentage?",
                   "What was Australia's highest Goal Shooting % in a match?",
                   "Which team had the highest percentage of goals from gain?",
                   "Which team had the best conversion rate?",
                   "Which team has the highest per cent of wins against the Swifts?",
                   "Which team has the highest ratio of wins against the Swifts?",
                   "Which team has the highest GoalShootingPercentage?",
                   "Which team has 90％ goal shooting?")) for (domain in c("domestic", "international")) {
  result <- interpret_ask_stats_question(question, domain, catalog)
  stopifnot(identical(result$action, "unsupported"), identical(result$reason, "percentage_not_supported_in_ask"), is.null(result$plan))
}

# A raw inequality must never be normalized into equality, including in handoffs.
for (question in c(
  "Which players had gains != 0 in 2024?",
  "Which players had gains!=0 in 2024?",
  "Which players had != 0 gains in 2024?",
  "Which players had gains ! = 0 in 2024?",
  "Which players had at least 5 gains and intercepts != 0 in 2024?",
  "How many times did Liz Watson record gains != 0 in a game?",
  "How many Vixens matches were decided by points != 0 in 2024?",
  "Which players had gains != 0 in round 4 in 2024?"
)) for (domain in c("domestic", "international")) {
  result <- interpret_ask_stats_question(question, domain, catalog)
  stopifnot(result$action %in% c("clarify", "unsupported"), is.null(result$plan),
    is.null(result$prefill$threshold), is.null(result$understood$threshold))
}
for (case in list(list("=", "="), list("<=", "<="), list(">=", ">="),
                  list("<", "<"), list(">", ">"))) {
  question <- sprintf("Which players had gains %s 0 in 2024?", case[[1]])
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  stopifnot(result$action == "answer", result$plan[[1]]$comparator == case[[2]], result$plan[[1]]$threshold == 0)
}

# Named-player counts use a separate executor from group rankings.
unavailable_player_stat <- catalog
unavailable_player_stat$player_stats <- setdiff(catalog$player_stats, "feeds")
for (domain in c("domestic", "international")) for (stats in list(unavailable_player_stat$player_stats, NULL, NA_character_)) {
  unavailable_player_stat["player_stats"] <- list(stats)
  result <- interpret_ask_stats_question("How many times did Liz Watson record at least 0 feeds in 2024?", domain, unavailable_player_stat)
  stopifnot(result$action == "clarify", identical(result$missing, "measure"), is.null(result$plan))
}

# Only an entirely recognized unavailable-season wins question carries a typed partial plan.
wins_catalog <- catalog
wins_catalog$teams <- data.frame(id = c(101L, 202L), name = c("Harbour Hawks", "Desert Sparks"),
  aliases = I(list(c("Hawks", "HAW"), c("Sparks", "DSP"))))
wins_question <- "How many times did the Harbour Hawks beat the Desert Sparks in 2035?"
wins_result <- interpret_ask_stats_question(wins_question, "domestic", wins_catalog)
stopifnot(wins_result$action == "clarify", identical(wins_result$missing, "season_not_in_archive"),
  identical(wins_result$understood, list(domain = "domestic", shape = "team_wins",
    entity = list(type = "team", id = 101L, name = "Harbour Hawks"),
    opponent = list(type = "team", id = 202L, name = "Desert Sparks"),
    measure = "wins", ranking = "highest", seasons = integer())))
for (question in c("How many times did Hawks beat Sparks in 2035?", wins_question)) {
  stopifnot(identical(interpret_ask_stats_question(question, "domestic", wins_catalog)$understood$shape, "team_wins"))
}
for (question in c(
  "How many times did the Harbour Hawks beat the Desert Sparks in 2035 while wearing bibs?",
  "How many times did the Harbour Hawks beat the Desert Sparks in 2035 and 2036?",
  "How many times did the Harbour Hawks beat the Desert Sparks in 2035, away?",
  "How many times did the Harbour Hawks beat the Harbour Hawks in 2035?",
  "How many times did the Harbour Hawks beat the Mystery Sparks in 2035?",
  "How many times did the Harbour Hawks narrowly beat the Desert Sparks in 2035?"
)) {
  result <- interpret_ask_stats_question(question, "domestic", wins_catalog)
  stopifnot(!identical(result$action, "answer"), is.null(result$understood$shape), is.null(result$prefill$shape))
}
amb_wins <- wins_catalog; amb_wins$teams$aliases[[2]] <- c("Hawks", "Sparks")
stopifnot(is.null(interpret_ask_stats_question("How many times did Hawks beat Sparks in 2035?", "domestic", amb_wins)$understood$shape),
  is.null(interpret_ask_stats_question(wins_question, "international", wins_catalog)$understood$shape))
player_collision <- wins_catalog; player_collision$players$aliases[[1]] <- "Hawks"
stopifnot(is.null(interpret_ask_stats_question("How many times did Hawks beat Sparks in 2035?", "domestic", player_collision)$understood$shape))
split_wins <- wins_catalog
split_wins$teams <- data.frame(id = 1:4, name = c("Amber", "Amber beat Blue", "Blue beat Coral", "Coral"),
  aliases = I(list(character(), character(), character(), character())))
split_result <- interpret_ask_stats_question("How many times did Amber beat Blue beat Coral in 2035?", "domestic", split_wins)
stopifnot(!identical(split_result$action, "answer"), is.null(split_result$understood$shape))

# A team-filtered group match record must retain its scope, without dropping qualifiers.
hawks_catalog <- catalog
hawks_catalog$teams <- rbind(hawks_catalog$teams, data.frame(
  id = 14L, name = "Harbour Hawks", aliases = I(list(c("Harbour Hawks", "Hawks"))), stringsAsFactors = FALSE
))
hawks_question <- "Which players for Harbour Hawks had the highest intercepts in a match in 2025?"
hawks_record <- interpret_ask_stats_question(hawks_question, "domestic", hawks_catalog)
assert_equal(hawks_record$action, "answer", hawks_question)
assert_equal(hawks_record$plan[[1]]$shape, "match_record", hawks_question)
assert_equal(hawks_record$plan[[1]]$entity, list(type = "players"), hawks_question)
assert_equal(hawks_record$plan[[1]]$team_filter$id, 14L, hawks_question)
assert_equal(hawks_record$plan[[1]]$measure, "intercepts", hawks_question)
assert_equal(hawks_record$plan[[1]]$ranking, "highest", hawks_question)
assert_equal(hawks_record$plan[[1]]$seasons, 2025L, hawks_question)
for (question in c("Which players for the Hawks had the lowest gains in a match in 2024?",
                   "Which player had the highest intercepts for Harbour Hawks in a match in 2025?")) {
  result <- interpret_ask_stats_question(question, "domestic", hawks_catalog)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$team_filter$id, 14L, question)
  assert_equal(result$plan[[1]]$seasons, if (grepl("2024", question)) 2024L else 2025L, question)
}
for (question in c(
  "Which players for Harbour Hawks had the highest intercepts in a match in 2025 while wearing bibs?",
  "Which players for Harbour Hawks had the highest defensive intercepts in a match in 2025?",
  "Which players for Harbour Hawks had the highest intercepts in a match on Sundays in 2025?",
  "Which players for Harbour Hawks had the highest intercepts in a match in 2035?",
  "Which players for Harbour Hawks United had the highest intercepts in a match in 2025?",
  "Which players for Mystery United had the highest intercepts in a match in 2025?"
)) {
  result <- interpret_ask_stats_question(question, "domestic", hawks_catalog)
  stopifnot(!identical(result$action, "answer"), is.null(result$plan))
}

# Unrepresented constraints must not produce an executable named-player plan.
alias_catalog <- catalog
alias_catalog$players$aliases[[1]] <- c("Liz Watson", "L Watson", "Watson")
for (question in c(
  "How many times did Liz Watson record at least 8 gains in 2024 while wearing bibs?",
  "How many times did L Watson record at least 8 gains in 2024 with shoes?",
  "How many times did Watson record at least 8 defensive gains in 2024?",
  "How many times did Liz Watson record at least 8 mystery gains in 2024?",
  "How many times did Liz Watson record at least 8 gains cleanly in 2024?",
  "How many times did Liz Watson record at least 8 gains in 2024 or in 2025?",
  "How many times did Liz Watson record at least 8 gains in 2024 in 2025?",
  "How many times did Liz Watson record at least 8 gains on 2024-05-01?",
  "How many times did Liz Watson record at least 8 gains in 2024 on May 5?",
  "How many times did Liz Watson record at least 8 gains in 2024 and wore bibs?",
  "What was Liz Watson's highest defensive netPoints in a game in 2024?",
  "What was Liz Watson's highest netPoints in a game in 2024 while wearing bibs?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, alias_catalog)
    assert_equal(result$action, "builder", paste(domain, question))
    assert_equal(result$plan, NULL, question)
    stopifnot(length(result$unresolved) > 0L)
    if (identical(result$unresolved, list("wording"))) {
      stopifnot(is.null(result$prefill$measure), is.null(result$prefill$threshold), result$prefill$entity$id == 1L)
    }
  }
}
for (question in c("How many times did L Watson record at least 8 gains in 2024?",
                   "How many times did Watson record 8 or more gains in a game in 2024?")) {
  result <- interpret_ask_stats_question(question, "domestic", alias_catalog)
  assert_equal(result$action, "answer", question)
  stopifnot(result$plan[[1]]$entity$id == 1L, result$plan[[1]]$threshold == 8)
}
for (question in c(
  "How many times did Liz Watson record at least 8 gains in a game against the Swifts in 2024?",
  "How many times did Liz Watson record at least 8 gains in 2024 against the Swifts?",
  "What was Liz Watson's highest netPoints in 2024 against the Swifts in a game?"
)) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "answer", question)
  stopifnot(result$plan[[1]]$opponent$id == 11L, identical(result$plan[[1]]$seasons, 2024L))
}

# Partial names and unsupported qualifiers must never silently broaden a query.
for (question in c(
  "What was Liz Watson Smith's highest netPoints in a game?",
  "What was Jane Liz Watson's highest netPoints in a game?",
  "What was the highest netPoints in a game by Liz Watson Smith?",
  "How many times did Liz Watson Smith record more than 100 netPoints in a game?",
  "Show Liz Watson Smith netPoints by season in 2022 and 2024.",
  "Compare Liz Watson Smith and Grace Nweke in netPoints in 2024 and 2025.",
  "Liz Watson Smith versus Grace Nweke on netPoints in 2024 and 2025.",
  "What was the Vixens' highest score against the Swifts United in 2025?",
  "Which players had the most gains for the Vixens United in 2025?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "clarify", paste(domain, question))
    assert_equal(result$plan, NULL, question)
  }
}
for (question in c(
  "What was Liz Watson's highest netPoints in the first quarter of a game?",
  "What was the Vixens' highest score in quarter 2 in 2025?",
  "What was the Vixens' highest score in Q3 in 2025?",
  "What was Liz Watson's highest netPoints in games she won?",
  "What was Liz Watson's highest netPoints in a game she won?",
  "What was the Vixens' highest score in matches they lost in 2025?",
  "What was the Vixens' highest score in drawn matches in 2025?",
  "What was the Vixens' highest score in a win in 2025?",
  "What was the Vixens' highest score in victories in 2025?",
  "What was the Vixens' highest score in matches they beat the Swifts in 2025?",
  "What was the Vixens' highest score when the Vixens were winning in 2025?",
  "What was the Vixens' highest score when the Vixens lost in 2025?",
  "What was Liz Watson's highest netPoints in games where the Vixens won?",
  "Show the Vixens' highest score by match outcome in 2025."
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "builder", paste(domain, question))
    assert_equal(result$plan, NULL, question)
    stopifnot(length(result$unresolved) > 0L)
  }
}
for (question in c("Show Liz Watson netPoints by season in 2022, 2024.",
                   "Show Liz Watson netPoints by season from 2022, 2024.",
                   "Show Liz Watson netPoints by season in 2022,2024, 2026.")) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "answer", paste(domain, question))
    assert_equal(result$plan[[1]]$seasons, if (grepl("2026", question)) c(2022L, 2024L, 2026L) else c(2022L, 2024L), question)
  }
}
result <- interpret_ask_stats_question("What was Liz Watson's highest netPoints in the first quarter of a game?", "domestic", catalog)
assert_equal(result$unresolved, list("quarter"), "The quarter qualifier remains unresolved.")
result <- interpret_ask_stats_question("How many times did Liz Watson record more than 10.5 gains in quarter 2 in 2022, 2024?", "domestic", catalog)
assert_equal(result$unresolved, list("quarter", "threshold"), "A season list must not mask a decimal threshold or quarter.")
assert_equal(result$prefill$threshold, NULL, "A quarter or decimal fragment must not become a threshold.")
assert_equal(result$prefill$seasons, c(2022L, 2024L), "The season list survives the handoff.")
result <- interpret_ask_stats_question("How many matches did the Vixens win against the Swifts in 2024?", "domestic", catalog)
assert_equal(result$action, "answer", "An explicit win count against an opponent remains supported.")
assert_equal(result$plan[[1]]$shape, "team_wins", "A win count is not an outcome qualifier.")
result <- interpret_ask_stats_question("What was Liz Watson's highest netPoints in games she won?", "domestic", catalog)
assert_equal(result$prefill$measure, "netPoints", "A win qualifier must not replace the requested stat.")
assert_equal(result$unresolved, list("match_result"), "The result qualifier remains unresolved.")
result <- interpret_ask_stats_question("Show Liz Watson netPoints by season in 2020, 2024.", "domestic", catalog)
assert_equal(result$missing, "season_not_in_archive", "Comma-separated seasons still require validation.")
result <- interpret_ask_stats_question("How many times did Liz Watson record more than 2022,2024 gains in a game?", "domestic", catalog)
assert_equal(result$missing, "threshold", "A four-digit decimal threshold is not a season list.")
result <- interpret_ask_stats_question("What was Liz Watson Smith's highest netPoints in the first quarter?", "domestic", catalog)
stopifnot(!identical(result$action, "answer"), is.null(result$plan), is.null(result$prefill$entity))
result <- interpret_ask_stats_question("Which players had the most gains for the Vixens United in the first quarter?", "domestic", catalog)
stopifnot(!identical(result$action, "answer"), is.null(result$plan), is.null(result$prefill$team_filter))

# Day-of-week filters are not supported by the executor and must be handed off.
for (qualifier in c("on Monday", "on Tuesdays", "on Wednesday", "on Thursday", "on Friday",
                    "on Saturday", "on Sunday", "on Sun", "on Thurs", "on a Fri", "on the Sat",
                    "at weekends", "on the weekend", "on weekdays", "on week days", "by day of the week")) {
  question <- paste("What was the Vixens' highest score", qualifier, "in 2025?")
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "builder", paste(domain, question))
    assert_equal(result$plan, NULL, question)
    stopifnot("day_of_week" %in% unlist(result$unresolved))
    assert_equal(result$prefill$entity$id, 10L, question)
    assert_equal(result$prefill$seasons, 2025L, question)
  }
}
day_name_catalog <- catalog
day_name_catalog$players <- rbind(day_name_catalog$players, data.frame(
  id = 3L, name = "Sunday Aryang", aliases = I(list(c("Sunday Aryang", "Sunday"))), stringsAsFactors = FALSE
))
result <- interpret_ask_stats_question("What was Sunday Aryang's highest netPoints in a game in 2025?", "domestic", day_name_catalog)
assert_equal(result$action, "answer", "A weekday in a player's full name is not a weekday filter.")
assert_equal(result$plan[[1]]$entity$id, 3L, "The named player is retained.")
result <- interpret_ask_stats_question("What was Sunday Aryang's highest netPoints on Sunday in 2025?", "domestic", day_name_catalog)
assert_equal(result$action, "builder", "A weekday filter remains detectable alongside a player's name.")
stopifnot("day_of_week" %in% unlist(result$unresolved), is.null(result$plan))
result <- interpret_ask_stats_question("How many times did Liz Watson record more than 10.5 gains on Sunday in 2025?", "domestic", catalog)
assert_equal(result$action, "builder", "The weekday filter takes priority over decimal clarification.")
assert_equal(result$unresolved, list("day_of_week", "threshold"), "Both constraints remain unresolved.")
assert_equal(result$prefill$threshold, NULL, "A decimal fragment must not become a threshold.")
result <- interpret_ask_stats_question("What was the highest score by Vixens and Swifts on Sunday in 2025?", "domestic", catalog)
assert_equal(result$action, "builder", "Ambiguous subjects must not hide a weekday filter.")
stopifnot("day_of_week" %in% unlist(result$unresolved), is.null(result$plan))
result <- interpret_ask_stats_question("What was Liz Watson Smith's highest netPoints on Sunday?", "domestic", catalog)
assert_equal(result$action, "builder", "An unresolved subject with a weekday must be handed off safely.")
stopifnot(all(c("entity", "day_of_week") %in% unlist(result$unresolved)), is.null(result$prefill$entity))

# Unsupported filters must not be discarded or inverted into an executable plan.
for (question in c(
  "What was the Vixens' highest score in finals in 2025?",
  "What was the Vixens' highest score in the final in 2025?",
  "What was the Vixens' highest score in the grand final in 2025?",
  "What was the Vixens' highest grand final score in 2025?",
  "What was the Vixens' highest score in a semi-final in 2025?",
  "What was the Vixens' highest score in the preliminary final in 2025?",
  "What was Liz Watson's highest netPoints in rd4 in 2025?",
  "What was Liz Watson's highest netPoints in rnd4 in 2025?",
  "What was Liz Watson's highest netPoints in rnds4 in 2025?",
  "What was Liz Watson's highest netPoints in r. 4 in 2025?",
  "What was Liz Watson's second highest netPoints in a game?",
  "What was Liz Watson's 2nd highest netPoints in a game?",
  "Who had the third most gains in a match?",
  "Who had the 11th lowest intercepts in a match?",
  "Who had the thirteenth highest intercepts in a match?",
  "Who had the twentieth highest intercepts in a match?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "builder", paste(domain, question))
    assert_equal(result$plan, NULL, question)
    if (grepl("second|2nd|third|11th|thirteenth|twentieth", question)) {
      assert_equal(result$prefill$ranking, NULL, "An ordinal must not be prefilled as a first-place ranking.")
    }
  }
}
for (question in c(
  "Which players had at least 5 gains and at most 10 gains in 2025?",
  "Which players had 5-10 gains in 2025?",
  "Which players had 5–10 or more gains in 2025?",
  "Which players had at least 5 gains and at most 10 in 2025?",
  "Which players had 5 or more gains and 10 or fewer in 2025?",
  "Which players had at least 5 gains and at least 5 gains in 2025?",
  "Which players had gains at least 5 and gains at most 10 in 2025?",
  "Which players had 5 or more gains and 8 or more intercepts and at most 10 gains in 2025?",
  "Which players had at least 5 gains and intercepts in 2025?",
  "Which players had at least 5 gains and blocks in 2025?",
  "Which players had the most gains and blocks in 2025?",
  "Which players had the most gains and intercepts in 2025?",
  "How many times did Liz Watson record 5 gains and 8 penalties in a game?",
  "How many times did Liz Watson record at least 5 gains and 8 mysteryStats in a game?",
  "How many times did Liz Watson record at least 5 gains with 8 mysteryStats in a game?",
  "How many times did Liz Watson record at least 5 gains and deflections in a game?",
  "How many times did Liz Watson record at least 5 gains and a deflection in a game?",
  "How many times did Liz Watson record at least 5 gains and at most 2 defensive rebounds in a game?",
  "How many times did Liz Watson record more than -10 netPoints in a game?",
  "How many times did Liz Watson record netPoints below -10 in a game?",
  "How many times did Liz Watson record -10 or more netPoints in a game?",
  "How many times did Liz Watson record netPoints at most −10 in a game?",
  "How many times did Liz Watson record netPoints at most –10 in a game?",
  "How many times did Liz Watson record 2025 -10 or more netPoints in a game?",
  "How many times did Liz Watson record more than minus 10 netPoints in a game?",
  "How many times did Liz Watson record zero gains in a game?",
  "How many times did Liz Watson record 0 gains in a game?",
  "How many times did Liz Watson score 1 point in a game?",
  "How many times did Liz Watson score 1 goal in a game?",
  "What was Liz Watson's highest 1 goal game?",
  "How many times did Liz Watson record 8 gains in a game?",
  "Which players had 5 gains and 8 intercepts in 2025?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    if (identical(result$action, "answer") || !is.null(result$plan)) stop("Unsafe answer: ", domain, " ", question, call. = FALSE)
    if (identical(result$action, "builder")) {
      assert_equal(result$prefill$threshold, NULL, paste("Unsafe threshold prefill:", question))
    }
  }
}
for (question in c("How many times did Liz Watson record exactly 0 gains in a game?",
                   "How many times did Liz Watson record at least 0 gains in a game?",
                   "How many times did Liz Watson record exactly zero gains in a game?")) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$threshold, 0, question)
}

result <- interpret_ask_stats_question("What was the Vixens' highest final score in 2025?", "domestic", catalog)
assert_equal(result$action, "answer", "Final score without a finals qualifier remains executable.")
result <- interpret_ask_stats_question("How many times did Liz Watson record at least 1 net point in a game?", "domestic", catalog)
assert_equal(result$action, "answer", "Singular net point retains its distinct measure.")
assert_equal(result$plan[[1]]$measure, "netPoints", "Net points must not become scoring points.")
assert_equal(result$plan[[1]]$threshold, 1, "A supported explicit threshold is retained.")
result <- interpret_ask_stats_question("Which players had at least 5 gains and at least 8 intercepts in 2025?", "domestic", catalog)
assert_equal(result$action, "answer", "Explicit different-stat combinations remain supported.")
assert_equal(length(result$plan[[1]]$conditions), 2L, "Both valid conditions are retained.")
result <- interpret_ask_stats_question("Show every player with 8 gains in 2025.", "domestic", catalog)
assert_equal(result$action, "builder", "A broad request with a bare threshold must not execute.")
assert_equal(result$prefill$threshold, NULL, "An ambiguous comparator must not be prefilled.")
stopifnot("comparator" %in% unlist(result$unresolved))
result <- interpret_ask_stats_question("How many times did Liz Watson record more than -10 netPoints in round 4 in 2025?", "domestic", catalog)
assert_equal(result$action, "builder", "Unsupported filters take priority over signed threshold clarification.")
assert_equal(result$prefill$threshold, NULL, "A negative threshold must not be handed off as positive.")
assert_equal(result$unresolved, list("round", "threshold"), "Both unsupported constraints are exposed.")

for (question in c(
  "What was the Vixens' highest score in round 4 in 2025?",
  "What was Liz Watson's highest netPoints in the 4th round of 2025?",
  "What was Liz Watson's highest netPoints in R4 in 2025?",
  "What was Liz Watson's highest netPoints in rd. 4 in 2025?",
  "What was Liz Watson's highest netPoints in rnd 4 in 2025?",
  "How many times did Liz Watson record 8 gains in rounds 3 to 5 in 2025?",
  "What was the Vixens' highest score not against the Swifts in 2025?",
  "What was Liz Watson's highest netPoints excluding the Swifts in 2025?",
  "What was the highest score for teams other than the Vixens in 2025?",
  "How many times didn't the Vixens beat the Swifts in 2025?",
  "What was the Vixens' highest score without playing the Swifts in 2025?",
  "What was the Vixens' highest score not in 2025?",
  "What was the Vixens' highest score except against the Swifts in 2025?",
  "What was the Vixens' highest score against teams other than the Swifts in 2025?",
  "What was the Vixens' highest score not against the Swifts in round 4 in 2025?",
  "What was the Vixens' highest score when they can't play against the Swifts in 2025?",
  "What was the Vixens' highest score when they cannot play against the Swifts in 2025?",
  "What was the highest score by Vixens and Swifts in round 4 of 2025?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "builder", paste(domain, question))
    assert_equal(result$plan, NULL, paste(domain, question))
  }
}
result <- interpret_ask_stats_question("What was the Vixens' highest score not against the Swifts in 2025?", "domestic", catalog)
assert_equal(result$prefill$entity$id, 10L, "The positive subject should survive an excluded-opponent handoff.")
assert_equal(result$prefill$measure, "team_match_score", "The understood measure should survive the handoff.")
assert_equal(result$prefill$seasons, 2025L, "The positive season should survive the handoff.")
assert_equal(result$prefill$opponent, NULL, "The excluded opponent must not become a positive filter.")
assert_equal(result$unresolved, list("negation"), "The builder must show the unresolved exclusion.")
result <- interpret_ask_stats_question("What was the Vixens' highest score not against the Swifts and not in 2025?", "domestic", catalog)
assert_equal(result$prefill$seasons, NULL, "A negated season must not become a positive filter.")
result <- interpret_ask_stats_question("What was the highest score for teams other than the Vixens in 2025?", "domestic", catalog)
assert_equal(result$prefill$entity, NULL, "A negated entity must not be prefilled as a positive subject.")
assert_equal(result$prefill$team_filter, NULL, "A negated entity must not be prefilled as a positive team filter.")
result <- interpret_ask_stats_question("How many times did Liz Watson record 10.5 gains in round 4 in 2025?", "domestic", catalog)
assert_equal(result$action, "builder", "A round filter takes priority over decimal clarification.")
assert_equal(result$prefill$threshold, NULL, "A decimal fragment or round number must not become a builder threshold.")
assert_equal(result$unresolved, list("round", "threshold"), "The builder must show both unresolved constraints.")
result <- interpret_ask_stats_question("How many times did Liz Watson record more than 10.5 gains not against the Swifts?", "domestic", catalog)
assert_equal(result$action, "builder", "An exclusion takes priority over decimal clarification.")
assert_equal(result$prefill$threshold, NULL, "An excluded-opponent handoff must not contain a decimal fragment.")
assert_equal(result$unresolved, list("negation", "threshold"), "The builder must show both unresolved constraints.")
result <- interpret_ask_stats_question("What was the Vixens' highest score against the Swifts in 2025?", "domestic", catalog)
assert_equal(result$action, "answer", "A positive opponent filter remains executable.")
assert_equal(result$plan[[1]]$opponent$id, 11L, "A positive opponent filter must be retained.")

for (question in c(
  "How many times did Liz Watson record more than 10.5 netPoints in a game?",
  "How many times did Liz Watson record netPoints at most 10.5 in a game?",
  "How many times did Liz Watson record 10.5 or more netPoints in a game?",
  "How many Vixens matches were decided by more than 10.5 points in 2025?",
  "How many times did Liz Watson record more than .5 gains in a game?",
  "How many times did Liz Watson record more than 10,5 gains in a game?",
  "How many times did Liz Watson record more than 10 . 5 gains in a game?",
  "How many times did Liz Watson record more than 10, 5 gains in a game?",
  "How many times did Liz Watson record not more than 10.5 gains in a game?",
  "How many times did Liz Watson record 10.5 or more gains and 8 intercepts in a game?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    assert_equal(result$action, "clarify", paste(domain, question))
    assert_equal(result$plan, NULL, paste(domain, question))
  }
}

vixens_score <- interpret_ask_stats_question(
  "What was the Vixens' highest score in the past five years?", "domestic", catalog
)
assert_equal(vixens_score$action, "answer", "Team-score question should be executable.")
assert_equal(vixens_score$plan[[1]]$shape, "match_record", "Team-score question should query a match record.")
assert_equal(vixens_score$plan[[1]]$measure, "team_match_score", "Team score must use the authoritative match score.")
assert_equal(vixens_score$plan[[1]]$entity$id, 10L, "Short team alias should resolve to the canonical team.")
assert_equal(vixens_score$plan[[1]]$seasons, 2022L:2026L, "Relative seasons should resolve against the archive catalog.")

netpoints_count <- interpret_ask_stats_question(
  "How many times did Liz Watson record more than 100 netPoints in a game?", "domestic", catalog
)
assert_equal(netpoints_count$action, "answer", "Player threshold count should be executable.")
assert_equal(netpoints_count$plan[[1]]$shape, "threshold_count", "Player threshold should count match rows.")
assert_equal(netpoints_count$plan[[1]]$measure, "netPoints", "netPoints must remain distinct from scoring points.")
assert_equal(netpoints_count$plan[[1]]$comparator, ">", "More than is strict greater-than.")
assert_equal(netpoints_count$plan[[1]]$threshold, 100, "Threshold should be numeric.")

assist_count <- interpret_ask_stats_question(
  "How many times did Liz Watson record at least 5 goal assists in a match in 2024?", "domestic", catalog
)
assert_equal(assist_count$action, "answer", "Goal assist counts should be executable.")
assert_equal(assist_count$plan[[1]]$shape, "threshold_count", "Goal assists must not add a goals condition.")
assert_equal(assist_count$plan[[1]]$measure, "goalAssists", "The threshold must use goal assists.")
assist_combo <- interpret_ask_stats_question(
  "Which players had 5 or more goal assists and 8 or more gains in 2024?", "domestic", catalog
)
assert_equal(length(assist_combo$plan[[1]]$conditions), 2L, "The combination must contain only the two requested stats.")
assert_equal(vapply(assist_combo$plan[[1]]$conditions, `[[`, character(1), "measure"), c("goalAssists", "gain"), "Combined stat measures")

international_score <- interpret_ask_stats_question(
  "What was the Diamonds' highest match score in the past five years?", "international", catalog
)
assert_equal(international_score$action, "answer", "International team-score question should be executable.")
assert_equal(international_score$plan[[1]]$measure, "team_match_score", "International score should use the match score row.")
assert_equal(international_score$plan[[1]]$entity$id, 12L, "Diamonds alias should resolve within the international archive.")

ambiguous_player_score <- interpret_ask_stats_question(
  "What was Liz Watson's score?", "domestic", catalog
)
assert_equal(ambiguous_player_score$action, "clarify", "A player score without a requested scope needs clarification.")
assert_equal(ambiguous_player_score$missing, "scope", "Clarification should name the missing scope.")
assert_equal(ambiguous_player_score$plan, NULL, "Clarification must not execute a query.")

seasonal_catalog <- catalog
seasonal_catalog$players <- data.frame(
  id = c(1L, 2L), name = c("Alex Archer", "Tahlia Turner"),
  aliases = I(list("Alex Archer", "Tahlia Turner")), stringsAsFactors = FALSE
)
# Ambiguity belongs to each subject phrase, even if another subject already matched that ID.
alias_comparison_catalog <- seasonal_catalog
alias_comparison_catalog$players$aliases[[1]] <- c("Alex Archer", "Abby Foster", "Jordan Vale", "Riley Hart", "Mia Players", "Mia Teams", "Mia And Rose", "Mia And Lily", "Mia Points")
alias_comparison_catalog$players$aliases[[2]] <- c("Tahlia Turner", "Foster", "Jordan Vale", "Mia And Rose", "Mia Points")
alias_comparison_catalog$players <- rbind(alias_comparison_catalog$players, data.frame(
  id = 5L, name = "Riley Hart", aliases = I(list("Riley Hart")), stringsAsFactors = FALSE
))
for (case in list(
  list("Compare Jordan Vale and Alex Archer in points across 2024 and 2025.", c(1L, 2L)),
  list("Compare Alex Archer and Jordan Vale in points across 2024 and 2025.", c(1L, 2L)),
  list("Compare Alex Archer and Riley Hart in points across 2024 and 2025.", c(1L, 5L)),
  list("Compare Riley Hart and Tahlia Turner in points across 2024 and 2025.", c(1L, 5L)),
  list("Compare Jordan Vale points in 2024 and 2025.", c(1L, 2L)),
  list("Compare Mia And Rose and Alex Archer in points across 2024 and 2025.", c(1L, 2L)),
  list("Compare Mia And Rose points in 2024 and 2025.", c(1L, 2L)),
  list("Compare Mia Points and Alex Archer in points across 2024 and 2025.", c(1L, 2L)),
  list("Jordan Vale versus Alex Archer on points in 2024 and 2025.", c(1L, 2L))
)) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", alias_comparison_catalog)
  assert_equal(result$action, "clarify", case[[1]])
  assert_equal(result$missing, "entity", case[[1]])
  stopifnot(is.null(result$plan), setequal(vapply(result$candidates, `[[`, integer(1), "id"), case[[2]]))
}
for (question in c("Compare Abby Foster and Tahlia Turner in points across 2024 and 2025.",
                   "Compare Mia Players and Tahlia Turner in points across 2024 and 2025.",
                   "Compare Mia Teams and Tahlia Turner in points across 2024 and 2025.",
                   "Compare Mia And Lily and Tahlia Turner in points across 2024 and 2025.",
                   "Compare Mia And Lily points in 2024 and 2025.",
                   "Compare Abby Foster and Foster in points across 2024 and 2025.",
                   "Show Abby Foster points by season in 2025.")) {
  result <- interpret_ask_stats_question(question, "domestic", alias_comparison_catalog)
  assert_equal(result$action, "answer", question)
  stopifnot(result$plan[[1]]$entity$id == 1L, is.null(result$plan[[1]]$team_filter))
}

two_fosters <- interpret_ask_stats_question("Compare Abby Foster and Foster in points across 2024 and 2025.", "domestic", alias_comparison_catalog)
stopifnot(identical(vapply(two_fosters$plan[[1]]$entities, `[[`, integer(1), "id"), c(1L, 2L)))

group_catalog <- hawks_catalog
group_catalog$players$aliases <- I(lapply(group_catalog$players$aliases, function(x) c(x, "Players")))
group_request <- "Compare every Harbour Hawks players with every Super Netball players on netPoints since 2024."
group_result <- interpret_ask_stats_question(group_request, "international", group_catalog)
stopifnot(identical(group_result$action, "builder"), is.null(group_result$plan),
  identical(group_result$prefill$group_type, "players"), length(group_result$prefill$entity_groups) == 2L,
  identical(group_result$prefill$entity_groups[[1]]$team$id, 14L),
  "cross_archive_comparison" %in% unlist(group_result$unresolved))
group_result <- interpret_ask_stats_question("Compare every Mia Players players with every Super Netball players on points since 2024.", "domestic", alias_comparison_catalog)
stopifnot(group_result$action %in% c("builder", "clarify"), is.null(group_result$plan))

# Only fully represented domestic two-player comparisons retain an unavailable-season draft.
alias_comparison_catalog$players$aliases[[1]] <- c(alias_comparison_catalog$players$aliases[[1]], "Total Archer", "A Archer")
for (case in list(
  list("Compare Alex Archer and Tahlia Turner on intercepts in 2035?", "intercepts", NULL),
  list("Compare Tahlia Turner with Alex Archer in total points in 2035?", "points", "total"),
  list("Compare Abby Foster and Foster on average goal assists in 2035?", "goalAssists", "average"),
  list("Compare Mia And Lily and Tahlia Turner on gains in 2035?", "gain", NULL),
  list("Compare Total Archer and Tahlia Turner on intercepts in 2035?", "intercepts", NULL)
)) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", alias_comparison_catalog)
  ids <- if (grepl("Tahlia Turner with", case[[1]])) c(2L, 1L) else c(1L, 2L)
  players <- lapply(ids, function(id) list(type = "player", id = id, name = alias_comparison_catalog$players$name[alias_comparison_catalog$players$id == id]))
  expected <- list(domain = "domestic", shape = "comparison", entity = players[[1]], entities = players,
    measure = case[[2]], ranking = "highest", seasons = integer(), grain = "season")
  if (!is.null(case[[3]])) expected$aggregation <- case[[3]]
  assert_equal(result, list(action = "clarify", missing = "season_not_in_archive", understood = expected, plan = NULL), case[[1]])
}
for (question in c(
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035 while wearing bibs?",
  "Compare Alex Archer and Tahlia Turner on defensive intercepts in 2035?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035 against the Swifts?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035 at home?",
  "Compare Alex Archer and Tahlia Turner on intercepts in the World Cup in 2035?",
  "Compare Alex Archer and Tahlia Turner on intercepts with at least 3 gains in 2035?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035 and 2025?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035/36?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035's?",
  "Compare Alex Archer and Tahlia Turner on average total intercepts in 2035?",
  "Compare Alex Archer and Alex Archer on intercepts in 2035?",
  "Compare Alex Archer and A Archer on intercepts in 2035?",
  "Compare Alex Archer and Tahlia Turner on intercepts since 2035?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035 or 2036?",
  "Compare Alex Archer and Tahlia Turner on intercepts in 2035, please?",
  "Compare Alex Archer and Jordan Vale on intercepts in 2035?",
  "Compare Jordan Vale and Alex Archer on intercepts in 2035?",
  "Compare Alex Archer and Mystery Player on intercepts in 2035?",
  "Compare Alex Archer and Swifts on intercepts in 2035?",
  "Compare Alex Archer and Tahlia Turner and Riley Hart on intercepts in 2035?"
)) {
  result <- interpret_ask_stats_question(question, "domestic", alias_comparison_catalog)
  stopifnot(!identical(result$action, "answer"), is.null(result$plan), is.null(result$understood$shape))
}
international_comparison <- interpret_ask_stats_question("Compare Alex Archer and Tahlia Turner on intercepts in 2035?", "international", seasonal_catalog)
stopifnot(is.null(international_comparison$understood$shape), is.null(international_comparison$plan))
collision_catalog <- seasonal_catalog
collision_catalog$teams$aliases[[1]] <- c(collision_catalog$teams$aliases[[1]], "Alex Archer")
collision <- interpret_ask_stats_question("Compare Alex Archer and Tahlia Turner on intercepts in 2035?", "domestic", collision_catalog)
stopifnot(is.null(collision$understood$shape), is.null(collision$plan))
split_catalog <- seasonal_catalog
split_catalog$players$aliases[[2]] <- c("Tahlia Turner", "Tahlia and Turner")
split_catalog$players <- rbind(split_catalog$players, data.frame(
  id = c(3L, 4L), name = c("Alex Archer And Tahlia", "Turner"),
  aliases = I(list("Alex Archer And Tahlia", "Turner")), stringsAsFactors = FALSE
))
split <- interpret_ask_stats_question("Compare Alex Archer and Tahlia and Turner on intercepts in 2035?", "domestic", split_catalog)
stopifnot(is.null(split$understood$shape), is.null(split$plan))
unknown_extra <- interpret_ask_stats_question("Compare Alex Archer and Tahlia Turner on intercepts in 2035 while wearing bibs?", "domestic", seasonal_catalog)
assert_equal(unknown_extra, list(action = "clarify", missing = "season_not_in_archive",
  understood = list(entity = list(type = "player", id = 1L, name = "Alex Archer"), measure = "intercepts"), plan = NULL),
  "Unrepresented wording keeps the existing safe fallback.")

# Only fully represented international two-team scores retain the unavailable-season draft.
score_catalog <- catalog
score_catalog$teams <- rbind(score_catalog$teams, data.frame(
  id = 14L, name = "England", aliases = I(list(c("England", "Roses"))), stringsAsFactors = FALSE
))
score_catalog$teams$aliases[[3]] <- c(score_catalog$teams$aliases[[3]], "Total Diamonds", "Australia and Diamonds")
for (case in list(
  list("Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?", c(12L, 14L), NULL),
  list("Compare England with Diamonds average match score in 2035 World Cup?", c(14L, 12L), "average"),
  list("Compare Total Diamonds and Roses total match scores in the 2035 Netball World Cup!", c(12L, 14L), "total"),
  list("Compare Australia and Diamonds and England match scores in the 2035 World Cup?", c(12L, 14L), NULL),
  list("Compare Total Diamonds and Roses match scores in the 2035 World Cup?", c(12L, 14L), NULL)
)) {
  result <- interpret_ask_stats_question(case[[1]], "international", score_catalog)
  teams <- lapply(case[[2]], function(id) list(type = "team", id = id, name = score_catalog$teams$name[score_catalog$teams$id == id]))
  expected <- list(domain = "international", shape = "comparison", entity = teams[[1]], entities = teams,
    measure = "team_match_score", ranking = "highest", seasons = integer(), grain = "season", competition = "Netball World Cup")
  if (!is.null(case[[3]])) expected$aggregation <- case[[3]]
  assert_equal(result, list(action = "clarify", missing = "season_not_in_archive", understood = expected, plan = NULL), case[[1]])
}
for (question in c(
  "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup while wearing bibs?",
  "Compare Australian Diamonds and England defensive match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England match scores and gains in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England match scores in round 4 in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England match scores not in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England match scores in 2035?",
  "Compare Australian Diamonds and England match scores in the 2035 Mystery Cup?",
  "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup and Constellation Cup?",
  "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup or 2036?",
  "Compare Australian Diamonds and England match scores in the 2035/36 Netball World Cup?",
  "Compare Australian Diamonds and England match scores in the 2035's Netball World Cup?",
  "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup, please?",
  "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup at home?",
  "Compare Australian Diamonds and England weighted average match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England highest match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and Australian Diamonds match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and Diamonds match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and Unknown match scores in the 2035 Netball World Cup?",
  "Compare Unknown and England match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds United and England match scores in the 2035 Netball World Cup?",
  "Compare Liz Watson and England match scores in the 2035 Netball World Cup?",
  "Compare Australian Diamonds and England and Roses match scores in the 2035 Netball World Cup?"
)) {
  result <- interpret_ask_stats_question(question, "international", score_catalog)
  stopifnot(!identical(result$action, "answer"), is.null(result$plan),
    is.null(result$understood$shape), is.null(result$prefill$shape))
}
score_collision <- score_catalog
score_collision$teams$aliases[[1]] <- c(score_collision$teams$aliases[[1]], "England")
score_player_collision <- score_catalog
score_player_collision$players$aliases[[1]] <- c(score_player_collision$players$aliases[[1]], "England")
score_split <- score_catalog
score_split$teams <- rbind(score_split$teams, data.frame(id = c(15L, 16L),
  name = c("Australia", "Diamonds And England"), aliases = I(list("Australia", "Diamonds And England"))))
score_comp_collision <- score_catalog
score_comp_collision$competitions <- c(score_comp_collision$competitions, "World Cup")
score_aggregation_collision <- score_catalog
score_aggregation_collision$teams <- rbind(score_aggregation_collision$teams, data.frame(
  id = 17L, name = "England Average", aliases = I(list("England Average"))))
for (case in list(
  list(score_collision, "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?"),
  list(score_player_collision, "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?"),
  list(score_split, "Compare Australia and Diamonds and England match scores in the 2035 Netball World Cup?"),
  list(score_comp_collision, "Compare Australian Diamonds and England match scores in the 2035 World Cup?"),
  list(score_aggregation_collision, "Compare Australian Diamonds and England average match scores in the 2035 World Cup?")
)) {
  result <- interpret_ask_stats_question(case[[2]], "international", case[[1]])
  stopifnot(!identical(result$action, "answer"), is.null(result$plan),
    is.null(result$understood$shape), is.null(result$prefill$shape))
}
unknown_score <- interpret_ask_stats_question("Compare Australian Diamonds and England match scores in the 2035 Netball World Cup while wearing bibs?", "international", score_catalog)
assert_equal(unknown_score, list(action = "clarify", missing = "season_not_in_archive",
  understood = list(entity = list(type = "team", id = 12L, name = "Australian Diamonds"), measure = "team_match_score"), plan = NULL),
  "Unrepresented international wording keeps the existing safe fallback.")

# A comparison's aggregation must come from the requested stat, not a name or qualifier.
for (case in list(
  list("Compare the Swifts' average match score in 2024 and 2025.", "average"),
  list("Compare the Swifts' total match score in 2024 and 2025.", "total"),
  list("Compare the Swifts' match score in 2024 and 2025.", NULL)
)) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", catalog)
  assert_equal(result$action, "answer", case[[1]])
  assert_equal(result$plan[[1]]$aggregation, case[[2]], case[[1]])
  assert_equal("aggregation" %in% names(result$plan[[1]]), !is.null(case[[2]]), case[[1]])
}
for (question in c(
  "Compare the Swifts' median match score in 2024 and 2025.",
  "Compare the Swifts' weighted average match score in 2024 and 2025.",
  "Compare the Swifts' mystery match score in 2024 and 2025.",
  "Compare the Swifts' average match score in 2024 and 2025 while wearing bibs.",
  "Compare the Swifts' match score in 2024 and 2025 with average attendance."
)) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  stopifnot(!identical(result$action, "answer"), is.null(result$plan))
}
name_catalog <- catalog
name_catalog$teams$name[[2]] <- "Average Swifts"
name_catalog$teams$aliases[[2]] <- "Average Swifts"
result <- interpret_ask_stats_question("Compare Average Swifts match score in 2024 and 2025.", "domestic", name_catalog)
assert_equal(result$action, "answer", "An aggregation word in an entity name is not an aggregation.")
stopifnot(!"aggregation" %in% names(result$plan[[1]]))

seasonal_cases <- list(
  list("Show Alex Archer points by season from 2024 through 2025.", "trend", "points", 1L),
  list("Show Alex Archer points trend across 2024 and 2025.", "trend", "points", 1L),
  list("Compare Alex Archer and Tahlia Turner in points across 2024 and 2025.", "comparison", "points", c(1L, 2L)),
  list("Compare Alex Archer and Tahlia Turner in goals across 2024 and 2025.", "comparison", "goals", c(1L, 2L)),
  list("Compare Alex Archer and Tahlia Turner in netPoints across 2024 and 2025.", "comparison", "netPoints", c(1L, 2L)),
  list("Compare Alex Archer and Tahlia Turner in points in 2025.", "comparison", "points", c(1L, 2L), 2025L),
  list("Compare Alex Archer points in 2024 and 2025.", "comparison", "points", 1L)
)
for (case in seasonal_cases) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", seasonal_catalog)
  assert_equal(result$action, "answer", case[[1]])
  step <- result$plan[[1]]
  assert_equal(step$shape, case[[2]], case[[1]])
  assert_equal(step$measure, case[[3]], case[[1]])
  assert_equal(step$seasons, if (length(case) == 5L) case[[5]] else 2024L:2025L, case[[1]])
  subjects <- if (identical(step$shape, "comparison")) step$entities else list(step$entity)
  assert_equal(vapply(subjects, `[[`, integer(1), "id"), case[[4]], case[[1]])
}
for (question in c("Compare Alex Archer and Jane Doe in points across 2024 and 2025.",
                   "Compare Jane Doe and Tahlia Turner in points across 2024 and 2025.",
                   "Compare Alex Archer with Jane Doe in points across 2024 and 2025.",
                   "Show Alex Archer points by season for Jane Doe in 2025.")) {
  result <- interpret_ask_stats_question(question, "domestic", seasonal_catalog)
  assert_equal(result$action, "clarify", question)
  assert_equal(result$missing, "entity", question)
  assert_equal(result$plan, NULL, question)
}
result <- interpret_ask_stats_question("Show Jane Doe points by season from 2024 through 2025.", "domestic", seasonal_catalog)
assert_equal(result$action, "clarify", "An unknown trend subject must not become archive-wide.")
assert_equal(result$missing, c("entity", "measure"), "An unknown trend subject needs resolution.")
assert_equal(result$plan, NULL, "An unknown trend subject must not execute.")
for (question in c("Compare Alex Archer and Tahlia Turner in points.",
                   "Show Alex Archer points trend.")) {
  result <- interpret_ask_stats_question(question, "domestic", seasonal_catalog)
  assert_equal(result$action, "clarify", question)
  assert_equal(result$missing, "scope", question)
  assert_equal(result$plan, NULL, question)
}
result <- interpret_ask_stats_question("Compare Alex Archer and Tahlia Turner in points across 2020 and 2025.", "domestic", seasonal_catalog)
assert_equal(result$missing, "season_not_in_archive", "A comparison must not discard an unknown season.")
assert_equal(result$plan, NULL, "A comparison with an unknown season must not execute.")
result <- interpret_ask_stats_question("Compare Alex Archer points in 2025.", "domestic", seasonal_catalog)
assert_equal(result$action, "clarify", "A single player and season do not make a comparison.")
assert_equal(result$missing, "comparison_entity_or_period", "A comparison needs another subject or period.")
assert_equal(result$plan, NULL, "Incomplete comparison must not execute.")

unsupported_prediction <- interpret_ask_stats_question(
  "Who will win the Super Netball next season?", "domestic", catalog
)
assert_equal(unsupported_prediction$action, "unsupported", "Predictions must not be presented as archive facts.")

# A named subject or filter must never silently become an archive-wide query.
blocked_questions <- c(
  "What was Jane Doe's highest netPoints in a match?",
  "How many times did Jane Doe record more than 100 netPoints in a game?",
  "What is Jane Doe's highest netPoints match?",
  "What was the highest netPoints match for Mystery United in 2025?",
  "Which player had the most netPoints for Mystery United in 2025?",
  "Which players from Mystery United had the most gains in 2025?",
  "Compare Liz Watson and Jane Doe in netPoints in 2024 and 2025.",
  "Compare Liz Watson with Jane Doe across 2024 and 2025 on netPoints.",
  "Liz Watson versus Jane Doe on netPoints in 2024 and 2025.",
  "Compare Liz Watson and Jane Doe 2024 and 2025.",
  "What was the Vixens' highest score against Mystery United in 2025?",
  "What was Liz Watson's highest netPoints against Mystery United in 2025?",
  "How many times did Mystery United beat the Swifts in 2024?",
  "What was the Vixens' highest home score in 2025?",
  "What was the Vixens' highest score away in 2025?",
  "What was the Vixens' highest score at John Cain Arena in 2025?",
  "What was the Vixens' highest score at Melbourne in 2025?",
  "What was the Vixens' highest score in Melbourne in 2025?",
  "What was the Vixens' highest score at home in 2025?",
  "What was the Vixens' highest score in 2020 and 2025?",
  "What was the Vixens' highest score in 2019?",
  "What was the Vixens' highest score in 2035?",
  "What was the Vixens' highest score from 2025 to 2022?",
  "What was the Vixens' highest score in 2022-25?",
  "What was the Vixens' highest score in the Mystery Cup in 2025?",
  "What was the Vixens' highest score in the last 99 seasons?",
  "What was the Vixens' highest goals total in a match in 2025?",
  "Which players had not exactly 8 gains in 2025?",
  "Which players had approximately 8 gains in 2025?",
  "Which players had between 5 and 10 gains in 2025?",
  "Which players had at least 5 and at most 10 gains in 2025?",
  "Which players had 5 or more gains or 8 or more intercepts in 2025?",
  "Which players had 5 gains and 8 intercepts and 10 feeds and 3 assists in 2025?",
  "What was the Diamonds' highest score in the last World Cup?"
)
for (question in blocked_questions) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  if (identical(result$action, "answer") || !is.null(result$plan)) stop("Unsafe answer: ", question, call. = FALSE)
}
archive_record <- interpret_ask_stats_question("Who had the highest netPoints in a match?", "domestic", catalog)
assert_equal(archive_record[["action", exact = TRUE]], "answer", "Explicit archive-wide questions retain an unsuffixed action.")

starter <- interpret_ask_stats_question("Highest single-game intercepts all time", "domestic", catalog)
assert_equal(starter[["action", exact = TRUE]], "answer", "The domestic starter should answer directly.")
assert_equal(starter$plan[[1]]$shape, "match_record", "The starter should query a match record.")
assert_equal(starter$plan[[1]]$entity, list(type = "players"), "The starter should query archive-wide player records.")
assert_equal(starter$plan[[1]]$measure, "intercepts", "The starter should retain intercepts.")
assert_equal(starter$plan[[1]]$ranking, "highest", "The starter should rank highest first.")
assert_equal(starter$plan[[1]]$seasons, integer(), "The starter should cover all available seasons.")
for (question in c("HIGHEST SINGLE GAME INTERCEPTS ALL TIME!",
                   "Which player has the highest single-game intercepts all time?")) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$entity, list(type = "players"), question)
  assert_equal(result$plan[[1]]$shape, "match_record", question)
}
for (question in c("Highest single-game intercepts all time for Jane Doe",
                   "Highest single-game intercepts all time by Jane Doe",
                   "What was Jane Doe's highest intercepts in a match?",
                   "Who had the highest intercepts in a match for Mystery United?")) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "clarify", question)
  assert_equal(result$missing, "entity", question)
  assert_equal(result$plan, NULL, question)
}
result <- interpret_ask_stats_question("Highest single-game intercepts all time", "international", catalog)
assert_equal(result$action, "clarify", "The domestic starter must not invent an international subject.")
assert_equal(result$missing, "entity", "The international starter needs an explicit subject.")

for (question in c("Which players had at least 8 gains in 2024?",
                   "Which players had >= 8 gains in 2024?")) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$shape, "threshold_count", question)
  assert_equal(result$plan[[1]]$comparator, ">=", question)
  assert_equal(result$plan[[1]]$threshold, 8, question)
  assert_equal(result$plan[[1]]$ranking, "highest", question)
}
# Only fully represented single-condition questions retain a structured unavailable-season handoff.
for (case in list(
  list("Which players had at least 8 gains in 2035?", "gain", ">=", 8),
  list("Which players recorded >= 8 gains in 2035?", "gain", ">=", 8),
  list("Which players had > 8 gains in 2035?", "gain", ">", 8),
  list("Which players had <= 8 gains in 2035?", "gain", "<=", 8),
  list("Which player had 8+ gains in a match in 2035?", "gain", ">=", 8),
  list("Which players had 8 gains or fewer in the 2035?", "gain", "<=", 8),
  list("Which players recorded goal assists exactly five in 2035?", "goalAssists", "=", 5),
  list("Which players had less than 2 intercepts in a game in 2035?", "intercepts", "<", 2)
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(case[[1]], domain, catalog)
    assert_equal(result, list(action = "clarify", missing = "season_not_in_archive",
      understood = list(domain = domain, shape = "threshold_count", entity = list(type = "players"),
        measure = case[[2]], comparator = case[[3]], threshold = case[[4]], ranking = "highest",
        seasons = integer(), grain = "match"), plan = NULL), paste(domain, case[[1]]))
  }
}
for (question in c(
  "Which players had at least 8 gains in 2035 while wearing bibs?",
  "Which players had at least 8 defensive gains in 2035?",
  "Which players had at least 8 gains in 2035 with shoes?",
  "Which players had at least 8 gains in 2035 for the Vixens?",
  "Which players for Mystery United had at least 8 gains in 2035?",
  "Which players had at least 8 gains against the Swifts in 2035?",
  "Which players had at least 8 gains in the World Cup in 2035?",
  "Which players did not have at least 8 gains in 2035?",
  "Which players had at least 8 gains and at least 2 intercepts in 2035?",
  "Which players had at least 8 gains and blocks in 2035?",
  "Which players had at least 8 gains in 2035 and 2036?",
  "Which players had at least 8 gains in 2035 and in 2035?",
  "Which players had at least 8 gains since 2035?",
  "Which players had 8 gains in 2035?",
  "Which players had approximately 8 gains in 2035?",
  "Which players had the lowest gains with at least 8 gains in 2035?",
  "Which players had at least 8 gains in 2035 on Sunday?",
  "Which players had at least 8 gains in round 4 in 2035?",
  "Which players had at least 8.5 gains in 2035?",
  "Which players had at least -8 gains in 2035?",
  "Which players had at least 8 mystery gains in 2035?",
  "Which players had at least 8 gains in 2035/36?",
  "Which players had at least 8 gains in 2035's?",
  "Which players had 8+++ gains in 2035?"
)) {
  for (domain in c("domestic", "international")) {
    result <- interpret_ask_stats_question(question, domain, catalog)
    stopifnot(result$action %in% c("clarify", "builder"), is.null(result$plan),
              is.null(result$understood$shape))
  }
}
result <- interpret_ask_stats_question("Which players had at least 8 gains in 2035 while wearing bibs?", "domestic", catalog)
assert_equal(result, list(action = "clarify", missing = "season_not_in_archive",
  understood = list(entity = NULL, measure = "gain"), plan = NULL), "Unsupported suffix keeps the existing clarification")
result <- interpret_ask_stats_question("Which players had at least 8 gains in round 4 in 2035?", "domestic", catalog)
assert_equal(result$action, "builder", "Unsupported round keeps the existing builder handoff")
assert_equal(result$unresolved, list("round", "seasons"), "The round and season remain unresolved")
assert_equal(result$prefill$threshold, NULL, "A round number must not become a threshold")

result <- interpret_ask_stats_question("Which players had the least gains with at least 8 gains in 2024?", "domestic", catalog)
assert_equal(result$plan[[1]]$ranking, "lowest", "An explicit least ranking must survive an at least threshold.")
result <- interpret_ask_stats_question("Which players had the lowest gains with at least 8 gains in 2024?", "domestic", catalog)
assert_equal(result$plan[[1]]$ranking, "lowest", "An explicit lowest ranking must survive an at least threshold.")
result <- interpret_ask_stats_question("Show every player with at least 8 gains in 2024.", "domestic", catalog)
assert_equal(result$action, "builder", "Broad thresholds should use the builder.")
assert_equal(result$prefill$ranking, NULL, "A threshold does not specify a ranking direction.")
for (question in c("What was the Vixens' highest score against Mystery United in 2025?",
                   "What was Liz Watson's highest netPoints against Mystery United in 2025?")) {
  assert_equal(interpret_ask_stats_question(question, "domestic", catalog)$missing, "opponent", question)
}
assert_equal(interpret_ask_stats_question("How many times did Mystery United beat the Swifts in 2024?", "domestic", catalog)$missing, "entity", "A known opponent must not become an unknown subject.")

for (question in c("How many times did Liz Watson record 8 gains or fewer in a game?",
                   "How many times did Liz Watson record gains 8 or fewer in a game?")) {
  result <- interpret_ask_stats_question(question, "domestic", catalog)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$comparator, "<=", question)
  assert_equal(result$plan[[1]]$threshold, 8, question)
}
for (case in list(
  list("How many times did Liz Watson record no more than 8 gains in a game?", "<="),
  list("How many times did Liz Watson record no fewer than 8 gains in a game?", ">="),
  list("How many times did Liz Watson record not more than 8 gains in a game?", "<="),
  list("How many times did Liz Watson record not less than 8 gains in a game?", ">="),
  list("How many times did Liz Watson record no less than 8 gains in a game?", ">="),
  list("How many times did Liz Watson record less than or equal to 8 gains in a game?", "<="),
  list("How many times did Liz Watson record 8 or less gains in a game?", "<="),
  list("How many times did Liz Watson record <= 8 gains in a game?", "<="),
  list("How many times did Liz Watson record < 8 gains in a game?", "<"),
  list("How many times did Liz Watson record 8+ gains in a game?", ">=")
)) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", catalog)
  assert_equal(result$action, "answer", case[[1]])
  assert_equal(result$plan[[1]]$comparator, case[[2]], case[[1]])
}
margin_count <- interpret_ask_stats_question("How many Vixens matches were decided by 5 points or fewer in 2025?", "domestic", catalog)
assert_equal(margin_count$action, "answer", "Trailing comparator on a winning margin is executable.")
assert_equal(margin_count$plan[[1]]$measure, "winning_margin", "Margin must not become the team score.")
assert_equal(margin_count$plan[[1]]$comparator, "<=", "Trailing margin comparator is inclusive.")
assert_equal(margin_count$plan[[1]]$threshold, 5, "Margin threshold is retained.")
net_points <- interpret_ask_stats_question("What was Liz Watson's highest net points game in 2025?", "domestic", catalog)
assert_equal(net_points$plan[[1]]$measure, "netPoints", "Spaced net points are not scoring points.")
range_result <- interpret_ask_stats_question("Show the Vixens' score trend from 2022 through 2025.", "domestic", catalog)
assert_equal(range_result$plan[[1]]$seasons, 2022L:2025L, "Season ranges include intermediate seasons.")
for (question in c("Show the Vixens' score trend in 2022-2025.", "Show the Vixens' score trend between 2022 and 2025.")) {
  assert_equal(interpret_ask_stats_question(question, "domestic", catalog)$plan[[1]]$seasons, 2022L:2025L, question)
}
assert_equal(interpret_ask_stats_question("Show the Vixens' score trend since 2023.", "domestic", catalog)$plan[[1]]$seasons, 2023L:2026L, "Since is an inclusive range.")
competition_result <- interpret_ask_stats_question("What was the Diamonds' highest score in the past two years of the World Cup?", "international", catalog)
assert_equal(competition_result$action, "answer", "A competition window with metadata is executable.")
assert_equal(competition_result$plan[[1]]$competition, "Netball World Cup", "Competition is retained.")
assert_equal(competition_result$plan[[1]]$seasons, c(2022L, 2025L), "Relative windows use competition seasons.")
assert_equal(competition_result$plan[[1]]$season_window$count, 2L, "Competition window retains the requested count.")
# Explicit seasons are validated against the whole archive, not competition coverage.
competition_gap <- catalog
competition_gap$competition_seasons$`Constellation Cup` <- c(2022L, 2024L, 2026L)
for (case in list(
  list("in 2023", 2023L),
  list("in 2023 and 2024", c(2023L, 2024L)),
  list("from 2023 through 2025", 2023L:2025L),
  list("since 2023", 2023L:2026L)
)) {
  question <- paste("What was the Diamonds' highest score in the Constellation Cup", case[[1]], "?")
  result <- interpret_ask_stats_question(question, "international", competition_gap)
  assert_equal(result$action, "answer", question)
  assert_equal(result$plan[[1]]$competition, "Constellation Cup", question)
  assert_equal(result$plan[[1]]$seasons, case[[2]], question)
}
for (period in c("in 2021", "in 2023 and 2030", "from 2021 through 2023", "since 2021")) {
  result <- interpret_ask_stats_question(paste("What was the Diamonds' highest score in the Constellation Cup", period, "?"), "international", competition_gap)
  assert_equal(result$missing, "season_not_in_archive", period)
  assert_equal(result$plan, NULL, period)
}
result <- interpret_ask_stats_question("What was the Diamonds' highest score in the past two years of the Constellation Cup?", "international", competition_gap)
assert_equal(result$plan[[1]]$seasons, c(2024L, 2026L), "Relative windows still use competition coverage.")
no_metadata <- catalog
no_metadata$competition_seasons <- NULL
result <- interpret_ask_stats_question("What was the Diamonds' highest score in the Constellation Cup in 2023?", "international", no_metadata)
assert_equal(result$action, "answer", "An explicit archive season does not require competition-season metadata.")
assert_equal(result$plan[[1]]$seasons, 2023L, "The requested season is retained without competition metadata.")
result <- interpret_ask_stats_question("What was the Diamonds' highest score in the past two years of the World Cup?", "international", no_metadata)
if (identical(result$action, "answer")) stop("Competition window without metadata must not execute.", call. = FALSE)
player_goals <- interpret_ask_stats_question("What was Liz Watson's highest goals total in a match in 2025?", "domestic", catalog)
assert_equal(player_goals$plan[[1]]$measure, "goals", "Player goals must not become player points.")
player_points <- interpret_ask_stats_question("What was Liz Watson's highest points total in a match in 2025?", "international", catalog)
assert_equal(player_points$plan[[1]]$measure, "points", "International player points must not become goals.")

if (!requireNamespace("jsonlite", quietly = TRUE)) stop("jsonlite is required to run the golden corpus.", call. = FALSE)

# Real route, interpreter and preflights: unsafe wording must not reach evidence SQL.
local({
  source("api/R/helpers.R", local = TRUE)
  source("R/ask_stats_runtime.R", local = TRUE)
  source("scripts/fixtures/ask-stats-mocked-route-seam.R", local = TRUE)
  source("R/ask_stats_rankings.R", local = TRUE)
  source("R/ask_stats_international_seasonal.R", local = TRUE)
  definitions <- parse("api/plumber.R")
  route <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(expr), collapse = " "), fixed = TRUE), definitions)
  handoff <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) &&
    identical(expr[[2]], as.name("ask_stats_handoff_prefill")), definitions)
  stopifnot(length(route) == 1L, length(handoff) == 1L)
  ask <- eval(route[[1]])
  eval(handoff[[1]])
  get_db_conn <- function() TRUE
  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, alias_catalog)
  handle_request_error <- function(error, res) stop(error)
  rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
  queries <- 0L
  query_rows <- function(conn, query, params) {
    queries <<- queries + 1L
    stopifnot(grepl("WITH per_match AS", query, fixed = TRUE), params$player_id == 1L,
              params$stat == "gain", params$threshold == 8, params$ask_season_1 == 2024L)
    data.frame(match_count = 1L, recorded_match_count = 1L, entity_id = 1L,
      entity_name = "Liz Watson", team_name = "Melbourne Vixens", opponent_name = "NSW Swifts",
      season = 2024L, round_number = 1L, match_id = 101L, local_start_time = "2024-03-01", total_value = 8)
  }
  request <- function(question, domain = "domestic") {
    body <- jsonlite::toJSON(list(domain = domain, question = question), auto_unbox = TRUE)
    ask(list(postBody = body), new.env())
  }
  for (question in c(
    "How many times did Liz Watson record at least 8 gains in 2024 while wearing bibs?",
    "How many times did L Watson record at least 8 defensive gains in 2024?",
    "How many times did Liz Watson record at least 8 gains on 2024-05-01?",
    "How many times did Liz Watson record at least 8 gains in 2024 or in 2025?",
    "What was Liz Watson's highest netPoints in a game while wearing bibs?",
    "Which players had at least 8 gains in 2024 while wearing bibs?",
    "Which players had at least 8 gains and at least 5 intercepts in 2024 while wearing bibs?",
    "Which players had at least 8 gains or at least 5 intercepts in 2024?",
    "How many times did the Vixens beat the Swifts in 2024 while wearing bibs?",
    "Compare Liz Watson and Grace Nweke in defensive points across 2024 and 2025.",
    "Compare Liz Watson and Grace Nweke in points across 2024 and 2025 while wearing bibs.",
    "Show Liz Watson points by season from 2024 through 2025 while wearing bibs."
  )) {
    for (domain in c("domestic", "international")) {
      result <- request(question, domain)
      assert_equal(unclass(result$action), "builder", paste(domain, question))
      stopifnot(length(result$rows) == 0L, queries == 0L, unclass(result$query_budget$used) == 1L,
                identical(result$builder_prefill$question, question))
    }
  }
  for (question in c("How many times did Liz Watson record at least 8 gains in 2024?",
                     "How many times did Watson record at least 8 gains in 2024?")) {
    result <- request(question)
    assert_equal(unclass(result$action), "answer", "An unqualified named-player threshold still executes.")
    stopifnot(unclass(result$query_budget$used) == 2L)
  }
  stopifnot(queries == 2L)

  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, hawks_catalog)
  queries <- 0L
  query_rows <- function(conn, query, params) {
    queries <<- queries + 1L
    stopifnot(grepl("stats.squad_id = ?team_id", query, fixed = TRUE),
              grepl("stats.season IN (?ask_season_1)", query, fixed = TRUE),
              grepl("ORDER BY total_value DESC", query, fixed = TRUE),
              identical(params$team_id, 14L), identical(params$ask_season_1, 2025L),
              identical(params$stat, "intercepts"))
    data.frame(entity_id = 1L, entity_name = "Liz Watson", team_name = "Harbour Hawks",
      opponent_name = "NSW Swifts", season = 2025L, round_number = 1L,
      match_id = 101L, local_start_time = "2025-03-01", total_value = 9, result_count = 1L)
  }
  result <- request(hawks_question)
  assert_equal(unclass(result$action), "answer", hawks_question)
  assert_equal(unclass(result$scope$team), "Harbour Hawks", hawks_question)
  assert_equal(result$scope$seasons, list(2025L), hawks_question)
  assert_equal(result$rows[[1]]$match_id, 101L, hawks_question)
  assert_equal(result$rows[[1]]$total_value, 9, hawks_question)
  assert_equal(unclass(result$query_budget$used), 2L, hawks_question)
  for (question in c(
    "Which players for Harbour Hawks had the highest intercepts in a match in 2025 while wearing bibs?",
    "Which players for Harbour Hawks had the highest defensive intercepts in a match in 2025?",
    "Which players for Harbour Hawks United had the highest intercepts in a match in 2025?"
  )) {
    result <- request(question)
    stopifnot(unclass(result$action) %in% c("builder", "clarify"), length(result$rows) == 0L, queries == 1L)
  }
})

# Exercise the starter through the real route and executor without requiring a database.
local({
  source("api/R/helpers.R", local = TRUE)
  source("R/ask_stats_runtime.R", local = TRUE)
  source("scripts/fixtures/ask-stats-mocked-route-seam.R", local = TRUE)
  route <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("function")) &&
      grepl("interpret_ask_stats_question", paste(deparse(expr), collapse = " "), fixed = TRUE)
  }, parse("api/plumber.R"))
  stopifnot(length(route) == 1L)
  ask <- eval(route[[1]])
  get_db_conn <- function() TRUE
  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, catalog)
  handle_request_error <- function(error, res) stop(error)
  rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
  query_rows <- function(conn, query, params) {
    stopifnot(grepl("FROM  player_match_stats", query, fixed = TRUE),
              grepl("ORDER BY total_value DESC", query, fixed = TRUE),
              identical(params, list(stat = "intercepts")))
    data.frame(entity_id = 1L, entity_name = "Liz Watson", team_name = "Melbourne Vixens",
               opponent_name = "NSW Swifts", season = 2025L, round_number = 1L,
               match_id = 101L, local_start_time = "2025-03-01", total_value = 9, result_count = 1L)
  }
  body <- jsonlite::toJSON(list(domain = "domestic", question = "Highest single-game intercepts all time"), auto_unbox = TRUE)
  result <- ask(list(postBody = body), new.env())
  assert_equal(unclass(result[["action", exact = TRUE]]), "answer", "The starter should return an unsuffixed direct action.")
  assert_equal(unclass(result$summary$question_type), "match_record", "The direct response should describe a match record.")
  assert_equal(result$rows[[1]]$player_name, "Liz Watson", "The direct response should retain the record holder.")
  assert_equal(result$rows[[1]]$total_value, 9, "The direct response should retain the record value.")

  definitions <- parse("api/plumber.R")
  handoff <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) &&
    identical(expr[[2]], as.name("ask_stats_handoff_prefill")), definitions)
  eval(handoff[[1]])
  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, seasonal_catalog)
  queries <- list()
  query_rows <- function(conn, query, params) {
    queries[[length(queries) + 1L]] <<- params
    stopifnot(grepl("FROM player_match_stats s", query, fixed = TRUE), params$stat == "points")
    totals <- data.frame(entity_id = c(1L, 1L, 2L, 2L), season = c(2024L, 2025L, 2024L, 2025L),
                         total_value = c(30, 31, 26, 27), matches_played = 1L)
    totals <- totals[totals$entity_id %in% unlist(params[grepl("^ask_entity_", names(params))]), , drop = FALSE]
    data.frame(totals_json = as.character(jsonlite::toJSON(totals)), rows_json = "[]")
  }
  ask_question <- function(question) {
    body <- jsonlite::toJSON(list(domain = "domestic", question = question), auto_unbox = TRUE)
    ask(list(postBody = body), new.env())
  }
  result <- ask_question("Show Alex Archer points by season from 2024 through 2025.")
  assert_equal(unclass(result$action), "answer", "Seasonal points trend should reach the runtime.")
  stopifnot(grepl("Alex Archer 2024: total 30", result$answer),
            grepl("Alex Archer 2025: total 31", result$answer))
  result <- ask_question("Compare Alex Archer and Tahlia Turner in points across 2024 and 2025.")
  assert_equal(unclass(result$action), "answer", "Seasonal points comparison should reach the runtime.")
  stopifnot(grepl("Tahlia Turner 2024: total 26", result$answer),
            grepl("Tahlia Turner 2025: total 27", result$answer), length(queries) == 2L,
            identical(queries[[2]]$ask_entity_1, 1L), identical(queries[[2]]$ask_entity_2, 2L),
            identical(queries[[2]]$ask_season_1, 2024L), identical(queries[[2]]$ask_season_2, 2025L))
  result <- ask_question("Compare Alex Archer and Tahlia Turner in highest points across 2024 and 2025.")
  assert_equal(unclass(result$action), "builder", "Unsupported comparison wording must not execute.")
  result <- ask_question("Compare Alex Archer and Jane Doe in points across 2024 and 2025.")
  assert_equal(unclass(result$action), "clarify", "An unresolved comparison subject must not execute.")
  result <- ask_question("Show Alex Archer and Jane Doe points by season from 2024 through 2025.")
  assert_equal(unclass(result$action), "builder", "An extra unknown trend subject must not be discarded.")
  for (question in c("What was Alex Archer Smith's highest netPoints in a game?",
                     "What was Alex Archer's highest netPoints in the first quarter?",
                     "What was Alex Archer's highest netPoints in games she won?")) {
    result <- ask_question(question)
    stopifnot(unclass(result$action) %in% c("clarify", "builder"), length(result$rows) == 0L, length(queries) == 2L)
  }
  for (question in c("What was Alex Archer's highest netPoints in round 4 in 2025?",
                     "What was Alex Archer's highest netPoints not against the Swifts in 2025?",
                     "What was Alex Archer's highest netPoints in the grand final in 2025?",
                     "What was Alex Archer's second highest netPoints in 2025?",
                     "Which players had at least 5 gains and at most 10 gains in 2025?",
                     "Which players had at least 5 gains and intercepts in 2025?",
                     "How many times did Alex Archer record more than 10.5 netPoints in a game?",
                     "How many times did Alex Archer record more than -10 netPoints in a game?",
                     "How many times did Alex Archer record 0 gains in a game?")) {
    result <- ask_question(question)
    expected <- if (grepl("10[.]5|-10|\\b0 gains", question, perl = TRUE)) "clarify" else "builder"
    assert_equal(unclass(result$action), expected, question)
    assert_equal(length(result$rows), 0L, question)
    if (identical(expected, "builder")) {
      assert_equal(result$builder_prefill$question, question, "The builder must retain the original question.")
      stopifnot(length(result$unresolved) > 0L)
      if (grepl("second highest", question)) stopifnot(is.null(result$builder_prefill$ranking))
      if (grepl("at least 5 gains", question)) stopifnot(length(result$builder_prefill$filters) == 0L)
    }
    stopifnot(length(queries) == 2L)
  }
  stopifnot(length(queries) == 2L)

  for (question in c("What was Alex Archer's highest netPoints on Sunday in 2025?",
                     "What was the Vixens' highest score on weekdays in 2025?")) {
    result <- ask_question(question)
    assert_equal(unclass(result$action), "builder", question)
    assert_equal(result$builder_prefill$question, question, question)
    stopifnot("day_of_week" %in% unlist(result$unresolved), length(result$rows) == 0L,
              length(queries) == 2L, unclass(result$query_budget$used) == 1L)
  }

  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, competition_gap)
  query_rows <- function(conn, query, params) {
    queries[[length(queries) + 1L]] <<- params
    stopifnot(grepl("competition_name = ?competition", query, fixed = TRUE),
              grepl("season IN", query, fixed = TRUE), params$competition == "Constellation Cup",
              identical(params$ask_season_1, 2023L))
    data.frame(entity_id = integer(), entity_name = character(), opponent_name = character(),
               season = integer(), match_id = integer(), total_value = numeric(), result_count = integer())
  }
  question <- "What was the Diamonds' highest score in the Constellation Cup in 2023?"
  body <- jsonlite::toJSON(list(domain = "international", question = question), auto_unbox = TRUE)
  result <- ask(list(postBody = body), new.env())
  assert_equal(unclass(result$action), "answer", "An absent competition year reaches the no-data query.")
  stopifnot(grepl("No matching", result$answer), length(result$rows) == 0L,
            identical(unlist(result$scope$seasons), 2023L), length(queries) == 3L,
            unclass(result$query_budget$used) == 2L, unclass(result$query_budget$maximum) == 3L)
})

team_names <- c(
  "Melbourne Vixens", "NSW Swifts", "Australian Diamonds", "Sunshine Coast Lightning",
  "Queensland Firebirds", "West Coast Fever", "New Zealand", "England"
)
team_aliases <- lapply(team_names, function(name) {
  aliases <- c(name, tail(strsplit(name, " ")[[1]], 1L))
  if (identical(name, "Australian Diamonds")) aliases <- c(aliases, "Australia")
  aliases
})
golden_catalog <- list(
  seasons = 2008L:2026L,
  players = catalog$players,
  teams = data.frame(
    id = seq_along(team_names), name = team_names,
    aliases = I(team_aliases), stringsAsFactors = FALSE
  ),
  stats = c("points", "netPoints", "goals", "gain", "intercepts", "feeds", "goalAssists", "generalPlayTurnovers"),
  player_stats = catalog$player_stats, team_stats = catalog$team_stats,
  competitions = c("Netball World Cup", "Constellation Cup")
)
golden_cases <- lapply(
  readLines("scripts/fixtures/ask-stats-v1.jsonl", warn = FALSE),
  jsonlite::fromJSON,
  simplifyVector = FALSE
)
for (test_case in golden_cases) {
  expected <- test_case$expected
  actual <- interpret_ask_stats_question(test_case$question, test_case$domain, golden_catalog)
  assert_equal(actual$action, expected$action, paste(test_case$id, "action"))
  if (!identical(expected$action, "answer")) assert_equal(actual$plan, NULL, paste(test_case$id, "must not execute"))
  if (identical(expected$action, "clarify")) {
    assert_equal(actual$missing, unlist(expected$missing), paste(test_case$id, "missing fields"))
  }
  if (identical(expected$action, "unsupported")) {
    assert_equal(actual$reason, expected$reason, paste(test_case$id, "reason"))
  }
  if (identical(expected$action, "builder")) {
    prefill <- actual$prefill
    wanted <- expected$prefill
    if (!is.null(wanted$domain)) assert_equal(prefill$domain, wanted$domain, test_case$id)
    if (!is.null(wanted$entities$type)) assert_equal(prefill$group_type, wanted$entities$type, test_case$id)
    if (!is.null(wanted$entity$name)) assert_equal(prefill$entity$name, wanted$entity$name, test_case$id)
    for (field in c("measure", "secondary_measure", "ranking", "aggregation")) {
      if (!is.null(wanted[[field]])) assert_equal(prefill[[field]], wanted[[field]], paste(test_case$id, field))
    }
    if (!is.null(wanted$seasons$from)) {
      assert_equal(prefill$seasons, golden_catalog$seasons[golden_catalog$seasons >= wanted$seasons$from], paste(test_case$id, "seasons"))
      assert_equal(prefill$season_window, list(kind = "since", from = as.integer(wanted$seasons$from)), paste(test_case$id, "season window"))
    }
    if (identical(wanted$seasons$kind, "all_available")) assert_equal(prefill$season_window, list(kind = "all_available"), test_case$id)
    if (!is.null(expected$unresolved)) stopifnot(all(unlist(expected$unresolved) %in% unlist(actual$unresolved)))
    if (!is.null(expected$reason)) assert_equal(actual$reason, expected$reason, paste(test_case$id, "reason"))
  }
  if (identical(expected$action, "answer")) {
    expected_plan <- expected$plan[[1]]
    actual_plan <- actual$plan[[1]]
    assert_equal(actual_plan$shape, expected_plan$shape, paste(test_case$id, "shape"))
    assert_equal(actual_plan$aggregation, expected_plan$aggregation, paste(test_case$id, "aggregation"))
    if (!is.null(expected_plan$measure)) {
      assert_equal(actual_plan$measure, expected_plan$measure, paste(test_case$id, "measure"))
    }
    if (is.list(expected_plan$seasons) && is.null(names(expected_plan$seasons))) {
      assert_equal(actual_plan$seasons, as.integer(unlist(expected_plan$seasons)), paste(test_case$id, "season scope"))
    }
    if (!is.null(expected_plan$entity$name)) {
      assert_equal(actual_plan$entity$name, expected_plan$entity$name, paste(test_case$id, "entity"))
    }
    if (!is.null(expected_plan$opponent$name)) {
      assert_equal(actual_plan$opponent$name, expected_plan$opponent$name, paste(test_case$id, "opponent"))
    }
    if (!is.null(expected_plan$team_filter$name)) {
      assert_equal(actual_plan$team_filter$name, expected_plan$team_filter$name, paste(test_case$id, "team filter"))
    }
    if (!is.null(expected_plan$team$name)) {
      assert_equal(actual_plan$team_filter$name, expected_plan$team$name, paste(test_case$id, "team filter"))
    }
    if (!is.null(expected_plan$competition)) {
      assert_equal(actual_plan$competition, expected_plan$competition, paste(test_case$id, "competition"))
    }
    if (!is.null(expected_plan$comparator)) {
      assert_equal(actual_plan$comparator, expected_plan$comparator, paste(test_case$id, "comparator"))
      assert_equal(actual_plan$threshold, expected_plan$threshold, paste(test_case$id, "threshold"))
    }
    if (!is.null(expected_plan$season_window)) {
      assert_equal(actual_plan$season_window$kind, expected_plan$season_window$kind, paste(test_case$id, "relative season kind"))
      assert_equal(actual_plan$season_window$count, expected_plan$season_window$count, paste(test_case$id, "relative season count"))
      assert_equal(actual_plan$seasons, tail(golden_catalog$seasons, expected_plan$season_window$count), paste(test_case$id, "relative season resolution"))
    }
    if (identical(expected_plan$shape, "combination")) {
      assert_equal(length(actual_plan$conditions), length(expected_plan$conditions), paste(test_case$id, "condition count"))
      for (condition_index in seq_along(expected_plan$conditions)) {
        assert_equal(actual_plan$conditions[[condition_index]]$measure, expected_plan$conditions[[condition_index]]$measure, paste(test_case$id, "condition measure", condition_index))
        assert_equal(actual_plan$conditions[[condition_index]]$comparator, expected_plan$conditions[[condition_index]]$comparator, paste(test_case$id, "condition comparator", condition_index))
        assert_equal(actual_plan$conditions[[condition_index]]$threshold, expected_plan$conditions[[condition_index]]$threshold, paste(test_case$id, "condition threshold", condition_index))
      }
    }
  }
}

# The real domestic route must retain the aggregation and reject unrepresented wording before SQL.
local({
  source("api/R/helpers.R", local = TRUE)
  source("R/ask_stats_runtime.R", local = TRUE)
  source("scripts/fixtures/ask-stats-mocked-route-seam.R", local = TRUE)
  source("R/ask_stats_international_seasonal.R", local = TRUE)
  definitions <- parse("api/plumber.R")
  route <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(expr), collapse = " "), fixed = TRUE), definitions)
  handoff <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) &&
    identical(expr[[2]], as.name("ask_stats_handoff_prefill")), definitions)
  stopifnot(length(route) == 1L, length(handoff) == 1L)
  ask <- eval(route[[1]])
  eval(handoff[[1]])
  get_db_conn <- function() TRUE
  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, catalog)
  handle_request_error <- function(error, res) stop(error)
  rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
  queries <- 0L
  query_rows <- function(conn, query, params) {
    queries <<- queries + 1L
    stopifnot(grepl("FROM matches", query, fixed = TRUE), params$ask_entity_1 == 11L,
              identical(params$ask_season_1, 2024L), identical(params$ask_season_2, 2025L))
    totals <- data.frame(entity_id = c(11L, 11L), season = c(2024L, 2025L),
                         total_value = c(192, 145), matches_played = c(3L, 2L))
    data.frame(totals_json = as.character(jsonlite::toJSON(totals)), rows_json = "[]")
  }
  request <- function(question) {
    body <- jsonlite::toJSON(list(domain = "domestic", question = question), auto_unbox = TRUE)
    ask(list(postBody = body), new.env())
  }
  for (case in list(list("average ", "average"), list("total ", "total"), list("", NULL))) {
    question <- paste0("Compare the Swifts' ", case[[1]], "match score in 2024 and 2025.")
    result <- request(question)
    assert_equal(unclass(result$action), "answer", question)
    assert_equal(result$plan[[1]]$aggregation, case[[2]], question)
    assert_equal(result$plan[[1]]$grain, "season", question)
    assert_equal(vapply(result$seasonal_results, `[[`, numeric(1), "total_value"), c(192, 145), question)
    assert_equal(vapply(result$seasonal_results, `[[`, numeric(1), "average_per_match"), c(64, 72.5), question)
  }
  for (qualifier in c("median ", "weighted average ", "mystery ")) {
    result <- request(paste0("Compare the Swifts' ", qualifier, "match score in 2024 and 2025."))
    stopifnot(unclass(result$action) == "builder", length(result$rows) == 0L, queries == 3L)
  }

  # Unlike the domestic seasonal plan, the international validator rejects added keys.
  question <- "Compare Australia's and England's match scores in the 2023 World Cup."
  plan <- interpret_ask_stats_question(question, "international", golden_catalog)$plan[[1]]
  stopifnot(identical(plan$grain, "season"), ask_stats_international_seasonal_supported(plan, question, golden_catalog))
  incompatible_grain <- plan
  incompatible_grain$grain <- "match"
  stopifnot(!ask_stats_international_seasonal_supported(incompatible_grain, question, golden_catalog))
  plan$aggregation <- "average"
  stopifnot(!ask_stats_international_seasonal_supported(plan, question, golden_catalog))
})

# Clarification and handoff fields must survive without turning qualifiers into filters.
c03 <- interpret_ask_stats_question(golden_cases[[29]]$question, "domestic", golden_catalog)
assert_equal(vapply(c03$understood$entities, `[[`, character(1), "name"), c("Melbourne Vixens", "NSW Swifts"), "C03 comparison entities")
c06 <- interpret_ask_stats_question(golden_cases[[32]]$question, "international", golden_catalog)
assert_equal(vapply(c06$understood$entities, `[[`, character(1), "name"), c("Australian Diamonds", "New Zealand"), "C06 comparison entities")
assert_equal(c06$understood$season_window, list(kind = "previous_calendar_year"), "C06 calendar year")
c08 <- interpret_ask_stats_question(golden_cases[[34]]$question, "international", golden_catalog)
assert_equal(c08$understood$measure, NULL, "A bare score is not a specified scoring measure")
assert_equal(c08$understood$threshold, 100, "The specified threshold survives clarification")
b03 <- interpret_ask_stats_question(golden_cases[[37]]$question, "international", golden_catalog)
assert_equal(b03$prefill$mentioned_entities[[1]]$name, "Australian Diamonds", "Cross-archive team is retained without applying it to both groups")
assert_equal(b03$prefill$team_filter, NULL, "Cross-archive group comparison must not acquire a shared team filter")
ambiguous_cross <- interpret_ask_stats_question("Compare every Diamonds player and Mystery Smith with every Super Netball player on all stats since 2017.", "international", golden_catalog)
stopifnot(is.null(ambiguous_cross$plan), "entity" %in% unlist(ambiguous_cross$unresolved), is.null(ambiguous_cross$prefill$entity_groups))
assert_equal(b03$prefill$entity_groups, list(
  list(type = "players", team = b03$prefill$mentioned_entities[[1]], domain = "international"),
  list(type = "players", domain = "domestic")
), "Cross-archive group membership")
b02 <- interpret_ask_stats_question(golden_cases[[36]]$question, "domestic", golden_catalog)
assert_equal(b02$prefill$measures, c("feeds", "netPoints"), "All requested measures remain ordered")
assert_equal(b02$prefill$match_evidence, list(per_entity = TRUE, limit = 3L, ranking = "best"), "The requested evidence limit is retained")
for (id in 35L:37L) {
  result <- interpret_ask_stats_question(golden_cases[[id]]$question, golden_cases[[id]]$domain, catalog)
  assert_equal(result$action, "builder", paste(golden_cases[[id]]$id, "unavailable start"))
  assert_equal(result$prefill$season_window, list(kind = "since", from = 2017L), "Retain the requested start even when it is unavailable")
  stopifnot("seasons" %in% unlist(result$unresolved), is.null(result$plan))
}
no_diamonds <- golden_catalog
no_diamonds$teams <- no_diamonds$teams[no_diamonds$teams$name != "Australian Diamonds", ]
result <- interpret_ask_stats_question(golden_cases[[31]]$question, "domestic", no_diamonds)
assert_equal(result$missing, c("entity", "measure"), "An absent Diamonds entity must not be invented")
assert_equal(result$plan, NULL, "An absent entity must not execute")
stopifnot(all(c("evidence_matches", "multi_step") %in% unlist(b02$unresolved)), is.null(b02$prefill$ranking))
for (id in c(35L, 37L, 38L, 40L)) {
  result <- interpret_ask_stats_question(golden_cases[[id]]$question, golden_cases[[id]]$domain, golden_catalog)
  assert_equal(result$prefill$ranking, NULL, paste(golden_cases[[id]]$id, "no invented ranking"))
}
result <- interpret_ask_stats_question("Compare every team on every stat from 2022 through 2025.", "domestic", golden_catalog)
assert_equal(result$prefill$seasons, 2022L:2025L, "A bounded season range stays bounded")
assert_equal(result$prefill$season_window, NULL, "A bounded range is not since 2022")
result <- interpret_ask_stats_question("Was the Vixens better than the Swifts all time?", "domestic", golden_catalog)
assert_equal(result$missing, "measure", "An explicit all-time scope is not a missing season")
result <- interpret_ask_stats_question("How many times did Liz Watson score 100 in round 4?", "international", golden_catalog)
assert_equal(result$action, "builder", "An unsupported round remains a builder handoff")
stopifnot(all(c("measure", "comparator", "round") %in% unlist(result$unresolved)), is.null(result$prefill$measure), is.null(result$plan))
result <- interpret_ask_stats_question("Compare every team on wins and gains in 2025.", "domestic", golden_catalog)
assert_equal(result$prefill$measures, c("wins", "gain"), "All explicit measures survive, including wins")
result <- interpret_ask_stats_question("Find players whose feeds improved each year and compare their netPoints in 2025.", "domestic", golden_catalog)
assert_equal(result$reason, "request_exceeds_supported_scope", "Do not assert an operation-budget reason without the evidence step")
result <- interpret_ask_stats_question("Compare Australia and New Zealand in goals last year.", "international", golden_catalog)
stopifnot(!identical(result$action, "answer"), is.null(result$plan), "seasons" %in% unlist(result$unresolved))
for (question in c("Rank players by goals and include all match evidence.",
                   "Show Liz Watson's netPoints improvement in 2025.",
                   "Rank players by goals split by competition and season.")) {
  result <- interpret_ask_stats_question(question, "international", golden_catalog)
  assert_equal(result$action, "builder", question)
  stopifnot(is.null(result$plan), length(result$unresolved) > 0L)
}
result <- interpret_ask_stats_question("Show every player with at most 8 gains in 2024.", "domestic", golden_catalog)
assert_equal(result$prefill$ranking, NULL, "At most is a threshold, not a highest ranking")
for (question in c("Why did the Swifts lose the final? secret-123", "Predict Australia against New Zealand tomorrow secret-123")) {
  result <- interpret_ask_stats_question(question, "international", golden_catalog)
  stopifnot(identical(result$action, "unsupported"), !grepl("secret", result$reason, fixed = TRUE), is.null(result$plan))
}
for (case in list(
  list("Who will win tomorrow?", "prediction_not_in_archive"),
  list("Predict the Swifts' score next season.", "prediction_not_in_archive"),
  list("Why did Liz Watson record fewer gains?", "causation_not_established"),
  list("Was the decision unfair?", "judgement_not_in_archive")
)) {
  result <- interpret_ask_stats_question(case[[1]], "domestic", golden_catalog)
  assert_equal(result$reason, case[[2]], case[[1]])
}
result <- interpret_ask_stats_question("How many times did Liz Watson score exactly 100?", "international", golden_catalog)
assert_equal(result$missing, "measure", "A bare score with an explicit comparator still needs a measure")
result <- interpret_ask_stats_question("How many times did Liz Watson score exactly 100 points in a game?", "international", golden_catalog)
assert_equal(result$action, "answer", "Explicit scoring points and comparator remain executable")
result <- interpret_ask_stats_question("Compare Australia and Mystery United last year.", "international", golden_catalog)
assert_equal(result$missing, c("entity", "measure"), "Unknown comparison subjects and missing measures remain unresolved")

# Exercise the non-answer corpus through the route without any archive query.
local({
  source("api/R/helpers.R", local = TRUE)
  source("R/ask_stats_runtime.R", local = TRUE)
  source("scripts/fixtures/ask-stats-mocked-route-seam.R", local = TRUE)
  definitions <- parse("api/plumber.R")
  route <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("function")) &&
    grepl("interpret_ask_stats_question", paste(deparse(expr), collapse = " "), fixed = TRUE), definitions)
  handoff <- Filter(function(expr) is.call(expr) && identical(expr[[1]], as.name("<-")) &&
    identical(expr[[2]], as.name("ask_stats_handoff_prefill")), definitions)
  ask <- eval(route[[1]])
  eval(handoff[[1]])
  get_db_conn <- function() TRUE
  load_ask_stats_catalog <- function(conn, domain, context) ask_stats_fake_catalog(context, golden_catalog)
  query_rows <- function(...) stop("Non-answer corpus must not query the archive.")
  handle_request_error <- function(error, res) stop(error)
  for (case in golden_cases[27:48]) {
    body <- jsonlite::toJSON(list(domain = case$domain, question = case$question), auto_unbox = TRUE)
    result <- ask(list(postBody = body), new.env())
    assert_equal(unclass(result$action), case$expected$action, paste(case$id, "route action"))
    assert_equal(length(result$rows), 0L, paste(case$id, "route rows"))
    if (identical(case$expected$action, "clarify")) assert_equal(unlist(result$missing), unlist(case$expected$missing), paste(case$id, "route missing"))
    if (identical(case$expected$action, "unsupported")) assert_equal(unclass(result$reason), case$expected$reason, paste(case$id, "route reason"))
    if (identical(case$id, "B02")) {
      assert_equal(result$builder_prefill$interpreted$secondary_measure, "netPoints", "Route retains the secondary measure")
      assert_equal(unclass(result$reason), "plan_exceeds_three_database_operations", "Route retains the budget reason")
    }
  }
})

cat(sprintf("Ask the Stats interpreter passed focused regressions and %d golden questions.\n", length(golden_cases)))
