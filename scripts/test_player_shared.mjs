import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../assets/player-shared.js', import.meta.url), 'utf8');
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

console.log('Player shared helper checks passed');
