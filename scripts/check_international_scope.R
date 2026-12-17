#!/usr/bin/env Rscript
# Run from the staged source directory, including when invoked in an older image.
source("scripts/migrate_international_scope.R")

check_international_scope <- function(conn, mapping_path, policy_path, schema = "public") {
  mapping <- read_international_scope_mapping(mapping_path)
  fingerprint <- scope_fingerprint(mapping_path, policy_path)
  DBI::dbWithTransaction(conn, {
    if (inherits(conn, "PqConnection")) {
      DBI::dbExecute(conn, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
      DBI::dbExecute(conn, paste("SET LOCAL search_path TO", DBI::dbQuoteIdentifier(conn, schema)))
    }
    state <- DBI::dbGetQuery(conn, "SELECT id, fingerprint FROM international_scope_policy_state")
    actual <- DBI::dbGetQuery(conn, paste(
      "SELECT application_source, squad_id, squad_name, nation, canonical_id, display_name",
      "FROM public_senior_womens_national_sides"
    ))
    key <- function(x) paste(x$application_source, x$squad_id, x$squad_name, sep = "\037")
    expected_keys <- key(mapping)
    actual_keys <- key(actual)
    index <- match(actual_keys, expected_keys)
    if (nrow(state) != 1L || is.na(state$id[[1L]]) || state$id[[1L]] != 1L ||
        is.na(state$fingerprint[[1L]]) || !identical(state$fingerprint[[1L]], fingerprint) ||
        nrow(actual) != nrow(mapping) || anyNA(actual) || anyDuplicated(actual_keys) ||
        anyNA(index) || any(actual$nation != mapping$nation[index]) ||
        any(actual$canonical_id != mapping$canonical_id[index]) ||
        any(actual$display_name != mapping$display_name[index])) {
      stop("International scope policy does not match the database.", call. = FALSE)
    }
  })
  invisible(TRUE)
}

runtime_fingerprint <- function(root) {
  inspect <- function(relative) {
    path <- file.path(root, relative)
    link <- Sys.readlink(path)
    if (is.na(link) || nzchar(link) || !file.exists(path)) stop("Invalid runtime path")
    path
  }
  files <- character()
  walk <- function(relative) {
    path <- inspect(relative)
    if (!dir.exists(path) || file.access(path, 5L) != 0L) stop("Missing or unreadable runtime directory")
    entries <- list.files(path, all.files = TRUE, no.. = TRUE)
    for (entry in entries) {
      child <- paste(relative, entry, sep = "/")
      if (!grepl("^[A-Za-z0-9._/-]+$", child)) stop("Invalid runtime name")
      target <- inspect(child)
      if (dir.exists(target)) {
        walk(child)
      } else if (!file_test("-f", target)) {
        stop("Invalid runtime file")
      } else if (endsWith(child, ".R")) {
        files <<- c(files, child)
      }
    }
  }
  walk("R")
  walk("api")
  if (!all(c("R/international_scope.R", "api/plumber.R") %in% files)) stop("Missing runtime files")
  if (!dir.exists(inspect("config"))) stop("Missing config directory")
  files <- sort(c(files, "Dockerfile", "config/international-senior-national-sides.csv"), method = "radix")
  parts <- lapply(files, function(name) {
    path <- inspect(name)
    info <- file.info(path)
    if (!file_test("-f", path) || is.na(info$size) || info$size > .Machine$integer.max) stop("Invalid runtime file")
    bytes <- readBin(path, "raw", n = info$size)
    if (length(bytes) != info$size) stop("Could not read runtime file")
    c(charToRaw(name), as.raw(0), openssl::sha256(bytes))
  })
  openssl::sha256(do.call(c, parts))
}

scope_fingerprints_match <- function(source_root, image_root) {
  identical(runtime_fingerprint(source_root), runtime_fingerprint(image_root))
}

scope_policy_fingerprint <- function(root) {
  paths <- file.path(root, c("R/international_scope.R", "config/international-senior-national-sides.csv"))
  if (any(nzchar(Sys.readlink(paths))) || any(!file_test("-f", paths))) stop("Invalid scope policy files")
  scope_fingerprint(paths[[2L]], paths[[1L]])
}

scope_policies_match <- function(source_root, image_root) {
  identical(scope_policy_fingerprint(source_root), scope_policy_fingerprint(image_root))
}

if (sys.nframe() == 0L) {
  status <- tryCatch({
    args <- commandArgs(trailingOnly = TRUE)
    mapping <- "config/international-senior-national-sides.csv"
    policy <- "R/international_scope.R"
    if (identical(args, "--compare-image")) {
      if (!scope_fingerprints_match(".", "/app")) stop("Mismatch")
    } else if (identical(args, "--compare-policy")) {
      if (!scope_policies_match(".", "/app")) stop("Mismatch")
    } else if (identical(args, "--database")) {
      source("R/database.R")
      conn <- open_database_connection()
      tryCatch(check_international_scope(conn, mapping, policy), finally = DBI::dbDisconnect(conn))
    } else {
      stop("Invalid mode")
    }
    0L
  }, error = function(e) 1L)
  if (status != 0L) message("International scope verification failed.")
  quit(status = status)
}
