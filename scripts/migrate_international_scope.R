#!/usr/bin/env Rscript
# Run from the repository root; the CLI always uses the tracked policy and mapping.
source("R/ask_stats_versions.R")

read_international_scope_mapping <- function(path) {
  mapping <- utils::read.csv(path, colClasses = "character", na.strings = character(), check.names = FALSE)
  columns <- c("application_source", "squad_id", "squad_name", "nation", "canonical_id", "display_name")
  if (!identical(names(mapping), columns) || !nrow(mapping)) stop("Invalid or empty scope mapping.", call. = FALSE)
  for (column in columns) {
    values <- mapping[[column]]
    if (anyNA(values) || any(!nzchar(values)) || any(trimws(values) != values) || any(grepl("[[:cntrl:]]", values))) {
      stop("Invalid scope mapping field: ", column, call. = FALSE)
    }
  }
  for (column in c("squad_id", "canonical_id")) {
    ids <- mapping[[column]]
    if (any(!grepl("^[1-9][0-9]*$", ids)) || any(nchar(ids) > 10L) || any(as.double(ids) > 2147483647)) {
      stop("Invalid scope mapping ID: ", column, call. = FALSE)
    }
    mapping[[column]] <- as.integer(ids)
  }
  keys <- paste(mapping$application_source, mapping$squad_id, mapping$squad_name, sep = "\037")
  if (anyDuplicated(keys)) stop("Duplicate scope mapping identity.", call. = FALSE)
  identities <- unique(mapping[c("nation", "canonical_id", "display_name")])
  raw_ids <- unique(mapping[c("squad_id", "nation")])
  if (anyDuplicated(identities$nation) || anyDuplicated(identities$canonical_id) ||
      anyDuplicated(raw_ids$squad_id) ||
      any(!paste(identities$canonical_id, identities$nation, sep = "\037") %in%
          paste(raw_ids$squad_id, raw_ids$nation, sep = "\037"))) {
    stop("Inconsistent or ambiguous canonical scope mapping.", call. = FALSE)
  }
  mapping
}

scope_fingerprint <- function(mapping_path, policy_path) {
  bytes <- function(path) readBin(path, "raw", n = file.info(path)$size)
  paste(sprintf("%02x", as.integer(openssl::sha256(c(bytes(policy_path), as.raw(0), bytes(mapping_path))))), collapse = "")
}

# Transaction owns mapping, policy fingerprint and Ask generation as one publication.
migrate_international_scope <- function(conn, mapping_path, policy_path, api_role = NULL, schema = "public") {
  mapping <- read_international_scope_mapping(mapping_path)
  fingerprint <- scope_fingerprint(mapping_path, policy_path)
  postgres <- inherits(conn, "PqConnection")
  if (postgres && (length(api_role) != 1L || is.na(api_role) || !nzchar(api_role))) {
    stop("An API role is required for PostgreSQL.", call. = FALSE)
  }
  DBI::dbWithTransaction(conn, {
    if (postgres) {
      DBI::dbExecute(conn, paste("SET LOCAL search_path TO", DBI::dbQuoteIdentifier(conn, schema)))
      DBI::dbExecute(conn, "SET LOCAL lock_timeout = '5s'")
      DBI::dbGetQuery(conn, "SELECT pg_advisory_xact_lock(1853056098, 1937143394)")
    }
    DBI::dbExecute(conn, paste(
      "CREATE TABLE IF NOT EXISTS public_senior_womens_national_sides (",
      "application_source TEXT NOT NULL CHECK (TRIM(application_source) <> ''),",
      "squad_id INTEGER NOT NULL CHECK (squad_id > 0),",
      "squad_name TEXT NOT NULL CHECK (TRIM(squad_name) <> ''),",
      "nation TEXT NOT NULL CHECK (TRIM(nation) <> ''),",
      "canonical_id INTEGER NOT NULL CHECK (canonical_id > 0),",
      "display_name TEXT NOT NULL CHECK (TRIM(display_name) <> ''),",
      "PRIMARY KEY (application_source, squad_id, squad_name))"
    ))
    if (!all(c("canonical_id", "display_name") %in% DBI::dbListFields(conn, "public_senior_womens_national_sides"))) {
      stop("Legacy four-column international scope mapping is unsupported; clean bootstrap required, no rows changed.", call. = FALSE)
    }
    columns <- if (postgres) DBI::dbGetQuery(conn, paste(
      "SELECT attname AS name, format_type(atttypid, atttypmod) AS type, attnotnull AS required",
      "FROM pg_attribute WHERE attrelid = 'public_senior_womens_national_sides'::regclass AND attnum > 0 AND NOT attisdropped"
    )) else {
      info <- DBI::dbGetQuery(conn, "PRAGMA table_info(public_senior_womens_national_sides)")
      data.frame(name = info$name, type = info$type, required = info$notnull == 1L)
    }
    canonical_columns <- columns[match(c("canonical_id", "display_name"), columns$name), ]
    if (anyNA(canonical_columns) || !all(canonical_columns$required) ||
        !identical(tolower(canonical_columns$type), c("integer", "text"))) {
      stop("Incompatible international scope canonical columns; clean bootstrap required, no rows changed.", call. = FALSE)
    }
    DBI::dbExecute(conn, paste(
      "CREATE TABLE IF NOT EXISTS international_scope_policy_state (",
      "id INTEGER PRIMARY KEY CHECK (id = 1), fingerprint TEXT NOT NULL)"
    ))
    if (postgres) {
      DBI::dbExecute(conn, "LOCK TABLE public_senior_womens_national_sides, international_scope_policy_state IN ACCESS EXCLUSIVE MODE")
      role <- as.character(DBI::dbQuoteIdentifier(conn, api_role))
      for (table in c("public_senior_womens_national_sides", "international_scope_policy_state")) {
        DBI::dbExecute(conn, paste("REVOKE ALL ON TABLE", table, "FROM PUBLIC,", role))
      }
      DBI::dbExecute(conn, paste("GRANT SELECT ON TABLE public_senior_womens_national_sides TO", role))
      rights <- DBI::dbGetQuery(conn, paste(
        "SELECT has_table_privilege($1, 'public_senior_womens_national_sides', 'SELECT') AS can_read,",
        "EXISTS (SELECT 1 FROM pg_roles scope_role WHERE pg_has_role($1, scope_role.oid, 'SET') AND",
        "(has_table_privilege(scope_role.oid, 'public_senior_womens_national_sides', 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')",
        "OR has_any_column_privilege(scope_role.oid, 'public_senior_womens_national_sides', 'INSERT,UPDATE,REFERENCES'))) AS can_write,",
        "EXISTS (SELECT 1 FROM pg_roles scope_role WHERE pg_has_role($1, scope_role.oid, 'SET') AND",
        "(has_table_privilege(scope_role.oid, 'international_scope_policy_state', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')",
        "OR has_any_column_privilege(scope_role.oid, 'international_scope_policy_state', 'SELECT,INSERT,UPDATE,REFERENCES'))) AS state_access"
      ), params = list(api_role))
      if (!isTRUE(rights$can_read[[1]]) || isTRUE(rights$can_write[[1]]) || isTRUE(rights$state_access[[1]])) {
        stop("API role has inherited or ownership privileges inconsistent with scope policy.", call. = FALSE)
      }
    }
    existing <- DBI::dbGetQuery(conn, "SELECT application_source, squad_id, squad_name, nation, canonical_id, display_name FROM public_senior_womens_national_sides")
    key <- function(x) {
      if (!nrow(x)) return(character())
      paste(x$application_source, x$squad_id, x$squad_name, sep = "\037")
    }
    old_keys <- key(existing)
    new_keys <- key(mapping)
    index <- match(old_keys, new_keys)
    if (anyNA(existing) || anyDuplicated(old_keys) || anyNA(index) ||
        any(existing$nation != mapping$nation[index]) ||
        any(existing$canonical_id != mapping$canonical_id[index]) ||
        any(existing$display_name != mapping$display_name[index])) {
      stop("Existing scope classifications differ from the curated mapping; no rows changed.", call. = FALSE)
    }
    added <- which(!new_keys %in% old_keys)
    for (i in added) {
      DBI::dbExecute(conn, paste(
        "INSERT INTO public_senior_womens_national_sides (application_source, squad_id, squad_name, nation, canonical_id, display_name)",
        "VALUES ($1, $2, $3, $4, $5, $6)"
      ), params = unname(as.list(mapping[i, ])))
    }
    state <- DBI::dbGetQuery(conn, "SELECT id, fingerprint FROM international_scope_policy_state")
    if (nrow(state) > 1L || (nrow(state) && (is.na(state$id[[1]]) || state$id[[1]] != 1L || is.na(state$fingerprint[[1]])))) {
      stop("Invalid scope policy state.", call. = FALSE)
    }
    if (length(added) || !nrow(state) || !identical(state$fingerprint[[1]], fingerprint)) {
      DBI::dbExecute(conn, paste(
        "INSERT INTO international_scope_policy_state (id, fingerprint) VALUES (1, $1)",
        "ON CONFLICT (id) DO UPDATE SET fingerprint = excluded.fingerprint"
      ), params = list(fingerprint))
      advance_ask_stats_version(conn, "international")
    }
    if (!DBI::dbExistsTable(conn, "ask_stats_versions") || !DBI::dbExistsTable(conn, "ask_stats_version_history") ||
        nrow(DBI::dbGetQuery(conn, "SELECT token FROM ask_stats_versions WHERE domain = 'international'")) != 1L) {
      stop("International Ask generation is missing.", call. = FALSE)
    }
    if (postgres) {
      for (table in c("ask_stats_versions", "ask_stats_version_history")) {
        DBI::dbExecute(conn, paste("REVOKE ALL ON TABLE", table, "FROM PUBLIC,", role))
      }
      DBI::dbExecute(conn, paste("GRANT SELECT ON TABLE ask_stats_versions TO", role))
      rights <- DBI::dbGetQuery(conn, paste(
        "SELECT has_table_privilege($1, 'ask_stats_versions', 'SELECT') AS can_read,",
        "EXISTS (SELECT 1 FROM pg_roles scope_role WHERE pg_has_role($1, scope_role.oid, 'SET') AND",
        "(has_table_privilege(scope_role.oid, 'ask_stats_versions', 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')",
        "OR has_any_column_privilege(scope_role.oid, 'ask_stats_versions', 'INSERT,UPDATE,REFERENCES'))) AS can_write,",
        "EXISTS (SELECT 1 FROM pg_roles scope_role WHERE pg_has_role($1, scope_role.oid, 'SET') AND",
        "(has_table_privilege(scope_role.oid, 'ask_stats_version_history', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')",
        "OR has_any_column_privilege(scope_role.oid, 'ask_stats_version_history', 'SELECT,INSERT,UPDATE,REFERENCES'))) AS history_access"
      ), params = list(api_role))
      if (!isTRUE(rights$can_read[[1]]) || isTRUE(rights$can_write[[1]]) || isTRUE(rights$history_access[[1]])) {
        stop("API role has inherited or ownership privileges inconsistent with Ask generations.", call. = FALSE)
      }
    }
  })
  invisible(TRUE)
}

if (sys.nframe() == 0L) {
  if (!identical(commandArgs(trailingOnly = TRUE), "--apply")) {
    stop("Usage: Rscript scripts/migrate_international_scope.R --apply (PostgreSQL only)", call. = FALSE)
  }
  source("R/database.R")
  conn <- open_database_connection()
  tryCatch({
    migrate_international_scope(conn, "config/international-senior-national-sides.csv", "R/international_scope.R",
                                Sys.getenv("NETBALL_STATS_API_DB_USERNAME", "netballstats_api"))
    message("International scope migration complete.")
  }, finally = DBI::dbDisconnect(conn))
}
