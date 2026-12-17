#!/usr/bin/env Rscript

repo_root <- normalizePath(".", winslash = "/", mustWork = TRUE)
Sys.setenv(
  NETBALL_STATS_REPO_ROOT = repo_root,
  NETBALL_STATS_TELEMETRY_DB_HOST = "db",
  NETBALL_STATS_TELEMETRY_DB_PORT = "5432",
  NETBALL_STATS_TELEMETRY_DB_NAME = "netballstats",
  NETBALL_STATS_TELEMETRY_DB_USER = "telemetry_writer",
  NETBALL_STATS_TELEMETRY_DB_PASSWORD = "test-only-password",
  NETBALL_STATS_TESTING_HOSTS = "stats-staging.example.test"
)
source(file.path(repo_root, "api", "plumber.R"), local = TRUE)

assert_true <- function(condition, message) {
  if (!isTRUE(condition)) stop(message, call. = FALSE)
}

assert_true(identical(telemetry_sink_mode(), "postgres"), "Expected configured PostgreSQL telemetry sink mode.")
assert_true(browser_telemetry_enabled(), "Expected browser telemetry to be enabled with the PostgreSQL sink.")

request <- list(
  postBody = jsonlite::toJSON(list(
    kind = "event",
    payload = list(
      name = "compare_completed",
      uri = "https://example.test/compare/",
      context = list(session_id = "s-123", user_id = "u-123", traffic_class = "public"),
      properties = list(page_type = "compare", message = "private feedback", prompt = "private question", safe_metric = "42")
    )
  ), auto_unbox = TRUE),
  REMOTE_ADDR = "203.0.113.44",
  HTTP_USER_AGENT = "test-agent",
  HTTP_HOST = "stats-staging.example.test"
)
parsed <- parse_browser_telemetry_request(request)
record <- build_stored_telemetry_record(parsed$kind, parsed$payload, request)

assert_true(identical(record$kind, "event"), "Expected event kind to be stored.")
assert_true(identical(record$name, "compare_completed"), "Expected event name to be stored.")
assert_true(identical(record$context$traffic_class, "testing"), "Expected the staging hostname to be tagged as testing server-side.")
assert_true(identical(telemetry_default_traffic_class(request), "testing"), "Expected staging feedback to be tagged as testing.")
production_request <- request
production_request$HTTP_HOST <- "statsball.net"
production_payload <- parse_browser_telemetry_request(production_request)$payload
assert_true(identical(production_payload$context$traffic_class, "public"), "Expected public traffic to preserve the browser's public class.")
assert_true(identical(telemetry_default_traffic_class(production_request), ""), "Expected production feedback to use the normal public default.")
assert_true(identical(record$properties$safe_metric, "42"), "Expected safe properties to be retained.")
assert_true(is.null(record$properties$message) && is.null(record$properties$prompt), "Expected free-text telemetry properties to be dropped.")
assert_true(identical(record$client_ip, "203.0.113.0"), "Expected client IP anonymization before storage.")
assert_true(
  identical(anonymize_client_ip("2001:db8::abcd"), "2001:db8:0:0:0:0:0:0"),
  "Expected compressed IPv6 addresses to zero the last five groups."
)
assert_true(
  identical(anonymize_client_ip("::ffff:203.0.113.44"), "::ffff:203.0.113.0"),
  "Expected IPv4-mapped IPv6 addresses to mask the embedded IPv4 address."
)
assert_true(
  identical(anonymize_client_ip("2001:db8:1:2:3:4:5:6"), "2001:db8:1:0:0:0:0:0"),
  "Expected full IPv6 addresses to zero the last five groups."
)
assert_true(
  identical(anonymize_client_ip("not-an-ip"), "not-an-ip"),
  "Expected non-IP input to pass through unchanged."
)
assert_true(
  identical(anonymize_client_ip("2001:db8:::bad"), ""),
  "Expected malformed IPv6 input to be dropped."
)
assert_true(
  all(c("changelog", "home-court-advantage", "nwar") %in% allowed_browser_page_types),
  "Expected telemetry allowlist to include changelog, home-court-advantage and nwar page types."
)

assert_true(
  inherits(tryCatch(parse_browser_telemetry_request(list(postBody = paste(rep("x", 8193L), collapse = ""))), error = identity), "error"),
  "Expected oversized telemetry bodies to be rejected."
)
many_properties <- setNames(as.list(rep("value", 40L)), sprintf("prop_%02d", seq_len(40L)))
assert_true(
  length(telemetry_sanitise_properties(many_properties)) == 32L,
  "Expected telemetry property sanitisation to cap the number of stored properties."
)
assert_true(
  inherits(tryCatch(parse_feedback_request_body(paste(rep("x", 4097L), collapse = "")), error = identity), "error"),
  "Expected oversized feedback bodies to be rejected."
)

Sys.unsetenv(c(
  "NETBALL_STATS_TELEMETRY_DB_HOST",
  "NETBALL_STATS_TELEMETRY_DB_PORT",
  "NETBALL_STATS_TELEMETRY_DB_NAME",
  "NETBALL_STATS_TELEMETRY_DB_USER",
  "NETBALL_STATS_TELEMETRY_DB_PASSWORD"
))
assert_true(identical(telemetry_sink_mode(), "none"), "Expected telemetry to be disabled without the PostgreSQL sink.")
assert_true(!browser_telemetry_enabled(), "Expected browser telemetry to be disabled without a sink.")

cat("Telemetry sink checks passed.\n")
