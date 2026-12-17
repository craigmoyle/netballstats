import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { chromium } from "playwright";

const root = process.cwd();
const server = http.createServer(async (req, res) => {
  const pathname = new URL(req.url, 'http://localhost').pathname;
  const file = pathname === '/' ? '/index.html' : pathname === '/international/' ? '/international/index.html' : pathname;
  try {
    const body = await readFile(path.join(root, file));
    res.writeHead(200, { 'Content-Type': file.endsWith('.js') ? 'text/javascript' : file.endsWith('.css') ? 'text/css' : 'text/html' });
    res.end(body);
  } catch { res.writeHead(404).end(); }
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const base = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ reducedMotion: 'reduce' });
  const errors = [];
  const calls = [];
  page.on('pageerror', (error) => errors.push(error.message));
  await page.addInitScript(() => {
    window.NETBALL_STATS_CONFIG = { apiBaseUrl: '/api' };
    window.discoveryEvents = [];
    let telemetry;
    Object.defineProperty(window, 'NetballStatsTelemetry', {
      configurable: true,
      get: () => telemetry,
      set: (value) => {
        telemetry = value;
        if (typeof value?.trackEvent === 'function') {
          const original = value.trackEvent;
          value.trackEvent = (name, properties) => { window.discoveryEvents.push({ name, properties }); return original(name, properties); };
        }
      }
    });
  });
  let failTeam = false;
  let realisticResults = false;
  let internationalCompetitions = [{ competition_name: 'Cup', seasons: [2025] }, { competition_name: 'Series', seasons: [2024] }];
  let delayPlayer = false;
  let multiNationTrend = false;
  let releasePlayer;
  const stats = ['points', 'goals', 'netPoints', 'feeds', 'goalAssists', 'intercepts'];
  await page.route('**/*', async (route) => {
    const url = new URL(route.request().url());
    if (url.origin !== base) return route.abort();
    if (!url.pathname.startsWith('/api/')) return route.continue();
    calls.push(url.href);
    if (url.pathname === '/api/meta') return route.fulfill({ json: { seasons: [2025, 2024], default_season: 2025, teams: [{ squad_id: 1, squad_name: 'Club' }], team_stats: stats, player_stats: stats } });
    if (url.pathname === '/api/international/meta') return route.fulfill({ json: { seasons: [2025, 2024, 2023], competitions: internationalCompetitions, team_stats: stats, player_stats: stats, match_count: 1, player_count: 1, team_count: 2, nation_count: 1 } });
    if (url.pathname === '/api/summary') return route.fulfill({ json: { total_matches: 1, total_teams: 1, total_players: 1, total_goals: 1, refreshed_at: '2025-01-01' } });
    if (url.pathname === '/api/international/matches') return route.fulfill({ json: { matches: [] } });
    if (multiNationTrend && url.pathname === '/api/international/player-season-series') {
      return route.fulfill({ json: { data: [
        { player_id: 7, player_name: 'Example Player', season: 2024, total_value: 30, average_value: 15 },
        { player_id: 7, player_name: 'Example Player', squad_id: 2, squad_name: 'England', season: 2025, total_value: 22, average_value: 11 },
        { player_id: 8, player_name: 'Example Player', squad_id: 1, squad_name: 'Australia', season: 2024, total_value: 12, average_value: 6 },
        { player_id: 8, player_name: 'Example Player', squad_id: 2, squad_name: 'England', season: 2025, total_value: 13, average_value: 6.5 },
        { player_id: 9, player_name: 'Solo Player', squad_id: 1, squad_name: 'Australia', season: 2024, total_value: 8, average_value: 8 },
        { player_id: 9, player_name: 'Solo Player', squad_id: 1, squad_name: 'Australia', season: 2025, total_value: 9, average_value: 9 }
      ] } });
    }
    if (url.pathname === '/api/international/leaders') {
      if (multiNationTrend && url.searchParams.get('type') === 'player') {
        return route.fulfill({ json: { leaders: [{ player_id: 7, player_name: 'Example Player', squad_id: null, squad_name: null, total_value: 52, match_count: 4 }] } });
      }
      if (failTeam && url.searchParams.get('type') === 'team') return route.fulfill({ status: 503, json: { error: 'failed' } });
      if (delayPlayer && url.searchParams.get('type') === 'player') {
        delayPlayer = false;
        await new Promise((resolve) => { releasePlayer = resolve; });
      }
      if (realisticResults) {
        const competitions = url.searchParams.get('competitions')?.split(',') || [];
        const seasons = url.searchParams.get('seasons')?.split(',') || [];
        const records = [
          { season: '2025', competition: 'Cup', player_name: 'Cup player' },
          { season: '2024', competition: 'Series', player_name: 'Series player' },
          { season: '2023', competition: null, player_name: 'Unnamed archive player' }
        ];
        const leaders = records.filter((row) => (!seasons.length || seasons.includes(row.season)) && (!competitions.length || competitions.includes(row.competition)))
          .map((row, index) => ({ ...row, player_id: index + 1, squad_name: 'Diamonds', total_value: 12, match_count: 1 }));
        return route.fulfill({ json: { leaders } });
      }
      return route.fulfill({ json: { leaders: [] } });
    }
    if (realisticResults && (url.pathname === '/api/team-leaders' || url.pathname === '/api/player-leaders')) {
      return route.fulfill({ json: { data: [{ player_id: 1, player_name: 'Archive player', squad_id: 1, squad_name: 'Club', total_value: 12, match_count: 1 }] } });
    }
    if (url.pathname === '/api/team-leaders' && failTeam) return route.fulfill({ status: 503, json: { error: 'failed' } });
    if (url.pathname === '/api/player-leaders' && delayPlayer) {
      delayPlayer = false;
      await new Promise((resolve) => { releasePlayer = resolve; });
    }
    return route.fulfill({ json: { data: [] } });
  });

  for (const [prefix, route] of [['', '/?seasons=all&player_stat=netPoints'], ['int-', '/international/?seasons=all']]) {
    await page.goto(base + route, { waitUntil: 'domcontentloaded' });
    const id = (name) => page.locator(`#${prefix}${name}`);
    await page.waitForFunction((p) => document.querySelector(`#${p}archive-filter-chips`)?.textContent.includes('All seasons'), prefix);
    await page.waitForFunction((p) => document.querySelector(`#${p}team-stat-availability`)?.textContent.includes('No '), prefix);
    assert.match(await id('archive-filter-chips').textContent(), /All seasons.*Team:.*Player:/);
    assert.equal(new URL(page.url()).searchParams.get('seasons'), 'all');
    if (!prefix) assert.equal(await id('player-stat').inputValue(), 'netPoints');
    else assert.equal((await page.locator('#int-summary-teams').textContent()).trim(), '1', 'Nation count must not count duplicate source team IDs');
    await page.locator(`[data-${prefix}season-action="latest"]`).click();
    await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === '2025');
    await page.locator(`[data-${prefix}season-action="all"]`).click();
    await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === 'all');
    assert.equal(await id('season-choices').locator('input:checked').count(), 0, 'All must remain an open-ended archive scope');
    assert.match(await id('archive-filter-chips').textContent(), /All seasons.*full archive/);
    const initialUrl = page.url();
    const count = calls.length;
    await id('player-stat-search').fill('assist');
    await page.waitForTimeout(600);
    assert.equal(calls.length, count, 'Stat search must not trigger archive queries');
    assert.equal(page.url(), initialUrl);
    assert.equal(await id('player-stat').inputValue(), prefix ? 'points' : 'netPoints');
    assert.equal(await id('player-stat').locator('option[value="goalAssists"]').count(), 1);
    await id('player-stat-search').fill('nonexistent private search');
    assert.match(await id('player-stat-availability').textContent(), /No matching stats/);
    assert.ok(!page.url().includes('private'));
    await id('player-stat-search').fill('');

    const desk = id('archive-filter-desk');
    const advanced = id('archive-advanced');
    assert.equal(await desk.evaluate((el) => el.open), true);
    await advanced.locator(':scope > summary').click();
    assert.equal(await advanced.evaluate((el) => el.open), true);
    if (prefix) {
      await id('competition-choices').locator('label').first().click();
      assert.match(await id('archive-filter-chips').textContent(), /Competition:/);
    } else {
      await id('round').fill('2');
      assert.match(await id('archive-filter-chips').textContent(), /Round 2/);
    }
    assert.equal(await advanced.evaluate((el) => el.open), true, 'Editing must not close advanced controls');
    await page.waitForFunction((p) => document.querySelector(`#${p}team-stat-availability`)?.textContent.includes('No results for current filters'), prefix);
    assert.equal(await desk.evaluate((el) => el.open), true);
    if (!prefix) {
      await id('player-search').fill('Private Example');
      await page.waitForTimeout(800);
      assert.equal(new URL(page.url()).searchParams.get('player_search'), 'Private Example');
      assert.match(await id('archive-filter-chips').textContent(), /Player search: Private Example/);
      assert.ok(!(await page.evaluate(() => JSON.stringify(window.discoveryEvents))).includes('Private Example'));
    }

    failTeam = true;
    await id('team-stat').selectOption('goals');
    await page.waitForTimeout(900);
    assert.doesNotMatch(await id('team-stat-availability').textContent(), /No (recorded|verified|results)/i, 'Failure is not evidence of an empty result');
    assert.match(await id('player-stat-availability').textContent(), /No results for current filters/i, 'A successful empty sibling still has evidence');
    failTeam = false;
    delayPlayer = true;
    await id('player-stat').selectOption('feeds');
    await page.waitForFunction(() => true);
    const deadline = Date.now() + 5000;
    while (!releasePlayer && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 20));
    assert.ok(releasePlayer, 'Player request should be pending');
    await id('player-stat').selectOption('goalAssists');
    releasePlayer(); releasePlayer = null;
    await page.waitForTimeout(100);
    assert.doesNotMatch(await id('player-stat-availability').textContent(), /No (recorded|verified|results)/i, 'Old response must not describe a newer selection');
    await page.waitForFunction((p) => document.querySelector(`#${p}player-stat-availability`)?.textContent.includes('No results for current filters'), prefix);
    assert.match(await id('player-stat-availability').textContent(), /directly.*goal/i);

    await desk.locator(':scope > summary').click();
    await id('archive-filter-rail').evaluate((el) => { el.hidden = true; });
    assert.equal(await id('archive-filter-rail').isVisible(), false);
    await id('archive-filter-rail').evaluate((el) => { el.hidden = false; });
    await id('archive-filter-rail-open').click();
    assert.equal(await desk.locator(':scope > summary').evaluate((el) => el === document.activeElement), true);
    await page.setViewportSize({ width: 390, height: 844 });
    for (const theme of ['light', 'dark']) {
      await page.evaluate((value) => { document.documentElement.dataset.theme = value; }, theme);
      assert.equal(await id('archive-filter-chips').isVisible(), true);
      for (const control of ['archive-filter-chips', 'team-stat-search', 'player-stat-search', 'team-stat', 'player-stat']) {
        assert.equal(await id(control).evaluate((el) => el.getBoundingClientRect().right <= document.documentElement.clientWidth), true, `${prefix}${control} must fit in ${theme} mode`);
      }
    }
    await page.setViewportSize({ width: 1280, height: 900 });
  }
  realisticResults = true;
  await page.goto(base + '/?seasons=2024&team_stat=feeds&player_stat=netPoints&player_search=Legacy&campaign=one&campaign=two#leaderboards', { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => new URL(location.href).searchParams.get('team_stat') === 'feeds' && document.querySelector('#player-stat')?.value === 'netPoints');
  await page.waitForFunction(() => document.querySelector('#player-leaders-table tbody')?.textContent.includes('Archive player'));
  assert.equal(await page.locator('#team-stat').inputValue(), 'feeds');
  assert.equal(await page.locator('#player-search').inputValue(), 'Legacy');
  assert.ok(calls.some((value) => { const url = new URL(value); return url.pathname === '/api/player-leaders' && url.searchParams.get('stat') === 'netPoints' && url.searchParams.get('search') === 'Legacy'; }));
  await page.locator('[data-season-action="all"]').click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === 'all');
  let domesticUrl = new URL(page.url());
  assert.deepEqual(domesticUrl.searchParams.getAll('campaign'), ['one', 'two']);
  assert.equal(domesticUrl.searchParams.get('player_search'), 'Legacy');
  assert.equal(domesticUrl.searchParams.get('team_stat'), 'feeds');
  assert.equal(domesticUrl.searchParams.get('player_stat'), 'netPoints');
  assert.equal(domesticUrl.hash, '#leaderboards');
  await page.reload();
  await page.waitForFunction(() => document.querySelector('#player-search')?.value === 'Legacy');
  assert.equal(await page.locator('#team-stat').inputValue(), 'feeds');
  assert.equal(await page.locator('#player-stat').inputValue(), 'netPoints');
  await page.locator('#player-search').fill('Changed');
  await page.waitForFunction(() => new URL(location.href).searchParams.get('player_search') === 'Changed');
  await page.locator('#player-search').fill('');
  await page.waitForFunction(() => !new URL(location.href).searchParams.has('player_search'));
  await page.locator('#team-stat-search').fill('goals');
  assert.equal(await page.locator('#team-stat').inputValue(), 'feeds');
  await page.locator('#team-stat').selectOption('goals');
  await page.locator('#filters-form button[type="submit"]').click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('team_stat') === 'goals');
  assert.equal(await page.locator('#player-stat').inputValue(), 'netPoints');
  assert.deepEqual(new URL(page.url()).searchParams.getAll('campaign'), ['one', 'two']);

  await page.goto(base + '/international/?seasons=all&campaign=test', { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-body')?.textContent.includes('Unnamed archive player'));
  let intlCalls = calls.filter((value) => new URL(value).pathname === '/api/international/leaders');
  assert.ok(intlCalls.slice(-2).every((value) => !new URL(value).searchParams.has('competitions')), 'Full archive must include unnamed competitions');
  await page.locator('#int-archive-advanced > summary').click();
  const cup = page.locator('#int-competition-choices label').filter({ hasText: 'Cup' });
  await cup.focus();
  await page.keyboard.press('Space');
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-body')?.textContent.includes('Cup player'));
  await page.waitForFunction(() => new URL(location.href).searchParams.get('competitions') === 'Cup');
  assert.equal(await cup.locator('input').isChecked(), true);
  assert.equal(new URL(page.url()).searchParams.get('competitions'), 'Cup');
  assert.equal(new URL(page.url()).searchParams.get('campaign'), 'test');
  await page.locator('#int-season-choices label').filter({ hasText: '2024' }).click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === '2024');
  assert.equal(await cup.locator('input').isChecked(), true, 'An unavailable selection must remain selected');
  assert.match(await cup.textContent(), /Cup.*not available/i);
  assert.match(await page.locator('#int-active-filter-summary').textContent(), /Cup/);
  assert.match(await page.locator('#int-archive-citation-text').textContent(), /seasons=2024.*competitions=Cup/);
  assert.match(await page.locator('#int-player-leaders-unavailable').textContent(), /no results/i);
  intlCalls = calls.filter((value) => new URL(value).pathname === '/api/international/leaders');
  assert.ok(intlCalls.slice(-2).every((value) => new URL(value).searchParams.get('competitions') === 'Cup'));
  await cup.focus();
  await page.keyboard.press('ArrowRight');
  assert.match(await page.evaluate(() => document.activeElement.textContent), /Series/);
  await page.keyboard.press('Space');
  assert.equal(await page.locator('#int-competition-choices input[value="Series"]').isChecked(), true);
  await page.keyboard.press('Space');
  assert.equal(await page.locator('#int-competition-choices input[value="Series"]').isChecked(), false);
  await page.locator('#int-season-choices label').filter({ hasText: '2024' }).click();
  await page.locator('#int-season-choices label').filter({ hasText: '2023' }).click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === '2023');
  assert.equal(await cup.locator('input').isChecked(), true, 'Keep scope even when no named competitions are available');
  await page.reload();
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-unavailable') && !document.querySelector('#int-player-leaders-unavailable').hidden);
  assert.equal(await cup.locator('input').isChecked(), true, 'Scoped URL must survive reload');
  assert.equal(await page.locator('#int-archive-advanced').evaluate((el) => el.open), true);
  assert.equal(await cup.getAttribute('tabindex'), '0', 'Rebuilt picker must stay keyboard reachable');
  await page.locator('[data-int-season-action="latest"]').click();
  await page.locator('#int-filters-form button[type="submit"]').click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === '2025');
  assert.equal(await cup.locator('input').isChecked(), true, 'Latest must not clear competition scope');
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-body')?.textContent.includes('Cup player'));
  await page.locator('[data-int-season-action="clear"]').click();
  await page.waitForFunction(() => new URL(location.href).searchParams.get('seasons') === 'all');
  assert.equal(await cup.locator('input').isChecked(), true, 'Changing season scope must retain competition');
  assert.doesNotMatch(await page.locator('#int-active-filter-summary').textContent(), /full archive/i);
  await page.locator('[data-int-season-action="all"]').click();
  await page.waitForFunction(() => !new URL(location.href).searchParams.has('competitions'));
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-body')?.textContent.includes('Unnamed archive player'));
  assert.equal(await page.locator('#int-competition-choices input:checked').count(), 0);
  intlCalls = calls.filter((value) => new URL(value).pathname === '/api/international/leaders');
  assert.ok(intlCalls.slice(-2).every((value) => !new URL(value).searchParams.has('competitions')));
  const seriesCalls = calls.map((value) => new URL(value)).filter((url) => url.pathname === '/api/international/season-totals-series');
  assert.ok(seriesCalls.some((url) => url.searchParams.get('seasons') === '2023' && url.searchParams.get('competitions') === 'Cup'), 'Deferred series must keep the same scope');
  await page.goto(base + '/international/?seasons=2024&competitions=Old%20Cup', { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#int-competition-choices')?.textContent.includes('Old Cup'));
  assert.equal(await page.locator('#int-competition-choices input[value="Old Cup"]').isChecked(), true);
  assert.match(await page.locator('#int-competition-choices').textContent(), /Old Cup.*not available/i);
  await page.waitForFunction(() => new URL(location.href).searchParams.get('competitions') === 'Old Cup');

  internationalCompetitions = [{ competition_name: 'Cup', seasons: [2025] }];
  await page.goto(base + '/international/?seasons=all', { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#int-competition-choices input[value="Cup"]'));
  assert.equal(await page.locator('#int-competition-filter-field').evaluate((el) => el.hidden), false, 'A single named competition must still be selectable');
  assert.equal(await page.locator('#int-competition-choices input:checked').count(), 0);

  multiNationTrend = true;
  await page.goto(base + '/international/?seasons=2024,2025', { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#int-player-leaders-body')?.textContent.includes('Multiple nations'));
  await page.locator('[data-panel="player-leaders"][data-view-mode="chart"]').click();
  await page.locator('#int-player-trend-chart svg').waitFor();
  const trendDescription = await page.locator('#int-player-trend-chart-description').textContent();
  assert.match(trendDescription, /3 series shown/, 'Each player ID needs one career series');
  const paths = page.locator('#int-player-trend-chart .chart-series-line');
  assert.equal(await paths.count(), 3);
  assert.equal(await paths.locator('title').allTextContents().then((titles) => titles.filter((title) => title === 'Example Player · Multiple nations').length), 2);
  assert.ok((await paths.locator('title').allTextContents()).includes('Solo Player · Australia'));
  const dots = await page.locator('#int-player-trend-chart .chart-dot title').allTextContents();
  assert.ok(dots.includes('Example Player · Multiple nations • 2024: 30'));
  assert.ok(dots.includes('Example Player · Multiple nations • 2025: 22'));
  assert.ok(dots.includes('Example Player · Multiple nations • 2024: 12'));
  const colours = await paths.evaluateAll((els) => els.map((el) => el.getAttribute('stroke')));
  assert.equal(new Set(colours).size, 3, 'Combined series and single-nation series need distinct colours');
  assert.ok(!['#00843D', '#C60C30'].includes(colours[0]), 'Combined series must not use a national colour');
  assert.equal(colours[2], '#00843D', 'Single-nation series retains its national colour');

  for (const [prefix, route] of [['', '/'], ['int-', '/international/']]) {
    for (const motion of ['reduce', 'no-preference']) {
      for (const width of [390, 1280]) {
        await page.emulateMedia({ reducedMotion: motion });
        await page.setViewportSize({ width, height: 844 });
        await page.goto(base + route, { waitUntil: 'domcontentloaded' });
        const rail = page.locator(`#${prefix}archive-filter-rail`);
        await rail.waitFor({ state: 'visible' });
        await page.evaluate((p) => {
          const desk = document.querySelector(`#${p}archive-filter-desk`);
          const scroll = desk.scrollIntoView;
          desk.scrollIntoView = function (options) { const rail = document.querySelector(`#${p}archive-filter-rail`); window.deskScrollOptions = options; window.initialRail = { height: rail.getBoundingClientRect().height, top: getComputedStyle(rail).top, margin: getComputedStyle(desk).scrollMarginTop }; scroll.call(this, options); };
          window.scrollTo(0, document.documentElement.scrollHeight);
        }, prefix);
        await page.locator(`#${prefix}archive-filter-rail-open`).focus();
        await page.keyboard.press('Enter');
        await page.waitForTimeout(motion === 'reduce' ? 100 : 1500);
        const geometry = await page.evaluate((p) => {
          const rail = document.querySelector(`#${p}archive-filter-rail`).getBoundingClientRect();
          const summary = document.querySelector(`#${p}archive-filter-desk > summary`);
          const rect = summary.getBoundingClientRect();
          return { railBottom: rail.bottom, summaryTop: rect.top, summaryBottom: rect.bottom, deskTop: document.querySelector(`#${p}archive-filter-desk`).getBoundingClientRect().top, height: innerHeight, focused: summary === document.activeElement, behavior: window.deskScrollOptions?.behavior, initial: window.initialRail };
        }, prefix);
        assert.equal(geometry.behavior, motion === 'reduce' ? 'instant' : 'smooth');
        assert.ok(geometry.focused && geometry.summaryTop >= geometry.railBottom - 1 && geometry.summaryBottom <= geometry.height, `${prefix} ${motion} ${width}px: focused summary obscured ${JSON.stringify(geometry)}`);
      }
    }
  }
  assert.deepEqual(errors, []);
  console.log('Archive stat discovery browser checks passed.');
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}
