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
    headers: request.headers
  }, (upstream) => {
    response.writeHead(upstream.statusCode || 502, upstream.headers);
    upstream.pipe(response);
  });
  proxy.on("error", (error) => {
    response.writeHead(502, { "Content-Type": "application/json" });
    response.end(JSON.stringify({ error: `API proxy failed: ${error.message}` }));
  });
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
const pageErrors = [];
page.on("pageerror", (error) => pageErrors.push(error.message));

try {
  await page.goto(`http://127.0.0.1:${port}/players/`, { waitUntil: "networkidle" });
  await page.getByText("2 player profiles available.").waitFor();
  assert.equal(await page.locator(".directory-card").count(), 2);

  await page.getByLabel("Find a player").fill("Tahlia");
  await page.getByText('1 players match "Tahlia".').waitFor();
  assert.equal(await page.locator(".directory-card").count(), 1);
  await page.getByRole("heading", { name: "Tahlia Turner" }).waitFor();

  await page.goto(`http://127.0.0.1:${port}/query/`, { waitUntil: "networkidle" });
  await page.getByText("Starters and examples").click();
  await page.getByRole("button", { name: "All-time intercepts record" }).click();
  await page.getByRole("heading", {
    name: "Alex Archer holds the all time intercepts record with 9."
  }).waitFor({ timeout: 15_000 });
  assert.match(await page.locator("#table-meta").textContent(), /top record rows/);
  assert.ok(await page.locator("#query-rows-body tr").count() >= 2);
  assert.deepEqual(pageErrors, []);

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

  console.log(`Browser journeys passed: two live flows and ${states} route/theme/viewport shell states.`);
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
