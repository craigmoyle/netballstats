BEGIN;

CREATE TABLE ask_stats_version_history (domain text NOT NULL, token text NOT NULL, PRIMARY KEY (domain, token));
CREATE TABLE ask_stats_versions (domain text PRIMARY KEY, token text NOT NULL,
  FOREIGN KEY (domain, token) REFERENCES ask_stats_version_history (domain, token));
INSERT INTO ask_stats_version_history VALUES
  ('domestic', repeat('a', 64)), ('international', repeat('b', 64));
INSERT INTO ask_stats_versions SELECT * FROM ask_stats_version_history;

CREATE TABLE metadata (
  key text PRIMARY KEY,
  value text NOT NULL
);

CREATE TABLE teams (
  squad_id integer PRIMARY KEY,
  squad_name text NOT NULL,
  squad_nickname text,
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

CREATE TABLE player_aliases (
  player_id integer NOT NULL,
  alias_name text NOT NULL,
  alias_search_name text NOT NULL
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
  local_start_time timestamptz NOT NULL,
  utc_start_time timestamptz NOT NULL,
  match_status text NOT NULL DEFAULT 'complete'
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

INSERT INTO teams (squad_id, squad_name, squad_nickname, squad_code, squad_colour) VALUES
  (101, 'Harbour Hawks', 'Hawks', 'HAW', '#006b6b'),
  (202, 'Desert Sparks', 'Sparks', 'DSP', '#d97706');

INSERT INTO players (
  player_id, firstname, surname, short_display_name, player_name, canonical_name, search_name
) VALUES
  (1, 'Alex', 'Archer', 'A. Archer', 'Alex Archer', 'Alex Archer', 'alexarcher'),
  (2, 'Tahlia', 'Turner', 'T. Turner', 'Tahlia Turner', 'Tahlia Turner', 'tahliaturner');

INSERT INTO player_aliases (player_id, alias_name, alias_search_name)
SELECT player_id, player_name, regexp_replace(lower(player_name), '[^a-z0-9]+', '', 'g') FROM players;
INSERT INTO player_aliases VALUES
  (1, 'Alex O''Neil', 'alexoneil'),
  (1, 'Alex O-Neil', 'alexoneil');

INSERT INTO matches (
  match_id, season, competition_phase, round_number, game_number,
  home_squad_id, away_squad_id, home_squad_name, away_squad_name,
  home_score, away_score, venue_id, venue_name, local_start_time, utc_start_time
) VALUES
  (5001, 2025, 'regular', 1, 1, 101, 202, 'Harbour Hawks', 'Desert Sparks', 58, 54, 10, 'Harbour Arena', '2025-04-05 19:00:00+10', '2025-04-05 09:00:00+00'),
  (5002, 2024, 'regular', 1, 1, 202, 101, 'Desert Sparks', 'Harbour Hawks', 52, 61, 20, 'Desert Dome', '2024-04-06 18:00:00+10', '2024-04-06 08:00:00+00');

INSERT INTO player_period_stats (
  player_id, squad_id, squad_name, season, round_number, match_id, period, stat, value_number
) VALUES
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'intercepts', 3),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 2, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 3, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 4, 'intercepts', 2),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'centrePassToGoalPerc', 75),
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
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 4, 'intercepts', 1),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'goal1', 25),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'goal2', 3),
  (1, 101, 'Harbour Hawks', 2025, 1, 5001, 1, 'goals', 28),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 1, 'goal1', 23),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 1, 'goal2', 2),
  (2, 202, 'Desert Sparks', 2025, 1, 5001, 1, 'goals', 25),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 1, 'goal1', 26),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 1, 'goal2', 2),
  (1, 101, 'Harbour Hawks', 2024, 1, 5002, 1, 'goals', 28),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 1, 'goal1', 24),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 1, 'goal2', 1),
  (2, 202, 'Desert Sparks', 2024, 1, 5002, 1, 'goals', 25);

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
  (2, 5002, 2024, 1, 202, 'Desert Sparks', 'points', 26),
  (1, 5001, 2025, 1, 101, 'Harbour Hawks', 'netPoints', 110),
  (1, 5002, 2024, 1, 101, 'Harbour Hawks', 'netPoints', 105),
  (2, 5001, 2025, 1, 202, 'Desert Sparks', 'netPoints', 90);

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
  (101, 'Harbour Hawks', 2025, 1, 5001, 4, 12),
  (202, 'Desert Sparks', 2025, 1, 5001, 1, 14),
  (202, 'Desert Sparks', 2025, 1, 5001, 2, 13),
  (202, 'Desert Sparks', 2025, 1, 5001, 3, 14),
  (202, 'Desert Sparks', 2025, 1, 5001, 4, 11),
  (202, 'Desert Sparks', 2024, 1, 5002, 1, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 2, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 3, 13),
  (202, 'Desert Sparks', 2024, 1, 5002, 4, 12),
  (101, 'Harbour Hawks', 2024, 1, 5002, 1, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 2, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 3, 15),
  (101, 'Harbour Hawks', 2024, 1, 5002, 4, 14)
) AS fixture(
  squad_id, squad_name, season, round_number, match_id, period, quarter_goals
);

INSERT INTO team_period_stats (squad_id, squad_name, season, round_number, match_id, period, stat, value_number) VALUES
  (101, 'Harbour Hawks', 2025, 1, 5001, 1, 'timeInPossession', 55),
  (101, 'Harbour Hawks', 2025, 1, 5001, 1, 'centrePassToGoalPerc', 75);

INSERT INTO team_match_stats (
  squad_id, match_id, season, round_number, squad_name, stat, match_value
)
SELECT squad_id, match_id, season, round_number, squad_name, stat, SUM(value_number)
FROM team_period_stats
GROUP BY squad_id, match_id, season, round_number, squad_name, stat;

CREATE TABLE international_matches (
  match_id integer PRIMARY KEY,
  season integer NOT NULL,
  round_number integer NOT NULL,
  game_number integer NOT NULL,
  competition_name text,
  match_type text,
  match_status text NOT NULL,
  home_squad_id integer NOT NULL,
  home_squad_name text NOT NULL,
  away_squad_id integer NOT NULL,
  away_squad_name text NOT NULL,
  home_score integer,
  away_score integer,
  local_start_time timestamptz NOT NULL,
  utc_start_time timestamptz NOT NULL,
  application_source text DEFAULT 'fixture'
);

CREATE TABLE public_senior_womens_national_sides (
  application_source TEXT NOT NULL,
  squad_id INTEGER NOT NULL,
  squad_name TEXT NOT NULL,
  nation TEXT NOT NULL,
  canonical_id INTEGER NOT NULL,
  display_name TEXT NOT NULL,
  PRIMARY KEY (application_source, squad_id, squad_name)
);
INSERT INTO public_senior_womens_national_sides VALUES
  ('fixture', 901, 'Australian Diamonds', 'Australia', 901, 'Australian Diamonds'),
  ('fixture', 902, 'New Zealand', 'New Zealand', 902, 'New Zealand'),
  ('fixture', 903, 'England', 'England', 903, 'England');

CREATE TABLE international_teams (
  squad_id integer PRIMARY KEY,
  squad_name text NOT NULL,
  squad_nickname text,
  squad_code text
);

CREATE TABLE international_players (
  player_id integer PRIMARY KEY,
  firstname text NOT NULL,
  surname text NOT NULL,
  short_display_name text,
  player_name text NOT NULL,
  canonical_name text NOT NULL,
  search_name text NOT NULL
);

CREATE TABLE international_player_match_stats (
  player_id integer NOT NULL,
  match_id integer NOT NULL,
  squad_id integer NOT NULL,
  season integer NOT NULL,
  squad_name text NOT NULL,
  stat text NOT NULL,
  match_value numeric NOT NULL,
  PRIMARY KEY (player_id, match_id, stat)
);

CREATE TABLE international_team_match_stats (
  squad_id integer NOT NULL,
  match_id integer NOT NULL,
  season integer NOT NULL,
  squad_name varchar(100) NOT NULL,
  stat varchar(50) NOT NULL,
  match_value numeric,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (squad_id, match_id, stat)
);

CREATE TABLE international_player_match_participation (
  player_id integer NOT NULL,
  match_id integer NOT NULL,
  squad_id integer NOT NULL,
  season integer NOT NULL,
  starting_position_code varchar(5),
  current_position_code varchar(5),
  quarters_played integer,
  minutes_played numeric,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (player_id, match_id)
);

INSERT INTO international_teams (squad_id, squad_name, squad_nickname, squad_code) VALUES
  (901, 'Australian Diamonds', 'Diamonds', 'AUS'),
  (902, 'New Zealand', 'Silver Ferns', 'NZL'),
  (903, 'England', 'Vitality Roses', 'ENG'),
  (904, 'Fixture Club', 'Club', 'CLB'),
  (905, 'Fixture Mixed', 'Mixed', 'MIX');

INSERT INTO international_players (player_id, firstname, surname, short_display_name, player_name, canonical_name, search_name) VALUES
  (9010, 'Liz', 'Watson', 'L. Watson', 'Liz Watson', 'Liz Watson', 'lizwatson'),
  (9012, 'Mia', 'Reserve', 'M. Reserve', 'Mia Reserve', 'Mia Reserve', 'miareserve'),
  (9013, 'Nina', 'Unknown', 'N. Unknown', 'Nina Unknown', 'Nina Unknown', 'ninaunknown'),
  (9014, 'Legacy', 'Player', 'L. Player', 'Legacy Player', 'Legacy Player', 'legacyplayer'),
  (9098, 'Multi', 'Nation', 'M. Nation', 'Multi Nation', 'Multi Nation', 'multination'),
  (9099, 'Excluded', 'Player', 'E. Player', 'Excluded Player', 'Excluded Player', 'excludedplayer');

INSERT INTO international_matches (
  match_id, season, round_number, game_number, competition_name, match_type, match_status,
  home_squad_id, home_squad_name, away_squad_id, away_squad_name,
  home_score, away_score, local_start_time, utc_start_time
) VALUES
  (8801, 2022, 1, 1, 'Constellation Cup', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 65, 60, '2022-10-12T19:00:00+10:00', '2022-10-12T09:00:00Z'),
  (8802, 2023, 1, 1, 'Netball World Cup', 'international', 'complete', 901, 'Australian Diamonds', 903, 'England', 70, 65, '2023-08-05T19:00:00+10:00', '2023-08-05T09:00:00Z'),
  (8803, 2024, 1, 1, 'Constellation Cup', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 72, 69, '2024-10-12T19:00:00+10:00', '2024-10-12T09:00:00Z');

INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value) VALUES
  (9010, 8801, 901, 2022, 'Australian Diamonds', 'netPoints', 99),
  (9010, 8802, 901, 2023, 'Australian Diamonds', 'netPoints', 101),
  (9010, 8803, 901, 2024, 'Australian Diamonds', 'netPoints', 110),
  (9010, 8801, 901, 2022, 'Australian Diamonds', 'goals', 45),
  (9010, 8801, 901, 2022, 'Australian Diamonds', 'intercepts', 0),
  (9010, 8801, 901, 2022, 'Australian Diamonds', 'centrePassToGoalPerc', 75),
  (9010, 8802, 901, 2023, 'Australian Diamonds', 'goals', 50),
  (9010, 8803, 901, 2024, 'Australian Diamonds', 'goals', 48);

INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played) VALUES
  (9010, 8801, 901, 2022, NULL, 60),
  (9010, 8802, 901, 2023, 4, NULL),
  (9010, 8803, 901, 2024, 4, 60),
  (9098, 8801, 901, 2022, 4, 60),
  (9098, 8802, 901, 2023, 4, 60);
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value) VALUES
  (9098, 8801, 901, 2022, 'Australian Diamonds', 'netPoints', 4),
  (9098, 8802, 901, 2023, 'Australian Diamonds', 'netPoints', 6);

-- Reserves and unknown participation can have zero-valued stats; a player who played can too.
INSERT INTO international_matches (match_id, season, round_number, game_number, competition_name, match_type, match_status,
  home_squad_id, home_squad_name, away_squad_id, away_squad_name, home_score, away_score, local_start_time, utc_start_time)
SELECT n, 2023, 2, n, 'Netball World Cup', 'international', 'complete',
  901, 'Australian Diamonds', 903, 'England', 40, 39, '2023-08-06', '2023-08-06'
FROM generate_series(8810, 8815) n;
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value)
SELECT 9010, n, 901, 2023, 'Australian Diamonds', 'netPoints', 0 FROM generate_series(8810, 8815) n;
INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played) VALUES
  (9010, 8810, 901, 2023, 0, 0),
  (9010, 8811, 901, 2023, NULL, NULL),
  (9010, 8813, 901, 2023, 1, 0),
  (9010, 8814, 901, 2023, 0, NULL),
  (9010, 8815, 901, 2023, NULL, 0),
  (9012, 8810, 901, 2023, 0, 0),
  (9013, 8811, 901, 2023, NULL, NULL),
  (9014, 8810, 901, 2023, 0, 0);
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value) VALUES
  (9012, 8810, 901, 2023, 'Australian Diamonds', 'netPoints', 0),
  (9013, 8811, 901, 2023, 'Australian Diamonds', 'netPoints', 0);
-- Liz has no participation record for 8812; Legacy Player played but the old
-- zero-filled stat rows have no verified playerStats provenance.
INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played)
VALUES (9014, 8812, 901, 2023, 4, 60);
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value) VALUES
  (9014, 8812, 901, 2023, 'Australian Diamonds', 'netPoints', 0),
  (9014, 8812, 901, 2023, 'Australian Diamonds', 'intercepts', 0),
  (9014, 8812, 901, 2023, 'Australian Diamonds', 'goals', 999);
ALTER TABLE international_matches ADD COLUMN player_stats_source text;
ALTER TABLE international_matches ADD COLUMN stats_source text;
UPDATE international_matches SET player_stats_source = 'playerStats'
WHERE match_id IN (8801, 8802, 8803, 8810, 8811, 8813, 8814, 8815);
UPDATE international_matches SET stats_source = 'teamStats' WHERE match_id IN (8801, 8802, 8803);
INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played)
VALUES (9098, 8813, 903, 2023, 4, 60);
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value)
VALUES (9098, 8813, 903, 2023, 'England', 'netPoints', 2);
INSERT INTO international_team_match_stats (squad_id, match_id, season, squad_name, stat, match_value) VALUES
  (901, 8801, 2022, 'Australian Diamonds', 'goals', 60), (902, 8801, 2022, 'New Zealand', 'goals', 55),
  (901, 8801, 2022, 'Australian Diamonds', 'goalAttempts', 75), (902, 8801, 2022, 'New Zealand', 'goalAttempts', 100),
  (901, 8802, 2023, 'Australian Diamonds', 'goals', 65), (903, 8802, 2023, 'England', 'goals', 60),
  (901, 8802, 2023, 'Australian Diamonds', 'goalAttempts', 100), (903, 8802, 2023, 'England', 'goalAttempts', 80),
  (901, 8803, 2024, 'Australian Diamonds', 'goals', 69), (902, 8803, 2024, 'New Zealand', 'goals', 66),
  (901, 8803, 2024, 'Australian Diamonds', 'goalAttempts', 100), (902, 8803, 2024, 'New Zealand', 'goalAttempts', 80),
  (901, 8812, 2023, 'Australian Diamonds', 'goals', 999),
  (901, 8801, 2022, 'Australian Diamonds', 'centrePassToGoalPerc', 75),
  (901, 8801, 2022, 'Australian Diamonds', 'timeInPossession', 55);

-- Excluded rows use extreme values so leaks into totals, metadata and identities are visible.
-- The school row reuses a national squad ID; the last row has an unrecognised source.
INSERT INTO international_matches (match_id, season, round_number, game_number, competition_name, match_type, match_status,
  home_squad_id, home_squad_name, away_squad_id, away_squad_name, home_score, away_score,
  local_start_time, utc_start_time, application_source, player_stats_source, stats_source) VALUES
  (8891, 2031, 1, 1, 'Fixture School', 'international', 'complete', 901, 'Australian Schoolgirls', 902, 'New Zealand', 999, 1, '2031-01-01', '2031-01-01', 'fixture', 'playerStats', 'teamStats'),
  (8892, 2032, 1, 1, 'Fixture Club', 'international', 'complete', 901, 'Australian Diamonds', 904, 'Fixture Club', 999, 1, '2032-01-01', '2032-01-01', 'fixture', 'playerStats', 'teamStats'),
  (8893, 2033, 1, 1, 'Fixture Mixed', 'international', 'complete', 901, 'Australian Diamonds', 905, 'Fixture Mixed', 999, 1, '2033-01-01', '2033-01-01', 'fixture', 'playerStats', 'teamStats'),
  (8894, 2034, 1, 1, 'Fixture Unknown Source', 'international', 'complete', 901, 'Australian Diamonds', 902, 'New Zealand', 999, 1, '2034-01-01', '2034-01-01', 'unknown-fixture', 'playerStats', 'teamStats');
INSERT INTO international_player_match_participation (player_id, match_id, squad_id, season, quarters_played, minutes_played)
SELECT p.player_id, m.match_id, m.home_squad_id, m.season, 4, 60
FROM international_matches m CROSS JOIN (VALUES (9010), (9099)) p(player_id)
WHERE m.match_id BETWEEN 8891 AND 8894;
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value)
SELECT p.player_id, m.match_id, m.home_squad_id, m.season, m.home_squad_name, 'goals', 9999
FROM international_matches m CROSS JOIN (VALUES (9010), (9099)) p(player_id)
WHERE m.match_id BETWEEN 8891 AND 8894;
INSERT INTO international_player_match_stats (player_id, match_id, squad_id, season, squad_name, stat, match_value)
VALUES (9099, 8891, 901, 2031, 'Australian Schoolgirls', 'scopeLeakStat', 9999);
INSERT INTO international_team_match_stats (squad_id, match_id, season, squad_name, stat, match_value)
SELECT m.home_squad_id, m.match_id, m.season, m.home_squad_name, 'goals', 19998
FROM international_matches m WHERE m.match_id BETWEEN 8891 AND 8894;

COMMIT;
