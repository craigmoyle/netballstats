# Interpreter tests mock SQL; reserve attempts while keeping their query fixtures simple.
ask_stats_fake_catalog <- function(context, catalog) {
  ask_stats_reserve_sql(context)
  context$version <- paste(rep("a", 64), collapse = "")
  catalog
}
ask_stats_evidence_rows <- function(conn, query, params, context) {
  ask_stats_reserve_sql(context)
  query_rows(conn, query, params)
}
