#!/usr/bin/env Rscript

suppressPackageStartupMessages(library(dplyr))
source("scripts/build_international_database.R")

assert_condition <- function(label, expr) {
  if (!isTRUE(expr)) stop(label, call. = FALSE)
  message("ok - ", label)
}

fixture <- data.frame(
  round = c(1, 1),
  game = c(1, 2),
  matchId = c(98430101, 98430102),
  matchStatus = c("complete", "complete"),
  utcStartTime = c("2016-01-20T19:30:00Z", "2016-01-22T19:30:00Z"),
  homeSquadId = c(812, 812),
  homeSquadName = c("Vitality Roses", "Vitality Roses"),
  homeSquadScore = c("55", "52"),
  awaySquadId = c(817, 817),
  awaySquadName = c("Australian Diamonds", "Australian Diamonds"),
  awaySquadScore = c("68", "65"),
  stringsAsFactors = FALSE
)

matches <- process_match_data(fixture)
teams <- extract_teams(matches)
assert_condition("fixture matches are normalised", nrow(matches) == 2L && matches$season[[1]] == 2016L)
assert_condition("fixture teams are extracted", nrow(teams) == 2L)
assert_condition("invalid scores stay missing at the low-level helper", is.na(safe_convert_number("bad")))

failed <- FALSE
tryCatch(
  process_match_data(transform(fixture, homeSquadScore = "bad")),
  error = function(e) {
    failed <<- TRUE
    assert_condition("invalid completed scores fail", grepl("invalid scores", conditionMessage(e)))
  }
)
assert_condition("invalid source data did not continue", failed)

failed <- FALSE
tryCatch(
  wrap_netball_api_call(function() stop("fixture source failure"), operation = "fixture download"),
  error = function(e) {
    failed <<- TRUE
    assert_condition("source errors fail", grepl("fixture download failed", conditionMessage(e)))
  }
)
assert_condition("source failure did not degrade to demo success", failed)

message("International database fixture tests passed.")
