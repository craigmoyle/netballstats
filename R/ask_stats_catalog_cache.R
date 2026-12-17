# Cache and continuations are invalidated together when the DB connection changes.
.ask_stats_cache <- new.env(parent = emptyenv())
.ask_stats_cache$conn <- NULL
.ask_stats_cache$entries <- list()

ask_stats_bind_connection <- function(conn) {
  if (!identical(.ask_stats_cache$conn, conn)) {
    .ask_stats_cache$conn <- conn
    .ask_stats_cache$entries <- list()
    ask_stats_clear_continuations()
  }
}

ask_stats_valid_version <- function(version) {
  is.character(version) && length(version) == 1L && !is.na(version) && grepl("^[0-9a-f]{64}$", version)
}

ask_stats_catalog_rows <- function(conn, domain, query, context = NULL) {
  ask_stats_bind_connection(conn)
  cached <- .ask_stats_cache$entries[[domain]]
  ask_stats_reserve_sql(context)
  scope_ready <- if (identical(domain, "international")) "EXISTS (SELECT 1 FROM public_senior_womens_national_sides)" else "TRUE"
  query <- sql_interpolate_safe(conn, paste(
    "WITH gate AS MATERIALIZED (SELECT (SELECT token FROM ask_stats_versions WHERE domain = ?ask_cache_domain) AS token,", scope_ready, "AS scope_ready),",
    "catalog AS MATERIALIZED (SELECT source.* FROM (", query,
    ") source WHERE (SELECT token FROM gate) ~ '^[0-9a-f]{64}$' AND (SELECT scope_ready FROM gate)",
    "AND (SELECT token FROM gate) IS DISTINCT FROM ?ask_cache_version)",
    "SELECT gate.token AS ask_version, gate.scope_ready AS ask_scope_ready, catalog.* FROM gate LEFT JOIN catalog ON TRUE"
  ), list(ask_cache_domain = domain, ask_cache_version = if (is.null(cached)) NA_character_ else cached$version))
  rows <- query_rows(conn, query)
  if (!nrow(rows) || !ask_stats_valid_version(rows$ask_version[[1]])) stop("Invalid archive generation.", call. = FALSE)
  if (!isTRUE(rows$ask_scope_ready[[1]])) stop("International archive scope is unavailable.", call. = FALSE)
  rows$ask_scope_ready <- NULL
  version <- rows$ask_version[[1]]
  if (!is.null(context)) context$version <- version
  if (!is.null(cached) && identical(version, cached$version)) return(list(catalog = cached$catalog))
  rows$ask_version <- NULL
  rows <- rows[!is.na(rows$kind), , drop = FALSE]
  list(rows = rows, version = version)
}

ask_stats_cache_catalog <- function(domain, version, catalog) {
  .ask_stats_cache$entries[[domain]] <- list(version = version, catalog = catalog)
  catalog
}

# The sentinel preserves the generation even if the evidence query returns no rows.
ask_stats_evidence_rows <- function(conn, query, params, context = NULL) {
  if (is.null(context) || !ask_stats_valid_version(context$version)) stop("Invalid archive generation.", call. = FALSE)
  ask_stats_reserve_sql(context)
  params$ask_guard_domain <- context$domain
  params$ask_guard_version <- context$version
  rows <- query_rows(conn, paste(
    "SELECT gate.token AS ask_guard_token, evidence.* FROM",
    "(SELECT (SELECT token FROM ask_stats_versions WHERE domain = ?ask_guard_domain) AS token) gate",
    "LEFT JOIN LATERAL (SELECT TRUE AS ask_has_evidence, source.* FROM (", query,
    ") source WHERE gate.token = ?ask_guard_version) evidence ON TRUE"
  ), params)
  if (!nrow(rows) || !ask_stats_valid_version(rows$ask_guard_token[[1]]) ||
      !identical(rows$ask_guard_token[[1]], context$version)) {
    stop(structure(list(message = "Archive generation changed."), class = c("ask_stats_stale", "error", "condition")))
  }
  rows <- rows[!is.na(rows$ask_has_evidence), , drop = FALSE]
  rows$ask_has_evidence <- NULL
  rows$ask_guard_token <- NULL
  rows
}
