import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

let config;
const shared = { mountPlayerDossier(value) { config = value; } };
vm.runInNewContext(await readFile("assets/international-player.js", "utf8"), { window: { NetballPlayerShared: shared } });
const helpers = {
  PLAYER_STAT_ORDER: ["goals"],
  normaliseStatRows(rows) { return new Map(rows.map((row) => [row.stat, row])); }
};
const profile = config.normaliseProfile({
  player: { player_id: 1, player_name: "Test Player" },
  stats: {
    games_played: 4,
    available: ["goals"],
    career: [{ stat: "goals", total: 10, games: 3 }],
    seasons: { 2024: [{ stat: "goals", total: 10, games: 3 }] },
    season_teams: [
      { season: 2024, squad_id: 11, squad_name: "Diamonds", games: 1 },
      { season: 2024, squad_id: 11, squad_name: "Origin Diamonds", games: 1 },
      { season: 2024, squad_id: 12, squad_name: "Diamonds", games: 1 },
      { season: 2025, squad_id: 13, squad_name: "Diamonds", games: 1 }
    ]
  }
}, helpers);
assert.equal(profile.overview.teams, 3);
assert.equal(profile.overview.seasons, 2);
assert.deepEqual(Array.from(profile.seasons, (season) => [season.season, season.games, Array.from(season.squadNames)]), [
  [2025, 1, ["Diamonds"]],
  [2024, 3, ["Diamonds", "Origin Diamonds"]]
]);
const legacyProfile = config.normaliseProfile({
  player: { player_id: 2, player_name: "Earlier Player" },
  stats: { seasons: { 2023: [{ stat: "goals", squad_name: "Roses", total: 7, games: 2 }] }, career: [] }
}, helpers);
assert.equal(legacyProfile.overview.teams, 1);
assert.equal(legacyProfile.seasons[0].games, 2);
assert.deepEqual(Array.from(legacyProfile.seasons[0].squadNames), ["Roses"]);
console.log("International profile verified-team checks passed.");
