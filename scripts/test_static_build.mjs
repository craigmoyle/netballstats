import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { appendFile, cp, mkdtemp, readFile, readdir, rm, symlink } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tempRoot = await mkdtemp(path.join(os.tmpdir(), 'netball-static-build-'));
const entries = ['assets', 'scripts/build_static.mjs', 'changelog', 'home-court-advantage', 'ideas', 'index.html', 'compare', 'league-composition', 'nwar', 'player', 'players', 'query', 'round', 'round-preview', 'scoreflow', 'team-logos', 'international'];
const hash = (content) => createHash('sha256').update(content).digest('hex').slice(0, 10);

function build() {
  const result = spawnSync(process.execPath, [path.join(tempRoot, 'scripts/build_static.mjs')], {
    cwd: tempRoot,
    encoding: 'utf8'
  });
  assert.equal(result.status, 0, result.stderr || result.stdout);
}

function assetName(html, logicalName) {
  const baseName = path.parse(logicalName).name;
  const escaped = baseName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = html.match(new RegExp(`/?assets/${escaped}\\.([a-f0-9]{10})\\.(css|js)`));
  assert.ok(match, `Expected ${logicalName} fingerprint in built HTML`);
  return `${baseName}.${match[1]}.${match[2]}`;
}

async function fingerprintedFile(logicalName, htmlPath) {
  const html = await readFile(path.join(tempRoot, 'dist', htmlPath), 'utf8');
  const filename = assetName(html, logicalName);
  const content = await readFile(path.join(tempRoot, 'dist/assets', filename));
  const fingerprint = filename.match(/\.([a-f0-9]{10})\.(?:css|js)$/)?.[1];
  assert.equal(fingerprint, hash(content), `${filename} fingerprint must match its own content`);
  return { filename, content };
}

try {
  for (const entry of entries) {
    await cp(path.join(repoRoot, entry), path.join(tempRoot, entry), { recursive: true });
  }
  await symlink(path.join(repoRoot, 'node_modules'), path.join(tempRoot, 'node_modules'), 'dir');
  build();

  const queryHtml = await readFile(path.join(tempRoot, 'dist/query/index.html'), 'utf8');
  const internationalHtml = await readFile(path.join(tempRoot, 'dist/international/compare/index.html'), 'utf8');
  const playerHtml = await readFile(path.join(tempRoot, 'dist/player/index.html'), 'utf8');
  const changelogHtml = await readFile(path.join(tempRoot, 'dist/changelog/index.html'), 'utf8');
  const latestRelease = changelogHtml.indexOf('13 Dec 2026');
  const previousRelease = changelogHtml.indexOf('12 Dec 2026');
  const earlierRelease = changelogHtml.indexOf('10 Dec 2026');
  assert.ok(latestRelease >= 0 && previousRelease > latestRelease && earlierRelease > previousRelease, 'Latest release notes should appear first');
  assert.match(changelogHtml, /senior women's national sides/);
  assert.match(changelogHtml, /Find your way through the archive/);
  assert.match(changelogHtml, /Goal Shooting %/);
  assert.match(changelogHtml, /Centre-pass, gain-to-goal and turnover-to-goal rates remain unavailable/);
  assert.match(queryHtml, /styles-query\.[a-f0-9]{10}\.css/);
  assert.match(internationalHtml, /styles-international\.[a-f0-9]{10}\.css/);
  assert.match(playerHtml, /player-shared\.[a-f0-9]{10}\.js/);
  for (const page of ['international/index.html', 'international/player/index.html', 'international/players/index.html', 'international/compare/index.html']) {
    const html = await readFile(path.join(tempRoot, 'dist', page), 'utf8');
    assert.match(html, /verified/i, `${page} must disclose verified-only coverage`);
    assert.match(html, /coverage may be incomplete/i, `${page} must disclose incomplete coverage`);
  }

  const { filename: coreName, content: coreBuffer } = await fingerprintedFile('styles.css', 'index.html');
  const queryName = assetName(queryHtml, 'styles-query');
  const internationalName = assetName(internationalHtml, 'styles-international');
  const core = coreBuffer.toString('utf8');
  const query = await readFile(path.join(tempRoot, 'dist/assets', queryName), 'utf8');
  const international = await readFile(path.join(tempRoot, 'dist/assets', internationalName), 'utf8');

  assert.match(core, /\.player-dossier__pillars/);
  assert.doesNotMatch(core, /\.query-board\b|\.tabbed-panel__tabs\b/);
  assert.match(query, /\.query-board\b/);
  assert.match(query, /#query-builder-modal/);
  assert.doesNotMatch(query, /\.tabbed-panel__tabs\b/);
  assert.match(international, /\.tabbed-panel__tabs\b/);
  assert.match(international, /\.suggestions-list__item\.is-active/);
  assert.doesNotMatch(international, /\.query-board\b/);
  assert.doesNotMatch(`${core}${query}${international}`, /build:(query|international):(start|end)/);

  const playerAsset = await fingerprintedFile('player.js', 'player/index.html');
  const sharedAsset = await fingerprintedFile('player-shared.js', 'player/index.html');
  assert.notEqual(playerAsset.filename.match(/\.[a-f0-9]{10}\./)?.[0], sharedAsset.filename.match(/\.[a-f0-9]{10}\./)?.[0]);

  const compareAsset = await fingerprintedFile('international-compare.js', 'international/compare/index.html');
  const compareSource = compareAsset.content.toString('utf8');
  assert.doesNotMatch(compareSource, /innerHTML/);
  assert.match(compareSource, /ArrowDown/);
  assert.match(compareSource, /aria-activedescendant/);

  const appHtml = await readFile(path.join(tempRoot, 'dist/index.html'), 'utf8');
  const configName = assetName(appHtml, 'config');
  const compatibleFiles = await readdir(path.join(tempRoot, 'dist/assets'));
  const chartsName = compatibleFiles.find((name) => /^charts\.[a-f0-9]{10}\.js$/.test(name));
  assert.ok(chartsName, 'Expected content-fingerprinted charts output');
  const configContent = await readFile(path.join(tempRoot, 'dist/assets', configName), 'utf8');
  assert.ok(
    configContent.includes(`/assets/${chartsName}`),
    'Dynamic charts loader must use the charts content fingerprint'
  );

  await appendFile(path.join(tempRoot, 'assets/player.js'), '\nwindow.__PLAYER_FINGERPRINT_PROBE__ = true;\n');
  build();
  const changedPlayerHtml = await readFile(path.join(tempRoot, 'dist/player/index.html'), 'utf8');
  const changedPlayerName = assetName(changedPlayerHtml, 'player');
  const unchangedSharedName = assetName(changedPlayerHtml, 'player-shared');
  assert.notEqual(changedPlayerName, playerAsset.filename, 'Changing one asset must invalidate that asset fingerprint');
  assert.equal(unchangedSharedName, sharedAsset.filename, 'Changing player.js must not invalidate shared.js');
  assert.equal(assetName(await readFile(path.join(tempRoot, 'dist/index.html'), 'utf8'), 'styles'), coreName);

  console.log('Static build output checks passed');
} finally {
  await rm(tempRoot, { recursive: true, force: true });
}
