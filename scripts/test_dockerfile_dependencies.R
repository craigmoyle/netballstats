#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(jsonlite)
})

`%||%` <- function(x, y) {
  if (is.null(x) || length(x) == 0) {
    return(y)
  }
  x
}

assert_true <- function(condition, message) {
  if (!isTRUE(condition)) {
    stop(message, call. = FALSE)
  }
}

repo_root <- normalizePath(".", winslash = "/", mustWork = TRUE)
lockfile <- file.path(repo_root, "renv.lock")
dockerfile <- file.path(repo_root, "Dockerfile")

lock_data <- jsonlite::fromJSON(lockfile, simplifyVector = FALSE)
packages <- lock_data$Packages %||% list()
super_netball <- packages$superNetballR

assert_true(!is.null(super_netball), "Expected renv.lock to include superNetballR.")
assert_true(identical(super_netball$Source, "GitHub"), "Expected superNetballR to be sourced from GitHub in renv.lock.")

docker_text <- paste(readLines(dockerfile, warn = FALSE), collapse = "\n")
uses_lockfile_restore <- grepl("renv::restore\\(", docker_text)
uses_tarball_install <- grepl("remotes::install_url\\(", docker_text)

assert_true(
  uses_lockfile_restore || grepl("packagemanager\\.posit\\.co/cran/__linux__/noble/[0-9]{4}-[0-9]{2}-[0-9]{2}\"", docker_text),
  "Expected CRAN packages to come from a dated Posit Package Manager snapshot, not 'latest'."
)
assert_true(
  !grepl("chown -R netballstats", docker_text),
  "Expected /app to stay root-owned; the runtime user must not be able to modify application code."
)
assert_true(
  uses_lockfile_restore || uses_tarball_install,
  "Expected Dockerfile to install GitHub packages via renv::restore() or pinned archive tarballs."
)
assert_true(
  !grepl("remotes::install_github\\(", docker_text),
  "Dockerfile must avoid unauthenticated GitHub API installs that hit shared-runner rate limits."
)

if (uses_tarball_install) {
  tarball_url <- function(package, ref) {
    sprintf(
      "https://github.com/%s/%s/archive/refs/tags/%s.tar.gz",
      package$RemoteUsername,
      package$RemoteRepo,
      ref
    )
  }
  expected_super_netball <- tarball_url(super_netball, super_netball$RemoteRef)
  assert_true(
    grepl(expected_super_netball, docker_text, fixed = TRUE),
    sprintf("Expected Dockerfile to install superNetballR from %s.", expected_super_netball)
  )
  expected_netball <- tarball_url(
    list(RemoteUsername = "craigmoyle", RemoteRepo = "netballR"),
    "v0.5.0"
  )
  assert_true(
    grepl(expected_netball, docker_text, fixed = TRUE),
    sprintf("Expected Dockerfile to install netballR from %s.", expected_netball)
  )
}

assert_true(
  grepl("requireNamespace", docker_text, fixed = TRUE) ||
    grepl("installed.packages(", docker_text, fixed = TRUE),
  "Expected Dockerfile to verify required R packages are installed before the image build succeeds."
)
assert_true(
  grepl('"RSQLite"', docker_text, fixed = TRUE),
  "Expected the CI image to support mandatory transactional refresh rollback tests."
)

cat("Dockerfile handles GitHub R packages and verifies required package availability.\n")
