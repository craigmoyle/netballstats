import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../assets/player-shared.js', import.meta.url), 'utf8');
for (const path of ['../player/index.html', '../international/player/index.html']) {
  const html = await readFile(new URL(path, import.meta.url), 'utf8');
  assert.match(html, /Displayed career stats/);
  assert.match(html, /Selected career totals and per-game averages/);
}
const window = { location: { href: 'https://statsball.net/player/42/' } };
vm.runInNewContext(source, { window, URL, Map, Set, Math, Number, String, Array, Object });
const shared = window.NetballPlayerShared;

assert.equal(shared.parsePlayerId({ href: 'https://statsball.net/player/42/' }), 42);
assert.equal(shared.parsePlayerId({ href: 'https://statsball.net/player/?player_id=84' }), 84);
assert.ok(Number.isNaN(shared.parsePlayerId({ href: 'https://statsball.net/players/' })));

const legacy = shared.normaliseStatRows([
  { stat: 'goals', total_value: 12, average_value: 6, matches_played: 2 }
], {
  totalKey: 'total_value',
  averageKey: 'average_value',
  gamesKey: 'matches_played',
  season: 2019,
  legacyGoalAliases: true
});
assert.deepEqual(
  { ...legacy.get('goal1') },
  { stat: 'goal1', total: 12, average: 6, games: 2 }
);

const career = shared.aggregateCareerStats([
  { stats: shared.normaliseStatRows([{ stat: 'gain', total: 10, average: 2.5, games: 4 }]) },
  { stats: shared.normaliseStatRows([{ stat: 'gain', total: 9, average: 3, games: 3 }]) }
]);
assert.deepEqual(
  { ...career[0] },
  { stat: 'gain', total: 19, average: 2.71, games: 7 }
);
assert.deepEqual(
  [...shared.selectedSeasonStats({ availableStats: ['feeds', 'unknown'], seasons: [] })],
  ['feeds']
);

let domesticConfig;
window.NetballPlayerShared = { ...shared, mountPlayerDossier(value) { domesticConfig = value; } };
vm.runInNewContext(await readFile(new URL('../assets/player.js', import.meta.url), 'utf8'), { window });
const domestic = domesticConfig.normaliseProfile({
  season_summaries: [{
    season: 2019, matches_played: 2, squad_names: ['Club'],
    stats: [
      { stat: 'goals', total_value: 12, average_value: 6, matches_played: 2 },
      { stat: 'goalAttempts', total_value: 15, average_value: 7.5, matches_played: 2 }
    ]
  }],
  available_stats: ['goals', 'goalAttempts']
}, shared);
assert.deepEqual([...shared.selectedSeasonStats(domestic)], ['goal1', 'attempts1']);
assert.deepEqual(Array.from(domestic.careerStats, (row) => row.stat), ['goal1', 'attempts1']);
assert.equal(domestic.careerStats[0].total, 12);
assert.equal(domestic.careerStats[1].total, 15);

const playerHtml = await readFile(new URL('../player/index.html', import.meta.url), 'utf8');
const directoryHtml = await readFile(new URL('../players/index.html', import.meta.url), 'utf8');
const navigation = (html) => html.match(/<nav class="page-nav"[\s\S]*?<\/nav>/)[0];
const navLinks = (html) => [...navigation(html).matchAll(/<a\b[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g)]
  .map(([, href, content]) => [href, content.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim()]);
assert.deepEqual(navLinks(playerHtml), navLinks(directoryHtml));
assert.match(navigation(playerHtml), /href="\/players\/" aria-current="page"/);
assert.match(navigation(playerHtml), /<details class="page-nav__more">[\s\S]*<summary class="page-nav__more-summary">More tools<\/summary>/);
for (const path of ['/', '/international/', '/players/', '/query/', '/compare/', '/round/', '/round-preview/', '/league-composition/', '/scoreflow/', '/home-court-advantage/', '/nwar/']) {
  assert.ok(navigation(playerHtml).includes(`href="${path}"`), `Missing navigation destination ${path}`);
}

console.log('Player shared helper checks passed');
