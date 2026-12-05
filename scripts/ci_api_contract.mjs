import assert from "node:assert/strict";

const baseUrl = (process.env.NETBALL_STATS_API_BASE_URL || "http://127.0.0.1:8000").replace(/\/$/, "");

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
assert.deepEqual(result.body.seasons, [2025, 2024]);
assert.deepEqual(result.body.teams.map((team) => team.squad_name), ["Desert Sparks", "Harbour Hawks"]);
assert.equal(result.body.build_mode, "ci-fixture");
assert.equal(result.body.telemetry.browser_enabled, false);
assert.ok(result.body.player_stats.includes("intercepts"));

result = await request("/players?limit=1");
assert.equal(result.response.status, 200);
assert.equal(result.body.data.length, 1);
assert.equal(result.body.data[0].player_name, "Alex Archer");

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

result = await request("/summary?season=not-a-season");
assert.equal(result.response.status, 400);
assert.match(result.body.error, /Invalid request parameters/i);

console.log("PostgreSQL API contract checks passed.");
