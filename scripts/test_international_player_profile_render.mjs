import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { chromium } from "playwright";

const html = await readFile("international/player/index.html", "utf8");
const domesticHtml = await readFile("player/index.html", "utf8");
const scripts = Object.fromEntries(await Promise.all(
  ["config.js", "player-shared.js", "international-player.js", "player.js"].map(async (name) =>
    [`/assets/${name}`, await readFile(`assets/${name}`, "utf8")])
));
const payload = {
  player: { player_id: 1, player_name: "Test Shooter" },
  stats: {
    games_played: 5,
    available: ["goals", "goalAttempts", "goalShootingPercentage"],
    career: [
      { stat: "goals", total: 10, average: 3.33, games: 3 },
      { stat: "goalAttempts", total: 14, average: 4.67, games: 3 },
      { stat: "goalShootingPercentage", total: 90, average: 90, games: 3 }
    ],
    seasons: {
      2024: [
        { stat: "goals", total: 10, average: 5, games: 2 },
        { stat: "goalAttempts", total: 14, average: 7, games: 2 }
      ],
      2023: [{ stat: "goals", total: 0, average: null, games: 1 }],
      2022: [{ stat: "goalAttempts", total: 0, average: 0, games: 1 }]
    },
    season_teams: [
      { season: 2025, squad_id: 11, squad_name: "Diamonds", games: 1 },
      { season: 2024, squad_id: 11, squad_name: "Diamonds", games: 2 },
      { season: 2023, squad_id: 12, squad_name: "Roses", games: 1 },
      { season: 2022, squad_id: 12, squad_name: "Roses", games: 1 }
    ]
  }
};

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage();
  const errors = [];
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "clipboard", { value: { writeText: async (text) => { window.copiedCitation = text; } } });
  });
  page.on("pageerror", (error) => errors.push(error.message));
  await page.route("**/*", async (route) => {
    const url = new URL(route.request().url());
    if (url.pathname === "/international/player/") {
      await route.fulfill({ contentType: "text/html", body: html });
    } else if (url.pathname === "/api/international/player-profile") {
      await route.fulfill({ json: payload });
    } else if (url.pathname === "/player/42/") {
      await route.fulfill({ contentType: "text/html", body: domesticHtml });
    } else if (url.pathname === "/api/player-profile") {
      await route.fulfill({ json: {
        player: { player_id: 42, player_name: "One Club" },
        overview: { first_season: 2026, last_season: 2026, games_played: 1, seasons_played: 1, teams_played: 1, squad_names: ["Club"] },
        season_summaries: [{ season: 2026, matches_played: 1, squad_names: ["Club"], stats: [] }]
      } });
    } else if (scripts[url.pathname]) {
      await route.fulfill({ contentType: "text/javascript", body: scripts[url.pathname] });
    } else {
      await route.abort();
    }
  });
  await page.goto("http://statsball.test/international/player/?player_id=1", { waitUntil: "domcontentloaded" });
  await page.getByRole("heading", { name: "Test Shooter", exact: true }).waitFor();
  const career = await page.locator("#career-stats-body tr").evaluateAll((rows) =>
    rows.map((row) => Array.from(row.cells, (cell) => cell.textContent)));
  assert.deepEqual(career, [["Goals", "10", "3.33", "3"], ["Goal Attempts", "14", "4.67", "3"]]);
  const heads = await page.locator("#season-stats-head th").evaluateAll((cells) =>
    cells.map((cell) => cell.title || cell.textContent));
  assert.deepEqual(heads, ["Season", "Teams", "Games", "Goals", "Goal Attempts"]);
  assert.equal(await page.locator('#player-squads').getAttribute('aria-label'), 'Player teams');
  assert.equal(await page.locator('#summary-teams').locator('..').locator('.summary-card__label').textContent(), 'Teams');
  assert.equal(await page.locator('#season-stats-body tr').first().locator('td').nth(1).getAttribute('data-label'), 'Teams');
  assert.equal(await page.getByRole('link', { name: 'Ask the stats' }).getAttribute('href'), '/international/query/');
  assert.equal(await page.getByRole('link', { name: 'Players', exact: true }).getAttribute('aria-current'), 'page');
  const citation = await page.locator('#player-citation-text').textContent();
  assert.match(citation, /Statsball International archive\./);
  assert.match(citation, /http:\/\/statsball\.test\/international\/player\/\?player_id=1/);
  const seasonRows = () => page.locator("#season-stats-body tr").evaluateAll((rows) =>
    rows.map((row) => Array.from(row.cells, (cell) => cell.textContent)));
  assert.deepEqual(await seasonRows(), [
    ["2025", "Diamonds", "1", "-", "-"],
    ["2024", "Diamonds", "2", "10", "14"],
    ["2023", "Roses", "1", "0", "-"],
    ["2022", "Roses", "1", "-", "0"]
  ]);
  await page.locator('[data-metric="average"]').click();
  const averageCitation = await page.locator('#player-citation-text').textContent();
  assert.match(averageCitation, /Avg\/game season ledger/);
  assert.match(averageCitation, /http:\/\/statsball\.test\/international\/player\/\?player_id=1/);
  await page.getByRole('button', { name: 'Copy citation' }).click();
  assert.equal(await page.evaluate(() => window.copiedCitation), averageCitation);
  assert.deepEqual(await seasonRows(), [
    ["2025", "Diamonds", "1", "-", "-"],
    ["2024", "Diamonds", "2", "5", "7"],
    ["2023", "Roses", "1", "-", "-"],
    ["2022", "Roses", "1", "-", "0"]
  ]);
  const goalsAbbrev = (await page.locator('#season-stats-head th[title="Goals"]').textContent()).trim();
  assert.notEqual(goalsAbbrev, "Points");
  assert.notEqual(goalsAbbrev, "Gms");

  await page.goto("http://statsball.test/player/42/", { waitUntil: "domcontentloaded" });
  await page.getByRole("heading", { name: "One Club", exact: true }).waitFor();
  assert.equal(await page.locator("#player-intro").textContent(), "2026 dossier · 1 game across 1 season and 1 club.");
  assert.equal(await page.locator("#season-stats-head th").nth(1).textContent(), "Clubs");
  assert.equal(await page.getByRole("link", { name: "Ask the stats" }).getAttribute("href"), "/query/");
  await page.getByText("More tools", { exact: true }).click();
  assert.equal(await page.getByRole("link", { name: /Round recap/ }).getAttribute("href"), "/round/");
  assert.equal(await page.getByRole("link", { name: /Scoreflow/ }).getAttribute("href"), "/scoreflow/");
  const domesticCitation = await page.locator("#player-citation-text").textContent();
  assert.match(domesticCitation, /2026 · 1 game · 1 club/);
  assert.match(domesticCitation, /http:\/\/statsball\.test\/player\/42\//);
  await page.getByRole("button", { name: "Copy citation" }).click();
  assert.equal(await page.evaluate(() => window.copiedCitation), domesticCitation);
  assert.deepEqual(errors, []);
} finally {
  await browser.close();
}
console.log("International profile rendering checks passed.");
