import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { appendFile, cp, mkdtemp, readFile, readdir, rm, symlink } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { runInNewContext } from 'node:vm';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tempRoot = await mkdtemp(path.join(os.tmpdir(), 'netball-static-build-'));
const entries = ['404.html', 'assets', 'scripts/build_static.mjs', 'changelog', 'home-court-advantage', 'ideas', 'index.html', 'compare', 'league-composition', 'nwar', 'player', 'players', 'query', 'round', 'round-preview', 'scoreflow', 'team-logos', 'international'];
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
  const notFoundHtml = await readFile(path.join(tempRoot, 'dist/404.html'), 'utf8');
  assert.match(notFoundHtml, /Page not found/);
  assert.match(notFoundHtml, /styles\.[a-f0-9]{10}\.css/);
  assert.doesNotMatch(notFoundHtml, /telemetry\./, 'The 404 page must not report arbitrary paths to telemetry');
  const changelogHtml = await readFile(path.join(tempRoot, 'dist/changelog/index.html'), 'utf8');
  const latestRelease = changelogHtml.indexOf('21 Dec 2026');
  const previousRelease = changelogHtml.indexOf('17 Dec 2026');
  const earlierRelease = changelogHtml.indexOf('13 Dec 2026');
  const olderRelease = changelogHtml.indexOf('12 Dec 2026');
  assert.ok(latestRelease >= 0 && previousRelease > latestRelease && earlierRelease > previousRelease && olderRelease > earlierRelease, 'Latest release notes should appear first');
  assert.match(changelogHtml, /Steadier archive/);
  assert.match(changelogHtml, /Editorial refresh/);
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
  assert.match(core, /--accent-ink:\s*#995716/, 'Light-theme amber text must use the readable ink token');
  assert.match(core, /--accent-cool-ink:\s*var\(--light-teal-readable\)/, 'Light-theme teal text must use the readable ink token');
  assert.doesNotMatch(core, /^\s*color:\s*var\(--accent(?:-strong|-cool)?\);/m, 'Accent text declarations must use readable ink tokens');
  assert.doesNotMatch(core, /status-banner-scan|--radius-2xs|--radius-xs|--radius-skip|--radius-md/, 'Unused stylesheet tokens and keyframes should stay removed');
  assert.doesNotMatch(core, /\.directory-card__eyebrow\s*\{[^}]*font-family:\s*var\(--display-font\)/s, 'Text labels should use the body font');
  assert.match(core, /\[data-theme=light\] \.round-preview-card\s*\{/, 'Round preview light-theme cards must remain in shared CSS');
  assert.doesNotMatch(core, /\.query-board\b|\.tabbed-panel__/);
  assert.match(query, /\.query-board\b/);
  assert.match(query, /#query-builder-modal/);
  assert.doesNotMatch(query, /\.tabbed-panel__/);
  assert.doesNotMatch(international, /\.tabbed-panel__/);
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
  const context = {
    window: { location: { hostname: 'example.com', href: 'https://example.com/' }, setTimeout, clearTimeout },
    document: { addEventListener() {} }, URL, AbortController
  };
  runInNewContext(configContent, context);
  const resolveCharts = context.window.NetballStatsUI.resolveChartsScriptUrl;
  const sourceContext = { ...context, window: { ...context.window } };
  runInNewContext(await readFile(path.join(tempRoot, 'assets/config.js'), 'utf8'), sourceContext);
  const resolveSource = sourceContext.window.NetballStatsUI.resolveChartsScriptUrl;
  assert.equal(resolveSource([]), '/assets/charts.js');
  assert.equal(resolveSource(['https://example.com/assets/app.js?x=1']), 'https://example.com/assets/charts.js?x=1');
  assert.equal(resolveSource(['https://example.com/assets/config.1234567890.js']), 'https://example.com/assets/charts.1234567890.js');

  const ui = context.window.NetballStatsUI;
  const privateInput = 'private search text';
  context.fetch = async () => new Response(JSON.stringify({ error: ['Slow down.', 'Try again.'], code: 'rate_limit', continuation: 'token' }), {
    status: 429, headers: { 'Retry-After': '12' }
  });
  await assert.rejects(ui.fetchJson('/players', { search: privateInput }), (error) => {
    assert.equal(error.message, 'Slow down. Try again.');
    assert.equal(error.status, 429);
    assert.equal(error.retryAfter, '12');
    assert.equal(error.code, 'rate_limit');
    assert.equal(error.continuation, 'token');
    assert.ok(!JSON.stringify(error).includes(privateInput));
    assert.ok(!error.message.includes(privateInput));
    return true;
  });
  context.fetch = async () => new Response('not json', { status: 503 });
  await assert.rejects(ui.postJson('/players', { search: privateInput }), (error) => {
    assert.equal(error.message, 'Unexpected server response.');
    assert.equal(error.status, 503);
    assert.equal(error.retryAfter, null);
    assert.ok(!JSON.stringify(error).includes(privateInput));
    return true;
  });
  context.fetch = async () => new Response('{}', { status: 500, headers: { 'Retry-After': 'Wed, 21 Oct 2030 07:28:00 GMT' } });
  await assert.rejects(ui.fetchJson('/players'), (error) => error.message === 'Request failed with status 500.' && error.status === 500 && error.retryAfter === 'Wed, 21 Oct 2030 07:28:00 GMT');
  context.fetch = async () => { const error = new Error('aborted'); error.name = 'AbortError'; throw error; };
  await assert.rejects(ui.fetchJson('/players'), (error) => error.message === 'The request timed out.' && error.status === undefined);
  const networkError = new Error('Network failed');
  context.fetch = async () => { throw networkError; };
  await assert.rejects(ui.fetchJson('/players'), (error) => error === networkError);
  context.fetch = async () => new Response('{"data":[1]}', { status: 200 });
  assert.equal((await ui.fetchJson('/players')).data[0], 1);
  assert.equal(resolveCharts([`https://example.com/assets/${assetName(appHtml, 'app')}`]), `/assets/${chartsName}`,
    'The built resolver must return the actual charts fingerprint, not the page fingerprint');
  assert.equal(resolveCharts([]), `/assets/${chartsName}`);

  await appendFile(path.join(tempRoot, 'assets/player.js'), '\nwindow.__PLAYER_FINGERPRINT_PROBE__ = true;\n');
  build();
  const changedPlayerHtml = await readFile(path.join(tempRoot, 'dist/player/index.html'), 'utf8');
  const changedPlayerName = assetName(changedPlayerHtml, 'player');
  const unchangedSharedName = assetName(changedPlayerHtml, 'player-shared');
  assert.notEqual(changedPlayerName, playerAsset.filename, 'Changing one asset must invalidate that asset fingerprint');
  assert.equal(unchangedSharedName, sharedAsset.filename, 'Changing player.js must not invalidate shared.js');
  assert.equal(assetName(await readFile(path.join(tempRoot, 'dist/index.html'), 'utf8'), 'styles'), coreName);

  await appendFile(path.join(tempRoot, 'assets/charts.js'), '\nwindow.__CHARTS_FINGERPRINT_PROBE__ = true;\n');
  build();
  const changedChartsName = (await readdir(path.join(tempRoot, 'dist/assets'))).find((name) => /^charts\.[a-f0-9]{10}\.js$/.test(name));
  const changedConfig = await fingerprintedFile('config.js', 'index.html');
  assert.notEqual(changedChartsName, chartsName);
  assert.notEqual(changedConfig.filename, configName, 'Changing charts must invalidate the config fingerprint');
  const changedContext = { ...context, window: { ...context.window, NetballStatsUI: undefined } };
  runInNewContext(changedConfig.content.toString('utf8'), changedContext);
  assert.equal(changedContext.window.NetballStatsUI.resolveChartsScriptUrl([]), `/assets/${changedChartsName}`);

  console.log('Static build output checks passed');
} finally {
  await rm(tempRoot, { recursive: true, force: true });
}
