# Single-use, process-local capabilities; no question or interpreted plan is retained.
.ask_stats_continuations <- new.env(parent = emptyenv())
.ask_stats_client_key <- openssl::rand_bytes(32L)

ask_stats_client_bucket <- function(req) {
  ip <- resolve_rate_limit_client_key(req)
  as.character(openssl::sha256(charToRaw(ip), key = .ask_stats_client_key))
}

ask_stats_clear_continuations <- function() {
  rm(list = ls(.ask_stats_continuations, all.names = TRUE), envir = .ask_stats_continuations)
}

ask_stats_reserve_sql <- function(context) {
  if (is.null(context)) return(invisible(NULL))
  if (context$used >= 3L) stop(structure(list(message = "SQL budget exhausted."), class = c("ask_stats_budget", "error", "condition")))
  context$used <- context$used + 1L
  invisible(NULL)
}

ask_stats_issue_continuation <- function(context, state) {
  if (context$used >= 3L) stop(structure(list(message = "SQL budget exhausted."), class = c("ask_stats_budget", "error", "condition")))
  now <- unname(proc.time()[["elapsed"]])
  keys <- ls(.ask_stats_continuations, all.names = TRUE)
  for (key in keys) if (.ask_stats_continuations[[key]]$expires <= now) rm(list = key, envir = .ask_stats_continuations)
  keys <- ls(.ask_stats_continuations, all.names = TRUE)
  bytes <- as.numeric(object.size(context$catalog))
  retained <- sum(vapply(keys, function(key) .ask_stats_continuations[[key]]$bytes, numeric(1)))
  if (!is.character(context$client) || length(context$client) != 1L || is.na(context$client) ||
      !grepl("^[0-9a-f]{64}$", context$client)) stop("Invalid continuation client.", call. = FALSE)
  client_count <- sum(vapply(keys, function(key) identical(.ask_stats_continuations[[key]]$client, context$client), logical(1)))
  if (length(keys) >= 128L || client_count >= 32L || !is.finite(bytes) || bytes > 2097152 || retained + bytes > 16777216) {
    # Classed so the API can report a busy store as 503 and log it distinctly (limits:
    # 128 tokens, 32 per client, 2 MB per catalogue, 16 MB total; tokens live 120 s).
    stop(structure(list(message = "Continuation capacity reached.", call = NULL),
      class = c("ask_stats_capacity", "error", "condition")))
  }
  expires <- context$expires %||% (now + 120)
  if (expires <= now) stop("Continuation expired.", call. = FALSE)
  token <- paste(sprintf("%02x", as.integer(openssl::rand_bytes(32L))), collapse = "")
  if (exists(token, envir = .ask_stats_continuations, inherits = FALSE)) stop("Continuation collision.", call. = FALSE)
  .ask_stats_continuations[[token]] <- list(domain = context$domain, version = context$version,
    catalog = context$catalog, used = context$used, state = state, expires = expires, bytes = bytes, client = context$client)
  token
}

ask_stats_take_continuation <- function(token, domain) {
  if (!is.character(token) || length(token) != 1L || is.na(token) || !grepl("^[0-9a-f]{64}$", token) ||
      !exists(token, envir = .ask_stats_continuations, inherits = FALSE)) return(NULL)
  value <- .ask_stats_continuations[[token]]
  rm(list = token, envir = .ask_stats_continuations)
  if (value$expires <= unname(proc.time()[["elapsed"]]) || !identical(value$domain, domain)) return(NULL)
  value
}
