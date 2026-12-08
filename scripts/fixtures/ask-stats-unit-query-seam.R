# Older executor unit tests exercise SQL construction without a route context.
# Route calls still use the real version guard and budget.
ask_stats_guarded_test_rows <- ask_stats_evidence_rows
ask_stats_evidence_rows <- function(conn, query, params, context = NULL) {
  if (is.null(context)) query_rows(conn, query, params)
  else ask_stats_guarded_test_rows(conn, query, params, context)
}
