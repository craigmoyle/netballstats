.international_refresh_file <- tail(Filter(Negate(is.null), lapply(sys.frames(), function(frame) frame$ofile)), 1L)[[1L]]
source(file.path(dirname(.international_refresh_file), "ask_stats_versions.R"), local = TRUE)
rm(.international_refresh_file)

international_refresh_table_names <- function() {
  c(
    "international_player_match_stats",
    "international_player_match_participation",
    "international_team_match_stats",
    "international_players",
    "international_teams",
    "international_matches"
  )
}

connect_international_database <- function() {
  open_database_connection()
}

international_cache_file <- function(cache_dir, kind, ...) {
  if (!nzchar(cache_dir)) return("")
  file.path(cache_dir, paste0(kind, "-", paste(unlist(list(...)), collapse = "-"), ".rds"))
}

prepare_international_cache <- function(cache_dir, force = FALSE, current_season = as.integer(format(Sys.Date(), "%Y"))) {
  if (!nzchar(cache_dir)) return(invisible(FALSE))
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  completed <- file.path(cache_dir, "last-refresh.complete")
  if (force) {
    unlink(list.files(cache_dir, full.names = TRUE), recursive = TRUE)
  } else if (file.exists(completed)) {
    current_files <- list.files(cache_dir, pattern = sprintf("-%s-", current_season), full.names = TRUE)
    unlink(current_files)
  }
  unlink(completed)
  invisible(TRUE)
}

complete_international_cache <- function(cache_dir) {
  if (!nzchar(cache_dir)) return(invisible(FALSE))
  writeLines(format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), file.path(cache_dir, "last-refresh.complete"))
  invisible(TRUE)
}

validate_international_refresh_tables <- function(tables) {
  expected <- international_refresh_table_names()
  missing <- setdiff(expected, names(tables))
  extra <- setdiff(names(tables), expected)
  if (length(missing) || length(extra)) {
    stop(
      "International refresh tables do not match the publication contract. Missing: ",
      paste(missing, collapse = ", "), "; unexpected: ", paste(extra, collapse = ", "), ".",
      call. = FALSE
    )
  }

  for (table_name in expected) {
    if (!is.data.frame(tables[[table_name]])) {
      stop("International refresh table ", table_name, " is not a data frame.", call. = FALSE)
    }
  }

  invisible(tables)
}

publish_international_refresh <- function(conn, tables, create_schema, write_tables) {
  validate_international_refresh_tables(tables)
  if (!is.function(create_schema) || !is.function(write_tables)) {
    stop("International publication requires schema and table writer functions.", call. = FALSE)
  }

  DBI::dbWithTransaction(conn, {
    create_schema(conn)

    for (table_name in international_refresh_table_names()) {
      DBI::dbExecute(
        conn,
        paste0("DELETE FROM ", DBI::dbQuoteIdentifier(conn, table_name))
      )
    }

    write_tables(conn, tables)
    advance_ask_stats_version(conn, "international")
  })

  invisible(tables)
}
