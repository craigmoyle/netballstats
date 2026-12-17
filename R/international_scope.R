# Relations preserve raw columns; consumers must apply their usual provenance rules.
international_scope_ready <- function(conn) {
  rows <- tryCatch(
    DBI::dbGetQuery(conn, paste(
      "SELECT scope_side.application_source, scope_side.squad_id, scope_side.squad_name, scope_side.nation,",
      "scope_side.canonical_id, scope_side.display_name,",
      "(SELECT COUNT(*) FROM international_matches scope_probe WHERE 1 = 0",
      "AND scope_probe.match_id IS NOT NULL AND scope_probe.season IS NOT NULL AND scope_probe.match_status IS NOT NULL",
      "AND scope_probe.application_source IS NOT NULL AND scope_probe.home_squad_id IS NOT NULL",
      "AND scope_probe.home_squad_name IS NOT NULL AND scope_probe.away_squad_id IS NOT NULL",
      "AND scope_probe.away_squad_name IS NOT NULL) AS scope_schema_ok",
      "FROM public_senior_womens_national_sides scope_side LIMIT 1"
    )),
    error = function(error) error
  )
  !inherits(rows, "error") && nrow(rows) == 1L
}

.international_scope_alias <- function(alias) {
  if (!is.character(alias) || length(alias) != 1L || is.na(alias) ||
      !grepl("^[A-Za-z_][A-Za-z0-9_]*$", alias)) {
    stop("Invalid SQL relation alias.", call. = FALSE)
  }
  alias
}

international_public_matches_sql <- function(alias = "m") {
  alias <- .international_scope_alias(alias)
  paste(
    "(SELECT scope_match.*, scope_home.canonical_id AS scope_home_id, scope_home.nation AS scope_home_nation,",
    "scope_away.canonical_id AS scope_away_id, scope_away.nation AS scope_away_nation",
    "FROM international_matches scope_match",
    "JOIN public_senior_womens_national_sides scope_home",
    "ON scope_home.application_source = scope_match.application_source",
    "AND scope_home.squad_id = scope_match.home_squad_id",
    "AND scope_home.squad_name = scope_match.home_squad_name",
    "JOIN public_senior_womens_national_sides scope_away",
    "ON scope_away.application_source = scope_match.application_source",
    "AND scope_away.squad_id = scope_match.away_squad_id",
    "AND scope_away.squad_name = scope_match.away_squad_name",
    "AND scope_home.nation <> scope_away.nation",
    # The 2025 series decider was a separate tie-break, not another full Test.
    "WHERE scope_match.match_id <> 129690101)", alias
  )
}

international_public_nations_sql <- function(alias = "n") {
  alias <- .international_scope_alias(alias)
  paste(
    "(SELECT scope_home_nation AS nation FROM", international_public_matches_sql("scope_nation_home"),
    "UNION SELECT scope_away_nation AS nation FROM", international_public_matches_sql("scope_nation_away"),
    ")", alias
  )
}

international_public_teams_sql <- function(alias = "t") {
  alias <- .international_scope_alias(alias)
  paste(
    "(SELECT scope_identity.canonical_id AS squad_id, scope_identity.display_name AS squad_name,",
    "CASE scope_identity.nation WHEN 'Australia' THEN 'Diamonds' WHEN 'New Zealand' THEN 'Silver Ferns'",
    "WHEN 'England' THEN 'Vitality Roses' ELSE NULL END AS squad_nickname,",
    "CASE scope_identity.nation WHEN 'Australia' THEN 'AUS' WHEN 'New Zealand' THEN 'NZL'",
    "WHEN 'England' THEN 'ENG' ELSE NULL END AS squad_code",
    "FROM (SELECT DISTINCT nation, canonical_id, display_name FROM public_senior_womens_national_sides) scope_identity",
    "JOIN", international_public_nations_sql("scope_observed"), "ON scope_observed.nation = scope_identity.nation)", alias
  )
}

international_public_players_sql <- function(alias = "p") {
  alias <- .international_scope_alias(alias)
  paste(
    "(SELECT scope_player.* FROM international_players scope_player WHERE EXISTS",
    "(SELECT 1 FROM international_player_match_participation scope_part",
    "JOIN", international_public_matches_sql("scope_player_match"),
    "ON scope_player_match.match_id = scope_part.match_id",
    "WHERE scope_part.player_id = scope_player.player_id",
    "AND scope_part.season = scope_player_match.season",
    "AND scope_part.squad_id IN (scope_player_match.home_squad_id, scope_player_match.away_squad_id)",
    "AND scope_player_match.player_stats_source = 'playerStats'",
    "AND scope_player_match.match_status = 'complete'))", alias
  )
}
