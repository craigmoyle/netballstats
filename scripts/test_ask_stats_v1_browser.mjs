#!/usr/bin/env node
// Live DOM acceptance; fixture values are synthetic, never obtained from the response.
// Build dist, start the disposable overlay API (docs/ask-stats-fixture.md), then run:
// NETBALL_STATS_API_BASE_URL=http://127.0.0.1:18089 node scripts/test_ask_stats_v1_browser.mjs
import assert from "node:assert/strict";
import { createReadStream, readFileSync } from "node:fs";
import { stat } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const dist = path.join(root, "dist");
const jsonl = (file) => readFileSync(path.join(root, "scripts/fixtures", file), "utf8")
  .split(/\r?\n/).filter((line) => line.trim()).map((line) => JSON.parse(line));
const corpus = jsonl("ask-stats-v1.jsonl");
const results = jsonl("ask-stats-v1-results.jsonl");
const expectedById = new Map(results.map((entry) => [entry.id, entry]));
assert.equal(corpus.length, 48);
assert.equal(new Set(corpus.map((entry) => entry.id)).size, 48);
assert.equal(expectedById.size, 48);
for (const c of corpus) assert.equal(expectedById.get(c.id)?.action, c.expected.action, `${c.id}: fixture action`);

const anchors = {
  D01: [["Melbourne Vixens", 80]], D02: [["Melbourne Vixens", 80]], D03: [["Liz Watson", 3]],
  D04: [[null, 2]], D05: [["Liz Watson", 10]], D06: [["Sunshine Coast Lightning", 8]],
  D07: [["Melbourne Vixens", 2]], D08: [["Grace Nweke", 50]], D09: [["Liz Watson", 35]],
  D10: [["Sunshine Coast Lightning", 240]], D11: [[null, 1]], D12: [["Melbourne Vixens", 2]],
  D13: [["West Coast Fever", 48]], D14: [["Grace Nweke", 45]], D15: [["Melbourne Vixens", 1]],
  D16: [["NSW Swifts", 72.5]], I01: [["Australian Diamonds", 78]], I02: [["Australian Diamonds", 75]],
  I03: [["Liz Watson", 2]], I04: [["Liz Watson", 26]], I05: [["Australian Diamonds", 1]],
  I06: [["Liz Watson", 50]], I07: [["New Zealand", 40]], I08: [["Australian Diamonds", 16]],
  I09: [["Jane Smith", 115]], I10: [["Australian Diamonds", 385], ["England", 299]]
};
const entityNames = { 11001: "Liz Watson", 11002: "Grace Nweke", 1101: "Melbourne Vixens", 1105: "Sunshine Coast Lightning", 1102: "NSW Swifts", 901: "Australian Diamonds", 903: "England" };
// Independent expectations from the disposable SQL overlay; leaderboard totals are sums, not averages.
const turnoverDraft = { shape: "leaderboard", entity: { type: "teams" }, measure: "generalPlayTurnovers", ranking: "lowest", seasons: [2025] };
const handoffs = {
  B01: { draft: turnoverDraft, first: { squad_name: "Sunshine Coast Lightning", total_value: 8 }, evidence: [{ match_id: 11425, squad_name: "Sunshine Coast Lightning", total_value: 8 }] },
  B02: { draft: { shape: "trend", entity: { type: "player", name: "Liz Watson" }, measure: "feeds", grain: "season", seasons: [2023, 2024, 2025] },
    summary: { match_count: 5 }, seasonal: [
      { entity_id: 11001, season: 2023, total_value: 24, matches_played: 1, average_per_match: 24 },
      { entity_id: 11001, season: 2024, total_value: 50, matches_played: 2, average_per_match: 25 },
      { entity_id: 11001, season: 2025, total_value: 47, matches_played: 2, average_per_match: 23.5 }
    ], evidence: [
      { match_id: 11023, player_name: "Liz Watson", total_value: 24 },
      { match_id: 11024, player_name: "Liz Watson", total_value: 30 },
      { match_id: 11124, player_name: "Liz Watson", total_value: 20 },
      { match_id: 11025, player_name: "Liz Watson", total_value: 32 },
      { match_id: 11125, player_name: "Liz Watson", total_value: 15 }
    ], omitted: [/netPoints/i, /improved each year/i, /three best matches/i] },
  B03: { draft: { shape: "leaderboard", entity: { type: "players" }, measure: "goalAssists", ranking: "highest", seasons: [2023], team_filter: { type: "team", name: "Australian Diamonds" } },
    plan: { shape: "leaderboard", entity: { type: "players", team: { type: "team", name: "Australian Diamonds" } }, measure: "goalAssists", ranking: "highest", seasons: [2023] },
    first: { player_name: "Liz Watson", total_value: 26 }, evidence: [{ match_id: 8802, player_name: "Liz Watson", total_value: 15 }, { match_id: 19023, player_name: "Liz Watson", total_value: 11 }] },
  B04: { draft: { shape: "trend", entity: { type: "team", name: "Melbourne Vixens" }, measure: "team_match_score", grain: "season", seasons: [2024, 2025] },
    summary: { match_count: 6 }, seasonal: [
      { entity_id: 1101, season: 2024, total_value: 195, matches_played: 3, average_per_match: 65 },
      { entity_id: 1101, season: 2025, total_value: 230, matches_played: 3 }
    ], evidence: [
      { match_id: 11024, squad_name: "Melbourne Vixens", total_value: 70 },
      { match_id: 11124, squad_name: "Melbourne Vixens", total_value: 70 },
      { match_id: 11224, squad_name: "Melbourne Vixens", total_value: 55 },
      { match_id: 11025, squad_name: "Melbourne Vixens", total_value: 75 },
      { match_id: 11125, squad_name: "Melbourne Vixens", total_value: 80 },
      { match_id: 11225, squad_name: "Melbourne Vixens", total_value: 75 }
    ], omitted: [/quarter/i, /venue/i, /opponent/i, /explain the biggest change/i] },
  B05: { draft: turnoverDraft, first: { squad_name: "Sunshine Coast Lightning", total_value: 8 }, evidence: [{ match_id: 11425, squad_name: "Sunshine Coast Lightning", total_value: 8 }] },
  B06: { draft: { shape: "leaderboard", entity: { type: "players" }, measure: "goals", ranking: "highest", seasons: [2023] },
    first: { player_name: "Liz Watson", total_value: 50 }, evidence: [{ match_id: 8802, player_name: "Liz Watson", total_value: 50 }] }
};
// Re-run B03 with independent typed international team replacements.
const internationalTeamHandoffs = [
  { draft: { shape: "trend", entity: { type: "team", name: "Australian Diamonds" }, measure: "intercepts", seasons: [2022, 2023], grain: "season" },
    summary: { match_count: 2 }, seasonal: [{ entity_id: 901, season: 2022, total_value: 13, matches_played: 1 }, { entity_id: 901, season: 2023, total_value: 14, matches_played: 1 }],
    evidence: [{ match_id: 19022, squad_name: "Australian Diamonds", total_value: 13 }, { match_id: 19023, squad_name: "Australian Diamonds", total_value: 14 }] },
  ...[undefined, "Netball World Cup"].map((competition) => ({
    draft: { shape: "team_wins", entity: { type: "team", name: "Australian Diamonds" }, opponent: { type: "team", name: "New Zealand" }, measure: "wins", seasons: competition ? [2023] : [2023, 2024], ...(competition ? { competition } : {}) },
    summary: { match_count: competition ? 1 : 3, recorded_match_count: competition ? 1 : 3 },
    evidence: [{ match_id: 19023, squad_name: "Australian Diamonds", opponent: "New Zealand", competition_name: "Netball World Cup", total_value: 75 },
      ...(!competition ? [
        { match_id: 19024, squad_name: "Australian Diamonds", opponent: "New Zealand", competition_name: "Constellation Cup", total_value: 71 },
        { match_id: 8803, squad_name: "Australian Diamonds", opponent: "New Zealand", competition_name: "Constellation Cup", total_value: 72 }
      ] : [])]
  }))
];
const coveragePattern = /(?:selected|partial|limited)\s+(?:international\s+)?(?:catalog(?:ue)?s?|coverage|fixtures?|matches?)|(?:not (?:every|all)|only some)\s+(?:international\s+)?(?:fixtures?|matches?)|international\s+(?:catalog(?:ue)?s?|coverage|fixtures?|matches?)\s+(?:is|are)\s+(?:partial|limited|incomplete)/i;

function checkHeadline(text, cases, shape) {
  const clauses = text.split(/[;!?\n]|\.(?!\d)/);
  for (const [subject, value] of cases) {
    const number = `(?<![\\d.])${String(value).replace(".", "\\.")}(?!\\d|\\.\\d)`;
    const fact = new RegExp(["threshold_count", "team_wins", "combination"].includes(shape)
      ? `${number}\\s+(?:of\\s+\\d+|matches?\\b|wins?\\b|performances?\\b)`
      : `(?:\\b(?:was|were|scored|total|average)\\s*:?\\s*${number}|${number}\\s+(?:points|goals|intercepts|feeds|turnovers|netpoints|goal assists|gains?)\\b)`, "i");
    assert.ok(clauses.some((clause) => (!subject || clause.toLowerCase().includes(subject.toLowerCase())) && fact.test(clause)), `headline missing fixture fact ${subject ?? "count"}: ${value}`);
  }
}
function hasRow(rows, cells) {
  return rows.some((row) => Object.entries(cells).every(([key, value]) => row[key] === String(value)));
}
function containsExpected(actual, expected) {
  if (Array.isArray(expected)) return Array.isArray(actual) && actual.length === expected.length && expected.every((value, i) => containsExpected(actual[i], value));
  if (expected && typeof expected === "object") return actual && typeof actual === "object" && Object.entries(expected).every(([key, value]) => containsExpected(actual[key], value));
  return actual === expected;
}
function checkSeasonal(actual, expected) {
  assert.ok(Array.isArray(actual), "missing seasonal results");
  assert.equal(actual.length, expected.length, "seasonal result count");
  for (const row of expected) assert.ok(actual.some((item) => containsExpected(item, row)), `missing seasonal result for ${row.season}`);
}
if (process.argv.includes("--self-test")) {
  checkHeadline("Melbourne Vixens scored 80 points.", anchors.D01, "match_record");
  checkHeadline("Sunshine Coast Lightning had the lowest recorded turnovers total: 8 in 1 recorded match.", [["Sunshine Coast Lightning", 8]], "leaderboard");
  checkHeadline("3 of 3 recorded performances met the requested conditions.", [[null, 3]], "combination");
  assert.throws(() => checkHeadline("Melbourne Vixens scored 180 points.", anchors.D01, "match_record"));
  assert.ok(hasRow([{ "Match ID": "11125", Points: "80" }], { "Match ID": 11125, Points: 80 }));
  assert.ok(!hasRow([{ "Match ID": "11125", Points: "79" }], { "Match ID": 11125, Points: 80 }));
  assert.ok(containsExpected({ type: "team", name: "Melbourne Vixens", id: 1101 }, { type: "team", name: "Melbourne Vixens" }));
  assert.ok(!containsExpected({ type: "team", name: "NSW Swifts" }, { type: "team", name: "Melbourne Vixens" }));
  assert.deepEqual(Object.keys(handoffs), ["B01", "B02", "B03", "B04", "B05", "B06"]);
  assert.ok(containsExpected(handoffs.B02.seasonal[1], { season: 2024, total_value: 50, matches_played: 2 }));
  assert.ok(!containsExpected(handoffs.B02.seasonal[1], { season: 2024, total_value: 51 }));
  assert.ok(containsExpected(handoffs.B04.evidence[0], { match_id: 11024, total_value: 70 }));
  assert.ok(!containsExpected(handoffs.B04.evidence[0], { match_id: 11024, total_value: 71 }));
  checkSeasonal(handoffs.B02.seasonal, handoffs.B02.seasonal);
  assert.throws(() => checkSeasonal(handoffs.B02.seasonal.slice(1), handoffs.B02.seasonal));
  assert.throws(() => checkSeasonal(handoffs.B04.seasonal.map((row) => ({ ...row, total_value: row.total_value + 1 })), handoffs.B04.seasonal));
  assert.equal(handoffs.B06.draft.shape, "leaderboard");
  assert.ok(!Object.hasOwn(handoffs.B06.draft, "aggregation"));
  assert.deepEqual(internationalTeamHandoffs.map((item) => item.draft.shape), ["trend", "team_wins", "team_wins"]);
  assert.ok(!Object.hasOwn(internationalTeamHandoffs[1].draft, "competition"));
  assert.equal(internationalTeamHandoffs[2].draft.competition, "Netball World Cup");
  console.log("Browser fixture and assertion self-tests passed.");
  process.exit(0);
}

// Require an explicit loopback API: this suite is for a disposable synthetic database only.
assert.ok(process.env.NETBALL_STATS_API_BASE_URL, "Set NETBALL_STATS_API_BASE_URL to the disposable fixture API.");
const api = new URL(process.env.NETBALL_STATS_API_BASE_URL);
assert.ok(api.protocol === "http:" && ["127.0.0.1", "localhost", "[::1]"].includes(api.hostname) && !api.username && !api.password && (api.pathname === "/" || api.pathname === ""), "API must be an explicit loopback HTTP origin.");
const types = { ".css": "text/css", ".html": "text/html", ".js": "text/javascript", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const server = http.createServer(async (req, res) => {
  // Exercise the real browser telemetry sender without writing telemetry to the fixture API.
  if (req.url === "/api/telemetry") { req.resume(); req.on("end", () => res.writeHead(204).end()); return; }
  if (req.url.startsWith("/api/")) {
    const upstream = http.request({ hostname: api.hostname.replace(/^\[|\]$/g, ""), port: api.port || 80, method: req.method, path: req.url, headers: req.headers, agent: false }, (response) => {
      res.writeHead(response.statusCode || 502, response.headers);
      response.pipe(res);
    });
    upstream.on("error", () => { if (!res.headersSent) res.writeHead(502); res.end(); });
    res.on("close", () => { if (!res.writableEnded) upstream.destroy(); });
    req.pipe(upstream);
    return;
  }
  try {
    const pathname = decodeURIComponent(new URL(req.url, "http://local.test").pathname);
    let file = path.resolve(dist, `.${pathname}`);
    if (file !== dist && !file.startsWith(`${dist}${path.sep}`)) { res.writeHead(403).end(); return; }
    if ((await stat(file)).isDirectory()) file = path.join(file, "index.html");
    const info = await stat(file);
    res.writeHead(200, { "Content-Type": types[path.extname(file)] || "application/octet-stream", "Content-Length": info.size });
    createReadStream(file).pipe(res);
  } catch { res.writeHead(404).end(); }
});
await new Promise((resolve, reject) => { server.once("error", reject); server.listen(0, "127.0.0.1", resolve); });
let browser;
const failures = [];
const limitations = new Map();
const addLimit = (id, description) => limitations.set(description, [...(limitations.get(description) || []), id]);
try {
  const origin = `http://127.0.0.1:${server.address().port}`;
  browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  page.setDefaultTimeout(10000);
  await page.route("**/*", (route) => new URL(route.request().url()).origin === origin ? route.continue() : route.abort());
  await page.addInitScript(() => {
    window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" };
    window.__askEvents = [];
    let telemetry;
    Object.defineProperty(window, "NetballStatsTelemetry", {
      configurable: true, get: () => telemetry,
      set: (value) => {
        telemetry = value;
        if (typeof value?.trackEvent === "function") {
          const original = value.trackEvent;
          value.trackEvent = (name, properties) => { window.__askEvents.push({ name, properties }); return original(name, properties); };
        }
        // Force the telemetry-enabled client path while the local server discards its posts.
        value?.applyMetaConfig?.({ telemetry: { browser_enabled: true } });
      }
    });
  });
  const requests = [];
  const snapshots = [];
  const continuations = [];
  const pageErrors = [];
  const snapshot = async (id) => snapshots.push({ id, value: await page.evaluate(() => ({ url: location.href, events: window.__askEvents, local: { ...localStorage }, session: { ...sessionStorage } })) });
  page.on("request", (req) => requests.push({ url: req.url(), method: req.method(), body: req.postData() }));
  page.on("pageerror", () => pageErrors.push(true));
  const askUrl = `${origin}/api/ask`;
  const askCount = () => requests.filter((req) => req.url === askUrl && req.method === "POST").length;
  async function completeHandoff(c, initial, builder, headline, resultRoot, expected = handoffs[c.id]) {
    const draft = expected.draft;
    assert.ok(Number.isInteger(initial.query_budget?.used) && initial.query_budget.used >= 0 && initial.query_budget.used <= 1 && initial.query_budget.maximum === 3, "initial metadata budget");
    await snapshot(c.id);
    const field = (name) => builder.locator(`[id$='-generic-${name}']`);
    async function setField(name, value) {
      const control = field(name);
      await control.waitFor({ state: "visible" });
      if (await control.evaluate((element) => element.tagName === "SELECT")) await control.selectOption(String(value));
      else await control.fill(String(value));
    }
    await setField("shape", draft.shape);
    await setField("subject", draft.entity.type);
    if (draft.entity.name) await setField("subject-name", draft.entity.name);
    if (draft.measure) await setField("measure", draft.measure);
    else if (draft.shape === "combination") await setField("measure", "");
    if (draft.ranking) await setField("ranking", draft.ranking);
    await setField("seasons", draft.seasons.join(", "));
    if (draft.team_filter) await setField("team-filter", draft.team_filter.name);
    if (["trend", "team_wins"].includes(draft.shape)) {
      // Do not carry prefilled conditions, rankings or filters into the replacement.
      for (const name of ["second-subject", "ranking", "aggregation", "team-filter", "opponent", "competition", "comparator", "threshold",
        ...[1, 2, 3].flatMap((i) => [`condition-${i}-measure`, `condition-${i}-comparator`, `condition-${i}-threshold`])]) {
        const control = field(name);
        if (await control.count() && await control.isVisible()) await setField(name, "");
      }
    }
    if (draft.opponent) await setField("opponent", draft.opponent.name);
    if (draft.competition) await setField("competition", draft.competition);
    for (const [index, condition] of (draft.conditions || []).entries()) {
      for (const key of ["measure", "comparator", "threshold"]) await setField(`condition-${index + 1}-${key}`, condition[key]);
    }
    // Choosing a leaderboard must say explicitly that it uses totals, especially for B06's average request.
    if (draft.shape === "leaderboard") assert.match(await builder.innerText(), /total/i, "leaderboard total semantics not visible");
    const boxes = builder.locator('input[type="checkbox"][id*="-generic-ack-"]');
    const questionAck = field("ack-question");
    assert.ok(await boxes.count() >= 2 && await questionAck.count() === 1, "missing explicit replacement acknowledgements");
    const labels = await builder.locator('label[for*="-generic-ack-"]').allTextContents();
    assert.ok(Array.isArray(initial.unresolved), "missing unresolved metadata");
    for (const item of initial.unresolved) {
      assert.ok((await builder.innerText()).includes(item.replaceAll("_", " ")), `unresolved detail not visible: ${item}`);
      assert.ok(labels.some((text) => text.includes(item) || text.includes(item.replaceAll("_", " "))), `missing acknowledgement for ${item}`);
    }
    if (c.id === "B02") for (const stat of ["feeds", "netPoints"]) assert.ok(labels.some((text) => text.includes(stat)), `missing acknowledgement for ${stat}`);
    const original = await builder.getByLabel("Edit your question").inputValue();
    assert.equal(original, c.question, "original request changed before acknowledgement");
    if (expected.omitted) {
      for (const phrase of expected.omitted) assert.match(original, phrase, "omitted detail missing from original request");
      const label = await builder.locator(`label[for='${await questionAck.getAttribute("id")}']`).innerText();
      assert.match(label, /replace.*original request/i, "missing explicit replacement of the original request");
      assert.match(label, /remov(?:e|ing).*other wording|remov(?:e|ing).*constraints/i, "missing acknowledgement of omitted wording");
    }
    if (c.id === "B06") assert.ok(labels.some((text) => /average/i.test(text)), "missing acknowledgement for original average");
    for (let i = 0; i < await boxes.count(); i++) assert.equal(await boxes.nth(i).isChecked(), false, "acknowledgement preselected");
    const run = field("run");
    await run.waitFor({ state: "visible" });
    const before = askCount();
    const blocked = async () => {
      if (await run.isEnabled()) await run.click();
      await page.waitForTimeout(150);
      assert.equal(askCount(), before, "request sent without all acknowledgements");
      assert.equal(await page.locator('td[data-label="Match ID"]:visible').count(), 0, "answer shown without acknowledgements");
      assert.equal(await page.locator('caption:visible').filter({ hasText: /^(Seasonal|Leaderboard) results$/ }).count(), 0, "aggregate shown without acknowledgements");
    };
    await blocked();
    for (let i = 0; i < await boxes.count(); i++) await boxes.nth(i).check();
    for (let i = 0; i < await boxes.count(); i++) {
      await boxes.nth(i).uncheck();
      await blocked();
      await boxes.nth(i).check();
    }
    await snapshot(c.id);
    const pending = page.waitForResponse((response) => response.url() === askUrl && response.request().method() === "POST", { timeout: 30000 });
    await run.click();
    const response = await pending;
    const body = await response.json();
    if (typeof body.continuation === "string" && body.continuation) continuations.push(body.continuation);
    await snapshot(c.id);
    assert.equal(response.status(), 200, "typed draft HTTP status");
    assert.deepEqual(response.request().postDataJSON(), { domain: c.domain, draft, continuation: initial.continuation }, "typed draft POST");
    assert.equal(askCount(), before + 1, "unexpected extra ask request");
    assert.equal(body.action, "answer", "typed draft outcome");
    assert.equal(body.status, "supported", "typed draft status");
    assert.equal(body.question, null, "typed answer includes question");
    assert.deepEqual(body.plan, [expected.plan || draft], "canonical replacement plan");
    assert.ok(Number.isInteger(body.query_budget?.used) && body.query_budget.used > initial.query_budget.used && body.query_budget.used <= 3 && body.query_budget.maximum === 3, "cumulative query budget");
    assert.deepEqual(body.scope?.seasons, draft.seasons, "replacement seasons");
    assert.equal(body.scope?.domain, c.domain, "replacement archive");
    assert.equal(body.scope?.team ?? null, draft.team_filter?.name ?? null, "replacement team filter");
    if (expected.seasonal && c.domain === "domestic") assert.deepEqual(body.scope, {
      domain: "domestic", seasons: draft.seasons, season_range: `${draft.seasons[0]}–${draft.seasons.at(-1)}`,
      competition: null, team: null, opponent: null,
      coverage: "available domestic archive records; only matches marked complete with both final scores are included; matches with unknown completion status are excluded"
    }, "exact replacement scope");
    if (c.domain === "international") {
      assert.match(body.scope?.coverage || "", coveragePattern, "missing international coverage caveat");
      assert.equal(body.scope?.opponent ?? null, draft.opponent?.name ?? null, "replacement opponent");
      assert.equal(body.scope?.competition ?? null, draft.competition ?? null, "replacement competition");
    }
    for (const [key, value] of Object.entries(expected.summary || {})) assert.equal(body.summary?.[key], value, `replacement summary ${key}`);
    if (expected.first) assert.ok(containsExpected(body.results?.[0], expected.first), "wrong leaderboard total");
    assert.ok(Array.isArray(body.rows) && body.rows.length > 0 && body.rows.length <= 20 && body.rows.every((row) => Number.isInteger(row.match_id) && row.match_id > 0), "invalid replacement evidence");
    assert.equal(body.summary?.evidence_count, body.rows.length, "replacement evidence count");
    for (const row of expected.evidence) assert.ok(body.rows.some((actual) => containsExpected(actual, row)), "missing fixture evidence");
    if (expected.seasonal) {
      checkSeasonal(body.seasonal_results, expected.seasonal);
      assert.equal(body.rows.length, expected.evidence.length, "seasonal evidence count");
      assert.equal(body.summary?.evidence_truncated, false, "seasonal evidence truncation");
    }
    assert.ok(typeof body.answer === "string" && body.answer.trim(), "empty replacement answer");
    if (expected.seasonal) {
      for (const row of expected.seasonal) assert.ok(body.answer.includes(`${draft.entity.name} ${row.season}: total ${row.total_value} in ${row.matches_played} recorded match`), `headline missing seasonal total for ${row.season}`);
    } else {
      const headlineAnchors = expected.first ? [[expected.first.player_name || expected.first.squad_name, expected.first.total_value]] : [[null, expected.summary?.match_count ?? 3]];
      checkHeadline(body.answer, headlineAnchors, draft.shape);
    }
    await headline.waitFor({ state: "visible", timeout: 30000 });
    await page.waitForFunction(({ selector, answer }) => document.querySelector(selector)?.textContent.includes(answer) ||
      [...document.querySelectorAll('[data-builder-handoff="true"] [role="status"]')].some((el) => el.textContent.includes("could not confirm all replacement fields")),
      { selector: c.domain === "domestic" ? "#answer-headline" : "#results-content .query-answer", answer: body.answer }, { timeout: 30000 });
    assert.ok((await headline.textContent()).includes(body.answer), "UI rejected replacement answer");
    if (expected.seasonal) {
      const rendered = await headline.textContent();
      assert.ok(rendered.startsWith("Replacement query: trend, ") && rendered.includes(draft.entity.name) && rendered.includes(`seasons ${draft.seasons.join(", ")}`), "DOM missing replacement interpretation");
      const meta = c.domain === "domestic" ? await page.locator("#answer-meta").textContent() : (await resultRoot.locator(".query-answer__meta").allTextContents()).join(" ");
      assert.ok(meta.includes(`Seasons used: ${draft.seasons.join(", ")}`) && meta.includes(body.scope.coverage), "DOM seasonal scope");
      if (c.domain === "domestic") {
        assert.equal(await page.locator("#summary-match-count").textContent(), String(expected.summary.match_count), "DOM seasonal match count");
        assert.ok((await page.locator("#table-meta").innerText()).includes(`Showing ${expected.evidence.length} of ${expected.summary.match_count} subject-match records`), "DOM seasonal evidence count");
      } else assert.ok(meta.includes(`Showing ${expected.evidence.length} of ${expected.summary.match_count} `), "DOM seasonal evidence count");
      const table = resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: "Seasonal results" }) });
      const aggregate = await table.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
      assert.equal(aggregate.length, expected.seasonal.length, "DOM seasonal row count");
      for (const row of expected.seasonal) {
        const average = Math.round(row.total_value / row.matches_played * 100) / 100;
        assert.ok(hasRow(aggregate, { Subject: entityNames[row.entity_id], Season: row.season, Total: row.total_value,
          "Recorded matches": row.matches_played, "Average per match": average }), `DOM missing seasonal result for ${row.season}`);
      }
    }
    const evidence = c.domain === "domestic" ? page.locator("#query-rows-body") : resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: /match (records|evidence)/i }) }).locator("tbody");
    const rows = await evidence.locator("tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
    assert.equal(rows.length, body.rows.length, "replacement DOM evidence count");
    for (const record of expected.evidence) {
      const cells = { "Match ID": record.match_id };
      if (record.player_name) cells.Player = record.player_name;
      if (record.squad_name) cells.Team = record.squad_name;
      if (record.opponent) cells.Opponent = record.opponent;
      if (record.competition_name && c.domain === "international") cells.Competition = record.competition_name;
      for (const key of ["total_value", "feeds", "netPoints"]) if (record[key] != null) {
        const stat = key === "total_value" ? (["team_match_score", "wins"].includes(draft.measure) ? "points" : draft.measure) : key;
        cells[await page.evaluate((name) => window.NetballStatsUI.formatStatLabel(name), stat)] = record[key];
      }
      assert.ok(hasRow(rows, cells), "DOM missing replacement fixture evidence");
    }
    if (expected.first) {
      const table = resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: "Leaderboard results" }) });
      const rows = await table.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
      assert.ok(hasRow(rows.slice(0, 1), { [expected.first.player_name ? "Player" : "Team"]: expected.first.player_name || expected.first.squad_name, Total: expected.first.total_value }), "DOM wrong leaderboard total");
    }
    await snapshot(c.id);
    console.log(`PASS ${c.id} handoff completion`);
  }
  for (const c of corpus) {
    const expected = expectedById.get(c.id);
    const beforeErrors = pageErrors.length;
    try {
      await page.goto(`${origin}/${c.domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "domcontentloaded" });
      const input = c.domain === "domestic" ? page.getByLabel("Question", { exact: true }) : page.getByLabel("Ask a question");
      const submit = page.getByRole("button", { name: c.domain === "domestic" ? "Ask the archive" : "Submit question" });
      const starterCase = ["D01", "D07", "I01", "I04"].includes(c.id);
      if (starterCase && c.domain === "domestic") await page.locator("#query-support summary").click();
      const starter = page.locator(c.domain === "domestic" ? "#example-strip button[data-example]" : "#query-help button[data-example]").filter({ hasText: c.question });
      if (!starterCase) {
        await input.fill(c.question);
        assert.equal(await input.inputValue(), c.question, "question was truncated");
      }
      await snapshot(c.id);
      const pending = page.waitForResponse((response) => response.url() === askUrl && response.request().method() === "POST", { timeout: 30000 });
      const eventName = c.domain === "domestic" ? "ask_stats_submitted" : "international_query_submitted";
      const telemetryPost = page.waitForRequest((req) => req.url() === `${origin}/api/telemetry` && req.method() === "POST" && (req.postData() || "").includes(eventName), { timeout: 10000 }).catch(() => null);
      if (starterCase) {
        assert.equal(await starter.count(), 1, "missing validated starter");
        await starter.focus();
        await page.keyboard.press("Enter");
      } else await submit.click();
      const response = await pending;
      if (starterCase) {
        assert.equal(await input.inputValue(), c.question, "starter did not fill the question");
        assert.equal(await starter.isVisible(), true, "starter disappeared after running");
      }
      assert.equal(response.status(), 200, "HTTP status");
      const payload = response.request().postDataJSON();
      assert.deepEqual(payload, { domain: c.domain, question: c.question, clarification_used: false }, "incorrect POST payload");
      const body = await response.json();
      if (body.continuation != null) {
        assert.ok(typeof body.continuation === "string" && body.continuation.length > 0, "invalid continuation");
        continuations.push(body.continuation);
      }
      if (body.action === "clarify" || body.action === "builder") assert.ok(body.continuation, "continuing response has no bearer");
      assert.equal(body.action, c.expected.action, "API outcome");
      await page.waitForFunction(() => !document.querySelector('#query-form button[type="submit"]')?.disabled, null, { timeout: 30000 });
      const headline = c.domain === "domestic" ? page.locator("#answer-headline") : page.locator("#results-content .query-answer");
      const resultRoot = c.domain === "domestic" ? page.locator("#main-content") : page.locator("#results-content");
      if (c.expected.action === "answer") {
        assert.ok(anchors[c.id], "missing independent headline anchor");
        assert.ok(typeof body.answer === "string" && body.answer.trim(), "empty API answer");
        await headline.waitFor({ state: "visible" });
        assert.equal(await headline.textContent(), body.answer, "DOM answer differs from API answer");
        checkHeadline(await headline.textContent(), anchors[c.id], c.expected.plan[0].shape);
        assert.deepEqual(body.scope?.seasons, expected.seasons, "API seasons");
        assert.ok(typeof body.scope?.coverage === "string" && body.scope.coverage.trim(), "missing coverage");
        if (c.domain === "international") assert.match(body.scope.coverage, coveragePattern, "missing international coverage caveat");
        const meta = c.domain === "domestic" ? page.locator("#answer-meta") : page.locator("#results-content .query-answer__meta").first();
        const metaText = await meta.textContent();
        assert.ok(metaText.includes(`Seasons used: ${expected.seasons.join(", ")}`) && metaText.includes(body.scope.coverage), "DOM scope");
        const plan = c.expected.plan[0];
        for (const [key, name] of [["opponent", plan.opponent?.name], ["competition", plan.competition], ["team", plan.entity?.team?.name]]) {
          if (name) {
            assert.equal(body.scope?.[key], name, `API scope ${key}`);
            const scopeDetails = c.domain === "domestic" ? page.locator("#interpretation-grid") : resultRoot.locator(".query-answer__meta");
            if (key !== "competition" || c.domain === "international") assert.ok((await scopeDetails.allTextContents()).join(" ").includes(name), `DOM scope ${key}`);
            else addLimit(c.id, "Competition scope checked in API; domestic interpretation does not display it.");
          }
        }
        if (expected.summary) {
          for (const [key, value] of Object.entries(expected.summary)) assert.equal(body.summary?.[key], value, `API summary ${key}`);
          if (c.domain === "domestic") assert.equal(await page.locator("#summary-match-count").textContent(), String(expected.summary.match_count), "DOM match count");
        }
        assert.ok(Array.isArray(body.rows) && body.rows.length > 0 && body.rows.length <= 20 && body.rows.every((row) => Number.isInteger(row.match_id) && row.match_id > 0), "API has no bounded real match evidence");
        const evidence = c.domain === "domestic" ? page.locator("#query-rows-body").locator("xpath=..").locator("xpath=..") : resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: /match (records|evidence)/i }) });
        const rows = await evidence.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
        assert.equal(rows.length, Math.min(body.rows.length, 20), "DOM evidence row count");
        const evidenceTotal = { D06: 10, D14: 2, I04: 2, I09: 1 }[c.id] ?? expected.summary.match_count;
        assert.equal(body.summary?.evidence_count, body.rows.length, "API evidence count");
        assert.equal(body.summary?.evidence_truncated, evidenceTotal > body.rows.length, "API evidence truncation");
        const shown = `Showing ${rows.length} of ${evidenceTotal} `;
        const evidenceMeta = c.domain === "domestic" ? await page.locator("#table-meta").innerText() : (await resultRoot.locator(".query-answer__meta").allTextContents()).join(" ");
        assert.ok(evidenceMeta.includes(shown), "DOM evidence count");
        if (evidenceTotal > rows.length) assert.match(evidenceMeta, /evidence truncated/i, "DOM evidence truncation");
        const label = async (stat) => page.evaluate((key) => window.NetballStatsUI.formatStatLabel(key), stat);
        const statKey = plan.measure === "team_match_score" || plan.measure === "wins" ? "points" : plan.measure;
        const fixtureRows = [...(expected.first?.match_id ? [expected.first] : []), ...(expected.evidence || [])];
        assert.ok(fixtureRows.length, "fixture has no match evidence");
        for (const record of fixtureRows) {
          const cells = { "Match ID": record.match_id };
          if (record.player_name) cells.Player = record.player_name;
          if (record.squad_name) cells.Team = record.squad_name;
          if (record.opponent) cells.Opponent = record.opponent;
          if (record.competition_name && c.domain === "international") cells.Competition = record.competition_name;
          if (record.total_value != null) cells[await label(statKey)] = record.total_value;
          for (const condition of plan.conditions || []) if (record[condition.measure] != null) cells[await label(condition.measure)] = record[condition.measure];
          assert.ok(hasRow(rows, cells), `DOM missing fixture evidence ${JSON.stringify(cells)}`);
        }
        if (expected.first && !expected.first.match_id) {
          const table = resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: "Leaderboard results" }) });
          const aggregate = await table.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
          const row = expected.first;
          assert.ok(hasRow(aggregate.slice(0, 1), { [row.player_name ? "Player" : "Team"]: row.player_name || row.squad_name, Total: row.total_value }), "DOM leaderboard first result");
        }
        if (expected.seasonal) {
          const table = resultRoot.locator("table").filter({ has: page.locator("caption", { hasText: "Seasonal results" }) });
          const aggregate = await table.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Object.fromEntries([...tr.cells].map((cell) => [cell.dataset.label, cell.textContent.trim()]))));
          assert.equal(aggregate.length, expected.seasonal.length, "DOM seasonal row count");
          for (const row of expected.seasonal) {
            assert.ok(entityNames[row.entity_id], "missing fixture entity name");
            const cells = { Subject: entityNames[row.entity_id], Season: row.season, Total: row.total_value, "Recorded matches": row.matches_played };
            if (row.average_per_match != null) cells["Average per match"] = row.average_per_match;
            assert.ok(hasRow(aggregate, cells), `DOM missing seasonal result ${JSON.stringify(cells)}`);
          }
        }
      } else {
        assert.ok(Array.isArray(body.rows) && body.rows.length === 0 && !body.answer, "non-answer contains result evidence");
        assert.ok(!body.results?.length && !body.seasonal_results?.length && !body.summary, "non-answer contains aggregate results");
        assert.equal(await page.locator('td[data-label="Match ID"]:visible').count(), 0, "non-answer displays match evidence");
        assert.equal(await page.locator('caption:visible').filter({ hasText: /^(Seasonal|Leaderboard) results$/ }).count(), 0, "non-answer displays aggregate results");
        if (c.expected.action === "clarify") {
          assert.ok(typeof body.clarification === "string" && body.clarification.trim(), "empty clarification");
          for (const item of c.expected.missing) assert.ok(body.missing?.includes(item), `API clarification missing ${item}`);
          await page.getByLabel("Your answer to the follow-up").waitFor();
          assert.ok((await page.locator("#main-content").innerText()).includes(body.clarification), "DOM clarification differs from API");
          addLimit(c.id, "Clarification targets checked in API; UI does not expose target keys.");
        } else if (c.expected.action === "unsupported") {
          assert.equal(body.reason, c.expected.reason, "API unsupported reason");
          const message = ["prediction_not_in_archive", "future_fixture_prediction_not_in_archive"].includes(c.expected.reason)
            ? "The archive records past matches; it cannot predict future results." : "That question cannot be answered from this archive.";
          assert.equal(await headline.textContent(), message, "DOM unsupported message");
          if (!c.expected.reason.includes("prediction")) addLimit(c.id, "Unsupported reason checked in API; UI displays a generic reason.");
        } else {
          const builder = c.domain === "domestic" ? page.locator('#query-builder-modal [data-builder-handoff="true"]') : page.locator("#query-builder");
          await builder.waitFor({ state: "visible" });
          assert.equal(await builder.getByLabel("Edit your question").inputValue(), c.question, "builder question");
          const interpretation = await builder.locator("dt").filter({ hasText: /^Full interpretation$/ }).locator("xpath=following-sibling::dd[1]").textContent();
          const parsed = JSON.parse(interpretation);
          const prefill = c.expected.prefill;
          for (const [key, value] of Object.entries(prefill)) {
            if (key === "domain") continue;
            if (key === "entities") assert.equal(parsed.entities?.type ?? parsed.group_type, value.type, `builder ${key}`);
            else if (key === "seasons" && value.from) assert.deepEqual([parsed.seasons?.[0], parsed.seasons?.at(-1)], [value.from, 2026], "builder season bounds");
            else if (key === "seasons" && value.kind) assert.deepEqual(parsed.season_window ?? parsed.seasons, value, "builder season window");
            else assert.ok(containsExpected(parsed[key], value), `builder ${key}`);
          }
          assert.equal(body.builder_prefill?.domain, c.domain, "builder API domain");
          assert.equal(await builder.locator("dt").filter({ hasText: /^Archive$/ }).locator("xpath=following-sibling::dd[1]").textContent(), c.domain, "builder DOM domain");
          if (c.expected.reason) assert.equal(body.reason, c.expected.reason, "builder reason");
          for (const item of c.expected.unresolved || []) {
            assert.ok(body.unresolved?.includes(item), `API unresolved ${item}`);
            assert.ok((await builder.innerText()).includes(item.replaceAll("_", " ")), `DOM unresolved ${item}`);
          }
        }
      }
      assert.equal(pageErrors.length, beforeErrors, "page error");
      const events = await page.evaluate(() => window.__askEvents);
      assert.ok(events.some((event) => event.name === eventName), "submission telemetry was not observed");
      assert.ok(await telemetryPost, "submission telemetry POST was not observed");
      console.log(`PASS ${c.id}`);
      if (handoffs[c.id]) {
        const builder = c.domain === "domestic" ? page.locator('#query-builder-modal [data-builder-handoff="true"]') : page.locator("#query-builder");
        await completeHandoff(c, body, builder, headline, resultRoot);
        assert.equal(pageErrors.length, beforeErrors, "handoff page error");
        if (c.id === "B03") for (const replacement of internationalTeamHandoffs) {
          await page.goto(`${origin}/international/query/`, { waitUntil: "domcontentloaded" });
          await page.getByLabel("Ask a question").fill(c.question);
          const pending = page.waitForResponse((response) => response.url() === askUrl && response.request().method() === "POST", { timeout: 30000 });
          await page.getByRole("button", { name: "Submit question" }).click();
          const initialResponse = await pending, initial = await initialResponse.json();
          assert.equal(initialResponse.status(), 200);
          assert.equal(initial.action, "builder");
          assert.ok(initial.continuation);
          continuations.push(initial.continuation);
          await page.locator("#query-builder").waitFor({ state: "visible" });
          await completeHandoff(c, initial, page.locator("#query-builder"), page.locator("#results-content .query-answer"), page.locator("#results-content"), replacement);
          assert.equal(pageErrors.length, beforeErrors, "international team handoff page error");
        }
      }
    } catch (error) {
      failures.push(c.id);
      // Do not print request/response payloads, page errors, or question text.
      let message = String(error.message || error).split("\n")[0];
      for (const item of corpus) message = message.replaceAll(item.question, "[question]");
      for (const token of continuations) message = message.replaceAll(token, "[bearer]");
      console.error(`FAIL ${c.id}: ${message}`);
    } finally {
      try { await snapshot(c.id); } catch { failures.push(c.id); console.error(`FAIL ${c.id}: could not capture privacy snapshot`); }
    }
  }
  for (const { id, value } of snapshots) {
    if (new URL(value.url).searchParams.has("q")) { failures.push(id); console.error(`FAIL ${id}: q in browser URL`); }
    const raw = JSON.stringify(value);
    let captured;
    try { captured = decodeURIComponent(raw.replace(/\+/g, " ")); } catch { captured = raw; }
    for (const token of continuations) if (raw.includes(token) || captured.includes(token)) {
      failures.push(id); console.error(`FAIL ${id}: bearer in URL, telemetry or storage`);
    }
    for (const c of corpus) if (raw.includes(c.question) || captured.includes(c.question)) {
      failures.push(id); console.error(`FAIL ${id}: ${c.id} question in URL, telemetry or storage`);
    }
  }
  for (const req of requests) {
    if (new URL(req.url).searchParams.has("q")) { failures.push("request-q"); console.error("FAIL: q parameter in a request URL"); break; }
  }
  for (const token of continuations) {
    for (const req of requests) {
      const decode = (value) => { try { return decodeURIComponent(value.replace(/\+/g, " ")); } catch { return value; } };
      if (req.url.includes(token) || decode(req.url).includes(token) || ((req.url !== askUrl || req.method !== "POST") && (String(req.body).includes(token) || decode(String(req.body)).includes(token)))) {
        failures.push("bearer-leak"); console.error("FAIL: bearer leaked into request URL or non-ask body"); break;
      }
    }
  }
  for (const c of corpus) {
    for (const req of requests) {
      let decodedUrl;
      try { decodedUrl = decodeURIComponent(req.url.replace(/\+/g, " ")); } catch { decodedUrl = req.url; }
      const body = String(req.body);
      const decodedBody = (() => { try { return decodeURIComponent(body.replace(/\+/g, " ")); } catch { return body; } })();
      if (req.url.includes(c.question) || decodedUrl.includes(c.question) || (req.url !== askUrl || req.method !== "POST") && (body.includes(c.question) || decodedBody.includes(c.question))) {
        failures.push(c.id);
        console.error(`FAIL ${c.id}: question leaked into a request URL or non-ask body`);
        break;
      }
    }
  }
  if (pageErrors.length) { failures.push("pageerror"); console.error(`FAIL: ${pageErrors.length} browser page error(s)`); }
  for (const [description, ids] of limitations) console.log(`LIMIT ${ids.join(", ")}: ${description}`);
  const failedCases = new Set(failures.filter((id) => expectedById.has(id))).size;
  console.log(`Live browser corpus: ${corpus.length - failedCases} cases passed, ${failedCases} cases failed, ${new Set(failures.filter((id) => !expectedById.has(id))).size} suite-level failure(s), ${corpus.length} total.`);
  if (failures.length) process.exitCode = 1;
} finally {
  await browser?.close();
  await new Promise((resolve) => server.close(resolve));
}
