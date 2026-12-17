import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import { chromium } from "playwright";

const server = http.createServer(async (req, res) => {
  const pathname = new URL(req.url, "http://localhost").pathname;
  const file = pathname === "/players/" ? "players/index.html" : pathname.replace(/^\//, "");
  if (!/^(players\/index\.html|assets\/[\w.-]+)$/.test(file)) return res.writeHead(404).end();
  try {
    const body = await readFile(file);
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "text/javascript" : file.endsWith(".css") ? "text/css" : "text/html" });
    res.end(body);
  } catch { res.writeHead(404).end(); }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const browser = await chromium.launch({ headless: true });
const page = await browser.newPage();
const errors = [];
const requests = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("request", (request) => requests.push(request.url()));
await page.addInitScript(() => {
  window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" };
  window.__directoryEvents = [];
  let telemetry;
  Object.defineProperty(window, "NetballStatsTelemetry", {
    configurable: true,
    get: () => telemetry,
    set: (value) => {
      telemetry = value;
      if (typeof value?.trackEvent === "function") {
        const track = value.trackEvent;
        value.trackEvent = (...args) => { window.__directoryEvents.push(args); return track(...args); };
      }
    }
  });
});
const players = [
  { player_id: 1, player_name: "Alex Archer", search_name: "alexarcher", alias_search_names: "alexoneil", games_played: 2, first_season: 2024, last_season: 2025 },
  { player_id: 2, player_name: "Tahlia Turner", search_name: "tahliaturner", alias_search_names: "", games_played: 0, first_season: null, last_season: null }
];
let releaseDirectory;
const directoryReady = new Promise((resolve) => { releaseDirectory = resolve; });
await page.route("**/api/**", async (route) => {
  const url = new URL(route.request().url());
  if (url.pathname !== "/api/players") return route.fulfill({ json: {} });
  await directoryReady;
  return route.fulfill({ json: { data: players } });
});
try {
  await page.goto(`http://127.0.0.1:${server.address().port}/players/`, { waitUntil: "domcontentloaded" });
  const input = page.getByLabel("Find a player");
  await input.fill("alex o-neil");
  releaseDirectory();
  await page.getByRole("heading", { name: "Alex Archer" }).waitFor();
  await page.getByText('1 players match "alex o-neil".').waitFor();
  assert.equal(await input.evaluate((el) => document.activeElement === el), true);
  await page.getByText("2 recorded matches · 2024 to 2025").waitFor();
  await page.waitForLoadState("networkidle");
  const requestCount = requests.length;
  for (const [value, expected] of [["Alex O’Neil", "Alex Archer"], ["aLeX o'NEIL", "Alex Archer"], ["tahlia-turner", "Tahlia Turner"], ["missing", null], ["", "Alex Archer"]]) {
    await input.fill(value);
    if (expected) await page.getByRole("heading", { name: expected }).waitFor();
    else await page.getByText(/No players matched/).waitFor();
    await page.waitForTimeout(200);
    assert.equal(await input.evaluate((el) => document.activeElement === el), true, `focus lost for ${value}`);
    assert.equal(requests.length, requestCount, `typing ${value} made a request`);
  }
  // A tab into results during the debounce should retain focus if that card survives.
  await input.fill("Alex");
  await page.keyboard.press("Tab");
  await page.getByText('1 players match "Alex".').waitFor();
  assert.equal(await page.getByRole("link", { name: /Alex Archer/ }).evaluate((el) => document.activeElement === el), true);
  await input.fill("");
  await page.getByText("2 player profiles available.").waitFor();
  await input.fill("Tahlia");
  await page.keyboard.press("Tab");
  await page.getByText('1 players match "Tahlia".').waitFor();
  assert.equal(await input.evaluate((el) => document.activeElement === el), true, "Removed result should return focus to search");
  assert.equal(requests.length, requestCount);
  const privacy = await page.evaluate(() => ({ url: location.href, events: window.__directoryEvents, local: { ...localStorage }, session: { ...sessionStorage } }));
  assert.ok(!JSON.stringify([requests, privacy]).includes("Alex O’Neil"));
  assert.equal(requests.filter((url) => new URL(url).pathname === "/api/players").length, 1);

  await page.unroute("**/api/**");
  let attempt = 0, releaseRetry;
  const retryReady = new Promise((resolve) => { releaseRetry = resolve; });
  await page.route("**/api/**", async (route) => {
    if (new URL(route.request().url()).pathname !== "/api/players") return route.fulfill({ json: {} });
    attempt++;
    if (attempt === 1) return route.fulfill({ status: 500, json: { error: "private database detail" } });
    if (attempt === 2) return route.fulfill({ status: 429, headers: { "Retry-After": "12" }, json: { error: "private rate detail" } });
    await retryReady;
    return route.fulfill({ json: { data: players } });
  });
  await page.goto(`http://127.0.0.1:${server.address().port}/players/`, { waitUntil: "networkidle" });
  await page.getByText("Player directory unavailable.").waitFor();
  assert.equal(await page.getByText("private database detail").count(), 0);
  const failedRequestCount = requests.length;
  await input.fill("alex o-neil");
  await page.waitForTimeout(200);
  assert.equal(requests.length, failedRequestCount);
  assert.equal(await input.evaluate((el) => document.activeElement === el), true);
  const retry = page.getByRole("button", { name: /retry/i });
  await retry.focus();
  await page.keyboard.press("Enter");
  await page.getByText(/too many requests/i).first().waitFor();
  assert.match(await page.locator("#directory-status").innerText(), /12 seconds/i);
  for (const width of [1280, 390]) {
    await page.setViewportSize({ width, height: 900 });
    const boxes = await page.evaluate(() => {
      const rect = (selector) => {
        const box = document.querySelector(selector).getBoundingClientRect();
        return { top: box.top, bottom: box.bottom, left: box.left, right: box.right };
      };
      return { status: rect("#directory-status"), retry: rect("#directory-retry button"), heading: rect(".panel__heading"), input: rect("#directory-search-input"), width: document.documentElement.scrollWidth };
    });
    assert.ok(boxes.status.bottom <= boxes.retry.top && boxes.retry.bottom <= boxes.heading.top && boxes.heading.bottom <= boxes.input.top, `Recovery controls must not overlap at ${width}px`);
    assert.ok(boxes.status.left >= 0 && boxes.status.right <= width && boxes.width <= width, `Recovery status must fit at ${width}px`);
  }
  assert.equal(attempt, 2);
  assert.equal(await input.inputValue(), "alex o-neil");
  assert.equal(await page.getByText("private rate detail").count(), 0);
  await retry.focus();
  await page.keyboard.press("Space");
  await page.waitForFunction(() => document.querySelector('#directory-retry button')?.disabled);
  assert.equal(await page.locator("#directory-total").textContent(), "Loading");
  assert.equal(await page.locator("#directory-results-meta").textContent(), "Loading players…");
  await retry.evaluate((button) => { button.click(); button.click(); });
  await page.waitForTimeout(200);
  assert.equal(attempt, 3, "Repeated activation cannot overlap retries");
  assert.equal(await input.inputValue(), "alex o-neil");
  await input.fill("Tahlia");
  releaseRetry();
  await page.getByRole("heading", { name: "Tahlia Turner" }).waitFor();
  await page.getByText('1 players match "Tahlia".').waitFor();
  assert.equal(await input.evaluate((el) => document.activeElement === el), true);
  assert.equal(await retry.count(), 0);
  assert.equal(attempt, 3, "Retry success must not trigger extra requests");
  assert.ok(!JSON.stringify([requests, await page.evaluate(() => window.__directoryEvents)]).includes("alex o-neil"));
  assert.deepEqual(errors, []);
  console.log("Player directory browser checks passed.");
} finally {
  releaseDirectory();
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
