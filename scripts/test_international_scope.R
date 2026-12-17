#!/usr/bin/env Rscript
source("R/international_scope.R")
source("scripts/migrate_international_scope.R")

curated <- read_international_scope_mapping("config/international-senior-national-sides.csv")
stopifnot(nrow(curated) == 74L, !any(curated$squad_id %in% 901:903),
          any(curated$squad_id == 811L & curated$nation == "Australia" & curated$canonical_id == 811L),
          any(curated$squad_id == 8716L & curated$nation == "Australia" & curated$canonical_id == 811L),
          all(curated$display_name == ifelse(curated$nation == "Australia", "Australian Diamonds", curated$nation)),
          !any(grepl("school|college|men|u21|first nations|invitational", curated$squad_name, ignore.case = TRUE)))
pinned <- c(Australia = 811L, England = 812L, `New Zealand` = 813L, Jamaica = 815L,
            Samoa = 829L, `South Africa` = 833L, Scotland = 7608L, Singapore = 7609L,
            Fiji = 7611L, Uganda = 7613L, Namibia = 9426L, Tonga = 9576L,
            `Papua New Guinea` = 9896L, Malawi = 832L, Wales = 7612L, Barbados = 7606L,
            `Trinidad & Tobago` = 7607L, `Sri Lanka` = 7610L, Zambia = 7614L,
            `Northern Ireland` = 8719L, Zimbabwe = 8720L)
stopifnot(setequal(unique(curated$nation), names(pinned)),
          all(curated$canonical_id == unname(pinned[curated$nation])))
legacy <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
DBI::dbExecute(legacy, "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT)")
DBI::dbExecute(legacy, "INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 901, 'Australia', 'Australia')")
legacy_error <- tryCatch(migrate_international_scope(legacy, "config/international-senior-national-sides.csv", "R/international_scope.R"), error = identity)
stopifnot(inherits(legacy_error, "error"), grepl("Legacy four-column", conditionMessage(legacy_error), fixed = TRUE),
          !international_scope_ready(legacy), nrow(DBI::dbReadTable(legacy, "public_senior_womens_national_sides")) == 1L,
          !DBI::dbExistsTable(legacy, "international_scope_policy_state"))
DBI::dbDisconnect(legacy)
incompatible <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
DBI::dbExecute(incompatible, "CREATE TABLE public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT, canonical_id INTEGER, display_name TEXT)")
incompatible_error <- tryCatch(migrate_international_scope(incompatible, "config/international-senior-national-sides.csv", "R/international_scope.R"), error = identity)
stopifnot(inherits(incompatible_error, "error"), grepl("Incompatible international scope canonical columns", conditionMessage(incompatible_error), fixed = TRUE),
          !DBI::dbExistsTable(incompatible, "international_scope_policy_state"))
DBI::dbDisconnect(incompatible)

conn <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
stopifnot(!international_scope_ready(conn))
exec <- function(sql, params = list()) {
  if (length(params)) DBI::dbExecute(conn, sql, params = params) else DBI::dbExecute(conn, sql)
}
rows <- function(sql) DBI::dbGetQuery(conn, sql)
for (sql in c(
  "CREATE TABLE international_matches (match_id INTEGER PRIMARY KEY, season INTEGER, match_status TEXT, application_source TEXT, home_squad_id INTEGER, home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT, player_stats_source TEXT)",
  "CREATE TABLE international_teams (squad_id INTEGER PRIMARY KEY, squad_name TEXT, squad_nickname TEXT, squad_code TEXT)",
  "CREATE TABLE international_players (player_id INTEGER PRIMARY KEY, player_name TEXT, squad_id INTEGER)",
  "CREATE TABLE international_player_match_participation (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, minutes_played NUMERIC, quarters_played INTEGER)",
  "CREATE TABLE international_player_match_stats (player_id INTEGER, match_id INTEGER, squad_id INTEGER, season INTEGER, stat TEXT, match_value NUMERIC)"
)) exec(sql)

mapping <- data.frame(application_source = c("nwc2015", "nwc2015", "nwc2019"), squad_id = c(811L, 812L, 8716L),
                      squad_name = c("Australia", "England", "Australia"), nation = c("Australia", "England", "Australia"),
                      canonical_id = c(811L, 812L, 811L), display_name = c("Australian Diamonds", "England", "Australian Diamonds"))
mapping_file <- tempfile(fileext = ".csv")
policy_file <- tempfile(fileext = ".R")
utils::write.csv(mapping, mapping_file, row.names = FALSE, quote = TRUE)
writeLines("first policy", policy_file)
migrate_international_scope(conn, mapping_file, policy_file)
stopifnot(international_scope_ready(conn))
token <- function() rows("SELECT token FROM ask_stats_versions WHERE domain = 'international'")$token[[1]]
first_token <- token()
migrate_international_scope(conn, mapping_file, policy_file)
stopifnot(identical(token(), first_token), nrow(rows("SELECT * FROM public_senior_womens_national_sides")) == 3L)

matches <- data.frame(match_id = 1:19, season = 2024L, match_status = "complete", application_source = "nwc2015",
                      home_squad_id = 811L, home_squad_name = "Australia", away_squad_id = 812L,
                      away_squad_name = "England", player_stats_source = "playerStats")
matches$away_squad_id[2:7] <- c(4, 5, 6, 7, 8, 9)
matches$away_squad_name[2:7] <- c("School", "Club", "NZ Men", "NZ U21s", "NZ A", "First Nations")
matches$away_squad_name[8] <- "Unknown"
matches$application_source[9] <- "other"
matches$home_squad_name[10] <- "Changed Australia"
matches$away_squad_id[11] <- 811L; matches$away_squad_name[11] <- "Australia"
matches$away_squad_name[12] <- "english"
matches$player_stats_source[13] <- NA_character_
matches$player_stats_source[14] <- "teamStats"
matches$match_status[15] <- "scheduled"
matches$application_source[16] <- NA_character_
matches$home_squad_name[17] <- NA_character_
matches$away_squad_name[18] <- NA_character_
matches$away_squad_id[19] <- 10L; matches$away_squad_name[19] <- "Mixed Invitational"
DBI::dbWriteTable(conn, "international_matches", matches, append = TRUE)
for (sql in c(
  "INSERT INTO international_teams VALUES (811, 'School', 'School', 'SCH'), (812, 'England', 'Vitality Roses', 'ENG'), (8716, 'Australia', NULL, NULL)",
  "INSERT INTO international_players VALUES (101, 'Active', 4), (102, 'Reserve', 4), (103, 'Wrong squad', 1), (104, 'Wrong season', 1), (105, 'Unverified', 1), (106, 'School player', 1), (107, 'Directory only', 1), (108, 'Other source', 1), (109, 'Scheduled', 1)",
  "INSERT INTO international_player_match_participation VALUES (101, 1, 811, 2024, 60, 4), (102, 1, 812, 2024, 0, 0), (103, 1, 4, 2024, 60, 4), (104, 1, 811, 2023, 60, 4), (105, 13, 811, 2024, 60, 4), (106, 2, 811, 2024, 60, 4), (108, 14, 811, 2024, 60, 4), (109, 15, 811, 2024, 60, 4)",
  "INSERT INTO international_player_match_stats VALUES (101, 1, 811, 2024, 'goals', 10), (102, 1, 812, 2024, 'goals', 0), (105, 13, 811, 2024, 'goals', 99)"
)) exec(sql)

get_ids <- function(relation, column) sort(rows(paste("SELECT", column, "FROM", relation))[[column]])
stopifnot(identical(get_ids(international_public_matches_sql(), "match_id"), c(1L, 13L, 14L, 15L)),
          identical(get_ids(international_public_teams_sql(), "squad_id"), c(811L, 812L)),
          identical(get_ids(international_public_nations_sql(), "nation"), c("Australia", "England")),
          identical(get_ids(international_public_players_sql(), "player_id"), c(101L, 102L)),
          nrow(rows("SELECT * FROM international_matches")) == 19L,
          is.na(rows("SELECT player_stats_source FROM international_matches WHERE match_id = 13")$player_stats_source[[1]]),
          nrow(rows("SELECT * FROM international_player_match_stats")) == 3L)
# The official 2025 series decider is a tie-break after the fourth Test, not a fifth match.
exec("INSERT INTO international_matches VALUES (129690101, 2025, 'complete', 'nwc2015', 811, 'Australia', 812, 'England', 'playerStats')")
stopifnot(nrow(rows(paste("SELECT * FROM", international_public_matches_sql(), "WHERE match_id = 129690101"))) == 0L,
          nrow(rows("SELECT * FROM international_matches WHERE match_id = 129690101")) == 1L)
exec("DELETE FROM international_matches WHERE match_id = 129690101")
active <- rows(paste("SELECT DISTINCT part.player_id FROM international_player_match_participation part JOIN",
                     international_public_matches_sql(), "ON m.match_id = part.match_id",
                     "WHERE m.player_stats_source = 'playerStats' AND m.match_status = 'complete'",
                     "AND part.season = m.season AND part.squad_id IN (m.home_squad_id, m.away_squad_id)",
                     "AND (part.minutes_played > 0 OR part.quarters_played > 0)"))
stopifnot(identical(active$player_id, 101L))
# An alias from a different source resolves to the same national identity, once.
exec("INSERT INTO public_senior_womens_national_sides VALUES ('nwc2019', 8717, 'England', 'England', 812, 'England'), ('nwc2019', 811, 'Australia', 'Australia', 811, 'Australian Diamonds')")
exec("INSERT INTO international_matches VALUES (20, 2024, 'complete', 'nwc2019', 8716, 'Australia', 8717, 'England', 'playerStats'), (22, 2024, 'complete', 'nwc2019', 8716, 'Australia', 811, 'Australia', 'playerStats')")
stopifnot(nrow(rows(paste("SELECT * FROM", international_public_matches_sql(), "WHERE match_id = 22"))) == 0L)
scoped <- rows(paste("SELECT match_id, scope_home_id, scope_home_nation, scope_away_id, scope_away_nation FROM", international_public_matches_sql(), "WHERE match_id IN (1, 20) ORDER BY match_id"))
stopifnot(nrow(scoped) == 2L, identical(scoped$scope_home_id, c(811L, 811L)),
          identical(scoped$scope_away_id, c(812L, 812L)), all(scoped$scope_home_nation == "Australia"),
          all(scoped$scope_away_nation == "England"),
          identical(get_ids(international_public_teams_sql(), "squad_id"), c(811L, 812L)),
          identical(get_ids(international_public_nations_sql(), "nation"), c("Australia", "England")))
teams <- rows(paste("SELECT * FROM", international_public_teams_sql("team_row"), "ORDER BY squad_id"))
stopifnot(identical(teams$squad_name, c("Australian Diamonds", "England")),
          identical(teams$squad_nickname, c("Diamonds", "Vitality Roses")),
          identical(teams$squad_code, c("AUS", "ENG")), !any(grepl("School", unlist(teams))))
exec("INSERT INTO public_senior_womens_national_sides VALUES ('nwc2015', 813, 'New Zealand', 'New Zealand', 813, 'New Zealand')")
exec("INSERT INTO international_matches VALUES (21, 2024, 'complete', 'nwc2015', 811, 'Australia', 813, 'New Zealand', 'playerStats')")
nz <- rows(paste("SELECT * FROM", international_public_teams_sql(), "WHERE squad_id = 813"))
stopifnot(nrow(nz) == 1L, nz$squad_name == "New Zealand", nz$squad_nickname == "Silver Ferns", nz$squad_code == "NZL")
exec("DELETE FROM international_matches WHERE match_id IN (20, 21, 22)")
exec("DELETE FROM public_senior_womens_national_sides WHERE squad_id IN (8717, 813) OR (application_source = 'nwc2019' AND squad_id = 811)")
stopifnot(nrow(rows(paste("SELECT * FROM", international_public_matches_sql("match_row")))) == 4L)
exec("DELETE FROM public_senior_womens_national_sides WHERE squad_id = 812")
stopifnot(nrow(rows(paste("SELECT * FROM", international_public_matches_sql()))) == 0L,
          nrow(rows(paste("SELECT * FROM", international_public_players_sql()))) == 0L)
exec("INSERT INTO public_senior_womens_national_sides VALUES ('nwc2015', 812, 'England', 'England', 812, 'England')")
stopifnot(inherits(try(international_public_players_sql("p; DROP TABLE international_players"), silent = TRUE), "try-error"))

# An unreviewed existing row, a changed classification, or a removed classification aborts without writes.
exec("INSERT INTO public_senior_womens_national_sides VALUES ('fixture', 904, 'School', 'England', 812, 'England')")
stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"), identical(token(), first_token))
exec("DELETE FROM public_senior_womens_national_sides WHERE squad_id = 904")
exec("UPDATE public_senior_womens_national_sides SET nation = 'Other' WHERE squad_id = 811")
stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"), identical(token(), first_token))
exec("UPDATE public_senior_womens_national_sides SET nation = 'Australia' WHERE squad_id = 811")
utils::write.csv(mapping[-1, ], mapping_file, row.names = FALSE)
stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"), identical(token(), first_token))
utils::write.csv(mapping, mapping_file, row.names = FALSE)
# IDs, labels, canonical membership and cross-source raw identity must all be audited.
invalid_mappings <- list(
  transform(mapping, canonical_id = c(8716L, 812L, 8716L)), # valid mapping but changes a pinned canonical ID
  transform(mapping, display_name = c("Other Australia", "England", "Other Australia")),
  transform(mapping, canonical_id = c(811L, 812L, 8716L)),
  transform(mapping, canonical_id = c(811L, 811L, 811L)),
  transform(mapping, canonical_id = c(999L, 812L, 999L)),
  transform(mapping, display_name = c(" Australia ", "England", " Australia ")),
  transform(mapping, squad_id = c(0L, 812L, 8716L)),
  transform(mapping, canonical_id = c("2147483648", "812", "2147483648")),
  transform(mapping, display_name = c("Australia\nOther", "England", "Australia\nOther")),
  rbind(mapping, data.frame(application_source = "another", squad_id = 811L, squad_name = "England", nation = "England", canonical_id = 812L, display_name = "England"))
)
for (bad in invalid_mappings) {
  utils::write.csv(bad, mapping_file, row.names = FALSE)
  stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"),
            identical(token(), first_token))
}
utils::write.csv(mapping, mapping_file, row.names = FALSE)
writeLines("changed policy", policy_file)
# Version failure rolls back the state change as well as inserted mappings.
extra <- data.frame(application_source = "nwc2015", squad_id = 7611L, squad_name = "Fiji", nation = "Fiji", canonical_id = 7611L, display_name = "Fiji")
utils::write.csv(rbind(mapping, extra), mapping_file, row.names = FALSE)
exec("CREATE TRIGGER fail_version BEFORE INSERT ON ask_stats_version_history BEGIN SELECT RAISE(ABORT, 'version failure'); END")
stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"),
          identical(token(), first_token), nrow(rows("SELECT * FROM public_senior_womens_national_sides")) == 3L)
exec("DROP TRIGGER fail_version")
utils::write.csv(mapping, mapping_file, row.names = FALSE)
migrate_international_scope(conn, mapping_file, policy_file)
stopifnot(!identical(token(), first_token))
second_token <- token()
mapping <- rbind(mapping, extra)
utils::write.csv(mapping, mapping_file, row.names = FALSE)
migrate_international_scope(conn, mapping_file, policy_file)
stopifnot(!identical(token(), second_token), nrow(rows("SELECT * FROM public_senior_womens_national_sides")) == 4L)
third_token <- token()
utils::write.csv(rbind(mapping, mapping[1, ]), mapping_file, row.names = FALSE)
stopifnot(inherits(try(migrate_international_scope(conn, mapping_file, policy_file), silent = TRUE), "try-error"),
          identical(token(), third_token))
exec("DELETE FROM public_senior_womens_national_sides")
stopifnot(!international_scope_ready(conn))
exec("DROP TABLE public_senior_womens_national_sides")
stopifnot(!international_scope_ready(conn),
          inherits(try(rows(paste("SELECT * FROM", international_public_matches_sql())), silent = TRUE), "try-error"),
          nrow(rows("SELECT * FROM international_matches")) == 19L)
DBI::dbDisconnect(conn)
unlink(c(mapping_file, policy_file))
message("international scope tests passed")
