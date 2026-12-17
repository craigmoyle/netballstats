-- Additive corpus data. Load ci_postgres_fixture.sql first, in a NEW disposable database.
-- Values are synthetic, not historical results. Existing journey rows remain untouched.
BEGIN;
INSERT INTO teams VALUES
  (1101, 'Melbourne Vixens', 'Vixens', 'VIX', '#007f80'),
  (1102, 'NSW Swifts', 'Swifts', 'SWI', '#bb0000'),
  (1103, 'Queensland Firebirds', 'Firebirds', 'FIR', '#770077'),
  (1104, 'West Coast Fever', 'Fever', 'FEV', '#008800'),
  (1105, 'Sunshine Coast Lightning', 'Lightning', 'LIG', '#ffcc00');
INSERT INTO players VALUES
  (11001, 'Liz', 'Watson', 'L. Watson', 'Liz Watson', 'Liz Watson', 'lizwatson'),
  (11002, 'Grace', 'Nweke', 'G. Nweke', 'Grace Nweke', 'Grace Nweke', 'gracenweke');
INSERT INTO player_aliases (player_id, alias_name, alias_search_name)
SELECT player_id, player_name, regexp_replace(lower(player_name), '[^a-z0-9]+', '', 'g') FROM players WHERE player_id IN (11001, 11002);
INSERT INTO player_aliases VALUES (11001, 'Beth Collins', 'bethcollins');

-- Home/away scores are authoritative; no player-stat reconstruction of team scores.
CREATE TEMP TABLE corpus_domestic_matches (id int, season int, home int, away int, home_score int, away_score int) ON COMMIT DROP;
INSERT INTO corpus_domestic_matches VALUES
  (11017,2017,1101,1105,50,45), (11018,2018,1101,1105,51,46),
  (11019,2019,1101,1105,52,47), (11020,2020,1101,1105,53,48),
  (11021,2021,1101,1105,54,49), (11022,2022,1101,1105,55,50),
  (11023,2023,1101,1105,60,55), (11024,2024,1101,1102,70,66),
  (11025,2025,1101,1102,75,73), (11026,2026,1101,1102,64,62),
  (11123,2023,1104,1102,48,60), (11223,2023,1102,1103,62,59),
  (11124,2024,1102,1101,65,70), (11224,2024,1105,1101,60,55),
  (11324,2024,1102,1103,61,57),
  (11125,2025,1101,1103,80,70), (11225,2025,1103,1101,65,75),
  (11325,2025,1102,1103,72,68), (11425,2025,1105,1104,58,56),
  (11126,2026,1105,1104,60,59);
INSERT INTO matches (match_id, season, competition_phase, round_number, game_number,
  home_squad_id, away_squad_id, home_squad_name, away_squad_name, home_score, away_score,
  venue_id, venue_name, local_start_time, utc_start_time)
SELECT f.id, f.season, 'regular', 1, 1, f.home, f.away, h.squad_name, a.squad_name,
       f.home_score, f.away_score, 110, 'Corpus Arena',
       make_timestamptz(f.season, 5, 1, 9, 0, 0, 'UTC'), make_timestamptz(f.season, 5, 1, 9, 0, 0, 'UTC')
FROM corpus_domestic_matches f JOIN teams h ON h.squad_id=f.home JOIN teams a ON a.squad_id=f.away;
-- Each row is a player who actually participated. Missing players/stats are not zeroes.
CREATE TEMP TABLE corpus_domestic_players (player_id int, match_id int, squad_id int, net numeric, gain int, intercepts int, assists int, feeds int, goal1 int, goal2 int, turnovers int) ON COMMIT DROP;
INSERT INTO corpus_domestic_players VALUES
  (11001,11023,1101,100,2,1,18,24,0,0,9),
  (11001,11024,1101,110,10,10,20,30,0,0,8),
  (11001,11124,1101,101,4,2,15,20,0,0,7),
  (11001,11025,1101,120,5,3,22,32,0,0,6),
  (11001,11125,1101,100,2,1,10,15,0,0,5),
  (11001,11026,1101,90,3,1,16,30,0,0,8),
  (11002,11223,1102,80,1,0,8,10,40,0,6),
  (11002,11324,1102,90,9,3,6,12,35,0,5),
  (11002,11325,1102,115,5,2,7,18,40,5,4),
  (11002,11026,1102,95,2,1,9,45,38,0,7);
INSERT INTO player_match_participation
SELECT p.player_id, p.match_id, m.season, m.round_number, p.squad_id, t.squad_name
FROM corpus_domestic_players p JOIN matches m ON m.match_id=p.match_id JOIN teams t ON t.squad_id=p.squad_id;
INSERT INTO player_match_positions
SELECT player_id, match_id, season, round_number, squad_id, CASE player_id WHEN 11001 THEN 'WA' ELSE 'GS' END
FROM player_match_participation WHERE player_id IN (11001,11002);
INSERT INTO player_match_stats
SELECT p.player_id, p.match_id, m.season, m.round_number, p.squad_id, t.squad_name, s.stat, s.value
FROM corpus_domestic_players p JOIN matches m ON m.match_id=p.match_id JOIN teams t ON t.squad_id=p.squad_id
CROSS JOIN LATERAL (VALUES ('netPoints',p.net),('gain',p.gain),('intercepts',p.intercepts),
  ('goalAssists',p.assists),('feeds',p.feeds),('goal1',p.goal1),('goal2',p.goal2),
  ('goals',p.goal1+p.goal2),('generalPlayTurnovers',p.turnovers)) s(stat,value);
INSERT INTO player_period_stats
SELECT player_id, squad_id, squad_name, season, round_number, match_id, 1, stat, match_value
FROM player_match_stats WHERE player_id IN (11001,11002);
-- Production materializes player points per match, separately from period stats and goals.
INSERT INTO player_match_stats
SELECT p.player_id, p.match_id, m.season, m.round_number, p.squad_id, t.squad_name, 'points', p.goal1 + 2*p.goal2
FROM corpus_domestic_players p JOIN matches m ON m.match_id=p.match_id JOIN teams t ON t.squad_id=p.squad_id;
-- Team totals are independently specified for all playing teams, not inferred from partial player coverage.
CREATE TEMP TABLE corpus_domestic_teams (match_id int, squad_id int, net numeric, intercepts int, turnovers int) ON COMMIT DROP;
INSERT INTO corpus_domestic_teams VALUES
  (11021,1105,200,5,12),(11022,1105,210,6,11),(11023,1105,220,7,10),
  (11224,1105,230,8,9),(11425,1105,240,9,8),(11126,1105,250,10,7),
  (11025,1101,300,8,12),(11125,1101,310,9,10),(11225,1101,290,7,8),
  (11025,1102,280,6,5),(11325,1102,270,5,4),
  (11125,1103,250,4,15),(11225,1103,260,5,14),(11325,1103,255,5,13),
  (11425,1104,220,5,11);
INSERT INTO team_match_stats
SELECT f.squad_id, f.match_id, m.season, m.round_number, t.squad_name, s.stat, s.value
FROM corpus_domestic_teams f JOIN matches m ON m.match_id=f.match_id JOIN teams t ON t.squad_id=f.squad_id
CROSS JOIN LATERAL (VALUES ('netPoints',f.net),('intercepts',f.intercepts),('generalPlayTurnovers',f.turnovers)) s(stat,value);
INSERT INTO team_period_stats
SELECT squad_id, squad_name, season, round_number, match_id, 1, stat, match_value
FROM team_match_stats WHERE match_id >= 11000;

-- International base fixture already supplies Diamonds, New Zealand, England and Liz Watson.
INSERT INTO international_players VALUES
  (19011, 'Jane', 'Smith', 'J. Smith', 'Jane Smith', 'Jane Smith', 'janesmith');
CREATE TEMP TABLE corpus_international_matches (id int, season int, competition text, home int, away int, home_score int, away_score int) ON COMMIT DROP;
INSERT INTO corpus_international_matches VALUES
  (19017,2017,'Constellation Cup',901,902,55,50),
  (19018,2018,'Constellation Cup',901,902,56,51),
  (19019,2019,'Netball World Cup',901,902,60,40),
  (19020,2020,'Constellation Cup',901,902,57,52),
  (19021,2021,'Constellation Cup',901,902,58,53),
  (19022,2022,'Constellation Cup',901,902,59,54),
  (19023,2023,'Netball World Cup',901,902,75,68),
  (19024,2024,'Constellation Cup',901,902,71,67),
  (19025,2025,'Constellation Cup',901,902,74,69),
  (19026,2026,'Constellation Cup',901,902,78,73);
INSERT INTO international_matches (match_id, season, round_number, game_number, competition_name, match_type, match_status,
 home_squad_id, home_squad_name, away_squad_id, away_squad_name, home_score, away_score, local_start_time, utc_start_time)
SELECT f.id, f.season, 1, 1, f.competition, 'international', 'complete',
 f.home, h.squad_name, f.away, a.squad_name, f.home_score, f.away_score,
 make_timestamptz(f.season, 8, 1, 9, 0, 0, 'UTC'), make_timestamptz(f.season, 8, 1, 9, 0, 0, 'UTC')
FROM corpus_international_matches f JOIN international_teams h ON h.squad_id=f.home JOIN international_teams a ON a.squad_id=f.away;
CREATE TEMP TABLE corpus_international_stats (player_id int, match_id int, squad_id int, stat text, value numeric) ON COMMIT DROP;
INSERT INTO corpus_international_stats VALUES
  (9010,8802,901,'goalAssists',15), (9010,19023,901,'goalAssists',11),
  (9010,19021,901,'intercepts',2), (9010,19022,901,'intercepts',3),
  (9010,19023,901,'intercepts',4), (9010,19024,901,'intercepts',5),
  (9010,19025,901,'intercepts',6),
  (19011,19024,902,'netPoints',115);
INSERT INTO international_player_match_participation (player_id,match_id,squad_id,season,quarters_played,minutes_played)
SELECT DISTINCT f.player_id,f.match_id,f.squad_id,m.season,4,60
FROM corpus_international_stats f JOIN international_matches m ON m.match_id=f.match_id
WHERE NOT EXISTS (SELECT 1 FROM international_player_match_participation p WHERE p.player_id=f.player_id AND p.match_id=f.match_id);
INSERT INTO international_player_match_stats
SELECT f.player_id,f.match_id,f.squad_id,m.season,t.squad_name,f.stat,f.value
FROM corpus_international_stats f JOIN international_matches m ON m.match_id=f.match_id JOIN international_teams t ON t.squad_id=f.squad_id;
UPDATE international_matches SET player_stats_source = 'playerStats'
WHERE match_id IN (SELECT match_id FROM corpus_international_stats);

-- Match the production schema; these team totals are independent of partial player coverage.
CREATE TABLE IF NOT EXISTS international_team_match_stats (
  squad_id integer NOT NULL, match_id integer NOT NULL, season integer NOT NULL,
  squad_name varchar(100) NOT NULL, stat varchar(50) NOT NULL, match_value numeric,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY (squad_id, match_id, stat)
);
INSERT INTO international_team_match_stats (squad_id, match_id, season, squad_name, stat, match_value) VALUES
  (901,19021,2021,'Australian Diamonds','intercepts',12),
  (901,19022,2022,'Australian Diamonds','intercepts',13),
  (901,19023,2023,'Australian Diamonds','intercepts',14),
  (901,19024,2024,'Australian Diamonds','intercepts',15),
  (901,19025,2025,'Australian Diamonds','intercepts',16);
ALTER TABLE international_matches ADD COLUMN IF NOT EXISTS stats_source text;
UPDATE international_matches SET stats_source = 'teamStats'
WHERE match_id IN (19021, 19022, 19023, 19024, 19025);

-- Guard the synthetic data against impossible opposition, scoring or team totals.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM corpus_domestic_players p JOIN matches m ON m.match_id=p.match_id
             WHERE p.squad_id NOT IN (m.home_squad_id,m.away_squad_id)) THEN
    RAISE EXCEPTION 'Domestic player does not belong to a match team';
  END IF;
  IF EXISTS (SELECT 1 FROM corpus_domestic_players WHERE intercepts > gain) THEN
    RAISE EXCEPTION 'Player intercepts exceed gains';
  END IF;
  IF EXISTS (SELECT 1 FROM corpus_domestic_players p JOIN matches m ON m.match_id=p.match_id
             GROUP BY p.match_id,p.squad_id,m.home_squad_id,m.home_score,m.away_score
             HAVING sum(p.goal1+2*p.goal2) > CASE WHEN p.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END) THEN
    RAISE EXCEPTION 'Player points exceed team match score';
  END IF;
  IF EXISTS (SELECT 1 FROM team_match_stats t JOIN
               (SELECT squad_id,match_id,stat,sum(match_value) AS value FROM player_match_stats
                WHERE player_id IN (11001,11002) GROUP BY squad_id,match_id,stat) p
               ON p.squad_id=t.squad_id AND p.match_id=t.match_id AND p.stat=t.stat
             WHERE t.match_value < p.value) THEN
    RAISE EXCEPTION 'Team total is less than recorded player totals';
  END IF;
  IF EXISTS (SELECT 1 FROM corpus_international_stats s JOIN international_matches m ON m.match_id=s.match_id
             WHERE s.squad_id NOT IN (m.home_squad_id,m.away_squad_id)) THEN
    RAISE EXCEPTION 'International player does not belong to a match team';
  END IF;
  IF EXISTS (SELECT 1 FROM international_team_match_stats t JOIN international_matches m ON m.match_id=t.match_id
             WHERE t.season <> m.season OR t.squad_id NOT IN (m.home_squad_id,m.away_squad_id)) THEN
    RAISE EXCEPTION 'International team stat does not belong to the match';
  END IF;
  IF EXISTS (SELECT 1 FROM international_team_match_stats t JOIN
               (SELECT squad_id,match_id,stat,sum(match_value) AS value FROM international_player_match_stats
                GROUP BY squad_id,match_id,stat) p
               ON p.squad_id=t.squad_id AND p.match_id=t.match_id AND p.stat=t.stat
             WHERE t.match_value < p.value) THEN
    RAISE EXCEPTION 'International team total is less than recorded player totals';
  END IF;
END $$;
COMMIT;
