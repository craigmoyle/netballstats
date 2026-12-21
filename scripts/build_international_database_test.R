#!/usr/bin/env Rscript

suppressPackageStartupMessages(library(dplyr))
source("scripts/build_international_database.R")

assert_condition <- function(label, expr) {
  if (!isTRUE(expr)) stop(label, call. = FALSE)
  message("ok - ", label)
}

fixture <- data.frame(
  round = c(1, 1),
  game = c(1, 2),
  matchId = c(98430101, 98430102),
  matchStatus = c("Complete", "  complete  "),
  utcStartTime = c("2016-01-20T19:30:00Z", "2016-01-22T19:30:00Z"),
  homeSquadId = c(812, 812),
  homeSquadName = c("Vitality Roses", "Vitality Roses"),
  homeSquadScore = c("55", "52"),
  awaySquadId = c(817, 817),
  awaySquadName = c("Australian Diamonds", "Australian Diamonds"),
  awaySquadScore = c("68", "65"),
  stringsAsFactors = FALSE
)

matches <- process_match_data(fixture)
teams <- extract_teams(matches)
assert_condition("fixture matches are normalised", nrow(matches) == 2L && matches$season[[1]] == 2016L)
assert_condition("complete fixture statuses are canonical", identical(matches$match_status, c("complete", "complete")))
assert_condition("fixture teams are extracted", nrow(teams) == 2L)
assert_condition("invalid scores stay missing at the low-level helper", is.na(safe_convert_number("bad")))

names_map <- read_source_competition_names()
assert_condition("source competition names cover the three World Cups",
                 identical(sort(names_map$competition_name), c("Netball World Cup 2015", "Netball World Cup 2019", "Netball World Cup 2023")))
named_matches <- data.frame(
  competition_name = c(NA, "", "Source name", NA, NA),
  application_source = c("nwc2023", "nwc2019", "nwc2015", "netball_aus", NA),
  stringsAsFactors = FALSE
)
named_matches <- apply_source_competition_names(named_matches, names_map)
assert_condition("blank World Cup names are filled from the reviewed mapping",
                 identical(named_matches$competition_name[1:2], c("Netball World Cup 2023", "Netball World Cup 2019")))
assert_condition("a name supplied by the source is never replaced", identical(named_matches$competition_name[[3]], "Source name"))
assert_condition("unmapped sources stay unnamed", is.na(named_matches$competition_name[[4]]) && is.na(named_matches$competition_name[[5]]))

raw_match <- list(roundNumber = 1L, matchNumber = 1L, matchId = 118560101L,
                  matchStatus = "complete", utcStartTime = "2022-05-07T00:05:00Z",
                  homeSquadId = 7176L, homeSquadName = "Mainland", homeSquadScore = 56L,
                  awaySquadId = 7175L, awaySquadName = "Central Manawa", awaySquadScore = 50L)
single_fixture <- extract_international_fixture(list(fixture = list(match = raw_match)))
assert_condition("singleton fixture returns its actual match", nrow(single_fixture) == 1L && single_fixture$matchId[[1]] == 118560101L)
multi_fixture <- extract_international_fixture(list(fixture = list(match = list(raw_match, raw_match))))
assert_condition("multi-match fixture retains both entries", nrow(multi_fixture) == 2L)
assert_condition("malformed fixture fails closed", tryCatch({ extract_international_fixture(list(fixture = list(match = "invalid"))); FALSE }, error = function(e) TRUE))

competitions <- data.frame(comp_id = c(1L, 2L, 3L, 4L, 4L, 5L, 5L),
                           competition_name = c(NA, "Women's Test", "Men's Test", NA, "Known name", NA, "U19 Test"))
filtered <- filter_international_competitions(competitions)
assert_condition("unnamed competitions survive name filtering", setequal(filtered$comp_id, c(1L, 2L, 4L)))
assert_condition("known duplicate names are retained before filtering", identical(filtered$competition_name[filtered$comp_id == 4L], "Known name"))

quad_competitions <- data.frame(
  comp_id = c(12117L, 122117L),
  competition_name = c("2023 January Netball Quad Series Finals", "2023 January Quad Series Finals"),
  application_source = c("netball_aus", "england_netball")
)
quad_filtered <- filter_international_competitions(quad_competitions)
assert_condition("known malformed duplicate preserves the real finals fixture", identical(quad_filtered$comp_id, 12117L))
missing_quad_target_fails <- tryCatch({
  filter_international_competitions(quad_competitions[2, , drop = FALSE])
  FALSE
}, error = function(e) TRUE)
assert_condition("missing real finals fixture fails instead of dropping competition", missing_quad_target_fails)

failed <- FALSE
tryCatch(
  process_match_data(transform(fixture, homeSquadScore = "bad")),
  error = function(e) {
    failed <<- TRUE
    assert_condition("invalid completed scores fail", grepl("invalid scores", conditionMessage(e)))
  }
)
assert_condition("invalid source data did not continue", failed)

failed <- FALSE
tryCatch(
  wrap_netball_api_call(function() stop("fixture source failure"), operation = "fixture download"),
  error = function(e) {
    failed <<- TRUE
    assert_condition("source errors fail", grepl("fixture download failed", conditionMessage(e)))
  }
)
assert_condition("source failure did not degrade to demo success", failed)

# Selected fields from Champion Data's 2017 Quad Series match 102000101:
# https://mc.championdata.com/data/10200/102000101.json (matchStats).
payload <- jsonlite::fromJSON("scripts/international_match_fixture.json", simplifyVector = FALSE)
saved_source_download <- download_international_json
requested_path <- NULL
download_international_json <- function(path) {
  requested_path <<- path
  list(matchStats = payload)
}
aliased_match <- download_international_match(10634L, 105680401L)
download_international_json <- saved_source_download
assert_condition("match download uses the fixture's actual match ID", identical(requested_path, "10634/105680401.json"))
assert_condition("match download retains the source payload", identical(aliased_match, payload))
team_stats <- extract_team_stats_from_payload(payload, 102000101L, 2017L)
team_value <- function(squad, stat) {
  team_stats$match_value[team_stats$squad_id == squad & team_stats$stat == stat]
}
assert_condition("team counts come from match totals", identical(team_value(811L, "feeds"), 78))
assert_condition("team percentages are match-level values", identical(team_value(811L, "centrePassToGoalPerc"), 75))
assert_condition("team recorded zero remains zero", identical(team_value(813L, "offsides"), 0))
reserve_payload <- payload
reserve_payload$playerStats$player[[8]]$feeds <- 999
reserve_team <- extract_team_stats_from_payload(reserve_payload, 102000101L, 2017L)
assert_condition("reserve stats cannot alter team totals", identical(reserve_team$match_value[reserve_team$squad_id == 811L & reserve_team$stat == "feeds"], 78))
assert_condition("team output columns match the publication schema", identical(names(team_stats), c("squad_id", "match_id", "season", "squad_name", "stat", "match_value")))

recent_payload <- payload
recent_payload$teamStats$team[[1]]$lastCentrePass <- "Q4 14:13"
recent_payload$teamStats$team[[2]]$lastCentrePass <- "Q4 13:46"
recent_team <- extract_team_stats_from_payload(recent_payload, 127950101L, 2025L)
assert_condition("text-only last centre pass is not treated as a numeric stat", !"lastCentrePass" %in% recent_team$stat)
assert_condition("other team stats survive text-only metadata", identical(recent_team$match_value[recent_team$squad_id == 811L & recent_team$stat == "feeds"], 78))

aliased_payload <- payload
aliased_payload$playerStats$player[[1]]$attempt1 <- 14
aliased_payload$playerStats$player[[1]]$attempt2 <- 3
aliased_payload$teamStats$team[[1]]$attempt1 <- 14
aliased_payload$teamStats$team[[1]]$attempt2 <- 3
for (extract in list(extract_player_stats_from_payload, extract_team_stats_from_payload)) {
  aliased <- extract(aliased_payload, 102000101L, 2017L)
  assert_condition("match-total shot attempts retain canonical stat names", all(c("attempts1", "attempts2") %in% aliased$stat) && !any(c("attempt1", "attempt2") %in% aliased$stat))
}
conflicting_attempts <- aliased_payload
conflicting_attempts$playerStats$player[[1]]$attempts1 <- 99
assert_condition("duplicate shot-attempt aliases fail closed", tryCatch({ extract_player_stats_from_payload(conflicting_attempts, 102000101L, 2017L); FALSE }, error = function(e) TRUE))

player_stats <- extract_player_stats_from_payload(payload, 102000101L, 2017L)
player_value <- function(player, stat) {
  player_stats$match_value[player_stats$player_id == player & player_stats$stat == stat]
}
assert_condition("player counts use match totals", identical(player_value(80052L, "points"), 34))
assert_condition("player minutes are not summed across periods", identical(player_value(80052L, "minutesPlayed"), 62))
assert_condition("player recorded zero remains zero", identical(player_value(80343L, "points"), 0))
assert_condition("position codes are not fabricated numeric stats", !any(player_stats$stat %in% c("startingPositionCode", "currentPositionCode")))
assert_condition("player output columns match the publication schema", identical(names(player_stats), c("player_id", "match_id", "squad_id", "season", "squad_name", "stat", "match_value")))
unknown_position <- payload
unknown_position$playerStats$player[[1]]$currentPositionCode <- "Unknown"
unknown_position$playerStats$player[[1]]$startingPositionCode <- "Unknown"
unknown_participation <- extract_player_participation_from_payload(unknown_position, 102000101L, 2017L)
assert_condition("unknown position metadata remains missing", is.na(unknown_participation$current_position_code[[1]]) && is.na(unknown_participation$starting_position_code[[1]]))

missing_payload <- payload
missing_payload$playerStats$player[[1]]$points <- NULL
missing_payload$teamStats$team[[1]]$gain <- NULL
missing_players <- extract_player_stats_from_payload(missing_payload, 102000101L, 2017L)
missing_teams <- extract_team_stats_from_payload(missing_payload, 102000101L, 2017L)
assert_condition("missing player values are not recorded as zero", !any(missing_players$player_id == 80052L & missing_players$stat == "points"))
assert_condition("missing team values are not recorded as zero", !any(missing_teams$squad_id == 811L & missing_teams$stat == "gain"))
invalid_payload <- payload
invalid_payload$playerStats$player[[2]]$feeds <- "invalid"
invalid_payload$teamStats$team[[2]]$feeds <- "invalid"
for (extract in list(extract_player_stats_from_payload, extract_team_stats_from_payload)) {
  failed <- FALSE
  tryCatch(extract(invalid_payload, 102000101L, 2017L), error = function(e) failed <<- grepl("Invalid international .* stat feeds", conditionMessage(e)))
  assert_condition("malformed numeric values abort rather than fabricate data", failed)
}

no_team_payload <- payload
no_team_payload$teamStats <- NULL
failed <- FALSE
tryCatch(extract_team_stats_from_payload(no_team_payload, 102000101L, 2017L), error = function(e) failed <<- TRUE)
assert_condition("missing authoritative team data aborts refresh", failed)
incomplete_payload <- payload
incomplete_payload$teamStats$team <- incomplete_payload$teamStats$team[1]
failed <- FALSE
tryCatch(extract_team_stats_from_payload(incomplete_payload, 102000101L, 2017L), error = function(e) failed <<- TRUE)
assert_condition("incomplete team data aborts refresh", failed)

# A cached unfinished fixture must be refreshed even across a season boundary.
local({
  cache <- tempfile("international-unfinished-")
  dir.create(cache)
  old_cache <- Sys.getenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR", unset = NA_character_)
  old_force <- Sys.getenv("NETBALL_STATS_REFRESH_FORCE", unset = NA_character_)
  old_discovery <- get_all_international_competitions
  old_download <- wrap_netball_api_call
  on.exit({
    get_all_international_competitions <<- old_discovery
    wrap_netball_api_call <<- old_download
    if (is.na(old_cache)) Sys.unsetenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR") else Sys.setenv(NETBALL_STATS_INTERNATIONAL_CACHE_DIR = old_cache)
    if (is.na(old_force)) Sys.unsetenv("NETBALL_STATS_REFRESH_FORCE") else Sys.setenv(NETBALL_STATS_REFRESH_FORCE = old_force)
    unlink(cache, recursive = TRUE)
  })
  Sys.setenv(NETBALL_STATS_INTERNATIONAL_CACHE_DIR = cache, NETBALL_STATS_REFRESH_FORCE = "false")
  unfinished <- data.frame(
    matchId = 102000101L, utcStartTime = "2017-01-28T13:00:00Z", round = 1L, game = 1L,
    homeSquadId = 811L, homeSquadName = "Origin Diamonds", homeSquadScore = NA_integer_,
    awaySquadId = 813L, awaySquadName = "Silver Ferns", awaySquadScore = NA_integer_, matchStatus = "scheduled"
  )
  complete <- transform(unfinished, matchStatus = "complete", homeSquadScore = 57L, awaySquadScore = 50L)
  for (season in c(2025L, NA_integer_)) for (status in c("scheduled", "in-progress", "unknown")) {
    unfinished$matchStatus <- status
    unfinished$homeSquadScore <- if (status == "in-progress") 5L else NA_integer_
    unfinished$awaySquadScore <- if (status == "in-progress") 3L else NA_integer_
    get_all_international_competitions <<- function() data.frame(
      comp_id = 10200L, competition_id = 10200L, competition_name = "Test",
      season = season, application_source = "netball_aus"
    )
    fixture_cache <- international_cache_file(cache, "fixture", season, 10200L)
    match_cache <- international_cache_file(cache, "match", season, 10200L, 102000101L)
    saveRDS(unfinished, fixture_cache)
    saveRDS(payload, match_cache)
    complete_international_cache(cache)
    prepare_international_cache(cache, current_season = 2026L)
    calls <- 0L
    wrap_netball_api_call <<- function(fn, ..., operation) {
      calls <<- calls + 1L
      complete
    }
    tables <- collect_international_refresh()
    assert_condition("unfinished old or unknown-season cache is refreshed", calls == 1L && identical(tables$international_matches$match_status, "complete") && nrow(tables$international_player_match_stats) > 0)

    saveRDS(unfinished, fixture_cache)
    wrap_netball_api_call <<- function(fn, ..., operation) stop("fixture source unavailable")
    failed <- FALSE
    tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("source unavailable", conditionMessage(e)))
    assert_condition("unavailable fixture source never falls back to unfinished cache", failed && !file.exists(fixture_cache))

    saveRDS(unfinished, fixture_cache)
    wrap_netball_api_call <<- function(fn, ..., operation) transform(complete, homeSquadScore = "bad")
    failed <- FALSE
    tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("invalid scores", conditionMessage(e)))
    assert_condition("invalid refreshed fixture never falls back to unfinished cache", failed && !file.exists(fixture_cache))

    wrap_netball_api_call <<- function(fn, ..., operation) unfinished
    collect_international_refresh()
    assert_condition("downloaded unfinished fixture is not persisted", !file.exists(fixture_cache))
  }
})

# Exercise the real collector with cached source payloads, without network or database writes.
local({
  cache <- tempfile("international-extractor-")
  dir.create(cache)
  old_cache <- Sys.getenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR", unset = NA_character_)
  old_force <- Sys.getenv("NETBALL_STATS_REFRESH_FORCE", unset = NA_character_)
  old_discovery <- get_all_international_competitions
  old_download <- wrap_netball_api_call
  on.exit({
    get_all_international_competitions <<- old_discovery
    wrap_netball_api_call <<- old_download
    if (is.na(old_cache)) Sys.unsetenv("NETBALL_STATS_INTERNATIONAL_CACHE_DIR") else Sys.setenv(NETBALL_STATS_INTERNATIONAL_CACHE_DIR = old_cache)
    if (is.na(old_force)) Sys.unsetenv("NETBALL_STATS_REFRESH_FORCE") else Sys.setenv(NETBALL_STATS_REFRESH_FORCE = old_force)
    unlink(cache, recursive = TRUE)
  })
  Sys.setenv(NETBALL_STATS_INTERNATIONAL_CACHE_DIR = cache, NETBALL_STATS_REFRESH_FORCE = "false")
  get_all_international_competitions <<- function() data.frame(
    comp_id = 10200L, competition_id = 10200L, competition_name = "2017 Netball Quad Series - January",
    season = 2017L, application_source = "netball_aus"
  )
  source_fixture <- data.frame(
    matchId = 102000101L, utcStartTime = "2017-01-28T13:00:00Z", round = 1L, game = 1L,
    homeSquadId = 811L, homeSquadName = "Origin Diamonds", homeSquadScore = 57L,
    awaySquadId = 813L, awaySquadName = "Silver Ferns", awaySquadScore = 50L, matchStatus = " Complete "
  )
  scheduled <- source_fixture
  scheduled$matchId <- 102000102L
  scheduled$game <- 2L
  scheduled$matchStatus <- "scheduled"
  source_fixture <- rbind(source_fixture, scheduled)
  wrap_netball_api_call <<- function(fn, ..., operation) {
    if (grepl("downloadFixture", operation)) return(source_fixture)
    stop("Unexpected match download: ", operation)
  }
  saveRDS(source_fixture, international_cache_file(cache, "fixture", 2017L, 10200L))
  match_cache <- international_cache_file(cache, "match", 2017L, 10200L, 102000101L)
  saveRDS(payload, match_cache)
  tables <- collect_international_refresh()
  team <- tables$international_team_match_stats
  players <- tables$international_player_match_stats
  assert_condition("collector retains source team percentage", identical(team$match_value[team$squad_id == 811L & team$stat == "centrePassToGoalPerc"], 75))
  assert_condition("collector retains source player minutes", identical(players$match_value[players$player_id == 80052L & players$stat == "minutesPlayed"], 62))
  assert_condition("only collected match is marked trusted", identical(tables$international_matches$stats_source, c("teamStats", NA_character_)))
  assert_condition("only validated player match is marked trusted", identical(tables$international_matches$player_stats_source, c("playerStats", NA_character_)))
  postmatch <- payload
  postmatch$matchInfo$matchStatus <- "postmatch"
  saveRDS(postmatch, match_cache)
  untrusted <- collect_international_refresh()
  assert_condition("postmatch snapshot remains unverified and is not cached", all(is.na(untrusted$international_matches$stats_source)) && all(is.na(untrusted$international_matches$player_stats_source)) && !file.exists(match_cache))
  assert_condition("postmatch stats are not published as source totals", nrow(untrusted$international_player_match_stats) == 0L && nrow(untrusted$international_team_match_stats) == 0L && nrow(untrusted$international_player_match_participation) == 0L)
  saveRDS(payload, match_cache)
  publication_test <- function(conn) {
    create_international_tables(conn)
    if ("stats_source" %in% DBI::dbListFields(conn, "international_matches")) {
      DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN stats_source")
    }
    if ("player_stats_source" %in% DBI::dbListFields(conn, "international_matches")) {
      DBI::dbExecute(conn, "ALTER TABLE international_matches DROP COLUMN player_stats_source")
    }
    legacy <- tables$international_matches[1, , drop = FALSE]
    legacy$stats_source <- NULL
    legacy$player_stats_source <- NULL
    insert_matches(conn, legacy)
    old_team <- tables$international_team_match_stats[1, , drop = FALSE]
    old_team$stat <- "legacy_only"
    old_team$match_value <- 999
    insert_team_stats(conn, old_team)
    legacy_player <- tables$international_player_match_stats[1, , drop = FALSE]
    legacy_player$stat <- "legacy_only_player"
    insert_player_stats(conn, legacy_player)
    legacy_part <- tables$international_player_match_participation[1, , drop = FALSE]
    legacy_part$player_id <- 999999L
    legacy_part$minutes_played <- 1
    insert_player_participation(conn, legacy_part)
    failed <- FALSE
    tryCatch(publish_international_refresh(conn, tables, create_international_tables, function(conn, tables) {
      insert_matches(conn, tables$international_matches)
      insert_team_stats(conn, tables$international_team_match_stats)
      stop("injected publication failure")
    }), error = function(e) failed <<- grepl("injected publication failure", conditionMessage(e)))
    assert_condition("failed publication rolls back marker migration", failed && !any(c("stats_source", "player_stats_source") %in% DBI::dbListFields(conn, "international_matches")))
    assert_condition("failed publication preserves legacy data", DBI::dbGetQuery(conn, "SELECT match_value FROM international_team_match_stats")$match_value[[1]] == 999 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_matches")$n[[1]] == 1)
    legacy_missing <- tables
    legacy_missing$international_team_match_stats <- legacy_missing$international_team_match_stats[FALSE, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, legacy_missing), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("legacy match coverage failure rolls back migration", failed && !any(c("stats_source", "player_stats_source") %in% DBI::dbListFields(conn, "international_matches")) && DBI::dbGetQuery(conn, "SELECT match_value FROM international_team_match_stats")$match_value[[1]] == 999)
    legacy_identity <- tables$international_players[1, , drop = FALSE]
    legacy_identity$player_id <- 999999L
    insert_players(conn, legacy_identity)
    publish_checked_international_refresh(conn, untrusted)
    assert_condition("postmatch refresh preserves unmarked historical team, player and participation rows", DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_team_match_stats WHERE stat = 'legacy_only' AND match_value = 999")$n[[1]] == 1 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_stats WHERE stat = 'legacy_only_player'")$n[[1]] == 1 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_participation WHERE player_id = 999999")$n[[1]] == 1 && all(is.na(DBI::dbGetQuery(conn, "SELECT stats_source FROM international_matches")$stats_source)))
    DBI::dbExecute(conn, "DELETE FROM international_players WHERE player_id = 999999")
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, untrusted), error = function(e) failed <<- grepl("identit", conditionMessage(e)))
    assert_condition("postmatch legacy rows without player identities fail without deleting stats", failed && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_participation WHERE player_id = 999999")$n[[1]] == 1)
    insert_players(conn, legacy_identity)
    publish_checked_international_refresh(conn, tables)
    stored <- DBI::dbGetQuery(conn, "SELECT match_value FROM international_team_match_stats WHERE squad_id = 811 AND stat = 'centrePassToGoalPerc'")
    markers <- DBI::dbGetQuery(conn, "SELECT stats_source FROM international_matches ORDER BY match_id")$stats_source
    player_markers <- DBI::dbGetQuery(conn, "SELECT player_stats_source FROM international_matches ORDER BY match_id")$player_stats_source
    assert_condition("publication stores authoritative team value and marker", nrow(stored) == 1L && stored$match_value[[1]] == 75 && identical(markers, c("teamStats", NA_character_)))
    complete_matches <- DBI::dbGetQuery(conn, "SELECT match_id FROM international_matches WHERE match_status = 'complete'")$match_id
    assert_condition("normalised completed fixture is visible to complete-status queries", identical(as.integer(complete_matches), 102000101L))
    assert_condition("legacy keys are replaced and validated player marker is published", identical(player_markers, c("playerStats", NA_character_)) && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_stats WHERE stat = 'legacy_only_player'")$n[[1]] == 0 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_participation WHERE player_id = 999999")$n[[1]] == 0)
    failed <- FALSE
    tryCatch(publish_international_refresh(conn, tables, create_international_tables, function(conn, tables) {
      insert_matches(conn, tables$international_matches)
      stop("injected later refresh failure")
    }), error = function(e) failed <<- grepl("injected later refresh failure", conditionMessage(e)))
    markers_after <- DBI::dbGetQuery(conn, "SELECT stats_source FROM international_matches ORDER BY match_id")$stats_source
    value_after <- DBI::dbGetQuery(conn, "SELECT match_value FROM international_team_match_stats WHERE squad_id = 811 AND stat = 'centrePassToGoalPerc'")$match_value
    assert_condition("failed later refresh preserves trusted markers and stats", failed && identical(markers_after, markers) && identical(value_after, stored$match_value))

    no_players <- tables
    no_players$international_players <- no_players$international_players[FALSE, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, no_players), error = function(e) failed <<- grepl("identit", conditionMessage(e)))
    assert_condition("publication rejects missing identities before deleting data", failed && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_players")$n[[1]] == nrow(tables$international_players))
    missing_stat <- tables
    missing_stat$international_team_match_stats <- missing_stat$international_team_match_stats[-1, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, missing_stat), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("trusted stat coverage loss aborts without deleting rows", failed && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_team_match_stats")$n[[1]] == nrow(tables$international_team_match_stats))
    DBI::dbExecute(conn, "UPDATE international_matches SET player_stats_source = NULL WHERE player_stats_source = 'playerStats'")
    insert_player_stats(conn, legacy_player)
    insert_player_participation(conn, legacy_part)
    publish_checked_international_refresh(conn, tables)
    assert_condition("teamStats provenance does not make legacy player keys trusted", DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_stats WHERE stat = 'legacy_only_player'")$n[[1]] == 0 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_participation WHERE player_id = 999999")$n[[1]] == 0)
    snapshot <- function() lapply(international_refresh_table_names(), function(name) DBI::dbReadTable(conn, name))
    before <- snapshot()
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, untrusted), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("postmatch cannot downgrade previously trusted match data", failed && identical(snapshot(), before))

    # Reuse the real match data, changing only the fields under validation.
    third_squad <- payload
    third_squad$teamInfo$team[[3]] <- list(squadId = 999L, squadName = "Third team")
    third_squad$playerStats$player[[1]]$squadId <- 999L
    bad_status <- list("in-progress", "scheduled", NA_character_, NULL, c("complete", "complete"), "", 1L, list("complete"))
    bad_payloads <- lapply(bad_status, function(status) {
      candidate <- payload
      candidate$matchInfo$matchStatus <- status
      candidate
    })
    bad_payloads <- c(bad_payloads, list(third_squad))
    labels <- c("in-progress", "scheduled", "missing status", "absent status", "multiple statuses",
                "blank status", "numeric status", "list status", "third squad")
    download_before <- wrap_netball_api_call
    on.exit(wrap_netball_api_call <<- download_before, add = TRUE)
    for (mode in c("cached", "downloaded")) {
      for (i in seq_along(bad_payloads)) {
        candidate <- bad_payloads[[i]]
        if (mode == "cached") saveRDS(candidate, match_cache) else unlink(match_cache)
        wrap_netball_api_call <<- function(fn, ..., operation) {
          if (grepl("downloadFixture", operation)) source_fixture else candidate
        }
        failed <- FALSE
        tryCatch(publish_checked_international_refresh(conn, collect_international_refresh()), error = function(e) {
          expected <- if (labels[[i]] == "third squad") "player match stats identifiers" else "match.*status"
          failed <<- grepl(expected, conditionMessage(e), ignore.case = TRUE)
        })
        assert_condition(paste(mode, labels[[i]], "is rejected without publication or cache"),
                         failed && !file.exists(match_cache) && identical(snapshot(), before))
      }
      for (status in c("Complete", "  complete  ")) {
        candidate <- payload
        candidate$matchInfo$matchStatus <- status
        if (mode == "cached") saveRDS(candidate, match_cache) else unlink(match_cache)
        wrap_netball_api_call <<- function(fn, ..., operation) {
          if (grepl("downloadFixture", operation)) source_fixture else candidate
        }
        valid <- collect_international_refresh()
        assert_condition(paste(mode, shQuote(status), "is trusted"), file.exists(match_cache) &&
                         identical(valid$international_matches$match_status[[1]], "complete") &&
                         identical(valid$international_matches$stats_source[[1]], "teamStats") &&
                         identical(valid$international_matches$player_stats_source[[1]], "playerStats"))
      }
    }
    saveRDS(payload, match_cache)
    wrap_netball_api_call <<- download_before

    missing_player_stat <- tables
    missing_player_stat$international_player_match_stats <- missing_player_stat$international_player_match_stats[-1, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, missing_player_stat), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("partial trusted player stat loss rolls back", failed && identical(snapshot(), before))

    positive <- which(tables$international_player_match_participation$minutes_played > 0 | tables$international_player_match_participation$quarters_played > 0)[1]
    for (mode in c("remove", "all", "zero", "unknown")) {
      missing_part <- tables
      if (mode == "remove") {
        missing_part$international_player_match_participation <- missing_part$international_player_match_participation[-positive, , drop = FALSE]
      } else if (mode == "all") {
        missing_part$international_player_match_participation <- missing_part$international_player_match_participation[FALSE, , drop = FALSE]
      } else {
        missing_part$international_player_match_participation$minutes_played[[positive]] <- if (mode == "zero") 0 else NA_real_
        missing_part$international_player_match_participation$quarters_played[[positive]] <- if (mode == "zero") 0L else NA_integer_
      }
      failed <- FALSE
      tryCatch(publish_checked_international_refresh(conn, missing_part), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
      assert_condition(paste("trusted positive participation loss rolls back", mode), failed && identical(snapshot(), before))
    }
    downgraded <- tables
    downgraded$international_matches$player_stats_source[[1]] <- NA_character_
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, downgraded), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("trusted player marker cannot be silently downgraded", failed && identical(snapshot(), before))
    corrected <- tables
    zero <- which(corrected$international_player_match_participation$minutes_played == 0 & corrected$international_player_match_participation$quarters_played == 0)[1]
    corrected$international_player_match_participation$minutes_played[[positive]] <- 0
    corrected$international_player_match_participation$quarters_played[[positive]] <- 1L
    corrected$international_player_match_participation <- corrected$international_player_match_participation[-zero, , drop = FALSE]
    corrected$international_player_match_stats$match_value[[1]] <- 123
    publish_checked_international_refresh(conn, corrected)
    corrected_row <- corrected$international_player_match_stats[1, ]
    stored_player <- DBI::dbGetQuery(conn, "SELECT player_id, match_id, stat, match_value FROM international_player_match_stats")
    value <- stored_player$match_value[stored_player$player_id == corrected_row$player_id & stored_player$match_id == corrected_row$match_id & stored_player$stat == corrected_row$stat]
    assert_condition("unconfirmed participation may disappear and trusted values may be corrected", length(value) == 1L && value == 123 && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_player_match_participation")$n[[1]] == nrow(corrected$international_player_match_participation))
    publish_checked_international_refresh(conn, tables)
    DBI::dbExecute(conn, "UPDATE international_matches SET match_status = 'complete' WHERE match_id = 102000102")
    stat_free_before <- snapshot()
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, tables), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("a stat-free completed match cannot revert to scheduled", failed && identical(snapshot(), stat_free_before))
    missing_stat_free <- tables
    missing_stat_free$international_matches <- missing_stat_free$international_matches[1, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, missing_stat_free), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("a stat-free completed match cannot disappear", failed && identical(snapshot(), stat_free_before))
    DBI::dbExecute(conn, "UPDATE international_matches SET match_status = 'scheduled' WHERE match_id = 102000102")
    missing_match <- tables
    missing_match$international_matches <- missing_match$international_matches[-1, , drop = FALSE]
    missing_match$international_player_match_stats <- missing_match$international_player_match_stats[FALSE, , drop = FALSE]
    failed <- FALSE
    tryCatch(publish_checked_international_refresh(conn, missing_match), error = function(e) failed <<- grepl("coverage", conditionMessage(e)))
    assert_condition("previously stat-bearing matches cannot disappear", failed && DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM international_matches")$n[[1]] == 2)
    changed <- tables
    changed$international_matches$competition_name <- NA_character_
    changed$international_team_match_stats$match_value[[1]] <- 123
    publish_checked_international_refresh(conn, changed)
    names_after <- DBI::dbGetQuery(conn, "SELECT competition_name FROM international_matches ORDER BY match_id")$competition_name
    assert_condition("missing source names retain known names without blocking corrected values", identical(names_after, tables$international_matches$competition_name))
    stored_team <- DBI::dbGetQuery(conn, "SELECT squad_id, match_id, stat, match_value FROM international_team_match_stats")
    changed_row <- changed$international_team_match_stats[1, ]
    stored_value <- stored_team$match_value[stored_team$squad_id == changed_row$squad_id & stored_team$match_id == changed_row$match_id & stored_team$stat == changed_row$stat]
    assert_condition("coverage check allows stat value corrections", length(stored_value) == 1L && stored_value == 123)
    changed$international_matches$competition_name[[1]] <- "Updated name"
    publish_checked_international_refresh(conn, changed)
    names_after <- DBI::dbGetQuery(conn, "SELECT competition_name FROM international_matches ORDER BY match_id")$competition_name
    assert_condition("new known competition names take precedence", identical(names_after[[1]], "Updated name"))
    publish_checked_international_refresh(conn, tables)
  }
  if (requireNamespace("DBI", quietly = TRUE) && requireNamespace("RSQLite", quietly = TRUE)) {
    suppressPackageStartupMessages(library(DBI))
    conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
    on.exit(DBI::dbDisconnect(conn), add = TRUE)
    publication_test(conn)
  } else {
    message("SKIP - SQLite publication test requires DBI and RSQLite.")
  }
  if (nzchar(Sys.getenv("ASK_STATS_TEST_PGDATABASE")) && requireNamespace("RPostgres", quietly = TRUE)) {
    suppressPackageStartupMessages(library(DBI))
    pg <- DBI::dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("ASK_STATS_TEST_PGDATABASE"))
    on.exit(DBI::dbDisconnect(pg), add = TRUE)
    schema <- DBI::dbQuoteIdentifier(pg, basename(tempfile("international_refresh_")))
    DBI::dbExecute(pg, paste("CREATE SCHEMA", schema))
    on.exit(DBI::dbExecute(pg, paste("DROP SCHEMA", schema, "CASCADE")), add = TRUE, after = FALSE)
    DBI::dbExecute(pg, paste("CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA", schema))
    DBI::dbExecute(pg, paste("SET search_path TO", schema, ", public"))
    publication_test(pg)
  } else {
    message("SKIP - PostgreSQL publication test requires ASK_STATS_TEST_PGDATABASE and RPostgres.")
  }
  wrong_match <- payload
  wrong_match$matchInfo$matchId <- 42L
  saveRDS(wrong_match, match_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- TRUE)
  assert_condition("collector rejects team totals from a different match", failed)
  saveRDS(no_team_payload, match_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- TRUE)
  assert_condition("collector aborts before publication on missing team totals", failed)
  assert_condition("invalid cached payload is evicted", !file.exists(match_cache))

  no_player_stats <- payload
  no_player_stats$playerStats <- NULL
  saveRDS(no_player_stats, match_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("Missing international player match stats", conditionMessage(e)))
  assert_condition("missing player extraction aborts and cannot publish a marker", failed && !file.exists(match_cache))

  no_identity <- payload
  no_identity$playerInfo <- NULL
  saveRDS(no_identity, match_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("identit", conditionMessage(e)))
  assert_condition("stat-bearing players require identities", failed)
  assert_condition("identity-incomplete payload is not retained", !file.exists(match_cache))

  bad_name <- payload
  bad_name$playerInfo$player[[1]]$firstname <- NULL
  saveRDS(bad_name, match_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("identit", conditionMessage(e)))
  assert_condition("missing required player names do not count as identities", failed)

  second_fixture <- source_fixture
  second_fixture$matchStatus[[2]] <- "complete"
  saveRDS(second_fixture, international_cache_file(cache, "fixture", 2017L, 10200L))
  saveRDS(no_identity, match_cache)
  second_payload <- payload
  second_payload$matchInfo$matchId <- 102000102L
  second_cache <- international_cache_file(cache, "match", 2017L, 10200L, 102000102L)
  saveRDS(second_payload, second_cache)
  combined <- collect_international_refresh()
  assert_condition("identities from another match satisfy coverage", nrow(combined$international_players) == nrow(tables$international_players))
  assert_condition("locally incomplete identity payload is evicted even when globally covered", !file.exists(match_cache))
  saveRDS(source_fixture, international_cache_file(cache, "fixture", 2017L, 10200L))

  get_all_international_competitions <<- function() data.frame(
    comp_id = 10200L, competition_id = 10200L, competition_name = NA_character_,
    season = 2017L, application_source = "nwc2019"
  )
  saveRDS(payload, match_cache)
  unnamed <- collect_international_refresh()
  assert_condition("unnamed World Cup source is named from the reviewed mapping",
                   all(unnamed$international_matches$competition_name == "Netball World Cup 2019"))
  get_all_international_competitions <<- function() data.frame(
    comp_id = 10200L, competition_id = 10200L, competition_name = NA_character_,
    season = 2017L, application_source = "netball_aus"
  )
  unmapped <- collect_international_refresh()
  assert_condition("unnamed competition from an unmapped source is stored as missing", all(is.na(unmapped$international_matches$competition_name)))

  unlink(match_cache)
  wrap_netball_api_call <<- function(fn, ..., operation) {
    if (grepl("downloadFixture", operation)) source_fixture else no_team_payload
  }
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- TRUE)
  assert_condition("invalid downloaded match is never cached", failed && !file.exists(match_cache))
  wrap_netball_api_call <<- function(fn, ..., operation) {
    if (grepl("downloadFixture", operation)) source_fixture else payload
  }
  collect_international_refresh()
  assert_condition("validated downloaded match is cached", file.exists(match_cache))
  fixture_cache <- international_cache_file(cache, "fixture", 2017L, 10200L)
  unlink(fixture_cache)
  wrap_netball_api_call <<- function(fn, ..., operation) transform(source_fixture, homeSquadScore = "bad")
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- TRUE)
  assert_condition("invalid downloaded fixture is never cached", failed && !file.exists(fixture_cache))
  saveRDS(transform(source_fixture, homeSquadScore = "bad"), fixture_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- TRUE)
  assert_condition("invalid cached fixture is evicted", failed && !file.exists(fixture_cache))
  duplicate_fixture <- rbind(source_fixture, source_fixture[1, ])
  wrap_netball_api_call <<- function(fn, ..., operation) duplicate_fixture
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("duplicate", conditionMessage(e)))
  assert_condition("duplicate fixture is rejected before caching", failed && !file.exists(fixture_cache))
  get_all_international_competitions <<- function() data.frame(
    comp_id = c(10200L, 10199L), competition_id = c(10200L, 10199L),
    competition_name = c("One", "Two"), season = 2017L, application_source = "netball_aus"
  )
  saveRDS(source_fixture[1, , drop = FALSE], fixture_cache)
  other_fixture_cache <- international_cache_file(cache, "fixture", 2017L, 10199L)
  saveRDS(source_fixture[1, , drop = FALSE], other_fixture_cache)
  failed <- FALSE
  tryCatch(collect_international_refresh(), error = function(e) failed <<- grepl("another competition", conditionMessage(e)))
  assert_condition("duplicate matches across competitions evict the second fixture", failed && !file.exists(other_fixture_cache))
  if (exists("conn", inherits = FALSE)) {
    stored <- DBI::dbGetQuery(conn, "SELECT match_value FROM international_team_match_stats WHERE squad_id = 811 AND stat = 'centrePassToGoalPerc'")
    assert_condition("failed collection leaves published rows untouched", nrow(stored) == 1L && stored$match_value[[1]] == 75)
  }
})

message("International database fixture tests passed.")
