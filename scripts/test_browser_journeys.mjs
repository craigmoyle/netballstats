import assert from "node:assert/strict";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { chromium } from "playwright";

const repoRoot = process.cwd();
const distRoot = path.join(repoRoot, "dist");
const apiBase = new URL(process.env.NETBALL_STATS_API_BASE_URL || "http://127.0.0.1:8000");
const port = Number(process.env.NETBALL_STATS_BROWSER_PORT || 4173);

const contentTypes = new Map([
  [".css", "text/css; charset=utf-8"],
  [".html", "text/html; charset=utf-8"],
  [".js", "text/javascript; charset=utf-8"],
  [".png", "image/png"],
  [".svg", "image/svg+xml"],
  [".webp", "image/webp"],
  [".woff2", "font/woff2"]
]);

function proxyApi(request, response) {
  const proxy = http.request({
    protocol: apiBase.protocol,
    hostname: apiBase.hostname,
    port: apiBase.port,
    method: request.method,
    path: request.url,
    headers: request.headers,
    agent: false
  }, (upstream) => {
    response.writeHead(upstream.statusCode || 502, upstream.headers);
    upstream.pipe(response);
  });
  proxy.on("error", (error) => {
    if (response.destroyed) return;
    response.writeHead(502, { "Content-Type": "application/json" });
    response.end(JSON.stringify({ error: `API proxy failed: ${error.message}` }));
  });
  response.on("close", () => { if (!response.writableEnded) proxy.destroy(); });
  request.pipe(proxy);
}

const server = http.createServer(async (request, response) => {
  if (request.url.startsWith("/api/")) {
    proxyApi(request, response);
    return;
  }

  const pathname = decodeURIComponent(new URL(request.url, "http://local.test").pathname);
  let filePath = path.resolve(distRoot, `.${pathname}`);
  if (!filePath.startsWith(`${distRoot}${path.sep}`) && filePath !== distRoot) {
    response.writeHead(403).end();
    return;
  }

  try {
    const fileStat = await stat(filePath);
    if (fileStat.isDirectory()) filePath = path.join(filePath, "index.html");
    const resolvedStat = await stat(filePath);
    response.writeHead(200, {
      "Content-Type": contentTypes.get(path.extname(filePath)) || "application/octet-stream",
      "Content-Length": resolvedStat.size
    });
    createReadStream(filePath).pipe(response);
  } catch {
    response.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
    response.end("Not found");
  }
});

await new Promise((resolve, reject) => {
  server.once("error", reject);
  server.listen(port, "127.0.0.1", resolve);
});

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
await page.route("**/*", (route) => {
  const url = new URL(route.request().url());
  return url.hostname === "127.0.0.1" ? route.continue() : route.abort();
});
await page.addInitScript(() => {
  window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" };
  window.__journeyEvents = [];
  let telemetry;
  Object.defineProperty(window, "NetballStatsTelemetry", {
    configurable: true,
    get: () => telemetry,
    set: (value) => {
      telemetry = value;
      if (typeof value?.trackEvent === "function") {
        const trackEvent = value.trackEvent;
        value.trackEvent = (name, properties) => {
          window.__journeyEvents.push({ name, properties });
          return trackEvent(name, properties);
        };
      }
    }
  });
});
const pageErrors = [];
const requests = [];
const privacySnapshots = [];
const continuations = [];
const tokenFrom = (result) => {
  assert.ok(typeof result.continuation === "string" && result.continuation.length > 0, "A continuing response must provide a bearer.");
  continuations.push(result.continuation);
  return result.continuation;
};
page.on("pageerror", (error) => pageErrors.push(error.message));
page.on("request", (request) => requests.push({ url: request.url(), method: request.method(), body: request.postData() }));

const waitForAsk = () => page.waitForResponse((response) =>
  response.url().endsWith("/api/ask") && response.request().method() === "POST");
async function askResponse(pending, expectedRequest) {
  const response = await pending;
  assert.equal(response.status(), 200);
  const { continuation: actualToken, ...actual } = response.request().postDataJSON();
  const { continuation: expectedToken, ...expected } = expectedRequest;
  assert.ok(actualToken === expectedToken, "Unexpected continuation bearer");
  assert.deepEqual(actual, expected);
  return response.json();
}
async function snapshotPrivacy() {
  privacySnapshots.push(await page.evaluate(() => ({
    url: location.href,
    events: window.__journeyEvents,
    local: { ...localStorage },
    session: { ...sessionStorage }
  })));
}

try {
  if (!process.env.NETBALL_STATS_EVIDENCE_ONLY) {
  // Use the real fixture API for standalone typed drafts; discard only telemetry writes.
  const discardTelemetry = (route) => route.fulfill({ status: 204 });
  await page.route("**/api/telemetry", discardTelemetry);
  await page.goto(`http://127.0.0.1:${port}/query/`, { waitUntil: "networkidle" });
  await page.evaluate(() => window.NetballStatsTelemetry.applyMetaConfig({ telemetry: { browser_enabled: true } }));

  // Native radio arrows must not navigate; keyboard Next/Back must focus each destination.
  await page.getByRole("button", { name: "Open the builder" }).click();
  const keyboardBuilder = page.locator("#query-builder-modal");
  const shape = (value) => keyboardBuilder.locator(`input[name="shape"][value="${value}"]`);
  const next = keyboardBuilder.getByRole("button", { name: "Go to next step" });
  const back = keyboardBuilder.getByRole("button", { name: "Go to previous step" });
  const subjectSearch = keyboardBuilder.getByLabel("Search subjects");
  const statSearch = keyboardBuilder.getByLabel("Search statistics");
  const singleSeason = keyboardBuilder.getByLabel("Single season");
  const allTime = keyboardBuilder.getByRole("radio", { name: "All-time", exact: true });
  const assertFocused = async (control) => assert.equal(await control.evaluate((element) => element === document.activeElement), true,
    `Expected focus on ${await control.evaluate((element) => element.outerHTML)}, got ${await page.evaluate(() => document.activeElement.outerHTML)}`);
  const activate = async (button) => { await button.focus(); await page.keyboard.press("Enter"); };
  assert.equal(await keyboardBuilder.locator("#builder-prev").isVisible(), false);
  assert.equal(await keyboardBuilder.locator("#builder-submit").isVisible(), false);
  await activate(next);
  await assertFocused(next);
  await keyboardBuilder.getByText("Pick a question shape to continue.").waitFor();
  await shape("count").focus();
  await page.keyboard.press("Space");
  await page.keyboard.press("ArrowRight");
  assert.equal(await shape("highest").isChecked(), true);
  assert.match(await keyboardBuilder.locator("#builder-question-preview").textContent(), /highest/);
  await assertFocused(shape("highest"));
  assert.equal(await keyboardBuilder.locator("#builder-step-shape").isVisible(), true);
  await page.keyboard.press("ArrowRight");
  assert.equal(await shape("lowest").isChecked(), true);
  assert.match(await keyboardBuilder.locator("#builder-question-preview").textContent(), /lowest/);
  await page.keyboard.press("ArrowLeft");
  assert.equal(await shape("highest").isChecked(), true);
  await page.keyboard.press("Tab");
  await assertFocused(next);
  await page.keyboard.press("Enter");
  await assertFocused(subjectSearch);
  await activate(back);
  await assertFocused(shape("highest"));
  await activate(next);
  await subjectSearch.fill("Alex Archer");
  await activate(next);
  await assertFocused(statSearch);
  await activate(back);
  await assertFocused(subjectSearch);
  assert.equal(await keyboardBuilder.locator("#builder-subject-chips").textContent(), "Alex Archer");
  await activate(next);
  await statSearch.fill("Intercepts");
  await activate(next);
  await assertFocused(singleSeason);
  assert.equal(await keyboardBuilder.locator("#builder-next").isVisible(), false);
  assert.equal(await keyboardBuilder.getByRole("button", { name: "Run query" }).isVisible(), true);
  await allTime.focus();
  await page.keyboard.press("Space");
  await activate(back);
  await assertFocused(statSearch);
  assert.equal(await statSearch.inputValue(), "Intercepts");
  await activate(next);
  await assertFocused(allTime);
  await keyboardBuilder.getByRole("button", { name: "Close builder modal" }).click();

  const builderRequestsStart = requests.length;
  const builderSnapshotsStart = privacySnapshots.length;
  const builderPrivateText = [];
  for (const fixture of [
    { name: "Alex Archer", search: "Alex", id: 1, shape: "highest", stat: "Intercepts", value: 9, headline: /Alex Archer's highest recorded Intercepts.*9 in 2025/, draft: { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "intercepts", ranking: "highest", seasons: [2025] } },
    { name: "Tahlia Turner", id: 2, shape: "count", stat: "Intercepts", value: 5, headline: /Tahlia Turner.*at least 0 in 1 match/, draft: { shape: "threshold_count", entity: { type: "player", name: "Tahlia Turner" }, measure: "intercepts", comparator: ">=", threshold: 0, grain: "match", seasons: [2025] } },
    { name: "Alex Archer", id: 1, shape: "highest", stat: "Points", value: 31, headline: /Alex Archer's highest recorded Points.*31 in 2025/, draft: { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "points", ranking: "highest", seasons: [2025] } },
    { name: "Harbour Hawks", id: 101, shape: "highest", stat: "Points", value: 58, headline: /Harbour Hawks's highest recorded match score was 58 in 2025/, draft: { shape: "match_record", entity: { type: "team", name: "Harbour Hawks" }, measure: "team_match_score", ranking: "highest", seasons: [2025] } },
    { name: "Tahlia Turner", id: 2, shape: "count", stat: "Intercepts", value: null, headline: /Tahlia Turner.*at least 100 in 0 matches.*out of 1 recorded match/, draft: { shape: "threshold_count", entity: { type: "player", name: "Tahlia Turner" }, measure: "intercepts", comparator: ">=", threshold: 100, grain: "match", seasons: [2025] } },
    { name: "Alex Archer", id: 1, shape: "highest", stat: "Points", value: 31, manual: true, headline: /Alex Archer's highest recorded Points.*31 in 2025/, draft: { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "points", ranking: "highest", seasons: { kind: "all_available" } } }
  ]) {
    await page.getByRole("button", { name: "Open the builder" }).click();
    const builder = page.locator("#query-builder-modal");
    await builder.locator(`input[name="shape"][value="${fixture.shape}"]`).check();
    await builder.getByRole("button", { name: "Go to next step" }).click();
    await builder.getByLabel("Search subjects").fill(fixture.search || fixture.name);
    if (!fixture.manual) {
      await builder.getByRole("option", { name: fixture.name, exact: true }).click();
      assert.equal(await builder.getByRole("option", { name: fixture.name, exact: true }).getAttribute("aria-selected"), "true");
    }
    await builder.getByRole("button", { name: "Go to next step" }).click();
    assert.equal(await builder.locator("#builder-subject-chips").textContent(), fixture.name);
    await builder.getByLabel("Search statistics").fill(fixture.stat);
    await builder.getByRole("option", { name: fixture.stat, exact: true }).click();
    if (fixture.shape === "count") {
      await builder.getByLabel("Count comparator").selectOption(">=");
      await builder.getByLabel("Count threshold").fill(String(fixture.draft.threshold));
    }
    await builder.getByRole("button", { name: "Go to next step" }).click();
    if (fixture.manual) {
      await builder.getByRole("radio", { name: "All-time", exact: true }).check();
    } else {
      await builder.getByLabel("Single season").check();
      await builder.getByLabel("Select season").selectOption("2025");
    }
    assert.equal(await builder.locator('#builder-season-single option[value="2035"]').count(), 0, "A future unavailable season must not be selectable.");
    const preview = await builder.locator("#builder-question-preview").textContent();
    assert.ok(preview.includes(fixture.name) && preview.includes(fixture.manual ? "all-time" : "2025"));
    builderPrivateText.push(fixture.name, preview);
    await snapshotPrivacy();
    const pendingBuilder = waitForAsk();
    const telemetrySubmitted = page.waitForRequest((request) => request.url().endsWith("/api/telemetry") && request.method() === "POST" && (request.postData() || "").includes('"ask_stats_submitted"'));
    const telemetryCompleted = page.waitForRequest((request) => request.url().endsWith("/api/telemetry") && request.method() === "POST" && (request.postData() || "").includes('"ask_stats_completed"'));
    await builder.getByRole("button", { name: "Run query" }).click();
    const result = await askResponse(pendingBuilder, { domain: "domestic", draft: fixture.draft });
    assert.equal(result.action, "answer");
    assert.equal(result.status, "supported");
    assert.deepEqual(result.plan, [fixture.draft]);
    assert.deepEqual(result.scope.seasons, fixture.manual ? [2024, 2025] : [2025]);
    assert.equal(result.parsed.stat, fixture.stat.toLowerCase());
    assert.equal(result.parsed.subject_type, fixture.draft.entity.type);
    assert.equal(result.summary.match_count, fixture.manual ? 2 : fixture.value === null ? 0 : 1);
    const idField = fixture.draft.entity.type === "team" ? "squad_id" : "player_id";
    const expectedRows = fixture.value === null ? [] : [[fixture.id, 5001, fixture.value]];
    if (fixture.manual) expectedRows.push([1, 5002, 30]);
    assert.deepEqual(result.rows.map((row) => [row[idField], row.match_id, row.total_value]), expectedRows);
    if (fixture.shape === "count") {
      assert.equal(result.parsed.comparison, ">=");
      assert.equal(result.parsed.threshold, fixture.draft.threshold);
      assert.equal(result.summary.recorded_match_count, 1);
    }
    const headline = page.locator("#answer-headline");
    await headline.getByText(fixture.headline).waitFor();
    assert.equal(await headline.textContent(), result.answer);
    assert.equal(await page.locator("#summary-match-count").textContent(), String(result.summary.match_count));
    assert.equal(await page.locator("#summary-stat").textContent(), fixture.stat);
    assert.equal(await page.getByLabel("Question", { exact: true }).inputValue(), "");
    await page.getByText(fixture.manual ? /Seasons used: 2024, 2025\b/ : /Seasons used: 2025\b/).waitFor();
    const rows = page.locator("#query-rows-body tr");
    assert.equal(await rows.count(), fixture.manual ? 2 : 1);
    const row = rows.first();
    if (fixture.value === null) {
      assert.match(await page.locator("#table-meta").textContent(), /No matching records/);
      assert.match(await row.textContent(), /No matching records/);
    } else {
      assert.equal(await row.locator(`td[data-label="${fixture.stat}"]`).textContent(), String(fixture.value));
      assert.equal(await row.locator('td[data-label="Match ID"]').textContent(), "5001");
      if (fixture.draft.entity.type === "player") assert.equal(await row.getByRole("link", { name: fixture.name }).getAttribute("href"), `/player/${fixture.id}/`);
      else assert.match(await row.textContent(), /Harbour Hawks/);
      assert.equal(await row.getByRole("link", { name: "1", exact: true }).getAttribute("href"), "/round/?season=2025&round=1");
    }
    for (const event of [await telemetrySubmitted, await telemetryCompleted]) {
      assert.equal(event.postDataJSON().payload.properties.source, "builder");
    }
    await snapshotPrivacy();
  }
  // Seasonal builder requests use the real API and render the returned aggregates and evidence.
  for (const fixture of [
    { shape: "trend", names: ["Alex Archer"], type: "player", stat: "Intercepts", measure: "intercepts", values: [5, 9] },
    { shape: "trend", names: ["Harbour Hawks"], type: "team", stat: "Points", measure: "team_match_score", values: [61, 58] },
    { shape: "comparison", names: ["Alex Archer", "Tahlia Turner"], type: "player", stat: "Intercepts", measure: "intercepts", aggregation: "average", values: [5, 9, 6, 5] },
    { shape: "comparison", names: ["Harbour Hawks", "Desert Sparks"], type: "team", stat: "Points", measure: "team_match_score", aggregation: "total", values: [61, 58, 52, 54] }
  ]) {
    await page.getByRole("button", { name: "Open the builder" }).click();
    const builder = page.locator("#query-builder-modal");
    await builder.locator(`input[name="shape"][value="${fixture.shape}"]`).check();
    await builder.getByRole("button", { name: "Go to next step" }).click();
    for (const name of fixture.names) {
      await builder.getByLabel("Search subjects").fill(name);
      await builder.getByRole("option", { name, exact: true }).click();
    }
    await builder.getByRole("button", { name: "Go to next step" }).click();
    await builder.getByLabel("Search statistics").fill(fixture.stat);
    await builder.getByRole("option", { name: fixture.stat, exact: true }).click();
    if (fixture.aggregation) await builder.getByLabel("Compare by").selectOption(fixture.aggregation);
    await builder.getByRole("button", { name: "Go to next step" }).click();
    await builder.getByLabel("Season range").check();
    await builder.getByLabel("From season").selectOption("2024");
    await builder.getByLabel("To season").selectOption("2025");
    const subjects = fixture.names.map((name) => ({ type: fixture.type, name }));
    const draft = { shape: fixture.shape, ...(fixture.shape === "trend" ? { entity: subjects[0] } : { entities: subjects }),
      measure: fixture.measure, seasons: [2024, 2025], grain: "season", ...(fixture.aggregation ? { aggregation: fixture.aggregation } : {}) };
    builderPrivateText.push(...fixture.names, await builder.locator("#builder-question-preview").textContent());
    const pending = waitForAsk();
    await builder.getByRole("button", { name: "Run query" }).click();
    const result = await askResponse(pending, { domain: "domestic", draft });
    assert.equal(result.action, "answer");
    assert.deepEqual(result.plan, [draft]);
    assert.deepEqual(result.parsed.seasons, [2024, 2025]);
    assert.deepEqual(result.scope.seasons, [2024, 2025]);
    assert.deepEqual(result.seasonal_results.map((row) => row.total_value), fixture.values);
    await page.locator("#answer-headline").getByText(result.answer, { exact: true }).waitFor();
    if (fixture.aggregation) assert.match(await page.locator("#interpretation-grid").textContent(), fixture.aggregation === "average" ? /Compare by.*Average per match/ : /Compare by.*Total/);
    const table = page.getByRole("table", { name: "Seasonal results" });
    assert.equal(await table.locator("tbody tr").count(), fixture.values.length);
    for (const name of fixture.names) assert.ok((await table.textContent()).includes(name));
    assert.ok((await page.locator("#query-rows-body").textContent()).includes("5001"));
    await snapshotPrivacy();
  }
  // Invalid controls must stay in the builder rather than silently changing the query.
  const previousBuilderAnswer = await page.locator("#answer-headline").textContent();
  await page.getByRole("button", { name: "Open the builder" }).click();
  const invalidBuilder = page.locator("#query-builder-modal");
  await invalidBuilder.locator('input[name="shape"][value="count"]').check();
  await invalidBuilder.getByRole("button", { name: "Go to next step" }).click();
  await invalidBuilder.getByLabel("Search subjects").fill("Tahlia Turner");
  await invalidBuilder.getByRole("option", { name: "Tahlia Turner", exact: true }).click();
  await invalidBuilder.getByRole("button", { name: "Go to next step" }).click();
  await invalidBuilder.getByLabel("Search statistics").fill("Intercepts");
  await invalidBuilder.getByRole("option", { name: "Intercepts", exact: true }).click();
  await invalidBuilder.getByLabel("Count comparator").selectOption(">=");
  await invalidBuilder.getByLabel("Count threshold").fill("1.5");
  await invalidBuilder.getByRole("button", { name: "Go to next step" }).click();
  await invalidBuilder.getByLabel("Single season").check();
  await invalidBuilder.getByLabel("Select season").selectOption("2025");
  await invalidBuilder.getByText("Add filters (optional)").click();
  await invalidBuilder.getByLabel("Filter by location").check();
  await invalidBuilder.getByLabel("Location", { exact: true }).selectOption("home");
  await invalidBuilder.getByRole("button", { name: "Run query" }).click();
  await invalidBuilder.getByText(/Location, minimum games and other filters are not supported/).waitFor();
  assert.equal(await invalidBuilder.getByLabel("Location", { exact: true }).inputValue(), "home");
  await invalidBuilder.getByLabel("Filter by location").uncheck();
  await invalidBuilder.getByRole("button", { name: "Run query" }).click();
  await invalidBuilder.getByText(/whole-number threshold from 0 to 999/).waitFor();
  await assertFocused(invalidBuilder.getByLabel("Count threshold"));
  assert.equal(await invalidBuilder.getByLabel("Count threshold").inputValue(), "1.5");
  assert.equal(await page.locator("#answer-headline").textContent(), previousBuilderAnswer);
  const builderRequests = requests.slice(builderRequestsStart);
  const builderPosts = builderRequests.filter((request) => request.url.endsWith("/api/ask") && request.method === "POST");
  assert.equal(builderPosts.length, 10, "Each builder submission must send exactly one typed request.");
  for (const request of builderRequests) {
    assert.equal(new URL(request.url).searchParams.has("q"), false, "Builder requests must not put questions in URLs.");
  }
  for (const text of builderPrivateText) {
    for (const request of builderRequests) {
      assert.ok(!decodeURIComponent(request.url.replace(/\+/g, " ")).includes(text), "Builder details must not appear in request URLs.");
      if (!request.url.endsWith("/api/ask") || request.method !== "POST") {
        assert.ok(!String(request.body).includes(text), "Builder details must not appear in other request bodies.");
      }
    }
    for (const snapshot of privacySnapshots.slice(builderSnapshotsStart)) {
      assert.equal(new URL(snapshot.url).searchParams.has("q"), false);
      assert.ok(!decodeURIComponent(snapshot.url.replace(/\+/g, " ")).includes(text), "Builder details must not appear in browser URLs.");
      assert.ok(!JSON.stringify([snapshot.events, snapshot.local, snapshot.session]).includes(text), "Builder details must not enter telemetry events or browser storage.");
    }
  }
  // Exercise the real HTTP validation too; these drafts cannot be produced by the UI.
  const invalidDrafts = await page.evaluate(async () => {
    const base = { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "points", ranking: "highest", seasons: [2025] };
    return Promise.all([
      { ...base, location: "home" },
      { shape: "threshold_count", entity: { type: "team", name: "Harbour Hawks" }, measure: "team_match_score", comparator: ">=", threshold: 0, grain: "match", seasons: [2025] },
      { ...base, seasons: [2035] }
    ].map(async (draft) => {
      const response = await fetch("/api/ask", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ domain: "domestic", draft }) });
      return { status: response.status, body: await response.json() };
    }));
  });
  assert.deepEqual(invalidDrafts.map(({ status, body }) => [status, body.code, body.field]), [
    [400, "unknown_field", null], [400, "invalid_value", "entity.type"], [400, "unavailable", "seasons"]
  ]);
  assert.deepEqual(invalidDrafts.map(({ body }) => body.error), [
    "Invalid draft.", "Invalid draft.", "That season is not available in the archive."
  ]);
  for (const { body } of invalidDrafts) {
    assert.equal(body.answer, undefined);
    assert.equal(body.rows, undefined);
  }
  await page.unroute("**/api/telemetry", discardTelemetry);

  await page.goto(`http://127.0.0.1:${port}/players/`, { waitUntil: "networkidle" });
  await page.getByText("2 player profiles available.").waitFor();
  assert.equal(await page.locator(".directory-card").count(), 2);

  await page.getByLabel("Find a player").fill("Tahlia");
  await page.getByText('1 players match "Tahlia".').waitFor();
  assert.equal(await page.locator(".directory-card").count(), 1);
  await page.getByRole("heading", { name: "Tahlia Turner" }).waitFor();

  await page.goto(`http://127.0.0.1:${port}/query/`, { waitUntil: "networkidle" });
  await page.getByLabel("Question", { exact: true }).fill("Who had the highest intercepts in a match?");
  await page.getByRole("button", { name: "Ask the archive" }).click();
  await page.locator("#answer-headline").getByText(/Alex Archer's highest recorded Intercepts in a match was 9 in 2025/).waitFor({ timeout: 15_000 });
  assert.match(await page.locator("#table-meta").textContent(), /matching performance/);
  assert.ok(await page.locator("#query-rows-body tr").count() >= 2);
  assert.equal(new URL(page.url()).searchParams.has("q"), false, "Raw questions must stay out of browser URLs.");

  const domesticClarification = "What was Alex Archer's score?";
  let pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(domesticClarification);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  let result = await askResponse(pending, { domain: "domestic", question: domesticClarification, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["scope"]);
  assert.deepEqual(result.rows, []);
  let continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("highest in a match in 2024");
  await snapshotPrivacy();
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: `${domesticClarification} highest in a match in 2024`, clarification_used: true, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.scope.seasons, [2024]);
  assert.deepEqual(result.rows.map((row) => [row.match_id, row.total_value]), [[5002, 30]]);
  await page.locator("#answer-headline").getByText(/Alex Archer's highest recorded Points.*30 in 2024/).waitFor();
  await page.getByText(/Seasons used: 2024\b/).waitFor();
  await snapshotPrivacy();

  // A handoff with only a missing scope still offers an explicit replacement.
  pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(domesticClarification);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  result = await askResponse(pending, { domain: "domestic", question: domesticClarification, clarification_used: false });
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("score");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: `${domesticClarification} score`, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  continuation = tokenFrom(result);
  const scopeHandoff = page.locator('#query-builder-modal [data-builder-handoff="true"]');
  await scopeHandoff.locator("#domestic-generic-shape").selectOption("match_record");
  await scopeHandoff.locator("#domestic-generic-subject").selectOption("player");
  await scopeHandoff.locator("#domestic-generic-subject-name").fill("Alex Archer");
  await scopeHandoff.locator("#domestic-generic-measure").selectOption("points");
  await scopeHandoff.locator("#domestic-generic-ranking").selectOption("highest");
  await scopeHandoff.locator("#domestic-generic-seasons").fill("2025");
  for (const box of await scopeHandoff.locator('input[id^="domestic-generic-ack-"]').all()) await box.check();
  pending = waitForAsk();
  await scopeHandoff.locator("#domestic-generic-run").click();
  result = await askResponse(pending, { domain: "domestic", draft: { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "points", ranking: "highest", seasons: [2025] }, continuation });
  assert.equal(result.action, "answer");
  assert.equal(result.query_budget.used, 3);
  assert.equal(result.rows[0].total_value, 31);
  await page.locator("#answer-headline").getByText(/Alex Archer.*31/).waitFor();
  await snapshotPrivacy();

  const domesticHandoffQuestion = "What is Alex Archer's highest intercepts in a single match in 2035?";
  pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(domesticHandoffQuestion);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  result = await askResponse(pending, { domain: "domestic", question: domesticHandoffQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: domesticHandoffQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  const domesticFirstToken = continuation;
  continuation = tokenFrom(result);
  assert.ok(continuation !== domesticFirstToken, "Continuation must rotate.");
  const domesticBuilder = page.locator('#query-builder-modal [data-builder-handoff="true"]');
  await domesticBuilder.getByLabel("Subject", { exact: true }).waitFor();
  assert.equal(await domesticBuilder.getByLabel("Edit your question").inputValue(), domesticHandoffQuestion);
  assert.equal(await domesticBuilder.getByLabel("Seasons", { exact: false }).inputValue(), "2035");
  await domesticBuilder.getByLabel("Subject", { exact: true }).fill("Tahlia Turner");
  await domesticBuilder.getByLabel("Measure", { exact: true }).selectOption("goals");
  await domesticBuilder.getByLabel("Ranking", { exact: true }).selectOption("lowest");
  await domesticBuilder.getByLabel("Seasons", { exact: false }).fill("2024, 2025");
  await domesticBuilder.getByLabel("Opponent", { exact: false }).fill("Harbour Hawks");
  await snapshotPrivacy();
  pending = waitForAsk();
  await domesticBuilder.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "domestic", draft: { shape: "match_record", entity: { type: "player", name: "Tahlia Turner" }, measure: "goals", ranking: "lowest", seasons: [2024, 2025], opponent: { type: "team", name: "Harbour Hawks" } }, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.parsed.seasons, [2024, 2025]);
  assert.deepEqual(result.scope.seasons, [2024, 2025]);
  assert.deepEqual(result.rows.map((row) => [row.match_id, row.total_value]).sort(), [[5001, 25], [5002, 25]]);
  await page.locator("#answer-headline").getByText(/Tahlia Turner's lowest recorded Goals.*25/).waitFor({ timeout: 15_000 });
  await page.getByText(/Seasons used: 2024, 2025\b/).waitFor();
  assert.equal(await page.locator("#query-rows-body tr").count(), 2);
  await snapshotPrivacy();

  const comparisonQuestion = "Compare Alex Archer and Tahlia Turner on intercepts in 2035?";
  const comparisonRequestStart = requests.length, comparisonSnapshotStart = privacySnapshots.length;
  pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(comparisonQuestion);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  result = await askResponse(pending, { domain: "domestic", question: comparisonQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  assert.equal(result.query_budget.maximum, 3);
  assert.ok(result.query_budget.used <= 3);
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: comparisonQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  assert.equal(result.query_budget.maximum, 3);
  assert.ok(result.query_budget.used <= 3);
  const comparisonFirstToken = continuation;
  continuation = tokenFrom(result);
  assert.notEqual(continuation, comparisonFirstToken);
  const comparisonHandoff = page.locator('#query-builder-modal [data-builder-handoff="true"]');
  assert.equal(await comparisonHandoff.getByLabel("Edit your question").inputValue(), comparisonQuestion);
  assert.equal(await comparisonHandoff.getByLabel("Player 1").inputValue(), "Alex Archer");
  assert.equal(await comparisonHandoff.getByLabel("Player 2").inputValue(), "Tahlia Turner");
  assert.equal(await comparisonHandoff.getByLabel("Measure").inputValue(), "intercepts");
  assert.equal(await comparisonHandoff.getByLabel("Seasons", { exact: false }).inputValue(), "");
  assert.equal(await comparisonHandoff.getByLabel("Compare by", { exact: false }).inputValue(), "");
  await comparisonHandoff.getByRole("button", { name: "Run edited fields" }).click();
  assert.equal(requests.filter((request) => request.url.endsWith("/api/ask")).length, requests.slice(0, comparisonRequestStart).filter((request) => request.url.endsWith("/api/ask")).length + 2);
  await comparisonHandoff.getByLabel("Seasons", { exact: false }).fill("2025");
  await comparisonHandoff.getByLabel("Compare by", { exact: false }).selectOption("total");
  await snapshotPrivacy();
  const comparisonDraft = { shape: "comparison", entities: [{ type: "player", name: "Alex Archer" }, { type: "player", name: "Tahlia Turner" }], measure: "intercepts", seasons: [2025], grain: "season", aggregation: "total" };
  pending = waitForAsk();
  await comparisonHandoff.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "domestic", draft: comparisonDraft, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.plan, [comparisonDraft]);
  assert.deepEqual(result.parsed.seasons, [2025]);
  assert.deepEqual(result.scope.seasons, [2025]);
  assert.equal(result.query_budget.maximum, 3);
  assert.ok(result.query_budget.used <= 3);
  assert.deepEqual(result.seasonal_results.map((row) => [row.entity_name, row.total_value]), [["Alex Archer", 9], ["Tahlia Turner", 5]]);
  assert.ok(result.rows.every((row) => row.match_id === 5001 && row.season === 2025));
  await page.locator("#answer-headline").getByText(result.answer, { exact: true }).waitFor();
  assert.match(await page.locator("#interpretation-grid").textContent(), /Compare by.*Total/);
  assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
  await snapshotPrivacy();
  for (const text of [comparisonQuestion, "Compare Alex Archer and Tahlia Turner on total intercepts in 2025?", comparisonFirstToken, continuation]) {
    for (const snapshot of privacySnapshots.slice(comparisonSnapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text), "Comparison question or bearer persisted in browser state.");
    for (const request of requests.slice(comparisonRequestStart)) {
      assert.ok(!decodeURIComponent(request.url).includes(text), "Comparison question or bearer leaked in a URL.");
      if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Comparison question or bearer leaked outside /ask.");
    }
  }

  // Continue an unavailable domestic team-wins season through the real API and editable handoff.
  const winsQuestion = "How many times did the Harbour Hawks beat the Desert Sparks in 2035?";
  const winsRequestStart = requests.length, winsSnapshotStart = privacySnapshots.length;
  const checkWinsBudget = (value) => {
    assert.equal(value.query_budget.maximum, 3);
    assert.ok(Number.isInteger(value.query_budget.used) && value.query_budget.used >= 0 && value.query_budget.used <= 3);
  };
  pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(winsQuestion);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  result = await askResponse(pending, { domain: "domestic", question: winsQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  checkWinsBudget(result);
  continuation = tokenFrom(result);
  const winsFirstToken = continuation;
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  await snapshotPrivacy();
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: winsQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  assert.equal(result.builder_prefill.shape, "wins");
  assert.equal(result.builder_prefill.interpreted.shape, "team_wins");
  checkWinsBudget(result);
  continuation = tokenFrom(result);
  assert.notEqual(continuation, winsFirstToken);
  const winsBuilder = page.locator('#query-builder-modal [data-builder-handoff="true"]');
  assert.equal(await winsBuilder.getByLabel("Edit your question").inputValue(), winsQuestion);
  assert.equal(await winsBuilder.getByLabel("Team", { exact: true }).inputValue(), "Harbour Hawks");
  assert.equal(await winsBuilder.getByLabel("Opponent", { exact: false }).inputValue(), "Desert Sparks");
  assert.equal(await winsBuilder.getByLabel("Seasons", { exact: false }).inputValue(), "");
  await winsBuilder.getByRole("button", { name: "Run edited fields" }).click();
  assert.equal(requests.slice(winsRequestStart).filter((request) => request.url.endsWith("/api/ask")).length, 2);
  await winsBuilder.getByLabel("Seasons", { exact: false }).fill("2025");
  await snapshotPrivacy();
  const winsDraft = { shape: "team_wins", entity: { type: "team", name: "Harbour Hawks" }, opponent: { type: "team", name: "Desert Sparks" }, measure: "wins", seasons: [2025] };
  pending = waitForAsk();
  await winsBuilder.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "domestic", draft: winsDraft, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.plan, [winsDraft]);
  assert.deepEqual(result.scope.seasons, [2025]);
  assert.equal(result.scope.opponent, "Desert Sparks");
  assert.equal(result.summary.match_count, 1);
  assert.equal(result.summary.recorded_match_count, 1);
  assert.deepEqual(result.rows.map((row) => [row.match_id, row.team_score, row.opponent_score]), [[5001, 58, 54]]);
  checkWinsBudget(result);
  await page.locator("#answer-headline").getByText(result.answer, { exact: true }).waitFor();
  const winsEvidence = page.locator("#query-rows-body tr");
  assert.equal(await winsEvidence.count(), 1);
  assert.equal(await winsEvidence.locator('td[data-label="Team score"]').textContent(), "58");
  assert.equal(await winsEvidence.locator('td[data-label="Opponent score"]').textContent(), "54");
  assert.equal(await winsEvidence.locator('td[data-label="Match ID"]').textContent(), "5001");
  await snapshotPrivacy();
  for (const text of [winsQuestion, "How many times did Harbour Hawks beat Desert Sparks in 2025?", "Harbour Hawks", "Desert Sparks", winsFirstToken, continuation]) {
    for (const snapshot of privacySnapshots.slice(winsSnapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text), "Team-wins question, names or bearer persisted in browser state.");
    for (const request of requests.slice(winsRequestStart)) {
      assert.ok(!decodeURIComponent(request.url).includes(text), "Team-wins question, names or bearer leaked in a URL.");
      if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Team-wins question, names or bearer leaked outside /ask.");
    }
  }

  // The shared browser fixture normally has intercepts, but use gains when present in the fixture.
  const groupHasGain = (await (await page.request.get(`http://127.0.0.1:${port}/api/meta`)).json()).builder_player_stats.includes("gain");
  const groupMeasure = groupHasGain ? "gain" : "intercepts";
  const groupQuestion = `Which players had at least 8 ${groupHasGain ? "gains" : "intercepts"} in 2035?`;
  pending = waitForAsk();
  await page.getByLabel("Question", { exact: true }).fill(groupQuestion);
  await page.getByRole("button", { name: "Ask the archive" }).click();
  result = await askResponse(pending, { domain: "domestic", question: groupQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "domestic", question: groupQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  assert.equal(result.builder_prefill.shape, "list");
  continuation = tokenFrom(result);
  const groupBuilder = page.locator('#query-builder-modal [data-builder-handoff="true"]');
  await groupBuilder.getByLabel("Measure", { exact: true }).waitFor();
  assert.equal(await groupBuilder.getByLabel("Edit your question").inputValue(), groupQuestion);
  assert.equal(await groupBuilder.getByLabel("Subject", { exact: true }).count(), 0);
  assert.equal(await groupBuilder.getByLabel("Seasons", { exact: false }).inputValue(), "");
  await groupBuilder.getByLabel("Seasons", { exact: false }).fill("2025");
  await snapshotPrivacy();
  pending = waitForAsk();
  await groupBuilder.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "domestic", draft: { shape: "threshold_count", entity: { type: "players" }, measure: groupMeasure, comparator: ">=", threshold: 8, grain: "match", seasons: [2025] }, continuation });
  assert.equal(result.action, "answer");
  assert.equal(result.plan[0].grain, "player_match");
  assert.deepEqual(result.scope.seasons, [2025]);
  if (!groupHasGain) assert.deepEqual(result.rows.map((row) => [row.match_id, row.total_value]), [[5001, 9]]);
  else assert.ok(result.rows.length > 0 && result.rows.every((row) => row.season === 2025 && row.total_value >= 8));
  await page.locator("#answer-headline").getByText(result.answer, { exact: true }).waitFor();
  await snapshotPrivacy();

  // Run complex handoffs through the real compiler and continuation budget in both archives.
  for (const [domain, question, season] of [
    ["domestic", "Compare every team on every stat by venue, opponent and season since 2017.", 2025],
    ["domestic", "Find players whose feeds improved each year, compare their netPoints, then show each player's three best matches from 2017 onward.", 2025],
    ["international", "Compare every Diamonds player with every Super Netball player on all stats since 2017.", 2023],
    ["domestic", "Break down the Vixens' score by quarter, venue and opponent for every season, then explain the biggest change.", 2025],
    ["domestic", "Find the teams with the biggest improvement in low turnovers, compare home and away, and show the matches behind it.", 2025],
    ["international", "Rank every international player by average goals per match, split by competition and season, and include all match evidence.", 2023]
  ]) {
    await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "networkidle" });
    const requestStart = requests.length, privacyStart = privacySnapshots.length;
    pending = waitForAsk();
    await page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true }).fill(question);
    await page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" }).click();
    result = await askResponse(pending, { domain, question, clarification_used: false });
    assert.equal(result.action, "builder");
    continuation = tokenFrom(result);
    const handoff = page.locator(domain === "domestic" ? '#query-builder-modal [data-builder-handoff="true"]' : "#query-builder");
    await handoff.getByLabel("Replacement query shape").waitFor();
    for (const item of result.unresolved) assert.ok((await handoff.textContent()).includes(item));
    for (const [key, value] of Object.entries(result.builder_prefill.interpreted)) {
      if (value != null && value !== "" && (!Array.isArray(value) || value.length)) assert.ok((await handoff.textContent()).includes(`interpreted.${key}`));
    }
    const field = (name) => handoff.locator(`#${domain}-generic-${name}`);
    await field("shape").selectOption("threshold_count");
    await field("subject").selectOption("players");
    await field("measure").selectOption("intercepts");
    await field("ranking").selectOption("");
    await field("comparator").selectOption(">=");
    await field("threshold").fill("1");
    await field("seasons").fill(String(season));
    await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    await handoff.getByText(/Acknowledge every item/).waitFor();
    for (const checkbox of await handoff.locator(`input[id^="${domain}-generic-ack-"]`).all()) await checkbox.check();
    await snapshotPrivacy();
    const draft = { shape: "threshold_count", entity: { type: "players" }, measure: "intercepts", comparator: ">=", threshold: 1, grain: "match", seasons: [season] };
    pending = waitForAsk();
    await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    result = await askResponse(pending, { domain, draft, continuation });
    assert.equal(result.action, "answer");
    assert.equal(result.plan[0].grain, "player_match");
    assert.ok(result.query_budget.used <= 3);
    await page.getByText(/Replacement query: threshold count, players/).waitFor();
    assert.equal(await page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true }).inputValue(), question);
    await snapshotPrivacy();
    for (const secret of [question, continuation]) {
      for (const snapshot of privacySnapshots.slice(privacyStart)) assert.ok(!JSON.stringify(snapshot).includes(secret));
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(secret));
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(secret));
      }
    }
  }

  // Retry a real validation failure, then run a fresh typed request using case-only name changes.
  for (const [domain, question, name, season] of [
    ["domestic", "Compare every team on every stat by venue, opponent and season since 2017.", "Alex Archer", 2025],
    ["international", "Compare every Diamonds player with every Super Netball player on all stats since 2017.", "Liz Watson", 2023]
  ]) {
    await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "networkidle" });
    const requestStart = requests.length, privacyStart = privacySnapshots.length;
    const input = page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true });
    await input.fill(question); pending = waitForAsk();
    await page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" }).click();
    result = await askResponse(pending, { domain, question, clarification_used: false });
    assert.equal(result.action, "builder"); const first = tokenFrom(result);
    const handoff = page.locator(domain === "domestic" ? '#query-builder-modal [data-builder-handoff="true"]' : "#query-builder");
    const field = (key) => handoff.locator(`#${domain}-generic-${key}`);
    await field("shape").selectOption("threshold_count"); await field("subject").selectOption("player");
    await field("subject-name").fill(name.toLowerCase()); await field("measure").selectOption("intercepts");
    await field("ranking").selectOption(""); await field("comparator").selectOption(">="); await field("threshold").fill("1");
    await field("seasons").fill("2035");
    for (const checkbox of await handoff.locator(`input[id^="${domain}-generic-ack-"]`).all()) await checkbox.check();
    pending = waitForAsk(); await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    const rejected = await pending; assert.equal(rejected.status(), 400);
    assert.equal(rejected.request().postDataJSON().continuation, first);
    const invalid = await rejected.json(); assert.equal(invalid.code, "unavailable"); const rotated = tokenFrom(invalid);
    await handoff.getByText(/try again/i).waitFor();
    assert.equal(await field("subject-name").inputValue(), name.toLowerCase());
    assert.equal(await field("seasons").inputValue(), "2035");
    await field("seasons").fill(String(season)); await snapshotPrivacy();
    const draft = { shape: "threshold_count", entity: { type: "player", name: name.toLowerCase() }, measure: "intercepts", comparator: ">=", threshold: 1, grain: "match", seasons: [season] };
    pending = waitForAsk(); await handoff.getByRole("button", { name: "Start new query with these fields" }).click();
    result = await askResponse(pending, { domain, draft });
    assert.equal(result.action, "answer"); assert.equal(result.query_budget.maximum, 3); assert.ok(result.query_budget.used <= 3);
    await page.getByText(/Replacement query: threshold count/).waitFor();
    assert.equal(await input.inputValue(), question); await snapshotPrivacy();
    for (const secret of [question, first, rotated, name.toLowerCase()]) {
      for (const snapshot of privacySnapshots.slice(privacyStart)) assert.ok(!JSON.stringify(snapshot).includes(secret));
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(secret));
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(secret));
      }
    }
  }

  await page.goto(`http://127.0.0.1:${port}/international/query/`, { waitUntil: "networkidle" });
  const internationalQuestion = "What was the Diamonds' highest match score in the past five years?";
  await page.getByLabel("Ask a question").fill(internationalQuestion);
  await page.getByRole("button", { name: "Submit question" }).click();
  await page.locator("#results-content").getByText(/highest recorded match score.*72/).waitFor({ timeout: 15_000 });
  await page.locator("#results-content").getByText(/not every international fixture is covered/).waitFor();
  assert.equal(new URL(page.url()).searchParams.has("q"), false);

  const internationalClarification = "What was Liz Watson's netPoints in the Constellation Cup?";
  pending = waitForAsk();
  await page.getByLabel("Ask a question").fill(internationalClarification);
  await page.getByRole("button", { name: "Submit question" }).click();
  result = await askResponse(pending, { domain: "international", question: internationalClarification, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["scope"]);
  assert.deepEqual(result.rows, []);
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("highest in a match in the last two seasons");
  await snapshotPrivacy();
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "international", question: `${internationalClarification} highest in a match in the last two seasons`, clarification_used: true, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.scope.seasons, [2022, 2024]);
  assert.equal(result.scope.competition, "Constellation Cup");
  assert.deepEqual(result.rows.map((row) => [row.match_id, row.total_value]), [[8803, 110], [8801, 99]]);
  await page.locator("#results-content").getByText(/Liz Watson's highest recorded NetPoints.*110 in 2024/).waitFor();
  await page.locator("#results-content").getByText(/Seasons used: 2022, 2024/).waitFor();
  assert.equal(await page.locator("#results-content tbody tr").count(), 2);
  await snapshotPrivacy();

  const internationalHandoffQuestion = "How many times did Liz Watson record >= 100 net points in a match in 2035?";
  pending = waitForAsk();
  await page.getByLabel("Ask a question").fill(internationalHandoffQuestion);
  await page.getByRole("button", { name: "Submit question" }).click();
  result = await askResponse(pending, { domain: "international", question: internationalHandoffQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  continuation = tokenFrom(result);
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "international", question: internationalHandoffQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  const internationalFirstToken = continuation;
  continuation = tokenFrom(result);
  assert.ok(continuation !== internationalFirstToken, "Continuation must rotate.");
  const internationalBuilder = page.locator("#query-builder");
  await internationalBuilder.getByLabel("Threshold", { exact: true }).waitFor();
  assert.equal(await internationalBuilder.getByLabel("Edit your question").inputValue(), internationalHandoffQuestion);
  assert.equal(await internationalBuilder.getByLabel("Seasons", { exact: false }).inputValue(), "2035");
  await internationalBuilder.getByLabel("Seasons", { exact: false }).fill("2022, 2024");
  await internationalBuilder.getByLabel("Comparator", { exact: true }).selectOption(">");
  await internationalBuilder.getByLabel("Threshold", { exact: true }).fill("98");
  await internationalBuilder.getByLabel("Opponent", { exact: false }).fill("New Zealand");
  await internationalBuilder.getByLabel("Competition", { exact: false }).fill("Constellation Cup");
  await snapshotPrivacy();
  pending = waitForAsk();
  await internationalBuilder.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "international", draft: { shape: "threshold_count", entity: { type: "player", name: "Liz Watson" }, measure: "netPoints", comparator: ">", threshold: 98, grain: "match", seasons: [2022, 2024], opponent: { type: "team", name: "New Zealand" }, competition: "Constellation Cup" }, continuation });
  assert.equal(result.action, "answer");
  assert.deepEqual(result.parsed.seasons, [2022, 2024]);
  assert.deepEqual(result.scope.seasons, [2022, 2024]);
  assert.equal(result.summary.match_count, 2);
  assert.deepEqual(result.rows.map((row) => [row.match_id, row.total_value]), [[8803, 110], [8801, 99]]);
  await page.locator("#results-content").getByText(/Liz Watson.*2 matches/i).waitFor({ timeout: 15_000 });
  await page.locator("#results-content").getByText(/Seasons used: 2022, 2024/).waitFor();
  assert.equal(await page.locator("#results-content tbody tr").count(), 2);
  await snapshotPrivacy();

  // Continue an unavailable international season through the editable score comparison.
  const intlComparisonQuestion = "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?";
  const intlComparisonRequestStart = requests.length, intlComparisonSnapshotStart = privacySnapshots.length;
  pending = waitForAsk();
  await page.getByLabel("Ask a question").fill(intlComparisonQuestion);
  await page.getByRole("button", { name: "Submit question" }).click();
  result = await askResponse(pending, { domain: "international", question: intlComparisonQuestion, clarification_used: false });
  assert.equal(result.action, "clarify");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  assert.equal(result.query_budget.maximum, 3); assert.ok(result.query_budget.used <= 3);
  continuation = tokenFrom(result);
  const intlComparisonFirstToken = continuation;
  await page.getByLabel("Your answer to the follow-up").fill("2035");
  pending = waitForAsk();
  await page.getByRole("button", { name: "Continue", exact: true }).click();
  result = await askResponse(pending, { domain: "international", question: intlComparisonQuestion, clarification_used: true, continuation });
  assert.equal(result.action, "builder");
  assert.deepEqual(result.missing, ["season_not_in_archive"]);
  assert.equal(result.query_budget.maximum, 3); assert.ok(result.query_budget.used <= 3);
  continuation = tokenFrom(result); assert.notEqual(continuation, intlComparisonFirstToken);
  const intlComparisonHandoff = page.locator("#query-builder");
  assert.equal(await intlComparisonHandoff.getByLabel("Edit your question").inputValue(), intlComparisonQuestion);
  assert.equal(await intlComparisonHandoff.getByLabel("Team 1").inputValue(), "Australian Diamonds");
  assert.equal(await intlComparisonHandoff.getByLabel("Team 2").inputValue(), "England");
  assert.equal(await intlComparisonHandoff.getByLabel("Competition", { exact: false }).inputValue(), "Netball World Cup");
  assert.equal(await intlComparisonHandoff.getByLabel("Season", { exact: false }).inputValue(), "");
  assert.equal(await intlComparisonHandoff.getByLabel("Compare by", { exact: false }).inputValue(), "");
  await intlComparisonHandoff.getByRole("button", { name: "Run edited fields" }).click();
  assert.equal(requests.slice(intlComparisonRequestStart).filter((request) => request.url.endsWith("/api/ask")).length, 2);
  await intlComparisonHandoff.getByLabel("Season", { exact: false }).fill("2023");
  await intlComparisonHandoff.getByLabel("Compare by", { exact: false }).selectOption("total");
  await snapshotPrivacy();
  const intlHandoffDraft = { shape: "comparison", entities: [{ type: "team", name: "Australian Diamonds" }, { type: "team", name: "England" }], measure: "team_match_score", competition: "Netball World Cup", seasons: [2023], grain: "season", aggregation: "total" };
  pending = waitForAsk();
  await intlComparisonHandoff.getByRole("button", { name: "Run edited fields" }).click();
  result = await askResponse(pending, { domain: "international", draft: intlHandoffDraft, continuation });
  assert.equal(result.action, "answer"); assert.deepEqual(result.plan, [intlHandoffDraft]);
  assert.deepEqual(result.scope.seasons, [2023]); assert.equal(result.scope.competition, "Netball World Cup");
  assert.equal(result.query_budget.maximum, 3); assert.ok(result.query_budget.used <= 3);
  assert.deepEqual(result.seasonal_results.map((row) => [row.entity_name, row.total_value]), [["Australian Diamonds", 310], ["England", 299]]);
  assert.ok(result.rows.every((row) => row.season === 2023 && row.competition_name === "Netball World Cup" && row.measure === "team_match_score"));
  assert.deepEqual(result.rows.filter((row) => row.match_id === 8802).map((row) => [row.squad_name, row.total_value]).sort(), [["Australian Diamonds", 70], ["England", 65]]);
  await page.locator("#results-content").getByText(result.answer, { exact: true }).waitFor();
  await page.locator("#results-content").getByText(/Compare by: Total/).waitFor();
  assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
  await snapshotPrivacy();
  for (const text of [intlComparisonQuestion, "Compare Australian Diamonds and England on total match scores in the 2023 Netball World Cup?", "Australian Diamonds", "England", "Netball World Cup", intlComparisonFirstToken, continuation]) {
    for (const snapshot of privacySnapshots.slice(intlComparisonSnapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text), "Comparison question or bearer persisted in browser state.");
    for (const request of requests.slice(intlComparisonRequestStart)) {
      assert.ok(!decodeURIComponent(request.url).includes(text), "Comparison question or bearer leaked in a URL.");
      if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Comparison question or bearer leaked outside /ask.");
    }
  }

  // The standalone comparison starts a new query, independently of the preceding handoff.
  const intlDraft = { shape: "comparison", entities: [{ type: "team", name: "Australian Diamonds" }, { type: "team", name: "England" }], measure: "team_match_score", seasons: [2023], grain: "season", aggregation: "total", competition: "Netball World Cup" };
  for (const aggregation of ["total", "average"]) {
    await page.getByRole("button", { name: "Start a new team score comparison" }).click();
    const comparison = page.locator("#comparison-panel");
    await comparison.getByLabel("Team 1", { exact: false }).fill("Australian Diamonds");
    await comparison.getByLabel("Team 2", { exact: false }).fill("England");
    await comparison.getByLabel("Competition", { exact: false }).fill("Netball World Cup");
    await comparison.getByLabel("Season", { exact: false }).fill("2023");
    await comparison.getByLabel("Compare by").selectOption(aggregation);
    pending = waitForAsk();
    await comparison.getByRole("button", { name: "Run comparison" }).click();
    result = await askResponse(pending, { domain: "international", draft: { ...intlDraft, aggregation } });
    assert.deepEqual(result.plan, [{ ...intlDraft, aggregation }]);
    assert.deepEqual(result.scope.seasons, [2023]);
    assert.equal(result.scope.competition, "Netball World Cup");
    assert.deepEqual(result.seasonal_results.map((row) => [row.entity_name, row.total_value]), [["Australian Diamonds", 310], ["England", 299]]);
    await page.locator("#results-content").getByText(result.answer, { exact: true }).waitFor();
    await page.locator("#results-content").getByText(aggregation === "total" ? /Compare by: Total/ : /Compare by: Average per match/).waitFor();
    assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
    await snapshotPrivacy();
  }

  await page.getByRole("button", { name: "Start a new team score comparison" }).click();
  const invalidInternational = page.locator("#comparison-panel");
  await invalidInternational.getByLabel("Team 1", { exact: false }).fill("Australian Diamonds");
  await invalidInternational.getByLabel("Team 2", { exact: false }).fill("Unknown archive team");
  await invalidInternational.getByLabel("Competition", { exact: false }).fill("Netball World Cup");
  await invalidInternational.getByLabel("Season", { exact: false }).fill("2023");
  pending = waitForAsk();
  await invalidInternational.getByRole("button", { name: "Run comparison" }).click();
  const invalidInternationalResponse = await pending;
  assert.equal(invalidInternationalResponse.status(), 400);
  assert.equal((await invalidInternationalResponse.json()).code, "unavailable");
  await invalidInternational.getByText(/could not validate those fields/i).waitFor();
  assert.equal(await page.locator("#query-results").isVisible(), false);

  const builderQuestion = "How many times did the Diamonds score at least 70 points against England in the World Cup?";
  await page.getByLabel("Ask a question").fill(builderQuestion);
  await page.getByRole("button", { name: "Submit question" }).click();
  await page.locator("#query-builder").getByText("England", { exact: true }).waitFor();
  await page.locator("#query-builder").getByText("Netball World Cup", { exact: true }).waitFor();
  await page.locator("#query-builder").getByText(/>= 70 Points/).waitFor();
  assert.equal(await page.getByLabel("Edit your question").inputValue(), builderQuestion);
  await snapshotPrivacy();
  assert.deepEqual(pageErrors, []);

  const askUrl = `http://127.0.0.1:${port}/api/ask`;
  const questions = requests.filter((request) => request.url === askUrl && request.method === "POST")
    .map((request) => JSON.parse(request.body).question).filter((question) => typeof question === "string");
  assert.ok(questions.includes(domesticClarification) && questions.includes(internationalClarification));
  const privateText = [...questions, `Which players had >= 8 ${groupHasGain ? "gains" : "intercepts"} in 2025?`, "highest in a match in 2024", "highest in a match in the last two seasons"];
  const events = privacySnapshots.flatMap((snapshot) => snapshot.events);
  assert.ok(events.some((event) => event.name === "ask_stats_submitted"));
  assert.ok(events.some((event) => event.name === "international_query_submitted"));
  for (const token of continuations) {
    for (const request of requests) {
      assert.ok(!request.url.includes(token), "Bearers must not enter request URLs.");
      if (request.url !== askUrl || request.method !== "POST") assert.ok(!String(request.body).includes(token), "Bearers must not enter other requests.");
    }
    for (const snapshot of privacySnapshots) assert.ok(!JSON.stringify(snapshot).includes(token), "Bearers must not enter URLs, telemetry or storage.");
  }
  for (const question of privateText) {
    for (const request of requests) {
      assert.ok(!decodeURIComponent(request.url.replace(/\+/g, " ")).includes(question), "Questions must not appear in request URLs.");
      if (request.url !== askUrl || request.method !== "POST") {
        assert.ok(!String(request.body).includes(question), "Questions must not appear in other request bodies.");
      }
    }
    for (const snapshot of privacySnapshots) {
      assert.equal(new URL(snapshot.url).searchParams.has("q"), false, "Raw questions must stay out of browser URLs.");
      assert.ok(!decodeURIComponent(snapshot.url.replace(/\+/g, " ")).includes(question), "Questions must not appear in browser URLs.");
      assert.ok(!JSON.stringify(snapshot.events).includes(question), "Questions must not appear in telemetry events.");
      assert.ok(!JSON.stringify([snapshot.local, snapshot.session]).includes(question), "Questions must not persist in browser storage.");
    }
  }

  }

  // Complex B02/B06 handoffs keep their metadata and require explicit replacement, in a real browser.
  for (const [domain, question, interpreted, unresolved] of [
    ["domestic", "Find players whose feeds improved each year, compare their netPoints, then show each player's three best matches from 2017 onward.",
      { domain: "domestic", measure: "feeds", secondary_measure: "netPoints", match_evidence: { limit: 3 }, season_window: { kind: "since", from: 2017 }, extra_constraint: "home" }, ["improvement_definition", "evidence_matches"]],
    ["international", "Rank every international player by average goals per match, split by competition and season, and include all match evidence.",
      { domain: "international", group_type: "players", measure: "goals", aggregation: "average" }, ["competition", "seasons", "evidence_limit"]]
  ]) {
    const token = `${domain}-generic-private-bearer`, seen = [], requestStart = requests.length, snapshotStart = privacySnapshots.length;
    const draft = { shape: "threshold_count", entity: { type: "players" }, measure: "intercepts", comparator: ">=", threshold: 3, grain: "match", seasons: [2023] };
    const mock = async (route) => {
      const body = route.request().postDataJSON(); seen.push(body);
      if (seen.length === 1) return route.fulfill({ json: { action: "builder", continuation: token, unresolved,
        builder_prefill: { domain, question, interpreted, unexpected_field: { limit: 8 } } } });
      assert.deepEqual(body, { domain, draft, continuation: token });
      return route.fulfill({ json: { action: "answer", status: "supported", answer: "Bounded result ready", plan: [{ ...draft, grain: "player_match" }],
        parsed: { intent_type: "count", subject_type: "player", stat: draft.measure, comparison: draft.comparator, threshold: draft.threshold, seasons: draft.seasons },
        scope: { domain, seasons: draft.seasons, team: null, opponent: null, competition: null }, query_budget: { used: 2, maximum: 3 },
        summary: { question_type: "threshold_count", match_count: 0, recorded_match_count: 0,
          performance_count: 0, recorded_performance_count: 0, evidence_count: 0, evidence_truncated: false }, rows: [] } });
    };
    await page.route("**/api/ask", mock);
    await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "domcontentloaded" });
    await page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true }).fill(question);
    await page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" }).click();
    const handoff = page.locator(domain === "domestic" ? '#query-builder-modal [data-builder-handoff="true"]' : "#query-builder");
    await handoff.getByLabel("Replacement query shape").waitFor();
    assert.equal(await handoff.getByLabel("Edit your question").inputValue(), question);
    for (const item of [...unresolved, "unexpected_field", ...Object.keys(interpreted)]) assert.ok((await handoff.textContent()).includes(item), `Missing ${item}`);
    const field = (name) => handoff.locator(`#${domain}-generic-${name}`);
    await field("shape").selectOption("threshold_count");
    await field("subject").selectOption("players");
    await field("measure").selectOption("intercepts");
    await field("ranking").selectOption("");
    await field("comparator").selectOption(">=");
    await field("threshold").fill("3");
    await field("seasons").fill("2023");
    await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    assert.equal(seen.length, 1);
    for (const checkbox of await handoff.locator(`input[id^="${domain}-generic-ack-"]`).all()) await checkbox.check();
    await handoff.getByLabel("Edit your question").fill(`${question} Changed`);
    await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    assert.equal(seen.length, 1);
    await handoff.getByLabel("Edit your question").fill(question);
    await snapshotPrivacy();
    await handoff.getByRole("button", { name: "Run replacement fields" }).click();
    await page.getByText(/Replacement query: threshold count, players/).waitFor();
    assert.equal(seen.length, 2);
    assert.equal(await page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true }).inputValue(), question);
    await snapshotPrivacy();
    await page.unroute("**/api/ask", mock);
    for (const secret of [question, token]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(secret));
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(secret));
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(secret));
      }
    }
  }

  // Exercise the international builder handoff in Chromium with the promised prefill contract too.
  {
    const question = "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?";
    const rotated = "international-handoff-rotated-secret";
    const entities = [{ type: "team", id: 901, name: "Australian Diamonds" }, { type: "team", id: 903, name: "England" }];
    const interpreted = { domain: "international", shape: "comparison", entity: entities[0], entities, measure: "team_match_score", ranking: "highest", seasons: [], grain: "season", competition: "Netball World Cup" };
    const draft = { shape: "comparison", entities: entities.map(({ type, name }) => ({ type, name })), measure: "team_match_score", competition: "Netball World Cup", seasons: [2023], grain: "season", aggregation: "total" };
    const rows = entities.map((e, i) => ({ squad_id: e.id, squad_name: e.name, season: 2023, match_id: 8802, competition_name: draft.competition, total_value: 70 - i * 5, measure: draft.measure }));
    const seasonal_results = entities.map((e, i) => ({ entity_id: e.id, entity_name: e.name, season: 2023, total_value: 70 - i * 5, matches_played: 1, average_per_match: 70 - i * 5 }));
    const seen = [], requestStart = requests.length, snapshotStart = privacySnapshots.length;
    const mock = async (route) => {
      const body = route.request().postDataJSON(); seen.push(body);
      if (seen.length === 1) {
        assert.deepEqual(body, { domain: "international", question, clarification_used: false });
        return route.fulfill({ json: { action: "builder", missing: ["season_not_in_archive"], continuation: rotated,
          builder_prefill: { domain: "international", question, shape: "comparison", subject_type: "team", subject: entities[0].name, subjects: entities.map((e) => e.name), stat: "points", seasons: [], ranking: "highest", filters: [], competition: draft.competition, interpreted } } });
      }
      assert.deepEqual(body, { domain: "international", draft, continuation: rotated });
      return route.fulfill({ json: { action: "answer", status: "supported", answer: "International handoff ready", plan: [draft],
        parsed: { intent_type: "comparison", subject_type: "team", subject_label: "Australian Diamonds vs England", stat: "points", seasons: [2023], competition: draft.competition },
        scope: { domain: "international", seasons: [2023], competition: draft.competition }, summary: { question_type: "comparison", match_count: 2, evidence_count: 2, evidence_truncated: false }, query_budget: { used: 3, maximum: 3 }, rows, seasonal_results } });
    };
    await page.route("**/api/ask", mock);
    await page.goto(`http://127.0.0.1:${port}/international/query/`, { waitUntil: "domcontentloaded" });
    await page.getByLabel("Ask a question").fill(question);
    await page.getByRole("button", { name: "Submit question" }).click();
    const handoff = page.locator("#query-builder");
    assert.equal(await handoff.getByLabel("Edit your question").inputValue(), question);
    assert.equal(await handoff.getByLabel("Team 1").inputValue(), entities[0].name);
    assert.equal(await handoff.getByLabel("Team 2").inputValue(), entities[1].name);
    assert.equal(await handoff.getByLabel("Competition", { exact: false }).inputValue(), draft.competition);
    assert.equal(await handoff.getByLabel("Season", { exact: false }).inputValue(), "");
    assert.equal(await handoff.getByLabel("Compare by", { exact: false }).inputValue(), "");
    await handoff.getByLabel("Season", { exact: false }).fill("2023");
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    assert.equal(seen.length, 1);
    await handoff.getByLabel("Compare by", { exact: false }).selectOption("total");
    await snapshotPrivacy();
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    await page.getByText("International handoff ready", { exact: true }).waitFor();
    assert.equal(seen.length, 2);
    assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
    await snapshotPrivacy();
    await page.unroute("**/api/ask", mock);
    for (const text of [question, "Compare Australian Diamonds and England on total match scores in the 2023 Netball World Cup?", "Australian Diamonds", "England", "Netball World Cup", rotated]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text));
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(text));
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text));
      }
    }
  }

  // Standalone form behaviour with contract-shaped responses, even before the API supports it.
  {
    const draft = { shape: "comparison", entities: [{ type: "team", name: "Australian Diamonds" }, { type: "team", name: "England" }], measure: "team_match_score", seasons: [2023], grain: "season", aggregation: "average", competition: "Netball World Cup" };
    const answer = { action: "answer", status: "supported", answer: "Typed comparison ready", plan: [draft], parsed: { intent_type: "comparison", subject_type: "team", subject_label: "Australian Diamonds vs England", stat: "points", seasons: [2023], competition: "Netball World Cup" }, scope: { domain: "international", seasons: [2023], competition: "Netball World Cup" }, summary: { match_count: 2 }, seasonal_results: [{ entity_name: "Australian Diamonds", season: 2023, total_value: 62, matches_played: 1, average_per_match: 62 }, { entity_name: "England", season: 2023, total_value: 58, matches_played: 1, average_per_match: 58 }], rows: [] };
    let mode = "clarify";
    let release;
    let seen = [];
    const requestStart = requests.length;
    const snapshotStart = privacySnapshots.length;
    const mock = async (route) => {
      const body = route.request().postDataJSON();
      seen.push(body);
      if (mode === "clarify") return route.fulfill({ json: { action: "clarify", clarification: "Which season?", missing: ["season"], continuation: "private-bearer" } });
      assert.deepEqual(body, { domain: "international", draft });
      if (mode === "delay") await new Promise((resolve) => { release = resolve; });
      if (mode === "error") return route.fulfill({ status: 400, json: { error: "Invalid draft." } });
      return route.fulfill({ json: mode === "mismatch" ? { ...answer, plan: [{ ...draft, opponent: { type: "team", name: "New Zealand" } }] } : answer });
    };
    await page.route("**/api/ask", mock);
    for (const width of [390, 1280]) {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(`http://127.0.0.1:${port}/international/query/`, { waitUntil: "domcontentloaded" });
      mode = "clarify";
      await page.getByLabel("Ask a question").fill("Private previous question");
      await page.getByRole("button", { name: "Submit question" }).click();
      await page.getByLabel("Your answer to the follow-up").waitFor();
      const start = page.getByRole("button", { name: "Start a new team score comparison" });
      await start.focus();
      await page.keyboard.press("Enter");
      assert.equal(await start.getAttribute("aria-expanded"), "true");
      const form = page.locator("#comparison-panel");
      const team1 = form.getByLabel("Team 1", { exact: false });
      const team2 = form.getByLabel("Team 2", { exact: false });
      assert.equal(await team1.evaluate((el) => el === document.activeElement), true);
      assert.equal(await team1.inputValue(), "");
      await team1.fill("Australian Diamonds");
      await team2.fill("Australian Diamonds");
      await form.getByLabel("Competition", { exact: false }).fill("Netball World Cup");
      await form.getByLabel("Season", { exact: false }).fill("2023");
      await form.getByLabel("Compare by").selectOption("average");
      const before = seen.length;
      await form.getByRole("button", { name: "Run comparison" }).click();
      await form.getByText(/two distinct teams/i).waitFor();
      assert.equal(seen.length, before);
      await team2.fill("England");
      mode = "mismatch";
      await form.getByRole("button", { name: "Run comparison" }).click();
      await form.getByText(/could not confirm/i).waitFor();
      assert.equal(await page.getByText("Typed comparison ready").count(), 0);
      mode = "error";
      await form.getByRole("button", { name: "Run comparison" }).click();
      await form.getByText(/could not be completed/i).waitFor();
      mode = "delay";
      await form.getByRole("button", { name: "Run comparison" }).click();
      await form.getByText(/Checking the archive/i).waitFor();
      await team2.fill("New Zealand");
      while (!release) await new Promise((resolve) => setTimeout(resolve, 10));
      release();
      await form.getByRole("button", { name: "Run comparison" }).waitFor({ state: "visible" });
      await page.waitForFunction(() => !document.getElementById("comparison-submit").disabled);
      assert.equal(await page.getByText("Typed comparison ready").count(), 0);
      await team2.fill("England");
      mode = "answer";
      await form.getByRole("button", { name: "Run comparison" }).click();
      await page.getByText("Typed comparison ready").waitFor();
      assert.match(await page.locator("#results-content").innerText(), /Compare by: Average per match/);
      assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1), false);
      await snapshotPrivacy();
      release = null;
    }
    await page.unroute("**/api/ask", mock);
    for (const text of ["private-bearer", "Australian Diamonds", "England", "Netball World Cup", "Private previous question"]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) {
        assert.ok(!JSON.stringify(snapshot).includes(text), "Comparison fields must not enter URLs, telemetry or storage.");
      }
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(text), "Comparison fields must not enter request URLs.");
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Comparison fields must not enter other requests.");
      }
    }
  }

  // Exercise the new /ask shapes with bounded API-like responses on both screens.
  const evidenceFixtures = {
    leaderboard: {
      action: "answer", status: "supported", answer: "Recorded leaderboard.",
      parsed: { intent_type: "leaderboard", subject_type: "player", stat: "gain", seasons: [2025] },
      summary: { question_type: "leaderboard", match_count: 2, performance_count: 24, result_count: 21, results_truncated: true, evidence_truncated: true },
      scope: { seasons: [2025], coverage: "Confirmed archive matches only" },
      results: [{ player_id: 7, player_name: "Alex Archer", total_value: 35, matches_played: 4 }],
      rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, total_value: 9, utc_start_time: "2025-05-01 23:00:00", competition_name: "Cup" }]
    },
    combination: {
      action: "answer", status: "supported", answer: "Matching conditions.",
      parsed: { intent_type: "combination", subject_type: "player", stat: "gain", conditions: [{ measure: "gain", comparator: ">=", threshold: 5 }, { measure: "intercepts", comparator: ">=", threshold: 2 }], logic: "AND" },
      summary: { question_type: "combination", match_count: 1, performance_count: 2, evidence_truncated: true },
      rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, gain: 5, intercepts: 2, total_value: 5 }]
    },
    seasonal: {
      action: "answer", status: "supported", answer: "Missing data is not zero; shared fixtures can appear twice.",
      parsed: { intent_type: "trend", subject_type: "team", stat: "gain", seasons: [2024, 2025] },
      summary: { question_type: "trend", match_count: 4, evidence_truncated: true },
      scope: { seasons: [2024, 2025], coverage: "Available archive only" },
      seasonal_results: [{ entity_id: 7, entity_name: "Hawks", season: 2024, total_value: 10, matches_played: 2, average_per_match: 5 }],
      rows: [{ squad_id: 7, squad_name: "Hawks", opponent: "Swifts", season: 2024, match_id: 5002, total_value: 6, utc_start_time: "2024-06-01 23:00:00", competition_name: "Cup" }]
    },
    comparison: {
      action: "answer", status: "supported", answer: "Comparison: shared fixtures can appear twice.",
      parsed: { intent_type: "comparison", subject_type: "team", stat: "points", seasons: [2024] },
      summary: { question_type: "comparison", match_count: 2, evidence_truncated: false },
      seasonal_results: [{ entity_id: 7, entity_name: "Hawks", season: 2024, total_value: 62, matches_played: 1, average_per_match: 62 }, { entity_id: 8, entity_name: "Swifts", season: 2024, total_value: 58, matches_played: 1, average_per_match: 58 }],
      rows: [{ squad_id: 7, squad_name: "Hawks", opponent: "Swifts", season: 2024, match_id: 5002, total_value: 62 }, { squad_id: 8, squad_name: "Swifts", opponent: "Hawks", season: 2024, match_id: 5002, total_value: 58 }]
    },
    count: {
      action: "answer", status: "supported", answer: "One recorded performance met the threshold.",
      parsed: { intent_type: "count", subject_type: "player", stat: "gain", comparison: ">=", threshold: 5 },
      summary: { question_type: "threshold_count", match_count: 1, performance_count: 1 },
      rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, total_value: 5, gain: 5 }]
    },
    wins: {
      action: "answer", status: "supported", answer: "Hawks won 1 of 2 recorded matches.",
      parsed: { intent_type: "count", subject_type: "team", measure: "wins", stat: "points" },
      summary: { question_type: "team_wins", match_count: 1 },
      rows: [{ squad_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, team_score: 62, opponent_score: 58, total_value: 62 }]
    }
  };
  const mockAsk = async (route) => {
    const body = route.request().postDataJSON();
    await route.fulfill({ json: evidenceFixtures[body.question] });
  };
  await page.route("**/api/ask", mockAsk);
  for (const width of [390, 1280]) {
    await page.setViewportSize({ width, height: 900 });
    for (const domain of ["domestic", "international"]) {
      await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "domcontentloaded" });
      const input = domain === "domestic" ? page.getByLabel("Question", { exact: true }) : page.getByLabel("Ask a question");
      const submit = page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" });
      const root = domain === "domestic" ? page.locator("#main-content") : page.locator("#results-content");
      for (const shape of Object.keys(evidenceFixtures)) {
        await input.fill(shape);
        await submit.click();
        await root.getByText(evidenceFixtures[shape].answer, { exact: true }).waitFor();
        const evidence = root.locator("table").filter({ hasText: ["seasonal", "comparison"].includes(shape) ? "5002" : "5001" });
        assert.equal(await evidence.count(), 1, `${domain} ${shape} needs match evidence`);
        const cells = evidence.locator("tbody tr:first-child td");
        assert.ok(await cells.count() > 0);
        const headings = await evidence.locator("thead th").allTextContents();
        const labels = await Promise.all((await cells.all()).map((cell) => cell.getAttribute("data-label")));
        assert.deepEqual(labels, headings, `${domain} ${shape} needs the right responsive labels`);
        if (shape === "leaderboard") {
          const leaders = root.locator("table").filter({ has: page.locator("caption", { hasText: "Leaderboard results" }) });
          assert.equal(await leaders.count(), 1);
          assert.match(await leaders.innerText(), /Alex Archer.*35.*4/s);
          assert.match(await root.innerText(), /24 matching performances/);
          assert.match(await root.innerText(), /21 ranked subjects/);
          assert.match(await root.innerText(), /truncated/i);
          assert.match(await evidence.locator("a").first().getAttribute("href"), /player/);
          assert.match(await root.innerText(), /Seasons used: 2025.*Confirmed archive matches only/s);
          if (domain === "international") assert.match(await evidence.innerText(), /2025-05-01 \(UTC\)/);
          else assert.equal(await evidence.getByRole("link", { name: "3", exact: true }).getAttribute("href"), "/round/?season=2025&round=3");
          const leaderLabels = await leaders.locator("tbody tr:first-child td").evaluateAll((cells) => cells.map((cell) => cell.dataset.label));
          assert.deepEqual(leaderLabels, await leaders.locator("thead th").allTextContents());
        } else if (shape === "combination") {
          assert.match(await evidence.textContent(), /Gain.*Intercepts/s);
          const values = await cells.allTextContents();
          assert.ok(values.includes("5") && values.includes("2"));
          assert.match(await root.innerText(), /2 matching performances/);
          assert.equal(await root.getByText("Leaderboard results").count(), 0, "Old aggregates must be removed.");
        } else if (shape === "seasonal") {
          assert.match(await root.innerText(), /Missing data is not zero/);
          assert.match(await root.innerText(), /subject-match records/i);
          const totals = root.locator("table").filter({ has: page.locator("caption", { hasText: "Seasonal results" }) });
          assert.match(await totals.innerText(), /Hawks.*2024.*10.*2.*5/s);
          assert.equal(await totals.locator("tbody tr").count(), 1, "Missing seasons must not become zero rows.");
        } else if (shape === "comparison") {
          const totals = root.locator("table").filter({ has: page.locator("caption", { hasText: "Seasonal results" }) });
          assert.equal(await totals.locator("tbody tr").count(), 2);
          assert.match(await root.innerText(), /subject-match records/i);
          assert.match(await totals.innerText(), /Hawks.*62.*Swifts.*58/s);
        } else if (shape === "count") {
          assert.match(await root.innerText(), />= 5/);
          assert.ok((await cells.allTextContents()).includes("5"));
          assert.equal(await root.getByText("Seasonal results").count(), 0);
        } else {
          assert.match(await evidence.textContent(), /Team score.*Opponent score/s);
          assert.equal(await evidence.locator('td[data-label="Team score"]').textContent(), "62");
          assert.equal(await evidence.locator('td[data-label="Opponent score"]').textContent(), "58");
          assert.equal(await root.getByText("Seasonal results").count(), 0);
        }
        const overflows = await page.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1);
        assert.equal(overflows, false, `${domain} ${shape} evidence must not overflow at ${width}px`);
      }
    }
  }
  await page.unroute("**/api/ask", mockAsk);

  // Exact gains journey in a real browser, using contract responses because the fixture has no gains.
  {
    const question = "Which players had at least 8 gains in 2035?";
    const first = "group-private-first-bearer", rotated = "group-private-rotated-bearer";
    const requestStart = requests.length, snapshotStart = privacySnapshots.length;
    let step = 0;
    const groupMock = async (route) => {
      const body = route.request().postDataJSON();
      if (step === 0) {
        assert.deepEqual(body, { domain: "domestic", question, clarification_used: false });
        await route.fulfill({ json: { action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?", continuation: first } });
      } else if (step === 1) {
        assert.deepEqual(body, { domain: "domestic", question, clarification_used: true, continuation: first });
        const interpreted = { domain: "domestic", shape: "threshold_count", entity: { type: "players" }, measure: "gain", comparator: ">=", threshold: 8, ranking: "highest", seasons: [], grain: "match" };
        await route.fulfill({ json: { action: "builder", missing: ["season_not_in_archive"], continuation: rotated, builder_prefill: { domain: "domestic", question, shape: "list", subject_type: "players", subjects: [], subject: null, stat: "gain", seasons: [], ranking: "highest", filters: [{ stat: "gain", operator: ">=", threshold: 8 }], interpreted } } });
      } else {
        const draft = { shape: "threshold_count", entity: { type: "players" }, measure: "gain", comparator: ">=", threshold: 8, grain: "match", seasons: [2025] };
        assert.deepEqual(body, { domain: "domestic", draft, continuation: rotated });
        await route.fulfill({ json: { action: "answer", status: "supported", answer: "Group gains answer ready", plan: [{ ...draft, grain: "player_match" }], parsed: { intent_type: "count", subject_type: "player", stat: "gain", comparison: ">=", threshold: 8, seasons: [2025] }, scope: { domain: "domestic", seasons: [2025], team: null, opponent: null, competition: null }, summary: {}, rows: [] } });
      }
      step++;
    };
    await page.route("**/api/ask", groupMock);
    await page.goto(`http://127.0.0.1:${port}/query/`, { waitUntil: "domcontentloaded" });
    await page.getByLabel("Question", { exact: true }).fill(question);
    await page.getByRole("button", { name: "Ask the archive" }).click();
    await page.getByLabel("Your answer to the follow-up").fill("2035");
    await page.getByRole("button", { name: "Continue", exact: true }).click();
    const handoff = page.locator('#query-builder-modal [data-builder-handoff="true"]');
    assert.equal(await handoff.getByLabel("Edit your question").inputValue(), question);
    assert.equal(await handoff.getByLabel("Subject", { exact: true }).count(), 0);
    assert.equal(await handoff.getByLabel("Measure", { exact: true }).inputValue(), "gain");
    assert.equal(await handoff.getByLabel("Comparator", { exact: true }).inputValue(), ">=");
    assert.equal(await handoff.getByLabel("Threshold", { exact: true }).inputValue(), "8");
    assert.equal(await handoff.getByLabel("Seasons", { exact: false }).inputValue(), "");
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    assert.equal(step, 2, "An empty season must not run an all-time query.");
    await handoff.getByLabel("Seasons", { exact: false }).fill("2025");
    await snapshotPrivacy();
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    await page.getByText("Group gains answer ready", { exact: true }).waitFor();
    await snapshotPrivacy();
    assert.equal(step, 3);
    await page.unroute("**/api/ask", groupMock);
    for (const text of [question, "Which players had >= 8 gains in 2025?", first, rotated]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text), "Question or bearer persisted in browser state.");
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(text), "Question or bearer leaked in a URL.");
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Question or bearer leaked outside /ask.");
      }
    }
  }

  // Exercise the comparison handoff in Chromium even when the live API is unavailable.
  {
    const question = "Compare Alex Archer and Tahlia Turner on intercepts in 2035?";
    const first = "comparison-private-first-bearer", rotated = "comparison-private-rotated-bearer";
    const entities = [{ type: "player", id: 1, name: "Alex Archer" }, { type: "player", id: 2, name: "Tahlia Turner" }];
    const interpreted = { domain: "domestic", shape: "comparison", entity: entities[0], entities, measure: "intercepts", ranking: "highest", seasons: [], grain: "season" };
    const draft = { shape: "comparison", entities: entities.map(({ type, name }) => ({ type, name })), measure: "intercepts", seasons: [2025], grain: "season", aggregation: "total" };
    let step = 0;
    const requestStart = requests.length, snapshotStart = privacySnapshots.length;
    const mock = async (route) => {
      const body = route.request().postDataJSON();
      if (step === 0) {
        assert.deepEqual(body, { domain: "domestic", question, clarification_used: false });
        await route.fulfill({ json: { action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?", continuation: first, query_budget: { used: 1, maximum: 3 } } });
      } else if (step === 1) {
        assert.deepEqual(body, { domain: "domestic", question, clarification_used: true, continuation: first });
        await route.fulfill({ json: { action: "builder", missing: ["season_not_in_archive"], continuation: rotated, query_budget: { used: 2, maximum: 3 },
          builder_prefill: { domain: "domestic", question, shape: "comparison", subject_type: "player", subjects: entities.map((e) => e.name), subject: entities[0].name, stat: "intercepts", seasons: [], ranking: "highest", filters: [], interpreted } } });
      } else {
        assert.deepEqual(body, { domain: "domestic", draft, continuation: rotated });
        const rows = entities.map((e, i) => ({ player_id: e.id, player_name: e.name, season: 2025, match_id: 5001, total_value: 9 - i, measure: "intercepts" }));
        const seasonal_results = entities.map((e, i) => ({ entity_id: e.id, entity_name: e.name, season: 2025, total_value: 9 - i, matches_played: 1, average_per_match: 9 - i }));
        await route.fulfill({ json: { action: "answer", status: "supported", answer: "Comparison handoff ready", plan: [draft],
          parsed: { intent_type: "comparison", subject_type: "player", player_name: "Alex Archer", subject_label: "Alex Archer vs Tahlia Turner", stat: "intercepts", seasons: [2025] },
          scope: { domain: "domestic", seasons: [2025], team: null, opponent: null, competition: null },
          summary: { question_type: "comparison", match_count: 2, evidence_count: 2, evidence_truncated: false }, query_budget: { used: 3, maximum: 3 }, rows, seasonal_results } });
      }
      step++;
    };
    await page.route("**/api/ask", mock);
    await page.goto(`http://127.0.0.1:${port}/query/`, { waitUntil: "domcontentloaded" });
    await page.getByLabel("Question", { exact: true }).fill(question);
    await page.getByRole("button", { name: "Ask the archive" }).click();
    await page.getByLabel("Your answer to the follow-up").fill("2035");
    await page.getByRole("button", { name: "Continue", exact: true }).click();
    const handoff = page.locator('#query-builder-modal [data-builder-handoff="true"]');
    assert.equal(await handoff.getByLabel("Edit your question").inputValue(), question);
    assert.equal(await handoff.getByLabel("Player 1").inputValue(), "Alex Archer");
    assert.equal(await handoff.getByLabel("Player 2").inputValue(), "Tahlia Turner");
    assert.equal(await handoff.getByLabel("Seasons", { exact: false }).inputValue(), "");
    assert.equal(await handoff.getByLabel("Compare by", { exact: false }).inputValue(), "");
    await handoff.getByLabel("Seasons", { exact: false }).fill("2025");
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    assert.equal(step, 2);
    await handoff.getByLabel("Compare by", { exact: false }).selectOption("total");
    await snapshotPrivacy();
    await handoff.getByRole("button", { name: "Run edited fields" }).click();
    await page.getByText("Comparison handoff ready", { exact: true }).waitFor();
    assert.match(await page.locator("#interpretation-grid").textContent(), /Compare by.*Total/);
    assert.equal(await page.getByRole("table", { name: "Seasonal results" }).locator("tbody tr").count(), 2);
    await snapshotPrivacy();
    assert.equal(step, 3);
    await page.unroute("**/api/ask", mock);
    for (const text of [question, "Compare Alex Archer and Tahlia Turner on total intercepts in 2025?", first, rotated]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(text), "Comparison question or bearer persisted in browser state.");
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(text), "Comparison question or bearer leaked in a URL.");
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(text), "Comparison question or bearer leaked outside /ask.");
      }
    }
  }

  // Recovery is explicit in both handoffs, including a rejected retry and an expired bearer.
  for (const domain of ["domestic", "international"]) for (const generic of [false, true]) {
    const question = generic ? `Private complex ${domain} request by venue` : "How many times did Alex Archer record >= 3 gains in a match in 2025?";
    const token = `${domain}-${generic}-private-first`, rotated = `${domain}-${generic}-private-retry`;
    const interpreted = { domain, shape: "threshold_count", entity: { type: "player", id: 1, name: "Alex Archer" }, measure: "gain", ranking: "highest", seasons: [2025], comparator: ">=", threshold: 3, grain: "match" };
    const prefill = generic ? { domain, question, unresolved: ["venue"] } : { domain, question, shape: "count", subject_type: "player", subjects: ["Alex Archer"], subject: "Alex Archer", stat: "gain", seasons: [2025], ranking: "highest", filters: [{ stat: "gain", operator: ">=", threshold: 3 }], interpreted };
    const seen = [], requestStart = requests.length, snapshotStart = privacySnapshots.length;
    let release;
    const mock = async (route) => {
      const body = route.request().postDataJSON(); seen.push(body);
      if (seen.length === 1) return route.fulfill({ json: { action: "builder", continuation: token, builder_prefill: prefill, unresolved: generic ? ["venue"] : [] } });
      if (seen.length === 2) {
        assert.equal(body.continuation, token);
        return route.fulfill({ status: 400, json: { error: "Unavailable season", code: "unavailable", continuation: rotated } });
      }
      if (seen.length === 3) {
        assert.equal(body.continuation, rotated);
        return route.fulfill({ status: 400, json: { error: "Invalid or expired continuation" } });
      }
      assert.equal(body.continuation, undefined);
      assert.deepEqual(body.draft, { shape: "threshold_count", entity: { type: "player", name: "alex archer" }, measure: "gain", seasons: [2025], comparator: ">=", threshold: seen.length === 4 ? 3 : 4, grain: "match" });
      if (seen.length === 4) await new Promise((resolve) => { release = resolve; });
      const canonical = { ...body.draft, entity: { type: "player", name: "Alex Archer" } };
      return route.fulfill({ json: { action: "answer", status: "supported", answer: "Recovery answer ready", plan: [canonical],
        parsed: { intent_type: "count", subject_type: "player", player_name: "Alex Archer", stat: "gain", seasons: [2025], comparison: ">=", threshold: body.draft.threshold },
        scope: { domain, seasons: [2025] }, summary: { question_type: "threshold_count", match_count: 1, recorded_match_count: 1, evidence_count: 1, evidence_truncated: false },
        rows: [{ player_id: 1, player_name: "Alex Archer", season: 2025, match_id: 5001, total_value: 8, measure: "gain" }], query_budget: { used: 2, maximum: 3 } } });
    };
    await page.route("**/api/ask", mock);
    await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "domcontentloaded" });
    const input = page.getByLabel(domain === "domestic" ? "Question" : "Ask a question", { exact: true });
    await input.fill(question);
    await page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" }).click();
    const handoff = page.locator(domain === "domestic" ? '#query-builder-modal [data-builder-handoff="true"]' : "#query-builder");
    const f = (name) => handoff.locator(`#${domain}-${generic ? "generic" : "handoff"}-${name}`);
    const fresh = handoff.getByRole("button", { name: "Start new query with these fields" });
    const run = handoff.getByRole("button", { name: generic ? "Run replacement fields" : "Run edited fields" });
    await fresh.waitFor();
    assert.match(await handoff.textContent(), /2 minutes.*initial request/i);
    if (generic) {
      await f("shape").selectOption("threshold_count"); await f("subject").selectOption("player"); await f("measure").selectOption("gain");
      await f("comparator").selectOption(">="); await f("threshold").fill("3"); await f("seasons").fill("2025");
      await fresh.click(); await handoff.getByText(/Acknowledge every item/).waitFor(); assert.equal(seen.length, 1);
      for (const checkbox of await handoff.locator(`input[id^="${domain}-generic-ack-"]`).all()) await checkbox.check();
    }
    await f(generic ? "subject-name" : "subject").fill("alex archer");
    await f("seasons").fill("bad"); await fresh.click(); assert.equal(seen.length, 1);
    await f("seasons").fill("2025"); await run.click(); await handoff.getByText(/try again/i).waitFor();
    await run.click(); await handoff.getByText(/can no longer continue/i).last().waitFor();
    await run.click(); assert.equal(seen.length, 3, "Expired bearer must not reset or replay.");
    await fresh.click();
    while (!release) await new Promise((resolve) => setTimeout(resolve, 10));
    assert.equal(await run.isDisabled(), true);
    await f("threshold").fill("4"); release();
    await handoff.getByText(/Fields changed while checking. Start a new query/).waitFor();
    assert.equal(await f("threshold").inputValue(), "4");
    assert.equal(await handoff.getByLabel("Edit your question").inputValue(), question);
    if (generic) for (const checkbox of await handoff.locator(`input[id^="${domain}-generic-ack-"]`).all()) assert.equal(await checkbox.isChecked(), true);
    await snapshotPrivacy();
    await fresh.click();
    await page.getByText(/Recovery answer ready/).waitFor();
    assert.equal(seen.length, 5);
    assert.equal(await input.inputValue(), question);
    await snapshotPrivacy();
    await page.unroute("**/api/ask", mock);
    for (const secret of [question, token, rotated, "alex archer"]) {
      for (const snapshot of privacySnapshots.slice(snapshotStart)) assert.ok(!JSON.stringify(snapshot).includes(secret));
      for (const request of requests.slice(requestStart)) {
        assert.ok(!decodeURIComponent(request.url).includes(secret));
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(secret));
      }
    }
  }

  // Exercise the continuation contract independently of fixture API availability.
  for (const domain of ["domestic", "international"]) {
    const question = "What is Alex Archer's highest gains in a single match in 2035?";
    const first = `${domain}-browser-bearer-first`;
    const rotated = `${domain}-browser-bearer-rotated`;
    let step = 0;
    let rejectDraft = false;
    const continuationMock = async (route) => {
      const body = route.request().postDataJSON();
      if (step === 0) {
        assert.deepEqual(body, { domain, question, clarification_used: false });
        step++;
        await route.fulfill({ json: { action: "clarify", clarification: "Which available season?", missing: ["season_not_in_archive"], continuation: first } });
      } else if (step === 1) {
        assert.deepEqual(body, { domain, question, clarification_used: true, continuation: first });
        step++;
        await route.fulfill({ json: { action: "builder", missing: ["season_not_in_archive"], continuation: rotated,
          builder_prefill: { domain, subject_type: "player", subjects: ["Alex Archer"], subject: "Alex Archer", stat: "gain", filters: [], interpreted: { domain, entity: { type: "player", id: 1, name: "Alex Archer" }, measure: "gain" } } } });
      } else {
        const draft = { shape: "match_record", entity: { type: "player", name: "Alex Archer" }, measure: "gain", ranking: "highest", seasons: [2025] };
        assert.deepEqual(body, { domain, draft, continuation: rotated });
        step++;
        if (rejectDraft) await route.fulfill({ status: 410, json: { error: "expired or replayed" } });
        else await route.fulfill({ json: { action: "answer", status: "supported", answer: "Mock answer ready", plan: [draft],
          parsed: { intent_type: "record", subject_type: "player", player_name: "Alex Archer", stat: "gain", ranking: "highest", seasons: [2025] }, summary: {}, rows: [] } });
      }
    };
    await page.route("**/api/ask", continuationMock);
    for (const fail of [false, true]) {
      step = 0; rejectDraft = fail;
      await page.goto(`http://127.0.0.1:${port}/${domain === "domestic" ? "query" : "international/query"}/`, { waitUntil: "domcontentloaded" });
      const input = domain === "domestic" ? page.getByLabel("Question", { exact: true }) : page.getByLabel("Ask a question");
      await input.fill(question);
      await page.getByRole("button", { name: domain === "domestic" ? "Ask the archive" : "Submit question" }).click();
      await page.getByLabel("Your answer to the follow-up").fill("2035");
      await page.getByRole("button", { name: "Continue", exact: true }).click();
      const handoff = domain === "domestic" ? page.locator('#query-builder-modal [data-builder-handoff="true"]') : page.locator("#query-builder");
      await handoff.getByLabel("Seasons", { exact: false }).fill("2025");
      await handoff.getByRole("button", { name: "Run edited fields" }).click();
      if (fail) {
        await handoff.getByText(/start a new question/i).waitFor();
        await handoff.getByRole("button", { name: "Run edited fields" }).click();
        assert.equal(step, 3, "A rejected bearer must not be replayed.");
      } else await page.getByText("Mock answer ready", { exact: true }).waitFor();
      await snapshotPrivacy();
    }
    await page.unroute("**/api/ask", continuationMock);
    for (const token of [first, rotated]) {
      for (const snapshot of privacySnapshots) assert.ok(!JSON.stringify(snapshot).includes(token), "Bearer persisted in browser state.");
      for (const request of requests) {
        assert.ok(!request.url.includes(token), "Bearer leaked in a URL.");
        if (!request.url.endsWith("/api/ask")) assert.ok(!String(request.body).includes(token), "Bearer leaked outside /ask.");
      }
    }
  }

  if (!process.env.NETBALL_STATS_EVIDENCE_ONLY) {
  await page.goto(`http://127.0.0.1:${port}/international/`, { waitUntil: "domcontentloaded" });
  await page.getByText(/Player and team stats use verified match records/i).waitFor();
  await page.locator("#int-team-leaders-body tr").first().waitFor();
  const internationalTeamCells = await page.locator("#int-team-leaders-body tr").first().locator("td").allTextContents();
  assert.equal(internationalTeamCells[2].trim(), "Points");
  assert.equal(internationalTeamCells[3].trim(), "72");
  await page.waitForFunction(() => /recorded final match scores/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  await page.locator('[data-panel="team-leaders"][data-view-mode="chart"]').click();
  assert.equal(await page.locator("#int-team-coverage").isVisible(), true);
  await page.locator("#int-competition-season-panel > summary").click();
  await page.waitForFunction(() => /recorded final match scores/i.test(document.querySelector("#int-competition-coverage")?.textContent || ""));
  await page.locator('[data-panel="team-leaders"][data-view-mode="table"]').click();
  if (!await page.locator("#int-archive-filter-desk").evaluate((element) => element.open)) {
    await page.locator("#int-archive-filter-desk > summary").click();
  }
  if (!await page.locator("#int-archive-advanced").evaluate((element) => element.open)) {
    await page.locator("#int-archive-advanced > summary").click();
  }
  await page.locator("#int-team-stat").selectOption("goals");
  await page.waitForFunction(() => /verified team match stats/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  await page.waitForFunction(() => /verified stats for both teams/i.test(document.querySelector("#int-competition-coverage")?.textContent || ""));
  const goalCells = await page.locator("#int-team-leaders-body tr").first().locator("td").allTextContents();
  assert.equal(goalCells[2].trim(), "Goals");
  assert.equal(goalCells[3].trim(), "69");
  await page.locator("#int-player-leaders-body tr").first().waitFor();
  const internationalPlayerCells = await page.locator("#int-player-leaders-body tr").first().locator("td").allTextContents();
  assert.equal(internationalPlayerCells[3].trim(), "Goals");
  const openInternationalFilters = async () => {
    if (!await page.locator("#int-archive-filter-desk").evaluate((element) => element.open)) {
      await page.locator("#int-archive-filter-desk > summary").click();
    }
    if (!await page.locator("#int-archive-advanced").evaluate((element) => element.open)) {
      await page.locator("#int-archive-advanced > summary").click();
    }
  };
  await openInternationalFilters();
  await page.locator("#int-team-stat").selectOption("goalShootingPercentage");
  await page.waitForFunction(() => /pools recorded goals and attempts/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  await page.waitForFunction(() => /both teams have valid pairs/i.test(document.querySelector("#int-competition-coverage")?.textContent || ""));
  const pooledCells = await page.locator("#int-team-leaders-body tr").first().locator("td").allTextContents();
  assert.match(pooledCells[2], /Goal Shooting %.*66 goals \/ 80 attempts/);
  assert.equal(pooledCells[3].trim(), "82.5");
  assert.equal((await page.locator("#int-team-value-heading").textContent()).trim(), "Pooled %");
  await page.waitForFunction(() => /team: pooled percentage/i.test(document.querySelector("#int-archive-citation-text")?.textContent || ""));
  assert.match(await page.locator("#int-active-filter-summary").textContent(), /team pooled percentage/i);
  const pooledSeasonCells = await page.locator("#int-competition-season-body tr").first().locator("td").allTextContents();
  assert.match(pooledSeasonCells[1], /135 goals \/ 180 attempts/);
  assert.equal(pooledSeasonCells[2].trim(), "75");
  await openInternationalFilters();
  const pooledAverageResponse = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return url.pathname === "/api/international/leaders" && url.searchParams.get("type") === "team" &&
      url.searchParams.get("stat") === "goalShootingPercentage" && url.searchParams.get("stat_mode") === "average";
  });
  await page.locator("#int-stat-mode").selectOption("average");
  await pooledAverageResponse;
  await page.waitForFunction(() => /pools recorded goals and attempts/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  assert.equal((await page.locator("#int-team-value-heading").textContent()).trim(), "Pooled %");
  assert.match(await page.locator("#int-archive-citation-text").textContent(), /player: average per match.*team: pooled percentage/i);
  assert.equal((await page.locator("#int-team-leaders-body tr").first().locator("td").nth(3).textContent()).trim(), "82.5");
  const tiedRates = async (route) => {
    const url = new URL(route.request().url());
    if (url.searchParams.get("type") !== "team" || url.searchParams.get("stat") !== "goalShootingPercentage") return route.continue();
    await route.fulfill({ json: { coverage_note: "Goal Shooting % pools recorded goals and attempts.", leaders: [
      { squad_id: 901, squad_name: "Tie A", rank: 1, total_value: 75, average_value: 75, match_count: 1, goals: 30, attempts: 40 },
      { squad_id: 902, squad_name: "Tie B", rank: 1, total_value: 75, average_value: 75, match_count: 1, goals: 75, attempts: 100 },
      { squad_id: 903, squad_name: "Third", rank: 3, total_value: 70, average_value: 70, match_count: 1, goals: 7, attempts: 10 }
    ] } });
  };
  await page.route("**/api/international/leaders?*", tiedRates);
  await openInternationalFilters();
  await page.locator("#int-stat-mode").selectOption("total");
  await page.waitForFunction(() => document.querySelectorAll("#int-team-leaders-body tr").length === 3 && document.querySelector("#int-team-leaders-body")?.textContent.includes("Tie A"));
  assert.deepEqual((await page.locator("#int-team-leaders-body tr td:first-child").allTextContents()).map((value) => value.trim()), ["1", "1", "3"]);
  await page.unroute("**/api/international/leaders?*", tiedRates);
  await openInternationalFilters();
  await page.locator("#int-team-stat").selectOption("goals");
  await page.waitForFunction(() => /verified team match stats/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  let releaseOldPoints;
  let failNextTeamRequest = false;
  let oldPointsFulfilled;
  const oldPointsDone = new Promise((resolve) => { oldPointsFulfilled = resolve; });
  const slowTeamResponse = async (route) => {
    const url = new URL(route.request().url());
    if (url.searchParams.get("type") !== "team") return route.continue();
    if (failNextTeamRequest) {
      failNextTeamRequest = false;
      return route.fulfill({ status: 503, json: { error: "Team data unavailable" } });
    }
    if (url.searchParams.get("stat") === "points") {
      await new Promise((resolve) => { releaseOldPoints = resolve; });
      await route.fulfill({ json: { leaders: [{ squad_id: 901, squad_name: "Stale Team", total_value: 999, average_value: 999, match_count: 1 }], coverage_note: "Stale score coverage" } });
      oldPointsFulfilled();
      return;
    }
    await route.fulfill({ json: { leaders: [{ squad_id: 901, squad_name: "Australian Diamonds", total_value: 69, average_value: 69, match_count: 1 }], coverage_note: "Team totals use verified team match stats." } });
  };
  await page.route("**/api/international/leaders?*", slowTeamResponse);
  await openInternationalFilters();
  await page.locator("#int-team-stat").selectOption("points");
  const deadline = Date.now() + 15000;
  while (!releaseOldPoints && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 10));
  assert.ok(releaseOldPoints, "The older points request must be in flight.");
  await openInternationalFilters();
  await page.locator("#int-team-stat").selectOption("goals");
  await page.waitForFunction(() => /verified team match stats/i.test(document.querySelector("#int-team-coverage")?.textContent || ""));
  releaseOldPoints();
  await oldPointsDone;
  await page.waitForTimeout(200);
  assert.match(await page.locator("#int-team-coverage").textContent(), /verified team match stats/i);
  assert.match(await page.locator("#int-team-leaders-body").textContent(), /69/);
  assert.doesNotMatch(await page.locator("#int-team-leaders-body").textContent(), /Stale Team|999/);
  failNextTeamRequest = true;
  await openInternationalFilters();
  await page.locator("#int-team-stat").selectOption("points");
  await page.locator("#int-team-leaders-unavailable").waitFor();
  assert.equal(await page.locator("#int-team-leaders-body tr").count(), 0);
  assert.equal((await page.locator("#int-team-coverage").textContent()).trim(), "");
  await page.unroute("**/api/international/leaders?*", slowTeamResponse);

  await page.goto(`http://127.0.0.1:${port}/international/query/`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Ask a question", { exact: true }).fill("Which team has the highest goal shooting percentage?");
  await page.getByRole("button", { name: "Submit question" }).click();
  await page.getByText(/Percentage questions aren't supported in Ask\. For Goal Shooting %, use the international leaderboard\./i).first().waitFor();

  await page.goto(`http://127.0.0.1:${port}/international/player/?player_id=9010`, { waitUntil: "domcontentloaded" });
  await page.getByRole("heading", { name: "Liz Watson", exact: true }).waitFor();
  await page.getByText(/Stats and match counts include verified records only/i).waitFor();
  assert.equal((await page.locator("#summary-games").textContent()).trim(), "4");
  assert.equal((await page.locator("#summary-teams").textContent()).trim(), "1");
  assert.match(await page.locator("#player-squads").textContent(), /Australian Diamonds/);
  await page.goto(`http://127.0.0.1:${port}/international/player/?player_id=9014`, { waitUntil: "domcontentloaded" });
  await page.getByRole("heading", { name: "Legacy Player", exact: true }).waitFor();
  assert.equal((await page.locator("#summary-games").textContent()).trim(), "0");
  assert.match(await page.locator("#career-stats-body").textContent(), /No career stats/);
  }

  const routes = [
    "/", "/changelog/", "/compare/", "/home-court-advantage/", "/ideas/",
    "/international/", "/international/compare/", "/international/player/",
    "/international/players/", "/international/query/", "/league-composition/",
    "/nwar/", "/player/", "/players/", "/query/", "/round/",
    "/round-preview/", "/scoreflow/"
  ];
  let states = 0;
  for (const viewport of [{ width: 390, height: 844 }, { width: 1440, height: 1000 }]) {
    await page.setViewportSize(viewport);
    for (const theme of ["dark", "light"]) {
      for (const route of routes) {
        await page.goto(`http://127.0.0.1:${port}${route}`, { waitUntil: "domcontentloaded" });
        await page.evaluate((nextTheme) => { document.documentElement.dataset.theme = nextTheme; }, theme);
        assert.equal(await page.locator("h1").count(), 1, `${route} must have one h1`);
        assert.equal(await page.locator(".site-footer").count(), 1, `${route} must have one source footer`);
        assert.ok(await page.locator("#main-content").count(), `${route} must keep a main landmark`);
        const overflows = await page.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1);
        assert.equal(overflows, false, `${route} must not overflow horizontally at ${viewport.width}px`);
        states += 1;
      }
    }
  }
  await page.goto(`http://127.0.0.1:${port}/`, { waitUntil: "domcontentloaded" });
  await page.keyboard.press("Tab");
  assert.ok(await page.evaluate(() => document.activeElement !== document.body), "Keyboard focus must enter the page shell");
  assert.deepEqual(pageErrors, []);

  console.log(process.env.NETBALL_STATS_EVIDENCE_ONLY
    ? `Browser evidence journeys and ${states} route/theme/viewport shell states passed (live API journeys skipped).`
    : `Browser journeys passed: standalone typed builder, player directory, two-turn answers, multi-season editable handoffs, privacy checks, evidence, and ${states} route/theme/viewport shell states.`);
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
