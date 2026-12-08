-- Synthetic regression overlay. Load only after ci_postgres_fixture.sql in a NEW disposable database.
BEGIN;

INSERT INTO teams VALUES
  (804, 'Melbourne Vixens', 'Vixens', 'VIX', '#007f80'),
  (805, 'Queensland Firebirds', 'Firebirds', 'FIR', '#770077');
INSERT INTO players VALUES
  (801, 'Casey', 'Shooter', 'C. Shooter', 'Casey Shooter', 'Casey Shooter', 'caseyshooter'),
  (802, 'Dana', 'Defender', 'D. Defender', 'Dana Defender', 'Dana Defender', 'danadefender'),
  (803, 'Avery', 'Shooter', 'A. Shooter', 'Avery Shooter', 'Avery Shooter', 'averyshooter'),
  (804, 'Riley', 'Defender', 'R. Defender', 'Riley Defender', 'Riley Defender', 'rileydefender'),
  (805, 'Morgan', 'Former', 'M. Former', 'Morgan Former', 'Morgan Former', 'morganformer');

INSERT INTO player_aliases (player_id, alias_name, alias_search_name)
SELECT p.player_id, p.player_name, p.search_name FROM players p
WHERE NOT EXISTS (SELECT 1 FROM player_aliases a WHERE a.player_id = p.player_id AND a.alias_name = p.player_name);

-- Four rounds per season give both teams home matches at two venues for Home Edge.
INSERT INTO matches (match_id, season, competition_phase, round_number, game_number,
  home_squad_id, away_squad_id, home_squad_name, away_squad_name,
  home_score, away_score, venue_id, venue_name, local_start_time, utc_start_time)
SELECT 200000 + y * 10 + r, y, 'regular', r, 1,
  CASE WHEN r IN (2,4) THEN 805 ELSE 804 END, CASE WHEN r IN (2,4) THEN 804 ELSE 805 END,
  CASE WHEN r IN (2,4) THEN 'Queensland Firebirds' ELSE 'Melbourne Vixens' END,
  CASE WHEN r IN (2,4) THEN 'Melbourne Vixens' ELSE 'Queensland Firebirds' END,
  64 + r, 59 + r, 80+r,
  CASE r WHEN 1 THEN 'Melbourne Arena' WHEN 2 THEN 'Brisbane Arena'
         WHEN 3 THEN 'Melbourne Pavilion' ELSE 'Brisbane Pavilion' END,
  make_timestamptz(y, 3, r, 8, 0, 0, 'UTC'), make_timestamptz(y, 3, r, 8, 0, 0, 'UTC')
FROM unnest(ARRAY[2012,2020,2021,2022,2023,2024,2025,2026]) y
CROSS JOIN generate_series(1,4) r;

-- Player sheets are partial; shooters and defenders contribute independent totals.
CREATE TEMP TABLE regression_players ON COMMIT DROP AS
SELECT m.match_id, m.season, m.round_number, t.squad_id, t.squad_name, p.player_id, p.position,
  CASE WHEN p.position = 'GS' THEN 30 + m.round_number ELSE 0 END AS goal1,
  CASE WHEN p.position = 'GS' AND m.season >= 2020 THEN 3 ELSE 0 END AS goal2
FROM matches m
JOIN teams t ON t.squad_id IN (m.home_squad_id, m.away_squad_id)
JOIN (VALUES (804,801,'GS'),(804,802,'GK'),(805,803,'GS'),(805,804,'GK'),(804,805,'GS')) p(squad_id,player_id,position)
  ON p.squad_id=t.squad_id
WHERE m.match_id >= 220000 AND ((m.season=2012 AND p.player_id=805) OR (m.season<>2012 AND p.player_id<>805));
INSERT INTO player_match_participation
SELECT player_id, match_id, season, round_number, squad_id, squad_name FROM regression_players;
INSERT INTO player_match_positions
SELECT player_id, match_id, season, round_number, squad_id, position FROM regression_players;
INSERT INTO player_match_stats
SELECT p.player_id, p.match_id, p.season, p.round_number, p.squad_id, p.squad_name, s.stat, s.value
FROM regression_players p CROSS JOIN LATERAL (VALUES
 ('goal1',goal1), ('goal2',goal2), ('goals',goal1+goal2),
 ('intercepts',CASE WHEN position='GK' THEN 3 ELSE 0 END),
 ('gain',CASE WHEN position='GK' THEN 5 ELSE 0 END),
 ('deflections',CASE WHEN position='GK' THEN 7 ELSE 0 END),
 ('goalAssists',CASE WHEN position='GS' THEN 6 ELSE 1 END),
 ('feeds',CASE WHEN position='GS' THEN 12 ELSE 2 END),
 ('penalties',CASE WHEN position='GK' THEN 12 ELSE 3 END),
 ('generalPlayTurnovers',3), ('netPoints',80+round_number)
) s(stat,value);
INSERT INTO player_period_stats
SELECT player_id, squad_id, squad_name, season, round_number, match_id, 1, stat, match_value
FROM player_match_stats WHERE player_id BETWEEN 801 AND 805;
-- Production also materializes player points per match, not per period.
INSERT INTO player_match_stats
SELECT player_id,match_id,season,round_number,squad_id,squad_name,'points',goal1+2*goal2
FROM regression_players;

-- Team goals are shots made; goal2 contributes two points to the match score.
INSERT INTO team_period_stats
SELECT t.squad_id,t.squad_name,m.season,m.round_number,m.match_id,1,s.stat,s.value
FROM matches m JOIN teams t ON t.squad_id IN (m.home_squad_id,m.away_squad_id)
CROSS JOIN LATERAL (SELECT CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END AS score) x
CROSS JOIN LATERAL (VALUES
 ('goals',score - CASE WHEN m.season >= 2020 THEN 3 ELSE 0 END),
 ('goal_from_zone1',score - CASE WHEN m.season >= 2020 THEN 6 ELSE 0 END),
 ('goal_from_zone2',CASE WHEN m.season >= 2020 THEN 3 ELSE 0 END),
 ('gain',10), ('deflections',14), ('intercepts',6), ('penalties',48),
 ('contactPenalties',32), ('obstructionPenalties',16),
 ('generalPlayTurnovers',12), ('turnoverHeld',2)
) s(stat,value)
WHERE m.match_id >= 220000;
-- Existing base matches already have team goals; fill zone totals using their scores.
INSERT INTO team_period_stats
SELECT t.squad_id,t.squad_name,m.season,m.round_number,m.match_id,1,s.stat,s.value
FROM matches m JOIN teams t ON t.squad_id IN (m.home_squad_id,m.away_squad_id)
JOIN (SELECT squad_id,match_id,sum(value_number) goals FROM team_period_stats WHERE stat='goals' GROUP BY squad_id,match_id) g
  ON g.squad_id=t.squad_id AND g.match_id=m.match_id
CROSS JOIN LATERAL (SELECT CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END AS score) x
CROSS JOIN LATERAL (VALUES ('goal_from_zone1',2*g.goals-score),('goal_from_zone2',score-g.goals),
 ('penalties',48),('contactPenalties',32),('obstructionPenalties',16),('generalPlayTurnovers',12),('turnoverHeld',2)) s(stat,value)
WHERE m.match_id IN (5001,5002);
INSERT INTO team_period_stats
SELECT squad_id,squad_name,season,round_number,match_id,1,'points',
  sum(value_number * CASE WHEN stat='goal_from_zone2' THEN 2 ELSE 1 END)
FROM team_period_stats WHERE stat IN ('goal_from_zone1','goal_from_zone2')
GROUP BY squad_id,squad_name,season,round_number,match_id;
INSERT INTO team_match_stats
SELECT squad_id,match_id,season,round_number,squad_name,stat,sum(value_number)
FROM team_period_stats p
WHERE NOT EXISTS (SELECT 1 FROM team_match_stats t WHERE t.squad_id=p.squad_id AND t.match_id=p.match_id AND t.stat=p.stat)
GROUP BY squad_id,match_id,season,round_number,squad_name,stat;

CREATE TABLE home_venue_impact_rows AS
SELECT m.match_id,m.season,m.competition_phase,m.round_number,m.venue_name,
  t.squad_id AS team_id,t.squad_name AS team_name,o.squad_id AS opponent_id,o.squad_name AS opponent_name,
  (t.squad_id=m.home_squad_id)::int AS is_home,
  CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END AS team_score,
  CASE WHEN t.squad_id=m.home_squad_id THEN m.away_score ELSE m.home_score END AS opponent_score,
  CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score-m.away_score ELSE m.away_score-m.home_score END AS margin,
  (CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score>m.away_score ELSE m.away_score>m.home_score END)::int AS won,
  (m.home_score=m.away_score)::int AS draw,
  coalesce(p.match_value,0) AS penalties_for,coalesce(op.match_value,0) AS penalties_against,
  coalesce(op.match_value,0)-coalesce(p.match_value,0) AS penalty_advantage
FROM matches m JOIN teams t ON t.squad_id IN (m.home_squad_id,m.away_squad_id)
JOIN teams o ON o.squad_id=CASE WHEN t.squad_id=m.home_squad_id THEN m.away_squad_id ELSE m.home_squad_id END
LEFT JOIN team_match_stats p ON p.match_id=m.match_id AND p.squad_id=t.squad_id AND p.stat='penalties'
LEFT JOIN team_match_stats op ON op.match_id=m.match_id AND op.squad_id=o.squad_id AND op.stat='penalties'
WHERE m.home_score IS NOT NULL AND m.away_score IS NOT NULL;
CREATE TABLE home_venue_breakdown_rows AS
SELECT h.match_id,h.season,h.competition_phase,h.round_number,h.venue_name,h.team_id,h.team_name,
 h.opponent_id,h.opponent_name,h.team_score,h.opponent_score,h.margin,h.won,h.draw,
 coalesce(max(t.match_value) FILTER (WHERE t.stat='generalPlayTurnovers'),0) AS generalplayturnovers,
 coalesce(max(t.match_value) FILTER (WHERE t.stat='turnoverHeld'),0) AS turnoverheld,
 coalesce(max(t.match_value) FILTER (WHERE t.stat='contactPenalties'),0) AS contactpenalties,
 coalesce(max(t.match_value) FILTER (WHERE t.stat='obstructionPenalties'),0) AS obstructionpenalties,
 coalesce(max(t.match_value) FILTER (WHERE t.stat='penalties'),0) AS penalties
FROM home_venue_impact_rows h LEFT JOIN team_match_stats t ON t.match_id=h.match_id AND t.squad_id=h.team_id
WHERE h.is_home=1
GROUP BY h.match_id,h.season,h.competition_phase,h.round_number,h.venue_name,h.team_id,h.team_name,
 h.opponent_id,h.opponent_name,h.team_score,h.opponent_score,h.margin,h.won,h.draw;

-- Synthetic scoreflow has symmetric timing; the 2012 matches have no coverage.
CREATE TABLE match_scoreflow_summary AS
SELECT h.match_id,h.season,1::int AS competition_id,h.competition_phase,h.round_number,m.game_number,
 h.team_id AS squad_id,h.opponent_id,h.is_home,h.won,
 CASE WHEN h.season<2017 THEN 0 WHEN h.won=1 THEN 1200 ELSE 2100 END AS seconds_leading,
 CASE WHEN h.season<2017 THEN 0 WHEN h.won=1 THEN 2100 ELSE 1200 END AS seconds_trailing,
 CASE WHEN h.season<2017 THEN 0 ELSE 300 END AS seconds_tied,
 CASE WHEN h.season<2017 THEN 0 ELSE 3600 END AS match_total_seconds,
 CASE WHEN h.season<2017 THEN 0 WHEN h.won=1 THEN 10 ELSE 5 END AS largest_lead_points,
 CASE WHEN h.season<2017 THEN 0 WHEN h.won=1 THEN 5 ELSE 10 END AS deepest_deficit_points,
 CASE WHEN h.season<2017 THEN 0 ELSE 2 END AS lead_changes,
 (h.season>=2017)::int AS match_has_scoreflow,
 CASE WHEN h.season<2017 THEN NULL WHEN h.won=1 THEN 0.5833 ELSE 0.3333 END AS trailing_share,
 CASE WHEN h.season>=2017 THEN h.won END AS trailed_most_of_match,
 CASE WHEN h.season>=2017 THEN h.won END AS comeback_win,
 CASE WHEN h.season>=2017 THEN h.won END AS won_trailing_most,
 CASE WHEN h.season<2017 THEN NULL WHEN h.won=1 THEN 5 ELSE 0 END AS comeback_deficit_points
FROM home_venue_impact_rows h JOIN matches m USING(match_id);

CREATE TABLE league_composition_summary AS
SELECT season,count(DISTINCT player_id)::int AS players_with_matches,
 count(DISTINCT player_id)::int AS players_with_birth_date,
 CASE WHEN season >= 2017 THEN count(DISTINCT player_id)::int END AS players_with_import_status,
 25.0::numeric AS average_player_age,2.0::numeric AS average_experience_seasons,
 21.0::numeric AS average_debut_age,CASE WHEN season >= 2017 THEN 0.0::numeric END AS import_share,
 1.0::numeric AS age_coverage_share,CASE WHEN season >= 2017 THEN 1.0::numeric END AS import_coverage_share
FROM player_match_participation GROUP BY season;
CREATE TABLE league_composition_debut_bands (season integer, age_band text, debut_count integer, debut_player_names text);
INSERT INTO league_composition_debut_bands VALUES (2012,'20–22',1,'Casey Shooter');

DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM team_period_stats t JOIN matches m USING(match_id)
   GROUP BY t.match_id,t.squad_id,m.home_squad_id,m.home_score,m.away_score
   HAVING sum(t.value_number) FILTER (WHERE t.stat='goal_from_zone1') + 2*sum(t.value_number) FILTER (WHERE t.stat='goal_from_zone2')
      IS DISTINCT FROM CASE WHEN t.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END
      OR sum(t.value_number) FILTER (WHERE t.stat='goals') IS DISTINCT FROM sum(t.value_number) FILTER (WHERE t.stat IN ('goal_from_zone1','goal_from_zone2'))) THEN
   RAISE EXCEPTION 'team goals and points do not reconcile';
 END IF;
 IF EXISTS (SELECT 1 FROM regression_players p JOIN matches m USING(match_id)
   GROUP BY p.match_id,p.squad_id,m.home_squad_id,m.home_score,m.away_score
   HAVING sum(p.goal1+2*p.goal2)>CASE WHEN p.squad_id=m.home_squad_id THEN m.home_score ELSE m.away_score END) THEN
   RAISE EXCEPTION 'player points exceed team score';
 END IF;
 IF EXISTS (SELECT 1 FROM match_scoreflow_summary h JOIN match_scoreflow_summary a USING(match_id)
   WHERE h.is_home=1 AND a.is_home=0 AND
     (h.seconds_leading<>a.seconds_trailing OR h.seconds_trailing<>a.seconds_leading OR
      h.seconds_leading+h.seconds_trailing+h.seconds_tied<>h.match_total_seconds)) THEN
   RAISE EXCEPTION 'scoreflow timing does not reconcile';
 END IF;
 IF EXISTS (SELECT 1 FROM matches m LEFT JOIN match_scoreflow_summary s USING(match_id)
   WHERE m.home_score IS NOT NULL AND m.away_score IS NOT NULL
   GROUP BY m.match_id HAVING count(s.match_id)<>2 OR sum(s.is_home)<>1) THEN
   RAISE EXCEPTION 'scoreflow does not cover both teams in every completed match';
 END IF;
END $$;
COMMIT;
