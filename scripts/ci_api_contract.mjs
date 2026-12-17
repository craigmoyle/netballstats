import assert from "node:assert/strict";

const baseUrl = (process.env.NETBALL_STATS_API_BASE_URL || "http://127.0.0.1:8000").replace(/\/$/, "");
// Optional isolated fixture overlay: one future season containing only unfinished matches.
const scheduledSeason = process.env.NETBALL_STATS_TEST_SCHEDULED_SEASON ? Number(process.env.NETBALL_STATS_TEST_SCHEDULED_SEASON) : null;
if (scheduledSeason !== null) assert.ok(Number.isInteger(scheduledSeason) && scheduledSeason > 2025);

async function request(path, options = {}) {
  const response = await fetch(`${baseUrl}${path}`, {
    ...options,
    headers: {
      Accept: "application/json",
      ...(options.body ? { "Content-Type": "application/json" } : {}),
      ...options.headers
    },
    signal: AbortSignal.timeout(15_000)
  });
  const text = await response.text();
  const body = text ? JSON.parse(text) : null;
  return { response, body };
}

let result = await request("/live");
assert.equal(result.response.status, 200);
assert.equal(result.body.status, "ok");

result = await request("/ready");
assert.equal(result.response.status, 200);
assert.equal(result.body.database, "ok");

result = await request("/meta");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.seasons, scheduledSeason ? [scheduledSeason, 2025, 2024] : [2025, 2024]);
assert.deepEqual(result.body.completed_seasons, [2025, 2024]);
assert.deepEqual(result.body.default_season, [scheduledSeason || 2025]);
assert.ok(result.body.builder_player_stats.includes("intercepts"));
assert.ok(!result.body.builder_player_stats.includes("minutesPlayed"), "Fallback metadata must not become observed stats.");
assert.deepEqual(result.body.teams.map((team) => team.squad_name), ["Desert Sparks", "Harbour Hawks"]);
assert.equal(result.body.build_mode, "ci-fixture");
assert.equal(result.body.telemetry.browser_enabled, false);
assert.ok(result.body.player_stats.includes("intercepts"));
assert.ok(!result.body.team_stats.includes("timeInPossession"));
assert.ok(!result.body.team_stats.includes("centrePassToGoalPerc"));
assert.ok(!result.body.player_stats.includes("centrePassToGoalPerc"));
assert.ok(!result.body.builder_player_stats.includes("centrePassToGoalPerc"));
for (const path of ["/team-leaders?stat=timeInPossession", "/team-game-highs?stat=centrePassToGoalPerc", "/competition-season-series?stat=timeInPossession", "/team-season-series?stat=centrePassToGoalPerc", "/player-leaders?stat=centrePassToGoalPerc"]) {
  result = await request(path);
  assert.equal(result.response.status, 400, path);
}
result = await request("/player-profile?player_id=1");
assert.equal(result.response.status, 200);
assert.ok(!result.body.available_stats.includes("centrePassToGoalPerc"));
assert.deepEqual(result.body.season_summaries.map((row) => [row.season, row.squad_names]), [
  [2025, ["Harbour Hawks"]], [2024, ["Harbour Hawks"]]
]);
result = await request("/player-profile?player_id=2");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.season_summaries.map((row) => [row.season, row.squad_names]), [
  [2025, ["Desert Sparks"]], [2024, ["Desert Sparks"]]
]);
result = await request("/query", { method: "POST", body: JSON.stringify({ builder_source: true, shape: "record", stat: "timeInPossession" }) });
assert.equal(result.response.status, 400);
for (const path of ["/query", "/query/parse"]) {
  for (const question of ["Which players have the highest percentage of goals in 2025?", "Which players have the highest per cent of goals in 2025?", "Which players have the highest ratio of goals in 2025?"]) {
    result = await request(path, { method: "POST", body: JSON.stringify({ question }) });
    assert.equal(result.response.status, 200);
    assert.equal(result.body.status, "unsupported");
    assert.ok(!result.body.rows?.length);
  }
}

result = await request("/players?limit=1");
assert.equal(result.response.status, 200);
assert.equal(result.body.data.length, 1);
assert.equal(result.body.data[0].player_name, "Alex Archer");
assert.deepEqual(new Set(result.body.data[0].alias_search_names.split(" ")), new Set(["alexarcher", "alexoneil"]));
result = await request("/players");
assert.equal(result.response.status, 200);
assert.equal(result.body.data.length, 2);
assert.deepEqual(new Set(result.body.data.find((player) => player.player_id === 1).alias_search_names.split(" ")), new Set(["alexarcher", "alexoneil"]));
assert.equal(result.body.data.find((player) => player.player_id === 2).alias_search_names, "tahliaturner");

for (const [name, id] of [["Alex Archer", 1], ["Tahlia Turner", 2]]) {
  result = await request(`/players?search=${encodeURIComponent(name)}`);
  assert.equal(result.response.status, 200);
  assert.deepEqual(result.body.data.map((player) => [player.player_id, player.player_name]), [[id, name]]);
  assert.deepEqual([result.body.data[0].games_played, result.body.data[0].first_season, result.body.data[0].last_season], [2, 2024, 2025]);
}

for (const search of ["Alex O'Neil", "alex o-neil", "Alex Oneil", "Alex O’Neil", "Alex O%Neil"]) {
  result = await request(`/api/players?search=${encodeURIComponent(search)}&limit=1`);
  assert.equal(result.response.status, 200);
  assert.deepEqual(result.body.data.map((player) => [player.player_id, player.player_name, player.games_played, player.first_season, player.last_season]), [
    [1, "Alex Archer", 2, 2024, 2025]
  ]);
}
// Alias search on the existing stats endpoint must work both across and within seasons.
for (const season of ["", "&season=2024", "&season=2025"]) {
  result = await request(`/player-leaders?stat=intercepts&search=O%27Neil${season}`);
  assert.equal(result.response.status, 200);
  assert.deepEqual(result.body.data.map((player) => player.player_id), [1]);
}
result = await request("/players?search=%25");
assert.equal(result.response.status, 400);
result = await request("/players?limit=2001");
assert.equal(result.response.status, 400);

// The base fixture includes school, club, mixed and unknown-source matches with
// extreme stats, plus a player who appears only in those excluded matches.
for (const prefix of ["", "/api"]) {
  const meta = await request(`${prefix}/international/meta`);
  assert.equal(meta.response.status, 200);
  assert.match(meta.response.headers.get("cache-control") || "", /\bno-store\b/i);
  assert.deepEqual(meta.body.seasons, [2024, 2023, 2022]);
  assert.equal(meta.body.match_count, 9);
  assert.equal(meta.body.nation_count, 3);
  assert.ok(!meta.body.player_stats.includes("scopeLeakStat"));
  assert.ok(meta.body.competitions.every((row) => !row.competition_name.startsWith("Fixture")));
  const matches = await request(`${prefix}/international/matches?limit=200`);
  assert.equal(matches.response.status, 200);
  assert.equal(matches.body.matches.length, 9);
  assert.ok(matches.body.matches.every((row) => row.match_id < 8891));
  assert.ok(matches.body.matches.every((row) => Number.isInteger(row.home_canonical_id) && Number.isInteger(row.away_canonical_id)));
  const filteredMatches = await request(`${prefix}/international/matches?season=2023&limit=200`);
  assert.equal(filteredMatches.response.status, 200);
  assert.ok(filteredMatches.body.matches.length > 0);
  assert.ok(filteredMatches.body.matches.every((row) => row.season === 2023 && row.match_id < 8891));
  const multiLeaders = await request(`${prefix}/international/leaders?type=player&stat=netPoints`);
  assert.equal(multiLeaders.response.status, 200);
  const multi = multiLeaders.body.leaders.find((row) => row.player_id === 9098);
  assert.ok(multi);
  assert.deepEqual([multi.total_value, multi.match_count, multi.squad_id, multi.squad_name], [12, 3, null, null]);
  const multiSeries = await request(`${prefix}/international/player-season-series?stat=netPoints`);
  assert.equal(multiSeries.response.status, 200);
  const multiSeason = multiSeries.body.data.find((row) => row.player_id === 9098 && row.season === 2023);
  assert.deepEqual([multiSeason.total_value, multiSeason.matches_played, multiSeason.squad_id, multiSeason.squad_name], [8, 2, null, null]);
  const multiQuery = await request(`${prefix}/international/query`, {
    method: "POST", body: JSON.stringify({ question: "Who had the most net points in 2023?" })
  });
  assert.equal(multiQuery.response.status, 200);
  const multiRow = multiQuery.body.rows.find((row) => row.player_id === 9098);
  assert.ok(multiRow);
  assert.deepEqual([multiRow.total_value, multiRow.squad_id, multiRow.team_name], [8, null, "Multiple nations"]);
  const players = await request(`${prefix}/international/players`);
  assert.equal(players.response.status, 200);
  assert.ok(!players.body.players.some((row) => row.player_id === 9099));
  const multiDirectory = players.body.players.find((row) => row.player_id === 9098);
  assert.deepEqual([multiDirectory.squad_name, multiDirectory.matches_played], ["Multiple nations", 3]);
  const search = await request(`${prefix}/international/players?search=Excluded`);
  assert.equal(search.response.status, 200);
  assert.deepEqual(search.body.players, []);
  const hiddenProfile = await request(`${prefix}/international/player-profile?player_id=9099`);
  assert.equal(hiddenProfile.response.status, 404);
  const profile = await request(`${prefix}/international/player-profile?player_id=9010`);
  assert.equal(profile.response.status, 200);
  assert.ok(!JSON.stringify(profile.body).includes("2031"));
  for (const endpoint of ["leaders?type=player&stat=goals", "leaders?type=team&stat=goals",
    "season-totals-series?stat=goals", "team-season-series?stat=goals", "player-season-series?stat=goals"]) {
    const scoped = await request(`${prefix}/international/${endpoint}`);
    assert.equal(scoped.response.status, 200, endpoint);
    assert.doesNotMatch(JSON.stringify(scoped.body), /9999|Excluded Player|Fixture (School|Club|Mixed)/, endpoint);
  }
  const query = await request(`${prefix}/international/query`, {
    method: "POST", body: JSON.stringify({ question: "Who has the most goals in the international archive?" })
  });
  assert.equal(query.response.status, 200);
  assert.ok(query.body.query_budget.used <= 3);
  assert.deepEqual(query.body.rows.map((row) => [row.player_id, row.total_value]), [[9010, 143]]);
  const getQuery = await request(`${prefix}/international/query?question=${encodeURIComponent("Who has the most goals in the international archive?")}`);
  assert.ok([404, 405].includes(getQuery.response.status));
  assert.equal(getQuery.body.rows, undefined);
  const emptyBodyQuery = await request(`${prefix}/international/query?question=${encodeURIComponent("Who has the most goals in the international archive?")}`, {
    method: "POST", body: "{}"
  });
  assert.equal(emptyBodyQuery.response.status, 400);
  assert.equal(emptyBodyQuery.body.rows, undefined);
}

result = await request("/international/players");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /verified matches only/i);
const legacyInternationalPlayer = result.body.players.find((player) => player.player_id === 9014);
assert.ok(legacyInternationalPlayer);
assert.equal(legacyInternationalPlayer.matches_played, 0);
assert.equal(legacyInternationalPlayer.squad_name ?? null, null);
const verifiedInternationalPlayer = result.body.players.find((player) => player.player_id === 9010);
assert.equal(verifiedInternationalPlayer.matches_played, 4);
assert.equal(verifiedInternationalPlayer.squad_name, "Australian Diamonds");
result = await request("/international/player-profile?player_id=9014");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.stats.career, []);
assert.deepEqual(result.body.stats.games_played, [0]);
assert.match(result.body.coverage_note, /verified matches only/i);
result = await request("/international/player-profile?player_id=9010");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.stats.season_teams.map((row) => [row.season, row.squad_id, row.squad_name, row.games, row.season_games]), [
  [2024, 901, "Australian Diamonds", 1, 1], [2023, 901, "Australian Diamonds", 2, 2], [2022, 901, "Australian Diamonds", 1, 1]
]);
result = await request("/international/leaders?type=player&stat=goals");
assert.equal(result.response.status, 200);
assert.equal(result.body.leaders.length, 1);
assert.match(result.body.coverage_note, /verified matches only/i);
assert.equal(result.body.leaders[0].total_value, 143);
assert.equal(result.body.leaders[0].match_count, 3);
assert.ok(Math.abs(result.body.leaders[0].average_value - 143 / 3) < 0.0001);
assert.equal(result.body.leaders[0].squad_id, 901);
assert.equal(result.body.leaders[0].squad_name, "Australian Diamonds");
const playerCareer = result.body.leaders[0];
result = await request("/international/leaders?type=player&stat=goals&stat_mode=average&seasons=2022,2023");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.leaders.map((row) => [row.player_id, row.total_value, row.match_count, row.average_value]), [[9010, 95, 2, 47.5]]);
result = await request("/international/leaders?type=team&stat=goals");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /verified team match stats/i);
assert.doesNotMatch(result.body.coverage_note, /separate team IDs.*omit matches/i);
assert.deepEqual(result.body.leaders.map((row) => [row.squad_id, row.total_value]), [[901, 194], [902, 121], [903, 60]]);
result = await request("/international/leaders?type=team&stat=points");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /recorded final match scores/i);
assert.deepEqual(result.body.leaders.map((row) => [row.squad_id, row.total_value]), [[901, 447], [903, 299], [902, 129]]);
result = await request("/international/meta");
assert.equal(result.response.status, 200);
assert.ok(result.body.team_stats.includes("goalShootingPercentage"));
assert.ok(!result.body.team_stats.includes("timeInPossession"));
assert.ok(!result.body.player_stats.includes("centrePassToGoalPerc"));
result = await request("/international/leaders?type=player&stat=centrePassToGoalPerc");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.leaders, []);
for (const mode of ["total", "average"]) {
  result = await request(`/international/leaders?type=team&stat=goalShootingPercentage&stat_mode=${mode}`);
  assert.equal(result.response.status, 200);
  assert.deepEqual(result.body.stat_mode, ["pooled"]);
  assert.match(result.body.coverage_note, /pools recorded goals and attempts/i);
  assert.deepEqual(result.body.leaders.map((row) => [row.squad_id, row.total_value, row.goals, row.attempts, row.match_count, row.rank]), [
    [903, 75, 60, 80, 1, 1], [901, 70.55, 194, 275, 3, 2], [902, 67.22, 121, 180, 2, 3]
  ]);
}
result = await request("/international/season-totals-series?stat=goalShootingPercentage&stat_mode=average");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /both teams have valid pairs/i);
assert.deepEqual(result.body.data.map((row) => [row.season, row.value, row.metric, row.goals, row.attempts, row.matches_played]), [
  [2022, 65.71, "pooled", 115, 175, 1], [2023, 69.44, "pooled", 125, 180, 1], [2024, 75, "pooled", 135, 180, 1]
]);
result = await request("/international/team-season-series?stat=goalShootingPercentage");
assert.equal(result.response.status, 200);
assert.ok(result.body.data.every((row) => row.metric === "pooled" && row.goals >= 0 && row.attempts > 0));
assert.deepEqual(result.body.data.map((row) => [row.season, row.squad_id, row.value]), [
  [2022, 901, 80], [2022, 902, 55], [2023, 901, 65], [2023, 903, 75], [2024, 901, 69], [2024, 902, 82.5]
]);
for (const endpoint of ["leaders?type=team&", "season-totals-series?", "team-season-series?"]) {
  for (const stat of ["centrePassToGoalPerc", "timeInPossession"]) {
    result = await request(`/international/${endpoint}stat=${stat}`);
    assert.equal(result.response.status, 400);
  }
}
result = await request("/international/player-season-series?stat=goals");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /verified matches only/i);
assert.deepEqual(result.body.data.map((row) => [row.squad_id, row.total_value]), [[901, 45], [901, 50], [901, 48]]);
assert.equal(new Set(result.body.data.map((row) => `${row.player_id}:${row.season}`)).size, result.body.data.length);
assert.equal(result.body.data.reduce((sum, row) => sum + row.total_value, 0), playerCareer.total_value);
assert.equal(result.body.data.reduce((sum, row) => sum + row.matches_played, 0), playerCareer.match_count);
result = await request("/international/season-totals-series?stat=goals");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /verified stats for both teams/i);
assert.deepEqual(result.body.data.map((row) => row.total_value), [115, 125, 135]);
result = await request("/international/team-season-series?stat=goals");
assert.equal(result.response.status, 200);
assert.match(result.body.coverage_note, /verified team match stats/i);
assert.deepEqual(result.body.data.map((row) => [row.season, row.squad_id, row.total_value]), [
  [2022, 901, 60], [2022, 902, 55], [2023, 901, 65], [2023, 903, 60], [2024, 901, 69], [2024, 902, 66]
]);
result = await request("/international/season-totals-series?stat=netPoints");
assert.equal(result.response.status, 200);
assert.deepEqual(result.body.data, []);
result = await request("/international/query", {
  method: "POST",
  body: JSON.stringify({ question: "Who has the most goals in the international archive?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.stat_label, "Goals");
assert.match(result.body.coverage_note, /verified matches only/i);
assert.deepEqual(result.body.rows.map((row) => [row.player_id, row.total_value]), [[9010, 143]]);
result = await request("/international/query", {
  method: "POST",
  body: JSON.stringify({ question: "Who has the most points in the international archive?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.status, "unsupported");
result = await request("/international/query", {
  method: "POST",
  body: JSON.stringify({ question: "Which team has the most points?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.intent_type, "team_leaders");
assert.equal(result.body.rows[0].total_value, 447);
assert.match(result.body.coverage_note, /recorded final match scores/i);
result = await request("/international/query", {
  method: "POST",
  body: JSON.stringify({ question: "Which team has the most wins against New Zealand?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.intent_type, "team_wins");
assert.match(result.body.coverage_note, /completed fixtures/i);
for (const question of ["Which team has the most wins against New Zealand and England?", "Who has the most goals for Australia and Atlantis?", "Who has the most goals in school matches?"]) {
  result = await request("/international/query", { method: "POST", body: JSON.stringify({ question }) });
  assert.equal(result.response.status, 200);
  assert.equal(result.body.status, "unsupported");
  assert.deepEqual(result.body.rows, []);
}
for (const question of ["Which team has the highest percentage of wins against New Zealand?", "Which team has the highest per cent of wins against New Zealand?", "Which team has the highest ratio of wins against New Zealand?"]) {
  result = await request("/international/query", { method: "POST", body: JSON.stringify({ question }) });
  assert.equal(result.response.status, 200);
  assert.equal(result.body.status, "unsupported");
  assert.deepEqual(result.body.rows, []);
}

result = await request("/summary?season=2025");
assert.equal(result.response.status, 200);
assert.equal(result.body.total_matches, 1);
assert.equal(result.body.total_teams, 2);
assert.equal(result.body.total_players, 2);
assert.equal(result.body.total_goals, 112);
assert.equal(result.body.build_mode, "ci-fixture");

result = await request("/query/parse", {
  method: "POST",
  body: JSON.stringify({ question: "Highest single-game intercepts all time" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.success, true);
assert.equal(result.body.shape, "record");
assert.equal(result.body.parsed.stat, "intercepts");

result = await request("/query", {
  method: "POST",
  body: JSON.stringify({
    builder_source: true,
    shape: "record",
    stat: "intercepts"
  })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.status, "supported");
assert.equal(result.body.intent_type, "record", JSON.stringify(result.body));
assert.equal(result.body.record.player, "Alex Archer");
assert.equal(result.body.record.value, 9);
assert.ok(Array.isArray(result.body.context));
assert.ok(result.body.context.length >= 2);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: [], question: "Is this malformed?" })
});
assert.equal(result.response.status, 400);
for (const question of ["Which team has the highest goal shooting percentage?", "Which team had the highest percentage of goals from gain?", "What was Australia's highest Goal Shooting % in a match?"]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", question }) });
  assert.equal(result.response.status, 200);
  assert.equal(result.body.action, "unsupported");
  assert.equal(result.body.reason, "percentage_not_supported_in_ask");
  assert.ok(result.body.query_budget.used <= 3);
  assert.deepEqual(result.body.rows, []);
}

// Standalone typed drafts use the same evidence executor without parsing prose.
const playerCountDraft = {
  shape: "threshold_count", entity: { type: "player", name: "Alex Archer" },
  measure: "points", comparator: ">=", threshold: 30, grain: "match", seasons: [2025],
  opponent: { type: "team", name: "Desert Sparks" }
};
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: playerCountDraft }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.action, "answer");
assert.equal(result.body.question, null);
assert.equal(result.body.query_budget.used, 2);
assert.equal(result.body.query_budget.maximum, 3);
assert.equal(result.body.plan[0].measure, "points");
assert.equal(result.body.parsed.ranking, null);
assert.equal(result.body.plan[0].entity.name, "Alex Archer");
assert.equal(result.body.plan[0].opponent.name, "Desert Sparks");
assert.deepEqual(result.body.scope.seasons, [2025]);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value]), [[5001, 31]]);

const winQuestion = "How many times did the Harbour Hawks beat the Desert Sparks in 2035?";
const winFirst = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", question: winQuestion }) });
assert.equal(winFirst.body.action, "clarify");
assert.deepEqual(winFirst.body.missing, ["season_not_in_archive"]);
assert.equal(winFirst.body.understood.shape, "team_wins");
assert.deepEqual(winFirst.body.understood.seasons, []);
const winBuilder = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", question: winQuestion, clarification_used: true, continuation: winFirst.body.continuation }) });
assert.equal(winBuilder.body.action, "builder");
assert.equal(winBuilder.body.builder_prefill.shape, "wins");
assert.equal(winBuilder.body.builder_prefill.question, winQuestion);
assert.deepEqual(winBuilder.body.builder_prefill.interpreted, winFirst.body.understood);
const winDraft = { shape: "team_wins", entity: { type: "team", name: "HAW" },
  opponent: { type: "team", name: "DSP" }, measure: "wins", seasons: [2024, 2025] };
let winToken = winBuilder.body.continuation;
for (const draft of [
  { ...winDraft, grain: "match" }, { ...winDraft, seasons: [2035] },
  { ...winDraft, measure: "private_measure_4d81" }, { ...winDraft, private_field_4d81: "private_value_4d81" },
  { ...winDraft, grain: "match" }
]) {
  const invalidBody = JSON.stringify({ domain: "domestic", draft, continuation: winToken });
  const invalid = await request("/ask", { method: "POST", body: invalidBody });
  assert.equal(invalid.response.status, 400, JSON.stringify(invalid.body));
  assert.match(invalid.body.error, /checked against the saved archive snapshot/i);
  assert.match(invalid.body.error, /current archive availability has not been verified/i);
  assert.deepEqual(invalid.body.query_budget, { used: 2, maximum: 3 });
  assert.equal(invalid.body.answer, undefined);
  assert.equal(invalid.body.rows, undefined);
  assert.doesNotMatch(JSON.stringify(invalid.body), /private_measure_4d81|private_field_4d81|private_value_4d81/);
  assert.match(invalid.body.continuation, /^[0-9a-f]{64}$/);
  assert.notEqual(invalid.body.continuation, winToken);
  assert.equal((await request("/ask", { method: "POST", body: invalidBody })).response.status, 400);
  winToken = invalid.body.continuation;
}
const winBody = JSON.stringify({ domain: "domestic", draft: winDraft, continuation: winToken });
const winAnswer = await request("/ask", { method: "POST", body: winBody });
assert.equal(winAnswer.response.status, 200, JSON.stringify(winAnswer.body));
assert.equal(winAnswer.body.action, "answer");
assert.equal(winAnswer.body.query_budget.used, 3);
assert.equal(winAnswer.body.summary.match_count, 2);
assert.equal(winAnswer.body.summary.recorded_match_count, 2);
assert.deepEqual(winAnswer.body.rows.map(row => [row.match_id, row.total_value]), [[5001, 58], [5002, 61]]);
assert.equal((await request("/ask", { method: "POST", body: winBody })).response.status, 400);
for (const draft of [
  { ...winDraft, ranking: "highest" }, { ...winDraft, grain: "match" },
  { ...winDraft, seasons: { kind: "all_available" } }, { ...winDraft, seasons: [2035] },
  { ...winDraft, opponent: { type: "team", name: "Hawks" } },
  { ...winDraft, measure: "team_match_score" }, { ...winDraft, venue: "home" }
]) {
  const invalid = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(invalid.response.status, 400, JSON.stringify(invalid.body));
  assert.equal(invalid.body.rows, undefined);
}
assert.equal((await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: winDraft }) })).response.status, 400);
assert.equal((await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: winDraft, clarification_used: false }) })).response.status, 400);

const groupDraft = { shape: "threshold_count", entity: { type: "players" }, measure: "intercepts",
  comparator: ">=", threshold: 5, grain: "match", seasons: [2025] };
for (const [domain, draft, matches, performances] of [
  ["domestic", groupDraft, 1, 2],
  ["international", { ...groupDraft, measure: "netPoints", threshold: 100, seasons: [2023] }, 1, 1]
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain, draft }) });
  assert.equal(result.response.status, 200, JSON.stringify(result.body));
  assert.equal(result.body.action, "answer");
  assert.equal(result.body.question, null);
  assert.deepEqual(result.body.plan[0].entity, { type: "players" });
  assert.equal(result.body.plan[0].grain, "player_match");
  assert.equal(result.body.parsed.comparison, ">=");
  assert.equal(result.body.parsed.threshold, draft.threshold);
  assert.equal(result.body.summary.match_count, matches);
  assert.equal(result.body.summary.performance_count, performances);
  assert.equal(result.body.rows.length, performances);
  assert.equal(result.body.query_budget.used, 2);
}
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: groupDraft, clarification_used: false }) });
assert.equal(result.response.status, 400);
for (const [domain, question, draft] of [
  ["domestic", "What was Alex Archer's intercepts?", groupDraft],
  ["international", "What was Liz Watson's netPoints in the Constellation Cup?", { ...groupDraft, measure: "netPoints", threshold: 100, seasons: [2023] }]
]) {
  const first = await request("/ask", { method: "POST", body: JSON.stringify({ domain, question }) });
  assert.equal(first.body.action, "clarify");
  const second = await request("/ask", { method: "POST", body: JSON.stringify({ domain, question, clarification_used: true, continuation: first.body.continuation }) });
  assert.equal(second.body.action, "builder");
  const body = JSON.stringify({ domain, draft, continuation: second.body.continuation });
  const third = await request("/ask", { method: "POST", body });
  assert.equal(third.response.status, 200, JSON.stringify(third.body));
  assert.equal(third.body.action, "answer");
  assert.equal(third.body.query_budget.used, 3);
  assert.equal(third.body.plan[0].grain, "player_match");
  const replay = await request("/ask", { method: "POST", body });
  assert.equal(replay.response.status, 400);
}
for (const draft of [
  { ...groupDraft, entity: { type: "players", name: "Alex Archer" } },
  { ...groupDraft, entity: { type: "players", id: 1 } },
  { ...groupDraft, opponent: { type: "team", name: "Sparks" } },
  { ...groupDraft, team_filter: { type: "team", name: "Sparks" } },
  { ...groupDraft, competition: "private'; DROP TABLE matches; --" },
  { ...groupDraft, season_window: { kind: "latest_available", count: 1 } },
  { ...groupDraft, seasons: { kind: "all_available" } },
  { ...groupDraft, measure: "minutesPlayed" },
  { ...groupDraft, measure: "deflections" },
  { ...groupDraft, threshold: 1.5 },
  { ...groupDraft, seasons: [2025, 2025] }
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(result.response.status, 400, JSON.stringify(result.body));
  assert.equal(result.body.query_budget.used, 1);
  assert.equal(result.body.rows, undefined);
  assert.ok(!JSON.stringify(result.body).includes("DROP TABLE"));
}
// Typed rankings preserve the public plan and parsed evidence schema used by the UI.
const rankingDraft = { shape: "leaderboard", entity: { type: "players" }, measure: "points", ranking: "highest",
  seasons: [2025], team_filter: { type: "team", name: "Harbour Hawks" } };
const combinationDraft = { shape: "combination", entity: { type: "players" },
  conditions: [{ measure: "points", comparator: ">=", threshold: 27 }, { measure: "intercepts", comparator: ">=", threshold: 5 }],
  logic: "AND", grain: "match", seasons: [2025] };
for (const [domain, question, draft] of [
  ["domestic", "What was Alex Archer's intercepts?", rankingDraft],
  ["domestic", "What was Alex Archer's intercepts?", combinationDraft],
  ["international", "What was Liz Watson's netPoints in the Constellation Cup?", { ...rankingDraft, measure: "netPoints", seasons: [2023], team_filter: { type: "team", name: "Australian Diamonds" } }],
  ["international", "What was Liz Watson's netPoints in the Constellation Cup?", { ...combinationDraft, conditions: [{ measure: "netPoints", comparator: ">=", threshold: 0 }, { measure: "intercepts", comparator: ">=", threshold: 0 }], seasons: [2023] }]
]) {
  const direct = await request("/ask", { method: "POST", body: JSON.stringify({ domain, draft }) });
  assert.equal(direct.response.status, 200, JSON.stringify(direct.body));
  assert.equal(direct.body.action, "answer");
  assert.equal(direct.body.question, null);
  assert.equal(direct.body.query_budget.used, 2);
  assert.equal(direct.body.plan[0].shape, draft.shape);
  assert.deepEqual(direct.body.plan[0].seasons, draft.seasons);
  if (draft.team_filter) assert.deepEqual(direct.body.plan[0].entity.team, draft.team_filter);
  if (draft.shape === "combination") {
    assert.equal(direct.body.plan[0].grain, "player_match");
    assert.equal(direct.body.plan[0].logic, "AND");
    assert.deepEqual(direct.body.parsed.conditions, draft.conditions);
    if (domain === "domestic") {
      assert.equal(direct.body.summary.match_count, 1);
      assert.equal(direct.body.summary.performance_count, 2);
      assert.deepEqual(direct.body.rows.map(row => row.points).sort((a, b) => a - b), [27, 31]);
    } else assert.equal(direct.body.summary.recorded_performance_count, 0);
  } else {
    assert.equal(direct.body.results[0].total_value, domain === "domestic" ? 31 : 101);
  }
  const first = await request("/ask", { method: "POST", body: JSON.stringify({ domain, question }) });
  const second = await request("/ask", { method: "POST", body: JSON.stringify({ domain, question, clarification_used: true, continuation: first.body.continuation }) });
  assert.equal(second.body.action, "builder");
  const body = JSON.stringify({ domain, draft, continuation: second.body.continuation });
  const answer = await request("/ask", { method: "POST", body });
  assert.equal(answer.response.status, 200, JSON.stringify(answer.body));
  assert.equal(answer.body.query_budget.used, 3);
  assert.deepEqual(answer.body.plan, direct.body.plan);
  assert.deepEqual(answer.body.summary, direct.body.summary);
  assert.equal((await request("/ask", { method: "POST", body })).response.status, 400);
}
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: {
  ...combinationDraft, conditions: [{ ...combinationDraft.conditions[0], threshold: Number.MAX_SAFE_INTEGER }, combinationDraft.conditions[1]]
} }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.parsed.conditions[0].threshold, Number.MAX_SAFE_INTEGER);
assert.equal(result.body.summary.performance_count, 0);
for (const draft of [
  { ...rankingDraft, team_filter: { type: "team", name: "Hawks" } },
  { ...rankingDraft, seasons: [2024, 2025] },
  { ...rankingDraft, opponent: { type: "team", name: "Desert Sparks" } },
  { ...rankingDraft, entity: { type: "teams" }, measure: "goals", team_filter: undefined },
  { ...combinationDraft, logic: "OR" },
  { ...combinationDraft, conditions: [combinationDraft.conditions[0], combinationDraft.conditions[0]] },
  { ...combinationDraft, conditions: [{ ...combinationDraft.conditions[0], threshold: 1.5 }, combinationDraft.conditions[1]] },
  { ...combinationDraft, conditions: [{ ...combinationDraft.conditions[0], position: "GS" }, combinationDraft.conditions[1]] },
  { ...combinationDraft, seasons: { kind: "all_available" } },
  { ...combinationDraft, competition: "private qualifier" }
]) {
  const invalid = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(invalid.response.status, 400, JSON.stringify(invalid.body));
  assert.equal(invalid.body.query_budget.used, 1);
  assert.equal(invalid.body.rows, undefined);
}

const trendDraft = { shape: "trend", entity: { type: "player", name: "A. Archer" },
  measure: "points", seasons: [2025, 2024], grain: "season" };
const comparisonDraft = { shape: "comparison", entities: [{ type: "team", name: "HAW" }],
  measure: "team_match_score", seasons: [2024, 2025], grain: "season", aggregation: "average" };
for (const draft of [trendDraft, comparisonDraft]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(result.response.status, 200, JSON.stringify(result.body));
  assert.equal(result.body.action, "answer");
  assert.equal(result.body.question, null);
  assert.equal(result.body.query_budget.used, 2);
  assert.deepEqual(result.body.scope.seasons, [2024, 2025]);
  assert.deepEqual(result.body.plan[0].seasons, [2024, 2025]);
  assert.equal(result.body.plan[0].shape, draft.shape);
  assert.equal(result.body.plan[0].grain, "season");
  if (draft.shape === "trend") {
    assert.deepEqual(result.body.plan[0].entity, { type: "player", name: "Alex Archer" });
    assert.deepEqual(result.body.seasonal_results.map((row) => row.total_value), [30, 31]);
  } else {
    assert.deepEqual(result.body.plan[0].entities, [{ type: "team", name: "Harbour Hawks" }]);
    assert.equal(result.body.plan[0].aggregation, "average");
    assert.deepEqual(result.body.seasonal_results.map((row) => row.total_value), [61, 58]);
  }
}
for (const draft of [
  { ...trendDraft, opponent: { type: "team", name: "Hawks" } },
  { ...trendDraft, seasons: [2024, 2024] },
  { ...trendDraft, entity: { type: "player", name: "Alex Archer", id: 1 } },
  { ...trendDraft, measure: "feeds" },
  { ...comparisonDraft, entities: [{ type: "team", name: "Hawks" }, { type: "player", name: "Alex Archer" }] },
  { ...comparisonDraft, seasons: [2024] },
  { ...comparisonDraft, aggregation: "sum" }
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(result.response.status, 400, JSON.stringify(result.body));
  assert.equal(result.body.query_budget.used, 1);
}
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: trendDraft }) });
assert.equal(result.response.status, 400);

if (scheduledSeason) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: { ...playerCountDraft, seasons: [scheduledSeason] } }) });
  assert.equal(result.response.status, 400);
  assert.equal(result.body.code, "unavailable");
  assert.equal(result.body.field, "seasons");
  assert.equal(result.body.error, "That season is not available in the archive.");
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: { ...playerCountDraft, seasons: { kind: "all_available" } } }) });
  assert.equal(result.response.status, 200);
  assert.deepEqual(result.body.scope.seasons, [2024, 2025]);
  assert.equal(result.body.query_budget.used, 2);
}

const teamRecordDraft = {
  shape: "match_record", entity: { type: "team", name: "Australian Diamonds" },
  measure: "team_match_score", ranking: "highest", season_window: { kind: "latest_available", count: 2 },
  opponent: { type: "team", name: "New Zealand" }, competition: "Constellation Cup"
};
result = await request("/api/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: teamRecordDraft }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.action, "answer");
assert.equal(result.body.question, null);
assert.equal(result.body.query_budget.used, 2);
assert.equal(result.body.query_budget.maximum, 3);
assert.equal(result.body.plan[0].measure, "team_match_score");
assert.deepEqual(result.body.scope.seasons, [2022, 2024]);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value]), [[8803, 72], [8801, 65]]);

const internationalWinsDraft = { shape: "team_wins", entity: { type: "team", name: "Diamonds" },
  opponent: { type: "team", name: "England" }, measure: "wins", seasons: [2022, 2023], competition: "Netball World Cup" };
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: internationalWinsDraft }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.query_budget.used, 2);
assert.equal(result.body.plan[0].entity.name, "Australian Diamonds");
assert.equal(result.body.scope.competition, "Netball World Cup");
assert.deepEqual(result.body.scope.seasons, [2022, 2023]);
assert.equal(result.body.summary.match_count, 7);
assert.equal(result.body.summary.recorded_match_count, 7);
assert.ok(result.body.rows.every(row => row.team_score > row.opponent_score));
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: { ...internationalWinsDraft, seasons: [2022] } }) });
assert.equal(result.response.status, 200);
assert.equal(result.body.summary.match_count, 0);
assert.equal(result.body.summary.recorded_match_count, 0);
assert.deepEqual(result.body.rows, []);
assert.match(result.body.answer, /no recorded/i);
const internationalTrendDraft = { shape: "trend", entity: { type: "team", name: "Diamonds" },
  measure: "intercepts", seasons: [2022, 2023], grain: "season" };
for (const draft of [
  { ...internationalWinsDraft, opponent: { type: "team", name: "AUS" } },
  { ...internationalWinsDraft, competition: "netball world cup" },
  { ...internationalWinsDraft, seasons: [2099] },
  { ...internationalWinsDraft, venue: "home" },
  { ...internationalTrendDraft, competition: "Netball World Cup" },
  { ...internationalTrendDraft, measure: "gain" },
  { ...internationalTrendDraft, seasons: [2099] },
  { ...internationalTrendDraft, opponent: { type: "team", name: "England" } }
]) {
  const invalid = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft }) });
  assert.equal(invalid.response.status, 400, JSON.stringify(invalid.body));
  assert.equal(invalid.body.query_budget.used, 1);
  assert.equal(invalid.body.rows, undefined);
}

const internationalComparisonDraft = {
  shape: "comparison", entities: [{ type: "team", name: "Diamonds" }, { type: "team", name: "England" }],
  measure: "team_match_score", seasons: [2023], grain: "season", aggregation: "total", competition: "Netball World Cup"
};
for (const aggregation of ["total", "average"]) {
  result = await request("/api/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: { ...internationalComparisonDraft, aggregation } }) });
  assert.equal(result.response.status, 200, JSON.stringify(result.body));
  assert.equal(result.body.action, "answer");
  assert.equal(result.body.question, null);
  assert.equal(result.body.query_budget.used, 2);
  assert.deepEqual(result.body.plan, [{ ...internationalComparisonDraft, aggregation,
    entities: [{ type: "team", name: "Australian Diamonds" }, { type: "team", name: "England" }] }]);
  assert.equal(result.body.scope.competition, "Netball World Cup");
  assert.deepEqual(result.body.scope.seasons, [2023]);
  assert.equal(result.body.parsed.stat, "points");
  assert.deepEqual(result.body.seasonal_results.map((row) => [row.entity_name, row.total_value, row.matches_played]),
    [["Australian Diamonds", 310, 7], ["England", 299, 7]]);
  assert.ok(Math.abs(result.body.seasonal_results[0].average_per_match - 310 / 7) < 0.0001);
  assert.ok(result.body.rows.some((row) => row.match_id === 8802 && row.squad_name === "Australian Diamonds" && row.total_value === 70));
}
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: { ...internationalComparisonDraft, seasons: [2022] } }) });
assert.equal(result.response.status, 200);
assert.equal(result.body.summary.match_count, 0);
assert.deepEqual(result.body.rows, []);
assert.deepEqual(result.body.seasonal_results, []);
assert.match(result.body.answer, /no recorded data/);
for (const draft of [
  { ...internationalComparisonDraft, entities: [internationalComparisonDraft.entities[0]] },
  { ...internationalComparisonDraft, entities: [internationalComparisonDraft.entities[0], { type: "team", name: "AUS" }] },
  { ...internationalComparisonDraft, entities: [{ type: "player", name: "Liz Watson" }, internationalComparisonDraft.entities[1]] },
  { ...internationalComparisonDraft, measure: "goals" },
  { ...internationalComparisonDraft, seasons: [2022, 2023] },
  { ...internationalComparisonDraft, seasons: [2099] },
  { ...internationalComparisonDraft, competition: "World Cup" },
  { ...internationalComparisonDraft, competition: "netball world cup" },
  { ...internationalComparisonDraft, opponent: { type: "team", name: "New Zealand" } },
  { ...internationalComparisonDraft, group_type: "teams" },
  { ...internationalComparisonDraft, second_score: "goals" }
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft }) });
  assert.equal(result.response.status, 400, JSON.stringify(result.body));
  assert.equal(result.body.query_budget.used, 1);
  assert.equal(result.body.rows, undefined);
}
for (const extra of [{ clarification_used: false }, { extra: "ignored" }]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: internationalComparisonDraft, ...extra }) });
  assert.equal(result.response.status, 400);
}
const internationalQuestion = "What was Liz Watson's netPoints in the Constellation Cup?";
const firstInternational = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", question: internationalQuestion }) });
assert.equal(firstInternational.body.action, "clarify");
const secondInternational = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", question: internationalQuestion, clarification_used: true, continuation: firstInternational.body.continuation }) });
assert.equal(secondInternational.body.action, "builder");
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: internationalComparisonDraft, continuation: secondInternational.body.continuation }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 3);
const replayInternational = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: internationalComparisonDraft, continuation: secondInternational.body.continuation }) });
assert.equal(replayInternational.response.status, 400);

const playerRecordDraft = {
  shape: "match_record", entity: { type: "player", name: "Liz Watson" },
  measure: "goals", ranking: "highest", seasons: { kind: "all_available" }
};
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: playerRecordDraft }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.action, "answer");
assert.equal(result.body.plan[0].measure, "goals");
assert.equal(result.body.rows[0].total_value, 50);
assert.equal(result.body.rows[0].match_id, 8802);
assert.equal(result.body.query_budget.used, 2);

const internationalCountDraft = {
  shape: "threshold_count", entity: { type: "player", name: "Liz Watson" },
  measure: "netPoints", comparator: "=", threshold: 0, grain: "match",
  season_window: { kind: "latest_available", count: 1 }, competition: "Netball World Cup",
  opponent: { type: "team", name: "England" }
};
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", draft: internationalCountDraft }) });
assert.equal(result.response.status, 200, JSON.stringify(result.body));
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 2);
assert.deepEqual(result.body.scope.seasons, [2023]);
assert.equal(result.body.summary.match_count, 1);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value]), [[8813, 0]]);

for (const [draft, field, error] of [
  [{ ...playerCountDraft, seasons: [2035] }, "seasons", "That season is not available in the archive."],
  [{ ...playerCountDraft, measure: "minutesPlayed" }, "measure", "That stat is not available in the archive."],
  [{ ...playerCountDraft, measure: "feeds" }, "measure", "That stat is not available in the archive."]
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft }) });
  assert.equal(result.response.status, 400);
  assert.equal(result.body.error, error);
  assert.equal(result.body.code, "unavailable");
  assert.equal(result.body.field, field);
  assert.equal(result.body.query_budget.used, 1);
}
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: {
  shape: "match_record", entity: { type: "team", name: "Harbour Hawks" }, measure: "intercepts", ranking: "highest", seasons: [2025]
} }) });
assert.equal(result.response.status, 400);
assert.equal(result.body.error, "That stat is not available in the archive.");
assert.equal(result.body.code, "invalid_value");
assert.equal(result.body.field, "measure");
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: { ...playerCountDraft, privateRequestText: 1 } }) });
assert.equal(result.response.status, 400);
assert.doesNotMatch(JSON.stringify(result.body), /privateRequestText/);

for (const body of [
  { domain: "domestic", question: "x", draft: playerCountDraft },
  { domain: "domestic", draft: playerCountDraft, clarification_used: true },
  { domain: "domestic", draft: playerCountDraft, continuation_token: "x" },
  { domain: "domestic", draft: { ...playerCountDraft, entity: { type: "team", name: "Harbour Hawks" } } },
  { domain: "domestic", draft: { ...playerCountDraft, extra: "ignored qualifier" } },
  { domain: "domestic", draft: { ...playerCountDraft, seasons: [2035] } },
  { domain: "international", draft: { ...playerRecordDraft, measure: "points" } },
  { domain: "international", draft: { ...playerRecordDraft, entity: { type: "team", name: "Australian Diamonds" }, measure: "goals" } }
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify(body) });
  assert.equal(result.response.status, 400, JSON.stringify(body));
}

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "domestic",
    question: "What was the Harbour Hawks' highest score in the past five years?"
  })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 2);
assert.equal(result.body.rows[0].measure, "team_match_score");
assert.equal(result.body.rows[0].total_value, 61);
assert.deepEqual(result.body.scope.seasons, [2024, 2025]);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "domestic",
    question: "How many times did Alex Archer record more than 100 netPoints in a game?"
  })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 2);
assert.equal(result.body.summary.match_count, 2);
assert.equal(result.body.rows.length, 2);
assert.ok(result.body.rows.every((row) => row.measure === "netPoints"));

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "domestic",
    question: "What was Alex Archer's highest points total in a match in 2025?"
  })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.rows[0].measure, "points");
assert.equal(result.body.rows[0].total_value, 31);
assert.equal(result.body.rows[0].match_id, 5001);
assert.deepEqual(result.body.scope.seasons, [2025]);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: "domestic", question: "What was Alex Archer's score?" })
});
assert.equal(result.body.action, "clarify");
assert.equal(result.body.missing[0], "scope");
const domesticContinuation = result.body.continuation;
assert.match(domesticContinuation, /^[0-9a-f]{64}$/);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "domestic",
    question: "What was Alex Archer's score?",
    clarification_used: true,
    continuation: domesticContinuation
  })
});
assert.equal(result.body.action, "builder");
assert.equal(result.body.query_budget.used, 2);
assert.notEqual(result.body.continuation, domesticContinuation);
assert.equal(result.body.builder_prefill.subject, "Alex Archer");
assert.equal(result.body.builder_prefill.stat, "points");
const builderContinuation = result.body.continuation;
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: playerCountDraft, continuation: builderContinuation }) });
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 3);
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: playerCountDraft, continuation: builderContinuation }) });
assert.equal(result.response.status, 400);
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", question: "x", clarification_used: true }) });
assert.equal(result.response.status, 400);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "international",
    question: "What was the Diamonds' highest match score in the past five years?"
  })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.rows[0].measure, "team_match_score");
assert.equal(result.body.rows[0].total_value, 72);
assert.deepEqual(result.body.scope.seasons, [2022, 2023, 2024]);
assert.match(result.body.scope.coverage, /senior women's national team catalogues/i);
assert.doesNotMatch(result.body.scope.coverage, /separate source IDs.*omit matches/i);
assert.doesNotMatch(result.body.scope.coverage, /participation metadata/);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "international",
    question: "How many times did Liz Watson record more than 100 netPoints in an international match?"
  })
});
assert.equal(result.body.action, "answer");
assert.equal(result.body.summary.match_count, 2);
assert.equal(result.body.summary.recorded_match_count, 4);
assert.deepEqual(result.body.rows.map((row) => row.match_id), [8803, 8802]);
assert.match(result.body.scope.coverage, /participation metadata.*incomplete/);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: "international", question: "How many times did Liz Watson record exactly 0 netPoints in a game?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.summary.match_count, 1);
assert.equal(result.body.summary.recorded_match_count, 4);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value]), [[8813, 0]]);
assert.match(result.body.scope.coverage, /participation metadata.*incomplete/);

// A legacy player participated, but zero-filled rows have no verified playerStats source.
for (const question of [
  "How many times did Legacy Player record exactly 0 netPoints in a game?",
  "What was Legacy Player's highest goals in a match?",
  "Which players had at least 0 net points and at least 0 intercepts in 2023?"
]) {
  result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "international", question }) });
  assert.equal(result.body.action, "answer", question);
  assert.equal(result.body.query_budget.used, 2, question);
  assert.equal(result.body.summary.match_count, 0, question);
  assert.deepEqual(result.body.rows, [], question);
  assert.match(result.body.scope.coverage, /legacy.*exclud/i, question);
}
result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: "international", question: "Which players recorded the most goals in 2023?" })
});
assert.equal(result.body.action, "answer");
assert.equal(result.body.results[0].player_name, "Liz Watson");
assert.equal(result.body.results[0].total_value, 50);
assert.ok(result.body.rows.every((row) => row.match_id !== 8812));
assert.match(result.body.scope.coverage, /legacy.*exclud/i);

for (const name of ["Mia Reserve", "Nina Unknown"]) {
  result = await request("/ask", {
    method: "POST",
    body: JSON.stringify({ domain: "international", question: `How many times did ${name} record exactly 0 netPoints in a game?` })
  });
  assert.equal(result.response.status, 200);
  assert.equal(result.body.action, "answer");
  assert.equal(result.body.summary.match_count, 0);
  assert.equal(result.body.summary.recorded_match_count, 0);
  assert.deepEqual(result.body.rows, []);
  assert.match(result.body.answer, /no recorded/i);
  assert.match(result.body.scope.coverage, /participation metadata.*incomplete/);
}

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: "international", question: "What was Liz Watson's highest netPoints in a match?" })
});
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.summary.match_count, 4);
assert.deepEqual(result.body.rows.map((row) => row.match_id), [8803, 8802, 8801, 8813]);
assert.match(result.body.scope.coverage, /participation metadata.*incomplete/);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "international",
    question: "What was Liz Watson's highest goals total in a match in 2023?"
  })
});
assert.equal(result.body.action, "answer");
assert.equal(result.body.rows[0].total_value, 50);
assert.equal(result.body.rows[0].round_number, 1);
assert.deepEqual(result.body.scope.seasons, [2023]);
assert.match(result.body.scope.coverage, /not every international fixture is covered/);
assert.equal("result_count" in result.body.rows[0], false);

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({
    domain: "domestic",
    question: "Find the teams with the biggest improvement in lowest turnovers, compare home and away, and show the matches behind it."
  })
});
assert.equal(result.body.action, "builder");
assert.equal(result.body.builder_prefill.stat, "generalPlayTurnovers");
assert.equal(result.body.builder_prefill.ranking, "lowest");

result = await request("/ask", {
  method: "POST",
  body: JSON.stringify({ domain: "domestic", question: "Who will win next season?" })
});
assert.equal(result.body.action, "unsupported");
assert.equal(result.body.rows.length, 0);

// Expected values below are taken directly from the fixture, not from another API endpoint.
async function ask(domain, question, extra = {}) {
  const { response, body } = await request("/ask", {
    method: "POST",
    body: JSON.stringify({ domain, question, ...extra })
  });
  assert.equal(response.status, 200, question);
  assert.ok(body.query_budget.used <= 2, question);
  return body;
}

for (const [phrase, comparator, matches] of [
  ["more than 30", ">", [5001]],
  ["at least 30", ">=", [5001, 5002]],
  ["fewer than 30", "<", []],
  ["at most 30", "<=", [5002]],
  ["exactly 30", "=", [5002]]
]) {
  const body = await ask("domestic", `How many times did Alex Archer score ${phrase} points?`);
  assert.equal(body.action, "answer", phrase);
  assert.equal(body.parsed.comparison, comparator, phrase);
  assert.equal(body.summary.match_count, matches.length, phrase);
  assert.deepEqual(body.rows.map((row) => row.match_id), matches, phrase);
  assert.ok(body.rows.every((row) => row.measure === "points"), phrase);
}

result = { body: await ask("domestic", "What was Alex Archer's highest goals total in a match in 2025?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.rows[0].measure, "goals");
assert.equal(result.body.rows[0].total_value, 28); // 25 one-point goals + 3 super shots, not 31 points.

result = { body: await ask("domestic", "What was the Harbour Hawks' highest score against Desert Sparks in 2025?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.rows[0].measure, "team_match_score");
assert.equal(result.body.rows[0].total_value, 58); // Match score, not the 55 team goals in the fixture.
assert.equal(result.body.rows[0].match_id, 5001);
assert.equal(result.body.scope.opponent, "Desert Sparks");
assert.deepEqual(result.body.scope.seasons, [2025]);

result = { body: await ask("domestic", "Which players for Harbour Hawks had the highest intercepts in a match in 2025?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.scope.team, "Harbour Hawks");
assert.deepEqual(result.body.scope.seasons, [2025]);
assert.deepEqual(result.body.rows.map((row) => [row.player_name, row.match_id, row.total_value]), [["Alex Archer", 5001, 9]]);

result = { body: await ask("international", "What was Liz Watson's highest netPoints in a match against New Zealand in 2022?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.scope.opponent, "New Zealand");
assert.deepEqual(result.body.scope.seasons, [2022]);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value, row.opponent]), [[8801, 99, "New Zealand"]]);
assert.match(result.body.scope.coverage, /not every international fixture is covered/);

result = { body: await ask("international", "How many times did Liz Watson record at most 101 netPoints against New Zealand in an international match?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.parsed.comparison, "<=");
assert.equal(result.body.scope.opponent, "New Zealand");
assert.equal(result.body.summary.match_count, 1);
assert.deepEqual(result.body.rows.map((row) => row.match_id), [8801]);

result = { body: await ask("international", "What was the Diamonds' highest score in the past two years of the Constellation Cup?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.scope.competition, "Constellation Cup");
assert.deepEqual(result.body.scope.seasons, [2022, 2024]); // 2023 exists in the archive, but not in this competition.
assert.equal(result.body.query_budget.used, 2);
assert.deepEqual(result.body.rows.map((row) => [row.match_id, row.total_value]), [[8803, 72], [8801, 65]]);

const clarification = await ask("international", "What was Liz Watson's netPoints in the Constellation Cup?");
assert.equal(clarification.action, "clarify");
assert.equal(clarification.query_budget.used, 1);
const followup = await ask("international", "What was Liz Watson's highest netPoints in a match in the last two seasons of the Constellation Cup?", { clarification_used: true, continuation: clarification.continuation });
assert.equal(followup.action, "answer");
assert.equal(followup.query_budget.used, 2);
assert.equal(followup.query_budget.maximum, 3);
assert.deepEqual(followup.scope.seasons, [2022, 2024]);
assert.deepEqual(followup.rows.map((row) => row.match_id), [8803, 8801]);

for (const [question, seasons, matches] of [
  ["What was Liz Watson's highest netPoints in a match in the Constellation Cup?", [2022, 2024], [8803, 8801]],
  ["What was Liz Watson's highest netPoints in a match in the last season of the Constellation Cup?", [2024], [8803]],
  ["What was Liz Watson's highest netPoints in a match in the 2022 Constellation Cup?", [2022], [8801]],
  ["How many times did Liz Watson record more than 100 netPoints in a game in the Constellation Cup?", [2022, 2024], [8803]]
]) {
  const body = await ask("international", question);
  assert.equal(body.action, "answer", question);
  assert.equal(body.query_budget.used, 2, question);
  assert.equal(body.scope.competition, "Constellation Cup", question);
  assert.deepEqual(body.scope.seasons, seasons, question);
  assert.deepEqual(body.rows.map((row) => row.match_id), matches, question);
}

result = { body: await ask("international", "What was the Diamonds' highest score against New Zealand in the World Cup?") };
assert.equal(result.body.action, "answer");
assert.equal(result.body.scope.competition, "Netball World Cup");
assert.equal(result.body.scope.opponent, "New Zealand");
assert.deepEqual(result.body.scope.seasons, [2023]);
assert.equal(result.body.summary.match_count, 0);
assert.deepEqual(result.body.rows, []);
assert.match(result.body.answer, /No matching/i);

for (const [domain, question, missing] of [
  ["domestic", "What was Jane Doe's highest netPoints in a match?", "entity"],
  ["domestic", "What was Alex Archer's highest netPoints against Mystery United in 2025?", "opponent"],
  ["domestic", "What was the Harbour Hawks' highest score in 2035?", "season_not_in_archive"],
  ["domestic", "What was the Harbour Hawks' highest goals total in a match in 2025?", "measure"],
  ["international", "What was the Diamonds' highest goals total in a match in 2023?", "measure"]
]) {
  const body = await ask(domain, question);
  assert.equal(body.action, "clarify", question);
  assert.equal(body.missing[0], missing, question);
  assert.equal(body.query_budget.used, 1, question);
  assert.deepEqual(body.rows, [], question);
}

const comparisonQuestion = "Compare Alex Archer and Tahlia Turner netPoints by season in 2024 and 2025.";
result = { body: await ask("domestic", comparisonQuestion) };
assert.equal(result.body.action, "builder");
assert.deepEqual(result.body.rows, []);
assert.equal(result.body.builder_prefill.domain, "domestic");
assert.equal(result.body.builder_prefill.shape, "comparison");
assert.deepEqual(result.body.builder_prefill.subjects, ["Alex Archer", "Tahlia Turner"]);
assert.equal(result.body.builder_prefill.stat, "netPoints");
assert.deepEqual(result.body.builder_prefill.seasons, [2024, 2025]);
assert.equal(result.body.builder_prefill.question, comparisonQuestion);

const privateClarification = "What was Alex Archer's intercepts?";
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", question: privateClarification }) });
assert.equal(result.body.action, "clarify");
assert.equal(result.body.query_budget.used, 1);
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", question: privateClarification, clarification_used: true, continuation: result.body.continuation }) });
assert.equal(result.body.action, "builder");
assert.equal(result.body.query_budget.used, 2);
result = await request("/ask", { method: "POST", body: JSON.stringify({ domain: "domestic", draft: trendDraft, continuation: result.body.continuation }) });
assert.equal(result.response.status, 200);
assert.equal(result.body.action, "answer");
assert.equal(result.body.query_budget.used, 3);
assert.equal(result.body.question, null);
assert.ok(!JSON.stringify(result.body).includes(privateClarification));
assert.deepEqual(result.body.scope.seasons, [2024, 2025]);

const teamThreshold = "How many times did the Diamonds score at least 70 points against England in the World Cup?";
result = { body: await ask("international", teamThreshold) };
assert.equal(result.body.action, "builder");
assert.equal(result.body.builder_prefill.domain, "international");
assert.equal(result.body.builder_prefill.subject, "Australian Diamonds");
assert.equal(result.body.builder_prefill.opponent.name, "England");
assert.equal(result.body.builder_prefill.competition, "Netball World Cup");
assert.deepEqual(result.body.builder_prefill.filters, [{ stat: "points", operator: ">=", threshold: 70 }]);
assert.equal(result.body.builder_prefill.question, teamThreshold);
assert.deepEqual(result.body.rows, []);

result = { body: await ask("international", "Show the Diamonds' score trend in the past two years of the Constellation Cup.") };
assert.equal(result.body.action, "builder");
assert.equal(result.body.builder_prefill.domain, "international");
assert.equal(result.body.builder_prefill.subject, "Australian Diamonds");
assert.equal(result.body.builder_prefill.competition, "Constellation Cup");
assert.deepEqual(result.body.builder_prefill.seasons, [2022, 2024]);
assert.deepEqual(result.body.builder_prefill.season_window, { kind: "latest_available", count: 2 });

result = { body: await ask("international", "What was Liz Watson's highest points total in a match in 2023?") };
assert.equal(result.body.action, "builder"); // International points are not interchangeable with goals.
assert.equal(result.body.builder_prefill.domain, "international");
assert.equal(result.body.builder_prefill.subject, "Liz Watson");
assert.equal(result.body.builder_prefill.stat, "points");
assert.deepEqual(result.body.builder_prefill.seasons, [2023]);
assert.deepEqual(result.body.rows, []);

result = await request("/summary?season=not-a-season");
assert.equal(result.response.status, 400);
assert.match(result.body.error, /Invalid request parameters/i);

// Optional second isolated fixture has no match_status column, a scored 2026 match,
// and an unscored 2027 fixture. The catalog admits the former but not the latter.
if (process.env.NETBALL_STATS_TEST_LEGACY_API_BASE_URL) {
  const legacyBase = process.env.NETBALL_STATS_TEST_LEGACY_API_BASE_URL.replace(/\/$/, "");
  const meta = await (await fetch(`${legacyBase}/meta`, { signal: AbortSignal.timeout(15_000) })).json();
  assert.deepEqual(meta.seasons, [2027, 2026, 2025, 2024]);
  assert.deepEqual(meta.completed_seasons, [2026, 2025, 2024]);
  const draft = { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "intercepts", ranking: "highest", seasons: [2026] };
  const legacyAsk = (value) => fetch(`${legacyBase}/ask`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ domain: "domestic", draft: value }), signal: AbortSignal.timeout(15_000) });
  let response = await legacyAsk(draft);
  assert.equal(response.status, 200);
  assert.equal((await response.json()).action, "builder"); // Evidence refuses unknown status.
  response = await legacyAsk({ ...draft, seasons: [2027] });
  assert.equal(response.status, 400);
  const rejected = await response.json();
  assert.equal(rejected.code, "unavailable");
  assert.equal(rejected.field, "seasons");
}

console.log("PostgreSQL API contract checks passed.");
