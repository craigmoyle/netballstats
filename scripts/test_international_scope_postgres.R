#!/usr/bin/env Rscript
source("R/international_scope.R")
source("scripts/check_international_scope.R")

test_database <- Sys.getenv("ASK_STATS_TEST_PGDATABASE", "")
if (!nzchar(test_database)) stop("ASK_STATS_TEST_PGDATABASE is required.", call. = FALSE)
conn <- DBI::dbConnect(RPostgres::Postgres(), dbname = test_database)
name <- paste0("scope_priv_", Sys.getpid(), "_", as.integer(runif(1, 100000, 999999)))
schema <- name
legacy_schema <- paste0(name, "_legacy")
api_role <- paste0(name, "_api")
parent_role <- paste0(name, "_parent")
quote_id <- function(value) as.character(DBI::dbQuoteIdentifier(conn, value))
created <- character()
mapping_file <- tempfile(fileext = ".csv"); policy <- tempfile(fileext = ".R")
cleanup <- function() {
  try(DBI::dbExecute(conn, "RESET ROLE"), silent = TRUE)
  for (s in intersect(c(legacy_schema, schema), created)) try(DBI::dbExecute(conn, paste("DROP SCHEMA", quote_id(s), "CASCADE")), silent = TRUE)
  for (r in intersect(c(api_role, parent_role), created)) try(DBI::dbExecute(conn, paste("DROP ROLE", quote_id(r))), silent = TRUE)
  try(DBI::dbDisconnect(conn), silent = TRUE)
  unlink(c(mapping_file, policy))
}
tryCatch({
  DBI::dbExecute(conn, paste("CREATE ROLE", quote_id(api_role), "NOLOGIN NOINHERIT")); created <- c(created, api_role)
  DBI::dbExecute(conn, paste("CREATE ROLE", quote_id(parent_role), "NOLOGIN")); created <- c(created, parent_role)
  DBI::dbExecute(conn, paste("GRANT", quote_id(parent_role), "TO", quote_id(api_role)))
  DBI::dbExecute(conn, paste("CREATE SCHEMA", quote_id(schema))); created <- c(created, schema)
  DBI::dbExecute(conn, paste("GRANT USAGE ON SCHEMA", quote_id(schema), "TO", quote_id(api_role)))
  DBI::dbExecute(conn, paste("SET search_path TO", quote_id(schema)))
  mapping <- data.frame(application_source = c("nwc2015", "nwc2015", "nwc2019", "nwc2019"),
                        squad_id = c(811L, 812L, 8716L, 8717L), squad_name = c("Australia", "England", "Australia", "England"),
                        nation = c("Australia", "England", "Australia", "England"), canonical_id = c(811L, 812L, 811L, 812L),
                        display_name = c("Australian Diamonds", "England", "Australian Diamonds", "England"))
  utils::write.csv(mapping, mapping_file, row.names = FALSE); writeLines("fixture policy", policy)
  migrate <- function() migrate_international_scope(conn, mapping_file, policy, api_role, schema)
  check <- function() check_international_scope(conn, mapping_file, policy, schema)
  migrate(); stopifnot(isTRUE(check()))
  generation_count <- function() DBI::dbGetQuery(conn, "SELECT COUNT(*) AS n FROM ask_stats_version_history WHERE domain = 'international'")$n[[1L]]
  first <- generation_count(); migrate(); stopifnot(generation_count() == first)
  DBI::dbExecute(conn, "CREATE TABLE international_matches (match_id INTEGER PRIMARY KEY, season INTEGER, match_status TEXT, application_source TEXT, home_squad_id INTEGER, home_squad_name TEXT, away_squad_id INTEGER, away_squad_name TEXT, player_stats_source TEXT)")
  DBI::dbExecute(conn, paste("INSERT INTO international_matches VALUES",
    "(1, 2015, 'complete', 'nwc2015', 811, 'Australia', 812, 'England', 'playerStats'),",
    "(2, 2019, 'complete', 'nwc2019', 8716, 'Australia', 8717, 'England', 'playerStats'),",
    "(3, 2019, 'complete', 'nwc2019', 8716, 'Changed Australia', 8717, 'England', 'playerStats'),",
    "(4, 2019, 'complete', 'nwc2019', 8716, 'Australia', 8716, 'Australia', 'playerStats'),",
    "(5, 2019, 'complete', 'unknown', 8716, 'Australia', 8717, 'England', 'playerStats')"))
  scoped <- DBI::dbGetQuery(conn, paste("SELECT match_id, scope_home_id, scope_home_nation, scope_away_id FROM", international_public_matches_sql(), "ORDER BY match_id"))
  stopifnot(identical(scoped$match_id, c(1L, 2L)), identical(scoped$scope_home_id, c(811L, 811L)),
            all(scoped$scope_home_nation == "Australia"), identical(scoped$scope_away_id, c(812L, 812L)))
  teams <- DBI::dbGetQuery(conn, paste("SELECT * FROM", international_public_teams_sql(), "ORDER BY squad_id"))
  stopifnot(identical(teams$squad_id, c(811L, 812L)), identical(teams$squad_name, c("Australian Diamonds", "England")),
            identical(teams$squad_nickname, c("Diamonds", "Vitality Roses")), identical(teams$squad_code, c("AUS", "ENG")))
  DBI::dbExecute(conn, "UPDATE public_senior_womens_national_sides SET display_name = 'Changed' WHERE squad_id = 811")
  stopifnot(inherits(try(check(), silent = TRUE), "try-error"), inherits(try(migrate(), silent = TRUE), "try-error"), generation_count() == first)
  DBI::dbExecute(conn, "UPDATE public_senior_womens_national_sides SET display_name = 'Australian Diamonds' WHERE squad_id = 811")
  stopifnot(isTRUE(check()))
  for (grant in c("UPDATE (nation) ON public_senior_womens_national_sides", "SELECT (token) ON ask_stats_version_history",
                  "SELECT (fingerprint) ON international_scope_policy_state", "UPDATE (token) ON ask_stats_versions")) {
    DBI::dbExecute(conn, paste("GRANT", grant, "TO", quote_id(parent_role)))
    stopifnot(inherits(try(migrate(), silent = TRUE), "try-error"), generation_count() == first)
    DBI::dbExecute(conn, paste("REVOKE", grant, "FROM", quote_id(parent_role)))
  }
  migrate(); stopifnot(generation_count() == first)
  DBI::dbExecute(conn, paste("SET ROLE", quote_id(api_role)))
  stopifnot(nrow(DBI::dbGetQuery(conn, "SELECT * FROM public_senior_womens_national_sides")) == 4L,
            inherits(try(DBI::dbExecute(conn, "UPDATE public_senior_womens_national_sides SET nation = 'Other'"), silent = TRUE), "try-error"),
            inherits(try(DBI::dbGetQuery(conn, "SELECT * FROM international_scope_policy_state"), silent = TRUE), "try-error"))
  DBI::dbExecute(conn, "RESET ROLE")
  writeLines("changed policy", policy); migrate(); stopifnot(generation_count() == first + 1L, isTRUE(check()))
  mapping <- rbind(mapping, data.frame(application_source = "nwc2015", squad_id = 813L, squad_name = "New Zealand",
                                       nation = "New Zealand", canonical_id = 813L, display_name = "New Zealand"))
  utils::write.csv(mapping, mapping_file, row.names = FALSE)
  stopifnot(inherits(try(check(), silent = TRUE), "try-error"))
  migrate(); stopifnot(generation_count() == first + 2L, isTRUE(check()))
  migrate(); stopifnot(generation_count() == first + 2L)
  mapping$canonical_id[mapping$nation == "Australia"] <- 8716L
  utils::write.csv(mapping, mapping_file, row.names = FALSE)
  stopifnot(inherits(try(migrate(), silent = TRUE), "try-error"), generation_count() == first + 2L)
  DBI::dbExecute(conn, paste("CREATE SCHEMA", quote_id(legacy_schema))); created <- c(created, legacy_schema)
  DBI::dbExecute(conn, paste0("CREATE TABLE ", quote_id(legacy_schema), ".public_senior_womens_national_sides (application_source TEXT, squad_id INTEGER, squad_name TEXT, nation TEXT)"))
  old_error <- tryCatch(migrate_international_scope(conn, mapping_file, policy, api_role, legacy_schema), error = identity)
  stopifnot(inherits(old_error, "error"), grepl("Legacy four-column", conditionMessage(old_error), fixed = TRUE))
  message("International scope PostgreSQL checks passed.")
}, finally = cleanup())
