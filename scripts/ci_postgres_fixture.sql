BEGIN;

CREATE TABLE metadata (
  key text PRIMARY KEY,
  value text NOT NULL
);

CREATE TABLE teams (
  squad_id integer PRIMARY KEY,
  squad_name text NOT NULL,
  squad_code text NOT NULL,
  squad_colour text NOT NULL
);

CREATE TABLE players (
  player_id integer PRIMARY KEY,
  firstname text NOT NULL,
  surname text NOT NULL,
  short_display_name text NOT NULL,
  player_name text NOT NULL,
  canonical_name text NOT NULL,
  search_name text NOT NULL
);

CREATE TABLE matches (
  match_id integer PRIMARY KEY,
  season integer NOT NULL,
  competition_phase text NOT NULL,
  round_number integer NOT NULL,
  game_number integer NOT NULL,
  home_squad_id integer NOT NULL,
  away_squad_id integer NOT NULL,
  home_squad_name text NOT NULL,
  away_squad_name text NOT NULL,
  home_score integer,
  away_score integer,
  venue_id integer NOT NULL,
  venue_name text NOT NULL,
  local_start_time timestamptz NOT NULL
);

CREATE TABLE player_match_stats (
  player_id integer NOT NULL,
  match_id integer NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  squad_id integer NOT NULL,
  squad_name text NOT NULL,
  stat text NOT NULL,
  match_value numeric NOT NULL
);

CREATE TABLE player_match_participation (
  player_id integer NOT NULL,
  match_id integer NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  squad_id integer NOT NULL,
  squad_name text NOT NULL
);

CREATE TABLE player_match_positions (
  player_id integer NOT NULL,
  match_id integer NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  squad_id integer NOT NULL,
  starting_position_code text
);

CREATE TABLE team_match_stats (
  squad_id integer NOT NULL,
  match_id integer NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  squad_name text NOT NULL,
  stat text NOT NULL,
  match_value numeric NOT NULL
);

CREATE TABLE player_period_stats (
  player_id integer NOT NULL,
  squad_id integer NOT NULL,
  squad_name text NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  match_id integer NOT NULL,
  period integer NOT NULL,
  stat text NOT NULL,
  value_number numeric NOT NULL
);

CREATE TABLE team_period_stats (
  squad_id integer NOT NULL,
  squad_name text NOT NULL,
  season integer NOT NULL,
  round_number integer NOT NULL,
  match_id integer NOT NULL,
  period integer NOT NULL,
  stat text NOT NULL,
  value_number numeric NOT NULL
);

INSERT INTO metadata (key, value) VALUES
  ('refreshed_at', '2026-01-15T00:00:00Z'),
  ('build_mode', 'ci-fixture');

INSERT INTO teams (squad_id, squad_name, squad_code, squad_colour) VALUES
  (101, 'Harbour Hawks', 'HAW', '#006b6b'),
  (202, 'Desert Sparks', 'DSP', '#d97706');

INSERT INTO players (
  player_id, firstname, surname, short_display_name, player_name, canonical_name, search_name
) VALUES
  (1, 'Alex', 'Archer', 'A. Archer', 'Alex Archer', 'Alex Archer', 'alex archer'),
  (2, 'Tahlia', 'Turner', 'T. Turner', 'Tahlia Turner', 'Tahlia Turner', 'tahlia turner');

INSERT INTO matches (
  match_id, season, competition_phase, round_number, game_number,
  home_squad_id, away_squad_id, home_squad_name, away_squad_name,
  home_score, away_score, venue_id, venue_name, local_start_time
) VALUES
  (5001, 2025, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 58, 54, 10, 'Harbour Arena', '2025-04-05 19:00:00+10'),
  (5002, 2024, 'regular', 1, 1, 202, 101, 'Desert Sparks', 'Harbour Hawks', 52, 61, 20, 'Desert Dome', '2024-04-06 18:00:00+10');

INSERT INTO player_period_stats (
  player_id, squad_id, squad_name, season, round_number, match_id, period, stat, value_number
) VALUES
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'intercepts', 3),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 2, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 3, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 4, 'intercepts', 2),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 1, 'intercepts', 1),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 2, 'intercepts', 2),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 3, 'intercepts', 1),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 4, 'intercepts', 1),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 1, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 2, 'intercepts', 1),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 3, 'intercepts', 1),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 4, 'intercepts', 1),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 1, 'intercepts', 2),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 2, 'intercepts', 2),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 3, 'intercepts', 1),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 4, 'intercepts', 1);

INSERT INTO player_match_stats (
  player_id, match_id, season, round_number, squad_id, squad_name, stat, match_value
)
SELECT player_id, match_id, season, round_number, squad_id, squad_name, stat, SUM(value_number)
FROM player_period_stats
GROUP BY player_id, match_id, season, round_number, squad_id, squad_name, stat;

INSERT INTO player_match_stats (
  player_id, match_id, season, round_number, squad_id, squad_name, stat, match_value
) VALUES
  (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'points', 31),
  (2, 5001, 2025, 1, 202, 'Desert Sparks', 'points', 27),
  (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'points', 30),
  (2, 5002, 2024, 1, 202, 'Desert Sparks', 'points', 26);

INSERT INTO player_match_participation (
  player_id, match_id, season, round_number, squad_id, squad_name
)
SELECT DISTINCT player_id, match_id, season, round_number, squad_id, squad_name
FROM player_match_stats;

INSERT INTO player_match_positions (
  player_id, match_id, season, round_number, squad_id, starting_position_code
)
SELECT DISTINCT player_id, match_id, season, round_number, squad_id,
  CASE player_id WHEN 1 THEN 'GA' ELSE 'WD' END
FROM player_match_stats;

INSERT INTO team_period_stats (
  squad_id, squad_name, season, round_number, match_id, period, stat, value_number
)
SELECT squad_id, squad_name, season, round_number, match_id, period, 'goals', quarter_goals
FROM (VALUES
  (101, 'Harbour Hawks', 2025, 1, 5001, 1, 15),
  (101, 'Harbour Hawks', 2025, 1, 5001, 2, 14),
  (101, 'Harbour Hawks', 2025, 1, 5001, 3, 14),
  (101, 'Harbour Hawks', 2025, 1, 5001, 4, 15),
  (202, 'Desert Sparks', 2025, 1, 5001, 1, 14),
  (202, 'Desert Sparks', 2025, 1, 5001, 2, 13),
  (202, 'Desert Sparks', 2025, 1, 5001, 3, 14),
  (202, 'Desert Sparks', 2025, 1, 5001, 4, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 1, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 2, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 3, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 4, 13),
  (101, 'Harbour Hawks', 2024, 1, 5002, 1, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 2, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 3, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 4, 16)
) AS fixture(
  squad_id, squad_name, season, round_number, match_id, period, quarter_goals
);

INSERT INTO team_match_stats (
  squad_id, match_id, season, round_number, squad_name, stat, match_value
)
SELECT squad_id, match_id, season, round_number, squad_name, stat, SUM(value_number)
FROM team_period_stats
GROUP BY squad_id, match_id, season, round_number, squad_name, stat;

COMMIT;
