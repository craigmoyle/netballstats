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
  await page.route("**/api/**", (route) => new URL(route.request().url()).pathname === "/api/players"
    ? route.fulfill({ status: 500, json: { error: "private database detail" } })
    : route.fulfill({ json: {} }));
  await page.goto(`http://127.0.0.1:${server.address().port}/players/`, { waitUntil: "networkidle" });
  await page.getByText("Player directory unavailable.").waitFor();
  assert.equal(await page.getByText("private database detail").count(), 0);
  const failedRequestCount = requests.length;
  await input.fill("private search");
  await page.waitForTimeout(200);
  assert.equal(requests.length, failedRequestCount);
  assert.equal(await input.evaluate((el) => document.activeElement === el), true);
  await page.getByText("Player directory unavailable.").waitFor();
  assert.deepEqual(errors, []);
  console.log("Player directory browser checks passed.");
} finally {
  releaseDirectory();
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
