import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const window = {};
vm.runInNewContext(await readFile("assets/player-shared.js", "utf8"), { window, URL });
const helpers = window.NetballPlayerShared;
let config;
window.NetballPlayerShared = { ...helpers, mountPlayerDossier(value) { config = value; } };
vm.runInNewContext(await readFile("assets/international-player.js", "utf8"), { window });

const rawProfile = {
  player: { player_id: 1, player_name: "Test Player" },
  stats: {
    games_played: 6,
    available: ["goals", "goalAttempts", "feeds", "goalShootingPercentage"],
    career: [
      { stat: "goals", total: 10, average: 3.33, games: 3 },
      { stat: "goalAttempts", total: 14, average: 4.67, games: 3 },
      { stat: "feeds", total: 6, average: 3, games: 2 },
      { stat: "goalShootingPercentage", total: 90, average: 90, games: 3 }
    ],
    seasons: {
      2024: [
        { stat: "goals", total: 10, average: 5, games: 2 },
        { stat: "goalAttempts", total: 14, average: 7, games: 2 },
        { stat: "feeds", total: 6, average: 3, games: 2 },
        { stat: "goalShootingPercentage", total: 90, average: 90, games: 2 }
      ],
      2023: [{ stat: "goals", total: 0, average: 0, games: 1 }],
      2022: [{ stat: "goalAttempts", total: 0, average: 0, games: 1 }]
    },
    season_teams: [
      { season: 2024, squad_id: 11, squad_name: "Diamonds", games: 1 },
      { season: 2024, squad_id: 11, squad_name: "Origin Diamonds", games: 1 },
      { season: 2024, squad_id: 12, squad_name: "Diamonds", games: 1 },
      { season: 2025, squad_id: 13, squad_name: "Diamonds", games: 1 }
    ]
  }
};
const profile = config.normaliseProfile(rawProfile, helpers);
assert.equal(profile.overview.teams, 3);
assert.equal(profile.overview.seasons, 4);
assert.equal(profile.overview.firstSeason, 2022);
assert.equal(profile.overview.lastSeason, 2025);
assert.deepEqual(Array.from(profile.seasons, (season) => [season.season, season.games, Array.from(season.squadNames)]), [
  [2025, 1, ["Diamonds"]],
  [2024, 3, ["Diamonds", "Origin Diamonds"]],
  [2023, 1, []],
  [2022, 1, []]
]);
assert.deepEqual(Array.from(profile.careerStats, (row) => ({ ...row })), [
  { stat: "goals", total: 10, average: 3.33, games: 3 },
  { stat: "goalAttempts", total: 14, average: 4.67, games: 3 },
  { stat: "feeds", total: 6, average: 3, games: 2 }
]);
assert.deepEqual([...helpers.selectedSeasonStats(profile)], ["goals", "goalAttempts", "feeds"]);
assert.equal(profile.seasons[0].stats.has("goals"), false);
assert.deepEqual({ ...profile.seasons[1].stats.get("goalAttempts") }, { stat: "goalAttempts", total: 14, average: 7, games: 2 });
assert.deepEqual({ ...profile.seasons[2].stats.get("goals") }, { stat: "goals", total: 0, average: 0, games: 1 });
assert.equal(profile.seasons[2].stats.has("goalAttempts"), false);
assert.equal(profile.seasons[3].stats.has("goals"), false);
assert.deepEqual({ ...profile.seasons[3].stats.get("goalAttempts") }, { stat: "goalAttempts", total: 0, average: 0, games: 1 });
for (const season of profile.seasons) {
  assert.equal(season.stats.has("goal1"), false);
  assert.equal(season.stats.has("attempts1"), false);
  assert.equal(season.stats.has("points"), false);
}

const overlapping = config.normaliseProfile({ stats: {
  games_played: 2,
  season_teams: [
    { season: 2024, squad_id: 11, squad_name: "Diamonds", games: 2, season_games: 2 },
    { season: 2024, squad_id: 22, squad_name: "Roses", games: 1, season_games: 2 },
    { season: 2023, squad_id: 11, squad_name: "Diamonds", games: 1, season_games: 1 }
  ]
} }, helpers);
assert.equal(overlapping.overview.teams, 2);
assert.equal(overlapping.seasons[0].games, 2);

const legacyProfile = config.normaliseProfile({
  player: { player_id: 2, player_name: "Earlier Player" },
  stats: { seasons: { 2019: [
    { stat: "goals", squad_name: "Roses", total: 7, games: 2 },
    { stat: "goalAttempts", squad_name: "Roses", total: 9, games: 2 }
  ] }, career: [] }
}, helpers);
assert.equal(legacyProfile.overview.teams, 1);
assert.equal(legacyProfile.seasons[0].games, 2);
assert.deepEqual(Array.from(legacyProfile.seasons[0].squadNames), ["Roses"]);
assert.equal(legacyProfile.seasons[0].stats.has("goal1"), false);
assert.equal(legacyProfile.seasons[0].stats.has("attempts1"), false);
assert.equal(legacyProfile.seasons[0].stats.has("points"), false);

const missing = config.normaliseProfile({ stats: {
  available: ["goals"],
  career: [{ stat: "goals", total: null, average: null, games: 0 }],
  seasons: { 2024: [{ stat: "goals", squad_name: "Roses", total: null, average: null, games: 2 }] }
} }, helpers);
assert.equal(missing.careerStats.length, 0);
assert.equal(missing.seasons[0].stats.has("goals"), false);
assert.equal(missing.seasons[0].games, 2);
assert.deepEqual(Array.from(missing.seasons[0].squadNames), ["Roses"]);
assert.equal(missing.overview.teams, 1);

const invalidSeasons = config.normaliseProfile({ stats: {
  seasons: { 0: [{ stat: "goals", total: 0, games: 1 }] },
  season_teams: [{ season: null, squad_id: 1, squad_name: "Roses", games: 1 }]
} }, helpers);
assert.equal(invalidSeasons.overview.seasons, 0);
assert.equal(invalidSeasons.overview.firstSeason, null);

const html = await readFile("international/player/index.html", "utf8");
assert.match(html, /Displayed career stats/);

// Exercise the real shared renderer with the API's empty-profile shape.
class Element {
  constructor() { this.children = []; this.dataset = {}; this.classList = { toggle() {} }; }
  append(...children) { this.children.push(...children); }
  appendChild(child) { this.children.push(child); }
  replaceChildren(...children) { this.children = children; }
  closest() { return null; }
  addEventListener() {}
  setAttribute() {}
}
async function render(raw, scope = "international") {
  const elements = new Map();
  const document = {
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, new Element());
      return elements.get(id);
    },
    createElement() { return new Element(); },
    querySelectorAll() { return []; }
  };
  let citation = "";
  let error;
  const events = [];
  const renderWindow = {
    location: { href: "https://statsball.net/international/player/?player_id=1" },
    NetballStatsUI: {
      fetchJson: async () => raw,
      showElementStatus: (_element, message, tone) => { if (tone === "error") error = message; },
      buildSurfaceCitationText: ({ segments }) => segments.join(" | "),
      updateSurfaceCitation: (_container, _text, value) => { citation = value; }
    },
    NetballStatsTelemetry: { bucketCount: () => "bucket", trackEvent: (...args) => events.push(args) }
  };
  vm.runInNewContext(await readFile("assets/player-shared.js", "utf8"), { window: renderWindow, document, URL });
  vm.runInNewContext(await readFile(scope === "international" ? "assets/international-player.js" : "assets/player.js", "utf8"), { window: renderWindow, document });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(error, undefined);
  return { elements, citation, events };
}
const emptyRender = await render({ player: { player_id: 1, player_name: "No Record" }, stats: {
  games_played: [0], available: [], career: [], seasons: [], season_teams: []
} });
assert.match(emptyRender.elements.get("player-intro").textContent, /Season span unavailable · 0 games across 0 seasons/);
assert.equal(emptyRender.elements.get("player-pillars").children[0].children[1].textContent, "Season span unavailable");
assert.match(emptyRender.citation, /Season span unavailable · 0 games · 0 teams/);
assert.equal(emptyRender.elements.get("player-marginalia").children[0].textContent, "0 verified matches in the international archive.");

const populatedRender = await render(rawProfile);
assert.match(populatedRender.elements.get("player-intro").textContent, /^2022–2025 dossier/);
assert.match(populatedRender.citation, /2022–2025/);
assert.equal(populatedRender.elements.get("summary-stats").textContent, "3");
assert.equal(populatedRender.elements.get("summary-primary").textContent, "goalAttempts · 14");
assert.equal(populatedRender.elements.get("player-marginalia").children[0].textContent, "6 verified matches in the international archive.");
assert.match(populatedRender.elements.get("player-intro").textContent, /6 games across 4 seasons and 3 teams/);
const cells = (row) => row.children.map((cell) => cell.textContent);
assert.deepEqual(populatedRender.elements.get("career-stats-body").children.map(cells), [
  ["goals", "10", "3.33", "3"], ["goalAttempts", "14", "4.67", "3"], ["feeds", "6", "3", "2"]
]);
assert.deepEqual(populatedRender.elements.get("season-stats-body").children.map(cells), [
  ["2025", "Diamonds", "1", "-", "-", "-"],
  ["2024", "Diamonds / Origin Diamonds", "3", "10", "14", "6"],
  ["2023", "-", "1", "0", "-", "-"],
  ["2022", "-", "1", "-", "0", "-"]
]);
const singleInternational = await render({ player: { player_id: 1, player_name: "One Season" }, stats: {
  games_played: 1, career: [], seasons: {}, available: [],
  season_teams: [{ season: 2026, squad_id: 11, squad_name: "Diamonds", games: 1 }]
} });
assert.equal(singleInternational.elements.get("player-intro").textContent, "2026 dossier · 1 game across 1 season and 1 team.");
assert.match(singleInternational.citation, /2026 · 1 game · 1 team/);
assert.equal(singleInternational.events[0][0], "international_player_profile_loaded");
assert.deepEqual(Object.keys(singleInternational.events[0][1]).sort(), ["metric", "season_count_bucket", "stat_count_bucket", "team_count_bucket"]);
assert.ok(!JSON.stringify(singleInternational.events).includes("One Season"));
assert.equal(singleInternational.elements.get("player-pillars").children[0].children[1].textContent, "2026");
assert.equal(singleInternational.elements.get("player-pillars").children[0].children[2].textContent, "1 season");
assert.equal(singleInternational.elements.get("player-pillars").children[1].children[2].textContent, "1 team");
assert.equal(singleInternational.elements.get("player-marginalia").children[0].textContent, "1 verified match in the international archive.");
assert.equal(singleInternational.elements.get("season-stats-head").children[1].textContent, "Teams");
assert.equal(singleInternational.elements.get("season-stats-body").children[0].children[1].dataset.label, "Teams");
assert.doesNotMatch(singleInternational.elements.get("season-ledger-notes").textContent, /club/i);
assert.equal(singleInternational.elements.get("summary-primary").textContent, "No career stats available");

const domesticOne = await render({ player: { player_id: 42, player_name: "One Club" },
  overview: { first_season: 2026, last_season: 2026, games_played: 1, seasons_played: 1, teams_played: 1, squad_names: ["Club"] },
  season_summaries: [{ season: 2026, matches_played: 1, squad_names: ["Club"], stats: [] }]
}, "domestic");
assert.equal(domesticOne.elements.get("player-intro").textContent, "2026 dossier · 1 game across 1 season and 1 club.");
assert.match(domesticOne.citation, /2026 · 1 game · 1 club/);
assert.equal(domesticOne.events[0][0], "player_profile_loaded");
assert.deepEqual(Object.keys(domesticOne.events[0][1]).sort(), ["metric", "season_count_bucket", "stat_count_bucket", "team_count_bucket"]);
assert.ok(!JSON.stringify(domesticOne.events).includes("One Club"));
assert.equal(domesticOne.elements.get("player-marginalia").children[0].textContent, "Peak workload: 1 game in 2026.");
assert.equal(domesticOne.elements.get("season-stats-head").children[1].textContent, "Clubs");

const missingDomestic = await render({ player: { player_id: 42, player_name: "Missing" } }, "domestic");
assert.equal(missingDomestic.elements.get("player-intro").textContent, "Season span unavailable · game count unavailable · season count unavailable · club count unavailable.");
assert.equal(missingDomestic.elements.get("summary-games").textContent, "-");
assert.match(missingDomestic.citation, /game count unavailable/);
assert.equal(missingDomestic.elements.get("player-pillars").children[2].children[1].textContent, "Unavailable");
assert.equal(missingDomestic.elements.get("player-pillars").children[3].children[2].textContent, "No season data");

const missingSeasonGames = await render({ player: { player_id: 42, player_name: "Missing games" },
  overview: { first_season: 2026, last_season: null, games_played: 0, seasons_played: 1, teams_played: 0 },
  season_summaries: [{ season: 2026, stats: [] }]
}, "domestic");
assert.equal(missingSeasonGames.elements.get("player-marginalia").children[0].textContent, "Peak workload unavailable.");
assert.equal(missingSeasonGames.elements.get("season-stats-body").children[0].children[2].textContent, "-");
assert.match(missingSeasonGames.elements.get("player-intro").textContent, /^Season span unavailable · 0 games across 1 season and 0 clubs/);

const missingInternational = await render({ player: { player_id: 1, player_name: "Missing" }, stats: {} });
assert.match(missingInternational.elements.get("player-intro").textContent, /game count unavailable/);
assert.equal(missingInternational.elements.get("player-marginalia").children[0].textContent, "Verified match count unavailable.");

console.log("International profile checks passed.");
