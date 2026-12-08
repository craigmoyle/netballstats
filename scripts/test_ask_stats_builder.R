#!/usr/bin/env Rscript

source("R/ask_stats_builder.R")
source("R/database.R")
source("api/R/helpers.R")
source("R/ask_stats_runtime.R")
source("scripts/fixtures/ask-stats-unit-query-seam.R")

parse_draft <- function(json) jsonlite::fromJSON(json, simplifyVector = FALSE)
catalog <- list(
  players = data.frame(id = c(1L, 2L), name = c("Alex Archer", "Sam Shooter"),
    aliases = I(list(c("A. Archer", "Alex"), c("S. Shooter")))),
  teams = data.frame(id = c(101L, 202L), name = c("Harbour Hawks", "Desert Sparks"),
    aliases = I(list(c("Hawks", "HAW"), c("Sparks", "DSP")))),
  stats = c("teamOnly", "intercepts", "goals", "points"),
  player_stats = c("points", "goals", "netPoints", "goalAssists", "feeds", "gain", "deflections", "intercepts", "generalPlayTurnovers", "penalties"),
  seasons = c(2020L, 2022L, 2025L),
  competitions = c("Constellation Cup", "Netball World Cup"),
  competition_seasons = list("Constellation Cup" = c(2020L, 2025L), "Netball World Cup" = 2022L)
)
base <- parse_draft('{"shape":"match_record","entity":{"type":"player","name":"Alex Archer"},"measure":"intercepts","ranking":"highest","seasons":{"kind":"all_available"}}')
compile <- function(draft = base, domain = "domestic", cat = catalog) compile_ask_stats_builder(draft, domain, cat)
check_error <- function(draft, code, field, domain = "domestic", cat = catalog) {
  result <- compile(draft, domain, cat)
  if (!identical(result, list(status = "error", code = code, field = field))) {
    stop(paste("Expected", code, field, "but got", paste(capture.output(str(result)), collapse = " ")))
  }
}
change <- function(field, value, draft = base) { draft[field] <- list(value); draft }

ok <- compile()
stopifnot(identical(ok$status, "ok"), identical(ok$plan$entity, list(type = "player", id = 1L, name = "Alex Archer")),
  identical(ok$plan$seasons, c(2020L, 2022L, 2025L)), identical(ok$plan$scope, "all_available"),
  is.null(ok$plan$season_window), ok$plan$measure == "intercepts",
  ok$plan$shape == "match_record", ok$plan$ranking == "highest", ok$plan$grain == "match")
many <- catalog; many$seasons <- c(2025:2000, 2025L)
stopifnot(identical(compile(base, cat = many)$plan$seasons, 2000:2025))
a <- base; a$entity$name <- "a. aRCHER"; a$ranking <- "lowest"
a$opponent <- list(type = "team", name = "sPaRks")
a$seasons <- list(2025L, 2020L)
p <- compile(a)$plan
stopifnot(identical(p$entity$name, "Alex Archer"), identical(p$opponent, list(type = "team", id = 202L, name = "Desert Sparks")),
  identical(p$seasons, c(2020L, 2025L)), is.null(p$scope), p$ranking == "lowest")
a$seasons <- NULL; a$season_window <- list(kind = "latest_available", count = 2L)
p <- compile(a)$plan
stopifnot(identical(p$seasons, c(2022L, 2025L)), is.null(p$scope), identical(p$season_window, list(kind = "latest_available", count = 2L)))
a$season_window$count <- 20L
stopifnot(identical(compile(a)$plan$seasons, c(2020L, 2022L, 2025L)))
a$competition <- "constellation cup"
p <- compile(a, "international")$plan
stopifnot(identical(p$competition, "Constellation Cup"), identical(p$seasons, c(2020L, 2025L)))
a$season_window <- NULL; a$seasons <- list(2020L, 2025L)
stopifnot(identical(compile(a, "international")$plan$seasons, c(2020L, 2025L)))
a$seasons <- list(kind = "all_available")
p <- compile(a, "international")$plan
stopifnot(identical(p$seasons, c(2020L, 2025L)), identical(p$scope, "all_available"))
a$entity <- list(type = "team", name = "hawks"); a$measure <- "team_match_score"
p <- compile(a, "international")$plan
stopifnot(identical(p$entity, list(type = "team", id = 101L, name = "Harbour Hawks")), p$measure == "team_match_score")
count <- base; count$shape <- "threshold_count"; count$ranking <- NULL
count$comparator <- ">="; count$threshold <- 0L; count$grain <- "match"
p <- compile(count)$plan
stopifnot(p$ranking == "highest", p$comparator == ">=", p$threshold == 0L, p$grain == "match")
for (cmp in c(">", ">=", "<", "<=", "=")) {
  count$comparator <- cmp; count$threshold <- 1000000L
  stopifnot(compile(count)$plan$comparator == cmp)
}
# Group thresholds are a separate, deliberately narrow typed slice.
group <- count; group$entity <- list(type = "players"); group$seasons <- list(2025L, 2020L)
group_catalog <- catalog; group_catalog$stats <- catalog$player_stats
for (domain in c("domestic", "international")) {
  for (stat in c("gain", "feeds", "goalAssists", "intercepts", "netPoints", "generalPlayTurnovers", "goals", if (domain == "domestic") "points")) {
    result <- compile(change("measure", stat, group), domain, group_catalog)
    stopifnot(result$status == "ok", identical(result$plan$entity, list(type = "players")),
      identical(result$plan$seasons, c(2020L, 2025L)), result$plan$grain == "match")
  }
}
for (field in c("name", "id")) {
  bad <- group; bad$entity[[field]] <- if (field == "name") "Alex" else 1L
  check_error(bad, "unknown_field", paste0("entity.", field))
}
for (field in c("opponent", "competition", "season_window", "team_filter", "ranking", "aggregation", "conditions")) {
  bad <- group; bad[[field]] <- "unexpected"
  stopifnot(compile(bad)$status == "error")
}
check_error(change("seasons", list(kind = "all_available"), group), "invalid_value", "seasons")
for (stat in c("deflections", "penalties", "teamOnly", "privateCode")) {
  check_error(change("measure", stat, group), "unavailable", "measure", cat = group_catalog)
}
check_error(change("measure", "points", group), "unavailable", "measure", "international", group_catalog)
for (value in list(-1L, 1000001L, 1.5, TRUE, "5")) check_error(change("threshold", value, group), "invalid_value", "threshold")
for (value in c(0L, 1000000L)) stopifnot(compile(change("threshold", value, group))$status == "ok")
many_group <- group_catalog; many_group$seasons <- 2000:2020
stopifnot(compile(change("seasons", as.list(2000:2019), group), cat = many_group)$status == "ok")
check_error(change("seasons", as.list(2000:2020), group), "invalid_value", "seasons", cat = many_group)
check_error(change("seasons", list(), group), "invalid_value", "seasons")
check_error(change("seasons", list(2025L, 2025L), group), "invalid_value", "seasons")
check_error(change("seasons", list(2099L), group), "unavailable", "seasons")
for (stat in catalog$player_stats) {
  for (draft in list(base, count)) {
    b <- change("measure", stat, draft)
    stopifnot(identical(compile(b)$plan$measure, stat))
    if (stat != "points") stopifnot(identical(compile(b, "international")$plan$measure, stat))
  }
  missing_stat <- catalog; missing_stat$player_stats <- setdiff(missing_stat$player_stats, stat)
  check_error(change("measure", stat), "unavailable", "measure", cat = missing_stat)
}
stopifnot(compile(change("measure", "goals"), "international")$plan$measure == "goals")
check_error(change("measure", "points"), "unavailable", "measure", "international")

# Typed group rankings and combinations have explicit, closed contracts.
rank_catalog <- catalog
rank_catalog$stats <- rank_catalog$player_stats
rank_catalog$team_stats <- c("intercepts", "teamOnly")
leader <- list(shape = "leaderboard", entity = list(type = "players"), measure = "points",
  ranking = "highest", seasons = list(2025L), team_filter = list(type = "team", name = "Harbour Hawks"))
combo <- list(shape = "combination", entity = list(type = "players"),
  conditions = list(list(measure = "points", comparator = ">=", threshold = 30L),
                    list(measure = "intercepts", comparator = "<", threshold = 10L)),
  logic = "AND", grain = "match", seasons = list(2025L, 2020L), team_filter = leader$team_filter)
for (draft in list(leader, combo)) {
  p <- compile(draft, cat = rank_catalog)$plan
  stopifnot(identical(p$entity, list(type = "players")), p$team_filter$id == 101L,
    identical(p$team_filter$name, "Harbour Hawks"))
  for (field in c("competition", "opponent", "season_window", "qualifier")) {
    stopifnot(compile(change(field, "injected", draft), cat = rank_catalog)$status == "error")
  }
  stopifnot(compile(change("team_filter", list(type = "team", name = "Hawks"), draft), cat = rank_catalog)$status == "error",
    compile(change("seasons", list(kind = "all_available"), draft), cat = rank_catalog)$status == "error")
}
team_leader <- leader; team_leader$entity$type <- "teams"; team_leader$team_filter <- NULL; team_leader$measure <- "intercepts"
stopifnot(compile(team_leader, cat = rank_catalog)$status == "ok",
  compile(team_leader, "international", rank_catalog)$status == "error",
  compile(change("measure", "goals", team_leader), cat = rank_catalog)$status == "error",
  compile(change("measure", "gain", team_leader), cat = rank_catalog)$status == "error",
  compile(change("seasons", list(2020L, 2025L), leader), cat = rank_catalog)$status == "error")
for (bad in list(-1, 1.5, Inf, TRUE, "1", 9007199254740992)) {
  v <- combo; v$conditions[[1]]$threshold <- bad
  stopifnot(compile(v, cat = rank_catalog)$status == "error")
}
for (bad in list(list(), combo$conditions[1], c(combo$conditions, combo$conditions),
                 list(combo$conditions[[1]], combo$conditions[[1]]))) {
  stopifnot(compile(change("conditions", bad, combo), cat = rank_catalog)$status == "error")
}
v <- combo; v$conditions[[1]]$position <- "GS"
stopifnot(compile(v, cat = rank_catalog)$status == "error",
  compile(change("logic", "OR", combo), cat = rank_catalog)$status == "error",
  compile(combo, "international", rank_catalog)$status == "error")
v <- combo; v$conditions[[1]]$measure <- "goals"
stopifnot(compile(v, "international", rank_catalog)$status == "ok")
for (draft in list(leader, combo)) {
  required <- setdiff(names(draft), "team_filter")
  for (field in required) stopifnot(compile(draft[names(draft) != field], cat = rank_catalog)$status == "error")
  for (seasons in list(list(), list(2025L, 2025L), list(2099L), list(TRUE), list(2025.5))) {
    stopifnot(compile(change("seasons", seasons, draft), cat = rank_catalog)$status == "error")
  }
  for (team in list(list(type = "team", name = "harbour hawks"), list(type = "team", name = "Harbour Hawks", id = 101L),
                    list(type = "player", name = "Harbour Hawks"), list(type = "team", name = NULL))) {
    stopifnot(compile(change("team_filter", team, draft), cat = rank_catalog)$status == "error")
  }
}
for (condition in list(parse_draft('{"measure":"points","measure":"goals","comparator":">=","threshold":0}'),
  list(measure = "points", comparator = ">=", threshold = NULL), list(measure = "points", comparator = "!=", threshold = 0),
  list(measure = "teamOnly", comparator = ">=", threshold = 0), list(measure = "deflections", comparator = ">=", threshold = 0),
  list(measure = "points", comparator = ">="))) {
  v <- combo; v$conditions[[1]] <- condition
  stopifnot(compile(v, cat = rank_catalog)$status == "error")
}
for (stat in c("points", "goals")) stopifnot(compile(change("measure", stat, team_leader), cat = rank_catalog)$status == "error")
missing_player <- rank_catalog; missing_player$player_stats <- setdiff(missing_player$player_stats, "intercepts")
stopifnot(compile(combo, cat = missing_player)$status == "error")
team_only <- rank_catalog; team_only$team_stats <- "gain"; team_only$stats <- union(team_only$stats, "gain")
team_only$player_stats <- setdiff(team_only$player_stats, "gain")
stopifnot(compile(change("measure", "gain", team_leader), cat = team_only)$status == "ok",
  compile(change("measure", "gain", leader), cat = team_only)$status == "error")
many_rank <- rank_catalog; many_rank$seasons <- 2001:2021
stopifnot(compile(change("seasons", as.list(2001:2020), combo), cat = many_rank)$status == "ok",
  compile(change("seasons", as.list(2001:2021), combo), cat = many_rank)$status == "error")
v <- combo; v$conditions[[1]]$threshold <- 2^53 - 1
stopifnot(compile(v, cat = rank_catalog)$status == "ok")

# Domestic wins require two exact, distinct teams and explicit available seasons.
wins <- list(shape = "team_wins", entity = list(type = "team", name = "HAW"),
  opponent = list(type = "team", name = "sparks"), measure = "wins", seasons = list(2025L, 2020L))
p <- compile(wins)$plan
stopifnot(identical(p$entity, list(type = "team", id = 101L, name = "Harbour Hawks")),
  identical(p$opponent, list(type = "team", id = 202L, name = "Desert Sparks")),
  identical(p$seasons, c(2020L, 2025L)), is.null(p$grain), ask_stats_team_count_plan("domestic", p, catalog))
iwins <- change("competition", "Netball World Cup", wins)
p <- compile(iwins, "international")$plan
stopifnot(p$competition == "Netball World Cup", identical(p$seasons, c(2020L, 2025L)))
check_error(change("competition", "netball world cup", iwins), "unavailable", "competition", "international")
check_error(change("competition", "World Cup", iwins), "unavailable", "competition", "international")
check_error(change("opponent", list(type = "team", name = "Hawks"), iwins), "conflicting_fields", "opponent", "international")
check_error(change("opponent", list(type = "team", name = "Unknown"), iwins), "unavailable", "opponent.name", "international")
stopifnot(compile(wins, "international")$status == "ok")
many_wins <- catalog; many_wins$seasons <- 2001:2021
many_wins$competition_seasons[["Netball World Cup"]] <- 2001L
stopifnot(compile(change("seasons", as.list(2001:2020), iwins), "international", many_wins)$status == "ok")
check_error(change("seasons", as.list(2001:2021), iwins), "invalid_value", "seasons", "international", many_wins)
for (field in names(wins)) check_error(wins[names(wins) != field], "missing_field", field)
for (field in c("ranking", "grain", "competition", "season_window", "threshold", "comparator", "entities", "aggregation")) {
  bad <- wins; bad[[field]] <- "unexpected"; stopifnot(compile(bad)$status == "error")
}
check_error(change("measure", "team_match_score", wins), "invalid_value", "measure")
check_error(change("entity", list(type = "player", name = "Alex"), wins), "invalid_value", "entity.type")
check_error(change("opponent", list(type = "team", name = "Hawks"), wins), "conflicting_fields", "opponent")
check_error(change("seasons", list(kind = "all_available"), wins), "invalid_value", "seasons")
check_error(change("seasons", list(2035L), wins), "unavailable", "seasons")
check_error(change("seasons", list(), wins), "invalid_value", "seasons")
amb_wins <- catalog; amb_wins$teams$aliases[[2]] <- c("HAW", "Sparks")
check_error(wins, "ambiguous", "entity.name", cat = amb_wins)
check_error(change("opponent", list(type = "team", name = "HAW"), change("entity", list(type = "team", name = "Harbour Hawks"), wins)), "ambiguous", "opponent.name", cat = amb_wins)

# JSON boundary: object shape, duplicates, unknowns, nulls, missing fields, and scalar types.
check_error(parse_draft('[]'), "invalid_type", "draft")
check_error(parse_draft('{}'), "missing_field", "shape")
check_error(parse_draft('{"shape":"match_record","shape":"match_record"}'), "duplicate_field", "shape")
check_error(change("id", 1L), "unknown_field", "id")
check_error(change("budget", 99L), "unknown_field", "budget")
check_error(change("question", "private"), "unknown_field", "question")
check_error(change("clarification_used", TRUE), "unknown_field", "clarification_used")
check_error(change("plan", list(shape = "match_record")), "unknown_field", "plan")
check_error(change("ranking", NULL), "null_field", "ranking")
check_error(base[names(base) != "ranking"], "missing_field", "ranking")
check_error(change("shape", list("match_record")), "invalid_type", "shape")
check_error(change("shape", "unknown"), "invalid_value", "shape")
check_error(change("ranking", TRUE), "invalid_type", "ranking")
check_error(change("ranking", "best"), "invalid_value", "ranking")
check_error(base, "invalid_value", "domain", "other")
check_error(base, "invalid_type", "domain", list("domestic"))
for (f in c("shape", "entity", "measure", "seasons")) {
  check_error(base[names(base) != f], "missing_field", f)
}
check_error(change("entity", list()), "invalid_type", "entity")
check_error(change("entity", parse_draft('{}')), "missing_field", "entity.type")
check_error(change("entity", parse_draft('{"type":"player","name":"Alex","name":"Sam"}')), "duplicate_field", "entity.name")
check_error(change("entity", list(type = "player", name = "Alex", id = 1L)), "unknown_field", "entity.id")
check_error(change("entity", list(type = "player", name = NULL)), "null_field", "entity.name")
check_error(change("entity", list(type = "players", name = "Alex")), "invalid_value", "entity.type")
check_error(change("entity", list(type = "player", name = " ")), "invalid_value", "entity.name")
check_error(change("entity", list(type = "player", name = "Archer")), "unavailable", "entity.name")
check_error(change("entity", list(type = "player", name = " Alex Archer ")), "unavailable", "entity.name")
check_error(change("entity", list(type = "team", name = "Alex Archer")), "unavailable", "entity.name")
amb <- catalog; amb$players$aliases[[2]] <- c("Alex", "S. Shooter")
check_error(change("entity", list(type = "player", name = "Alex")), "ambiguous", "entity.name", cat = amb)
amb <- catalog; amb$teams$name[[2]] <- "HARBOUR HAWKS"
team <- base; team$entity <- list(type = "team", name = "Hawks"); team$measure <- "team_match_score"
check_error(change("entity", list(type = "team", name = "harbour hawks"), team), "ambiguous", "entity.name", cat = amb)
check_error(change("opponent", list(type = "team", name = "HAW"), team), "conflicting_fields", "opponent")
check_error(change("opponent", list(type = "player", name = "Alex")), "invalid_value", "opponent.type")
check_error(change("opponent", list(type = "team", name = "unknown")), "unavailable", "opponent.name")
amb <- catalog; amb$teams$aliases[[2]] <- c("Hawks", "Sparks")
check_error(change("opponent", list(type = "team", name = "Hawks")), "ambiguous", "opponent.name", cat = amb)
check_error(change("opponent", list(type = "team", name = "Sparks", id = 202)), "unknown_field", "opponent.id")
check_error(change("measure", "teamOnly"), "unavailable", "measure")
non_additive <- catalog
non_additive$player_stats <- c(non_additive$player_stats, "centrePassToGoalPerc", "privateCode")
check_error(change("measure", "centrePassToGoalPerc"), "unavailable", "measure", cat = non_additive)
check_error(change("measure", "privateCode"), "unavailable", "measure", cat = non_additive)
# Observed historical zero-filled minutes and other known stats are not safe Ask measures.
historical <- catalog; historical$seasons <- c(2008L, historical$seasons)
historical$player_stats <- c(historical$player_stats, "minutesPlayed", "goalAttempts")
for (stat in c("minutesPlayed", "goalAttempts")) {
  v <- change("measure", stat); v$seasons <- list(2008L)
  check_error(v, "unavailable", "measure", cat = historical)
  v <- change("measure", stat, count); v$seasons <- list(2008L)
  check_error(v, "unavailable", "measure", cat = historical)
}
empty_stats <- catalog; empty_stats$player_stats <- character()
check_error(base, "unavailable", "measure", cat = empty_stats)
# Even if a future default catalog adds a percentage, it cannot become a match total.
local({
  old <- DEFAULT_PLAYER_STATS
  on.exit(assign("DEFAULT_PLAYER_STATS", old, envir = .GlobalEnv))
  assign("DEFAULT_PLAYER_STATS", c(old, "centrePassToGoalPerc"), envir = .GlobalEnv)
  check_error(change("measure", "centrePassToGoalPerc"), "unavailable", "measure", cat = non_additive)
  assign("DEFAULT_PLAYER_STATS", setdiff(old, "intercepts"), envir = .GlobalEnv)
  check_error(base, "unavailable", "measure")
})
check_error(change("measure", "INTERCEPTS"), "unavailable", "measure")
check_error(change("measure", "unknown"), "unavailable", "measure")
check_error(change("measure", "team_match_score"), "invalid_value", "measure")
check_error(change("measure", "goals", team), "invalid_value", "measure")
check_error(change("measure", "points", team), "invalid_value", "measure")
check_error(change("measure", "intercepts", team), "invalid_value", "measure")
check_error(change("measure", list("intercepts")), "invalid_type", "measure")
check_error(change("measure", NULL), "null_field", "measure")
check_error(change("opponent", NULL), "null_field", "opponent")
check_error(change("competition", NULL), "null_field", "competition")
check_error(change("entity", list(type = "player")), "missing_field", "entity.name")
without_stats <- catalog; without_stats$player_stats <- NULL
check_error(base, "invalid_catalog", "catalog.player_stats", cat = without_stats)
check_error(change("competition", "Constellation Cup"), "invalid_value", "competition")
check_error(change("competition", "World Cup"), "unavailable", "competition", "international")
amb <- catalog; amb$competitions <- c("World Cup", "WORLD CUP")
check_error(change("competition", "world cup"), "ambiguous", "competition", "international", amb)

# Strict, mutually exclusive season modes, scoped to available completed archive seasons.
check_error(change("seasons", NULL), "null_field", "seasons")
check_error(change("seasons", list()), "invalid_value", "seasons")
check_error(change("seasons", 2020L), "invalid_type", "seasons")
check_error(change("seasons", list(kind = "unknown")), "invalid_value", "seasons.kind")
check_error(change("seasons", list(2021L)), "unavailable", "seasons")
check_error(change("seasons", list(2020L, 2020L)), "invalid_value", "seasons")
check_error(change("seasons", as.list(rep(2020L, 21))), "invalid_value", "seasons")
for (bad in list(list("2020"), list(TRUE), list(NULL), list(2020.5), list(Inf), list(NA_real_))) {
  check_error(change("seasons", bad), "invalid_value", "seasons")
}
check_error(change("seasons", list(kind = "all_available", count = 1L)), "unknown_field", "seasons.count")
check_error(change("seasons", parse_draft('{"kind":"all_available","kind":"all_available"}')), "duplicate_field", "seasons.kind")
check_error(change("seasons", list(kind = "latest_available", count = 1L)), "unknown_field", "seasons.count")
check_error(change("season_window", list(kind = "latest_available", count = 1L)), "conflicting_fields", "season_window")
w <- base; w$seasons <- NULL; w$season_window <- list(kind = "latest_available", count = 1L)
for (bad in list(0, 21, -1, 1.5, Inf, "2", TRUE, NULL)) {
  v <- w; v$season_window["count"] <- list(bad)
  check_error(v, if (is.null(bad)) "null_field" else "invalid_value", "season_window.count")
}
check_error(change("season_window", list(kind = "all_available", count = 1L), w), "invalid_value", "season_window.kind")
check_error(change("season_window", list(kind = "latest_available", count = 1L, from = 2020L), w), "unknown_field", "season_window.from")
check_error(change("season_window", parse_draft('{"kind":"latest_available","count":1,"count":2}'), w), "duplicate_field", "season_window.count")
check_error(change("season_window", list(kind = "latest_available"), w), "missing_field", "season_window.count")
v <- base; v$competition <- "Constellation Cup"; v$seasons <- list(2022L)
explicit_outside_competition <- compile(v, "international")
stopifnot(identical(explicit_outside_competition$status, "ok"),
  identical(explicit_outside_competition$plan$seasons, 2022L),
  identical(explicit_outside_competition$plan$competition, "Constellation Cup"))
empty <- catalog; empty$seasons <- integer()
check_error(base, "invalid_catalog", "catalog.seasons", cat = empty)
empty$player_stats <- character()
check_error(change("measure", "team_match_score", team), "invalid_catalog", "catalog.seasons", cat = empty)
empty <- catalog; empty$competition_seasons[["Constellation Cup"]] <- integer()
v$seasons <- list(kind = "all_available")
check_error(v, "invalid_catalog", "catalog.competition_seasons", "international", empty)
empty <- catalog; empty$competition_seasons[["Constellation Cup"]] <- NULL
v$seasons <- list(kind = "all_available")
check_error(v, "invalid_catalog", "catalog.competition_seasons", "international", empty)
empty$competition_seasons[["Constellation Cup"]] <- 2099L
check_error(v, "invalid_catalog", "catalog.competition_seasons", "international", empty)
# The caller supplies the catalog for the selected domain; no cross-archive fallback.
international <- catalog
international$players <- international$players[2, , drop = FALSE]
international$player_stats <- "goals"
international$seasons <- 2022L
check_error(base, "unavailable", "entity.name", "international", international)
v <- base; v$entity$name <- "Sam Shooter"
check_error(v, "unavailable", "measure", "international", international)
v$measure <- "goals"; v$seasons <- list(2025L)
check_error(v, "unavailable", "seasons", "international", international)
v$seasons <- list(2022L)
stopifnot(compile(v, "international", international)$plan$entity$id == 2L)

# Counts require all and only their own fields, and never accept team counts.
check_error(change("grain", "match"), "invalid_value", "grain")
check_error(change("threshold", 1), "invalid_value", "threshold")
check_error(change("comparator", ">="), "invalid_value", "comparator")
check_error(change("ranking", "highest", count), "invalid_value", "ranking")
for (f in c("comparator", "threshold", "grain")) check_error(count[names(count) != f], "missing_field", f)
for (bad in list(-1, 1000001, 1.5, Inf, NA_real_, "1", TRUE)) check_error(change("threshold", bad, count), "invalid_value", "threshold")
check_error(change("comparator", "!=", count), "invalid_value", "comparator")
check_error(change("grain", "season", count), "invalid_value", "grain")
v <- count; v$entity <- list(type = "team", name = "Hawks"); v$measure <- "team_match_score"
check_error(v, "invalid_value", "entity.type")

# Seasonal typed drafts include a narrowly scoped international team comparison.
trend <- parse_draft('{"shape":"trend","entity":{"type":"player","name":"a. archer"},"measure":"deflections","seasons":[2025,2020],"grain":"season"}')
p <- compile(trend)$plan
stopifnot(p$shape == "trend", p$entity$name == "Alex Archer", is.null(p$entities),
  identical(p$seasons, c(2020L, 2025L)), p$grain == "season", is.null(p$aggregation),
  !is.null(ask_stats_seasonal_plan("domestic", p)))
comparison <- parse_draft('{"shape":"comparison","entities":[{"type":"player","name":"Alex"},{"type":"player","name":"S. Shooter"}],"measure":"penalties","seasons":[2025],"grain":"season","aggregation":"average"}')
p <- compile(comparison)$plan
stopifnot(identical(p$entity, p$entities[[1]]), p$entities[[2]]$name == "Sam Shooter",
  p$aggregation == "average", !is.null(ask_stats_seasonal_plan("domestic", p)))
single <- comparison; single$entities <- single$entities[1]; single$seasons <- list(2020L, 2025L); single$aggregation <- "total"
stopifnot(compile(single)$status == "ok")
teams <- comparison; teams$entities <- list(list(type = "team", name = "HAW"), list(type = "team", name = "Sparks")); teams$measure <- "team_match_score"
stopifnot(compile(teams)$plan$entities[[1]]$name == "Harbour Hawks")
for (stat in catalog$player_stats) {
  stopifnot(compile(change("measure", stat, trend))$status == "ok")
  missing <- catalog; missing$player_stats <- setdiff(missing$player_stats, stat)
  check_error(change("measure", stat, trend), "unavailable", "measure", cat = missing)
}
check_error(trend, "invalid_value", "entity.type", "international")
it <- list(shape = "trend", entity = list(type = "team", name = "HAW"), measure = "intercepts",
  seasons = list(2025L, 2020L), grain = "season")
p <- compile(it, "international")$plan
stopifnot(p$entity$name == "Harbour Hawks", identical(p$seasons, c(2020L, 2025L)), p$measure == "intercepts")
for (field in c("competition", "opponent", "ranking", "threshold", "season_window", "aggregation", "entities"))
  stopifnot(compile(change(field, "injected", it), "international")$status == "error")
check_error(change("measure", "gain", it), "invalid_value", "measure", "international")
check_error(change("seasons", list(2035L), it), "unavailable", "seasons", "international")
many_trend <- catalog; many_trend$seasons <- 2001:2011
stopifnot(compile(change("seasons", as.list(2001:2010), it), "international", many_trend)$status == "ok")
check_error(change("seasons", as.list(2001:2011), it), "invalid_value", "seasons", "international", many_trend)
amb_trend <- catalog; amb_trend$teams$aliases[[2]] <- c(amb_trend$teams$aliases[[2]], "HAW")
check_error(it, "ambiguous", "entity.name", "international", amb_trend)
intl <- teams; intl$competition <- "Netball World Cup"; intl$seasons <- list(2020L)
for (aggregation in c("total", "average")) {
  intl$aggregation <- aggregation
  p <- compile(intl, "international")$plan
  stopifnot(p$competition == "Netball World Cup", identical(p$seasons, 2020L),
    p$aggregation == aggregation, p$entities[[1]]$name == "Harbour Hawks", p$entities[[2]]$name == "Desert Sparks")
}
check_error(intl[names(intl) != "competition"], "missing_field", "competition", "international")
check_error(change("competition", "netball world cup", intl), "unavailable", "competition", "international")
check_error(change("competition", "World Cup", intl), "unavailable", "competition", "international")
check_error(change("entities", intl$entities[1], intl), "invalid_value", "entities", "international")
check_error(change("entities", list(intl$entities[[1]], intl$entities[[1]]), intl), "invalid_value", "entities", "international")
check_error(change("entities", comparison$entities, intl), "invalid_value", "entities.1.type", "international")
check_error(change("seasons", list(2020L, 2022L), intl), "invalid_value", "seasons", "international")
check_error(change("seasons", list(2021L), intl), "unavailable", "seasons", "international")
check_error(change("measure", "goals", intl), "invalid_value", "measure", "international")
amb <- catalog; amb$teams$aliases[[2]] <- c(amb$teams$aliases[[2]], "HAW")
check_error(intl, "ambiguous", "entities.1.name", "international", amb)
for (field in c("ranking", "opponent", "team_filter", "conditions", "group_type", "season_window", "second_score")) {
  stopifnot(compile(change(field, "injected", intl), "international")$status == "error")
}
check_error(change("entities", list(trend$entity), trend), "invalid_value", "entities")
check_error(change("entity", trend$entity, comparison), "invalid_value", "entity")
for (f in c("opponent", "team", "team_filter", "competition", "ranking", "threshold", "comparator", "season_window", "aggregation")) {
  bad <- change(f, "private injected text", trend)
  stopifnot(compile(bad)$status == "error")
}
for (f in c("entity", "measure", "seasons", "grain")) check_error(trend[names(trend) != f], "missing_field", f)
for (f in c("entities", "measure", "seasons", "grain", "aggregation")) check_error(comparison[names(comparison) != f], "missing_field", f)
check_error(change("grain", "match", trend), "invalid_value", "grain")
check_error(change("aggregation", "sum", comparison), "invalid_value", "aggregation")
check_error(change("entities", list(), comparison), "invalid_value", "entities")
check_error(change("entities", list(comparison$entities[[1]], comparison$entities[[1]]), comparison), "invalid_value", "entities")
check_error(change("entities", list(comparison$entities[[1]], list(type = "player", name = "A. Archer")), comparison), "invalid_value", "entities")
amb <- catalog; amb$players$aliases[[2]] <- c(amb$players$aliases[[2]], "Alex")
check_error(comparison, "ambiguous", "entities.1.name", cat = amb)
check_error(change("entities", list(comparison$entities[[1]], teams$entities[[1]]), comparison), "invalid_value", "entities")
check_error(change("entities", list(comparison$entities[[1]], comparison$entities[[2]], comparison$entities[[1]]), comparison), "invalid_value", "entities")
check_error(change("entities", list(list(type = "player", name = "Alex", id = 1)), comparison), "unknown_field", "entities.1.id")
check_error(change("entities", list(list(type = "player", name = "Jordan injection")), comparison), "unavailable", "entities.1.name")
check_error(change("seasons", list(2025L), single), "invalid_value", "seasons")
check_error(change("seasons", list(2035L), trend), "unavailable", "seasons")
many <- catalog; many$seasons <- 2001:2011
stopifnot(compile(change("seasons", as.list(2001:2010), trend), cat = many)$status == "ok")
check_error(change("seasons", as.list(2001:2011), trend), "invalid_value", "seasons", cat = many)
for (bad in list(list(), list(2020L, 2020L), as.list(2001:2011), list(kind = "all_available"), list(2020.5))) {
  stopifnot(compile(change("seasons", bad, trend))$status == "error")
}
check_error(change("measure", "intercepts", teams), "invalid_value", "measure")
check_error(change("measure", "teamOnly", trend), "unavailable", "measure")

# Run real executor and response with a query stub: the generated evidence query must
# retain every filter and completion/participation safeguards, including empty counts.
queries <- list()
status_available <- TRUE
recorded_match_count <- 1L
empty_record <- FALSE
query_rows <- function(conn, query, params) {
  queries[[length(queries) + 1L]] <<- list(query = query, params = params)
  if (grepl("counted AS", query, fixed = TRUE)) {
    data.frame(status_available = TRUE, match_count = 0L, recorded_match_count = recorded_match_count,
      match_id = NA_integer_, total_value = NA_real_)
  } else {
    data.frame(status_available = status_available, entity_id = if (grepl("match_rows", query, fixed = TRUE)) 101L else 1L,
      entity_name = if (grepl("match_rows", query, fixed = TRUE)) "Harbour Hawks" else "Alex Archer",
      team_name = "Harbour Hawks", opponent_id = 202L, opponent_name = "Desert Sparks", season = 2025L,
      round_number = 1L, match_id = if (empty_record) NA_integer_ else 50L, local_start_time = "2025-01-01", total_value = 9, result_count = 1L)
  }
}
rows_to_records <- function(rows) lapply(seq_len(nrow(rows)), function(i) as.list(rows[i, , drop = FALSE]))
for (stat in c("goals", "points")) {
  p <- compile(change("measure", stat))$plan
  execution <- ask_stats_execute_plan(NULL, "domestic", p, catalog)
  response <- ask_stats_query_response("", "domestic", p, execution, catalog$seasons)
  stopifnot(tail(queries, 1)[[1]]$params$stat == stat, response$parsed$stat == stat,
    response$rows[[1]]$measure == stat)
}
v <- count; v$seasons <- NULL; v$season_window <- list(kind = "latest_available", count = 2L)
v$opponent <- list(type = "team", name = "Sparks"); v$comparator <- ">="; v$threshold <- 5L
p <- compile(v)$plan
execution <- ask_stats_execute_plan(NULL, "domestic", p, catalog)
response <- ask_stats_query_response("", "domestic", p, execution, catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(response$action == "answer", response$summary$match_count == 0L, response$summary$recorded_match_count == 1L,
  identical(unlist(response$scope$seasons), c(2022L, 2025L)), response$scope$opponent == "Desert Sparks",
  grepl("match_status", q$query, fixed = TRUE), grepl("'complete'", q$query, fixed = TRUE),
  grepl("player_match_participation", q$query, fixed = TRUE), grepl("opponent_id", q$query, fixed = TRUE),
  q$params$player_id == 1L, q$params$opponent_id == 202L, q$params$threshold == 5,
  all(c(2022L, 2025L) %in% unlist(q$params)))
v <- base; v$competition <- "Constellation Cup"; v$opponent <- list(type = "team", name = "Sparks")
p <- compile(v, "international")$plan
execution <- ask_stats_execute_plan(NULL, "international", p, catalog)
response <- ask_stats_query_response("", "international", p, execution, catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(response$action == "answer", identical(unlist(response$scope$seasons), c(2020L, 2025L)),
  response$scope$competition == "Constellation Cup", response$parsed$player_name == "Alex Archer",
  grepl("m.match_status = 'complete'", q$query, fixed = TRUE),
  grepl("player_stats_source", q$query, fixed = TRUE), grepl("minutes_played > 0", q$query, fixed = TRUE),
  q$params$competition == "Constellation Cup", q$params$opponent_id == 202L,
  identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), c(2020L, 2025L)),
  grepl("stats.season IN (", q$query, fixed = TRUE))
# A newly catalogued season cannot leak into a compiled all-available query or scope.
p <- compile(base)$plan
new_catalog <- catalog; new_catalog$seasons <- c(catalog$seasons, 2026L)
execution <- ask_stats_execute_plan(NULL, "domestic", p, new_catalog)
response <- ask_stats_query_response("", "domestic", p, execution, new_catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), catalog$seasons),
  grepl("stats.season IN (", q$query, fixed = TRUE), identical(unlist(response$scope$seasons), catalog$seasons))
v <- base; v$competition <- "Constellation Cup"
p <- compile(v, "international")$plan
new_catalog$competition_seasons[["Constellation Cup"]] <- c(2020L, 2025L, 2026L)
execution <- ask_stats_execute_plan(NULL, "international", p, new_catalog)
response <- ask_stats_query_response("", "international", p, execution, new_catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), c(2020L, 2025L)),
  identical(unlist(response$scope$seasons), c(2020L, 2025L)))
# All-empty counts still retain the frozen filter and report no recorded data.
recorded_match_count <- 0L
p <- compile(count)$plan
execution <- ask_stats_execute_plan(NULL, "domestic", p, new_catalog)
response <- ask_stats_query_response("", "domestic", p, execution, new_catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(response$summary$match_count == 0L, response$summary$recorded_match_count == 0L,
  length(response$rows) == 0L, identical(unlist(response$scope$seasons), catalog$seasons),
  identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), catalog$seasons))
recorded_match_count <- 1L
empty_record <- TRUE
p <- compile(base)$plan
execution <- ask_stats_execute_plan(NULL, "domestic", p, new_catalog)
response <- ask_stats_query_response("", "domestic", p, execution, new_catalog$seasons)
stopifnot(response$summary$match_count == 0L, length(response$rows) == 0L,
  identical(unlist(response$scope$seasons), catalog$seasons))
empty_record <- FALSE
# An archive season outside this competition is valid, but must produce no data.
saved_query_rows <- query_rows
query_rows <- function(conn, query, params) saved_query_rows(conn, query, params)[FALSE, , drop = FALSE]
p <- explicit_outside_competition$plan
execution <- ask_stats_execute_plan(NULL, "international", p, catalog)
response <- ask_stats_query_response("", "international", p, execution, catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(response$action == "answer", response$summary$match_count == 0L, length(response$rows) == 0L,
  identical(unlist(response$scope$seasons), 2022L), response$scope$competition == "Constellation Cup",
  q$params$competition == "Constellation Cup",
  identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), 2022L))
query_rows <- saved_query_rows
# A team record queries final scores, not goals or a player stat table.
v <- team; v$opponent <- list(type = "team", name = "Sparks"); v$seasons <- list(2020L)
p <- compile(v)$plan
execution <- ask_stats_execute_plan(NULL, "domestic", p, catalog)
response <- ask_stats_query_response("", "domestic", p, execution, catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(response$action == "answer", response$parsed$team_name == "Harbour Hawks", response$parsed$stat == "points",
  identical(unlist(response$scope$seasons), 2020L), q$params$entity_id == 101L, q$params$opponent_id == 202L,
  grepl("home_score", q$query, fixed = TRUE), grepl("away_score", q$query, fixed = TRUE),
  grepl("'complete'", q$query, fixed = TRUE), !grepl("player_match_stats", q$query, fixed = TRUE))
p <- compile(team)$plan
execution <- ask_stats_execute_plan(NULL, "domestic", p, new_catalog)
response <- ask_stats_query_response("", "domestic", p, execution, new_catalog$seasons)
q <- tail(queries, 1)[[1]]
stopifnot(identical(p$scope, "all_available"), grepl("season IN (", q$query, fixed = TRUE),
  identical(unname(unlist(q$params[grepl("^ask_season_", names(q$params))])), catalog$seasons),
  identical(unlist(response$scope$seasons), catalog$seasons))
# Domestic data without a completion-status column must not become an answer.
status_available <- FALSE
execution <- ask_stats_execute_plan(NULL, "domestic", p, catalog)
ask_stats_handoff_prefill <- function(plan, domain, question) list()
response <- ask_stats_query_response("", "domestic", p, execution, catalog$seasons)
stopifnot(response$action == "builder", grepl("completion status", response$reason, fixed = TRUE))
cat("ask stats builder tests passed\n")
