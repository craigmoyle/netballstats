import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cp, mkdtemp, readFile, readdir, rm, symlink } from 'node:fs/promises';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const temp = await mkdtemp(path.join(os.tmpdir(), 'netball-chart-browser-'));
let server;
let browser;
try {
  for (const entry of ['404.html', 'assets', 'scripts/build_static.mjs', 'changelog', 'home-court-advantage', 'ideas', 'index.html', 'compare', 'league-composition', 'nwar', 'player', 'players', 'query', 'round', 'round-preview', 'scoreflow', 'team-logos', 'international']) {
    await cp(path.join(root, entry), path.join(temp, entry), { recursive: true });
  }
  await symlink(path.join(root, 'node_modules'), path.join(temp, 'node_modules'), 'dir');
  const build = spawnSync(process.execPath, [path.join(temp, 'scripts/build_static.mjs')], { cwd: temp, encoding: 'utf8' });
  assert.equal(build.status, 0, build.stderr || build.stdout);
  const chartsName = (await readdir(path.join(temp, 'dist/assets'))).find((name) => /^charts\.[a-f0-9]{10}\.js$/.test(name));
  assert.ok(chartsName);

  server = http.createServer(async (req, res) => {
    const pathname = new URL(req.url, 'http://localhost').pathname;
    const file = pathname.endsWith('/') ? `${pathname}index.html` : pathname;
    try {
      const body = await readFile(path.join(temp, 'dist', file));
      res.writeHead(200, { 'Content-Type': file.endsWith('.js') ? 'text/javascript' : file.endsWith('.css') ? 'text/css' : 'text/html' });
      res.end(body);
    } catch { res.writeHead(404).end(); }
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  browser = await chromium.launch({ headless: true });
  const meta = { seasons: [2025, 2024], default_season: 2025, teams: [{ squad_id: 1, squad_name: 'Club' }, { squad_id: 2, squad_name: 'Rivals' }], team_stats: ['points'], player_stats: ['points'], competitions: [], match_count: 2, player_count: 1, team_count: 2 };
  const leader = { player_id: 1, player_name: 'Archive player', squad_id: 1, squad_name: 'Club', total_value: 12, average_value: 6, match_count: 2, matches_played: 2 };

  async function setupPage({ failCharts = false, delayCharts = false, viewport } = {}) {
    const page = await browser.newPage({ reducedMotion: 'reduce', viewport });
    let releaseChart;
    const chartGate = new Promise((resolve) => { releaseChart = resolve; });
    const chartRequests = [];
    const errors = [];
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('request', (request) => { if (/\/charts(?:\.[a-f0-9]{10})?\.js/.test(request.url())) chartRequests.push(new URL(request.url()).pathname); });
    await page.addInitScript(() => { window.NETBALL_STATS_CONFIG = { apiBaseUrl: '/api' }; });
    await page.route('**/*', async (route) => {
      const url = new URL(route.request().url());
      if (url.origin !== base) return route.abort();
      if (delayCharts && /\/charts(?:\.[a-f0-9]{10})?\.js$/.test(url.pathname)) await chartGate;
      if (failCharts && /\/charts(?:\.[a-f0-9]{10})?\.js$/.test(url.pathname)) return route.fulfill({ status: 404 });
      if (!url.pathname.startsWith('/api/')) return route.continue();
      if (url.pathname === '/api/meta' || url.pathname === '/api/international/meta') return route.fulfill({ json: meta });
      if (url.pathname === '/api/summary') return route.fulfill({ json: { total_matches: 2, total_teams: 2, total_players: 1, total_goals: 24, refreshed_at: '2025-01-01' } });
      if (url.pathname === '/api/international/leaders') return route.fulfill({ json: { leaders: [leader] } });
      if (url.pathname === '/api/international/matches') return route.fulfill({ json: { matches: [] } });
      if (url.pathname.endsWith('/team-leaders') || url.pathname.endsWith('/player-leaders')) return route.fulfill({ json: { data: [leader] } });
      if (url.pathname.endsWith('/team-season-series') || url.pathname.endsWith('/competition-season-series') || url.pathname.endsWith('/season-totals-series') || url.pathname.endsWith('/player-season-series')) {
        return route.fulfill({ json: { data: [{ ...leader, season: 2024 }, { ...leader, season: 2025, total_value: 14 }] } });
      }
      return route.fulfill({ json: { data: [] } });
    });
    return { page, chartRequests, errors, allowCharts: () => { failCharts = false; }, releaseChart };
  }

  async function runTeamComparison(page) {
    await page.goto(base + '/compare/', { waitUntil: 'domcontentloaded' });
    await page.locator('[data-compare-mode="teams"]').click();
    await page.locator('#team-choices label').nth(0).click();
    await page.locator('#team-choices label').nth(1).click();
    await page.locator('[data-compare-season-action="all"]').click();
    await page.locator('#compare-form [type="submit"]').click();
  }

  for (const [route, prefix] of [['/', ''], ['/international/', 'int-']]) {
    const { page, chartRequests, errors } = await setupPage();
    await page.goto(base + route, { waitUntil: 'domcontentloaded' });
    await page.locator(`#${prefix}player-leaders-table`).getByText('Archive player').waitFor();
    assert.equal(await page.evaluate(() => NetballStatsUI.resolveChartsScriptUrl()), `/assets/${chartsName}`);
    await page.locator('[data-panel="player-leaders"][data-view-mode="chart"]').click();
    await page.locator(`#${prefix}player-leaders-chart svg`).waitFor();
    assert.match(await page.locator(`#${prefix}player-leaders-chart`).getAttribute('aria-label'), /player leaderboard/i);
    const bar = page.locator(`#${prefix}player-leaders-chart .chart-bar`).first();
    const darkFill = await bar.evaluate((el) => getComputedStyle(el).fill);
    await page.locator('#theme-toggle').click();
    await page.waitForFunction(({ selector, previous }) => getComputedStyle(document.querySelector(selector)).fill !== previous, {
      selector: `#${prefix}player-leaders-chart .chart-bar`, previous: darkFill
    });
    await page.locator('[data-panel="team-leaders"][data-view-mode="chart"]').click();
    await page.locator(`#${prefix}team-leaders-chart svg`).waitFor();
    assert.ok(chartRequests.length > 0);
    assert.ok(chartRequests.every((url) => url === `/assets/${chartsName}`), chartRequests.join(', '));
    assert.equal((await page.request.get(base + chartRequests[0])).status(), 200);
    assert.deepEqual(errors, []);
    await page.close();
  }

  const comparison = await setupPage();
  await runTeamComparison(comparison.page);
  await comparison.page.locator('#compare-trend-chart svg').waitFor();
  assert.ok(comparison.chartRequests.every((url) => url === `/assets/${chartsName}`));
  assert.ok(comparison.chartRequests.length > 0);
  assert.deepEqual(comparison.errors, []);
  await comparison.page.close();

  const failed = await setupPage({ failCharts: true });
  await failed.page.goto(base + '/', { waitUntil: 'domcontentloaded' });
  await failed.page.locator('#player-leaders-table').getByText('Archive player').waitFor();
  await failed.page.locator('[data-panel="player-leaders"][data-view-mode="chart"]').click();
  await failed.page.locator('#player-leaders-chart').getByText("Chart unavailable. Choose Table to see the results.").waitFor({ timeout: 5000 });
  for (const attr of ['tabindex', 'role', 'aria-label', 'aria-describedby']) assert.equal(await failed.page.locator('#player-leaders-chart').getAttribute(attr), null);
  assert.equal(await failed.page.locator('#player-leaders-chart').getAttribute('aria-live'), 'polite');
  assert.ok(failed.chartRequests.includes(`/assets/${chartsName}`));
  failed.allowCharts();
  await failed.page.locator('[data-panel="player-leaders"][data-view-mode="table"]').click();
  await failed.page.locator('[data-panel="player-leaders"][data-view-mode="chart"]').click();
  await failed.page.locator('#player-leaders-chart svg').waitFor();
  assert.ok(failed.chartRequests.filter((url) => url === `/assets/${chartsName}`).length >= 2);
  assert.deepEqual(failed.errors, []);
  await failed.page.close();

  const internationalFailure = await setupPage({ failCharts: true });
  await internationalFailure.page.goto(base + '/international/', { waitUntil: 'domcontentloaded' });
  await internationalFailure.page.locator('#int-player-leaders-table').getByText('Archive player').waitFor();
  await internationalFailure.page.locator('[data-panel="player-leaders"][data-view-mode="chart"]').click();
  await internationalFailure.page.locator('#int-player-leaders-chart').getByText("Chart unavailable. Choose Table to see the results.").waitFor({ timeout: 5000 });
  assert.ok(internationalFailure.chartRequests.includes(`/assets/${chartsName}`));
  assert.deepEqual(internationalFailure.errors, []);
  await internationalFailure.page.close();

  const staleComparison = await setupPage({ delayCharts: true });
  const chartRequest = staleComparison.page.waitForRequest((request) => /\/charts\.[a-f0-9]{10}\.js$/.test(request.url()));
  await runTeamComparison(staleComparison.page);
  await chartRequest;
  await staleComparison.page.locator('#reset-compare').click();
  const placeholder = await staleComparison.page.locator('#compare-trend-chart').textContent();
  const chartResponse = staleComparison.page.waitForResponse((response) => /\/charts\.[a-f0-9]{10}\.js$/.test(response.url()));
  staleComparison.releaseChart();
  await chartResponse;
  await staleComparison.page.waitForFunction(() => Boolean(window.NetballCharts));
  await staleComparison.page.evaluate(() => new Promise((resolve) => requestAnimationFrame(resolve)));
  assert.equal(await staleComparison.page.locator('#compare-trend-chart').textContent(), placeholder, 'A delayed chart must not revive a reset comparison');
  assert.equal(await staleComparison.page.locator('#compare-trend-chart svg').count(), 0);
  await staleComparison.page.close();

  const comparisonFailure = await setupPage({ failCharts: true });
  await runTeamComparison(comparisonFailure.page);
  await comparisonFailure.page.locator('#compare-trend-chart').getByText("Chart unavailable. See the season table below.").waitFor({ timeout: 5000 });
  assert.ok(comparisonFailure.chartRequests.includes(`/assets/${chartsName}`));
  assert.deepEqual(comparisonFailure.errors, []);
  await comparisonFailure.page.close();

  const source = await browser.newPage();
  await source.goto(base + '/changelog/');
  await source.addScriptTag({ path: path.join(root, 'assets/config.js') });
  assert.equal(await source.evaluate(() => NetballStatsUI.resolveChartsScriptUrl([])), '/assets/charts.js');
  await source.route('**/assets/charts.js', (route) => route.fulfill({ path: path.join(root, 'assets/charts.js'), contentType: 'text/javascript' }));
  // With no page scripts, source mode uses the absolute source bundle fallback.
  const fallback = await source.evaluate(() => { document.querySelectorAll('script[src]').forEach((script) => script.remove()); return NetballStatsUI.ensureChartsModule().then((charts) => typeof charts.renderHorizontalBarChart); });
  assert.equal(fallback, 'function');
  const summary = await source.evaluate(() => {
    const container = document.createElement('div');
    document.body.appendChild(container);
    NetballCharts.renderHorizontalBarChart(container, [{ name: 'Low', value: 1 }, { name: 'High', value: 9 }], {
      ariaLabel: 'Lowest first', labelAccessor: (row) => row.name, valueAccessor: (row) => row.value, colourAccessor: () => '#123456'
    });
    return document.getElementById(container.getAttribute('aria-describedby')).textContent;
  });
  assert.match(summary, /Highest is High with 9/);
  assert.match(summary, /Lowest shown is Low with 1/);
  await source.close();

  // Exercise the built renderer independently of the companion stylesheet changes.
  const semantic = await browser.newPage({ viewport: { width: 900, height: 800 }, reducedMotion: 'reduce' });
  await semantic.goto(base + '/changelog/');
  await semantic.addScriptTag({ url: `/assets/${chartsName}` });
  await semantic.addStyleTag({ content: '#semantic-chart { width: 300px; overflow-x: auto; } #semantic-chart .chart-svg { min-width: 680px; }' });
  await semantic.evaluate(() => {
    const chart = document.createElement('div');
    chart.id = 'semantic-chart';
    chart.className = 'chart-shell';
    document.body.prepend(chart);
    window.renderSemanticChart = (kind, rows) => NetballCharts[kind](chart, rows, {
      ariaLabel: 'Test chart', emptyMessage: 'No results', singleSeasonMessage: 'Choose two seasons',
      idAccessor: (row) => row.name, labelAccessor: (row) => row.name,
      valueAccessor: (row) => row.value, colourAccessor: () => 'var(--chart-palette-1, #123456)'
    });
    window.renderSemanticChart('renderHorizontalBarChart', [{ name: 'Low', value: 1 }, { name: 'High', value: 9 }]);
  });
  const semanticChart = semantic.locator('#semantic-chart');
  await semantic.waitForFunction(() => document.querySelector('#semantic-chart').getAttribute('tabindex') === '0');
  assert.equal(await semantic.getByRole('img', { name: /Test chart.*arrow keys/i }).count(), 1);
  assert.equal(await semanticChart.getAttribute('aria-describedby'), 'semantic-chart-description');
  assert.equal(await semantic.locator('#semantic-chart-description').textContent(), '2 ranked entries shown. Highest is High with 9. Lowest shown is Low with 1.');
  await semanticChart.evaluate((element) => { element.style.width = '800px'; });
  await semantic.waitForFunction(() => !document.querySelector('#semantic-chart').hasAttribute('tabindex'));
  assert.equal(await semanticChart.getAttribute('aria-label'), 'Test chart');
  await semanticChart.evaluate((element) => { element.style.width = '300px'; });
  await semantic.waitForFunction(() => document.querySelector('#semantic-chart').getAttribute('tabindex') === '0');
  await semanticChart.evaluate((element) => { element.hidden = true; });
  await semantic.waitForFunction(() => !document.querySelector('#semantic-chart').hasAttribute('tabindex'));
  await semanticChart.evaluate((element) => { element.hidden = false; });
  await semantic.waitForFunction(() => document.querySelector('#semantic-chart').getAttribute('tabindex') === '0');
  await semantic.evaluate(() => NetballCharts.clearChart(document.querySelector('#semantic-chart'), 'Temporarily unavailable'));
  await semantic.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.equal(await semanticChart.textContent(), 'Temporarily unavailable');
  for (const attr of ['tabindex', 'role', 'aria-label', 'aria-describedby']) assert.equal(await semanticChart.getAttribute(attr), null);
  assert.equal(await semanticChart.getAttribute('aria-live'), 'polite');
  await semantic.evaluate(() => window.renderSemanticChart('renderTrendChart', [{ name: 'Club', value: 3, season: 2024 }, { name: 'Club', value: 4, season: 2025 }]));
  assert.equal(await semantic.locator('#semantic-chart-description').textContent(), '1 series shown from 2024 to 2025. Latest values: Club 4 in 2025.');
  await semantic.evaluate(() => window.renderSemanticChart('renderSeasonColumnChart', [{ name: '2024', value: 0 }, { name: '2025', value: 4 }]));
  assert.equal(await semantic.locator('#semantic-chart-description').textContent(), '2 seasons shown. Highest season is 2025 with 4. Lowest shown is 2024 with 0.');
  await semantic.evaluate(() => window.renderSemanticChart('renderTrendChart', [{ name: 'Club', value: 3, season: 2025 }]));
  assert.equal(await semanticChart.textContent(), 'Choose two seasons');
  assert.equal(await semanticChart.getAttribute('tabindex'), null);
  await semantic.evaluate(() => window.renderSemanticChart('renderSeasonColumnChart', []));
  assert.equal(await semanticChart.textContent(), 'No results');
  assert.equal(await semanticChart.getAttribute('tabindex'), null);
  await semantic.close();

  const noObserver = await browser.newPage({ viewport: { width: 900, height: 800 } });
  await noObserver.addInitScript(() => { window.ResizeObserver = undefined; });
  await noObserver.goto(base + '/changelog/');
  await noObserver.addScriptTag({ url: `/assets/${chartsName}` });
  await noObserver.addStyleTag({ content: '#fallback-chart { width: 300px; overflow-x: auto; } #fallback-chart .chart-svg { min-width: 680px; }' });
  await noObserver.evaluate(() => {
    const chart = document.createElement('div');
    chart.id = 'fallback-chart';
    chart.className = 'chart-shell';
    document.body.prepend(chart);
    NetballCharts.renderHorizontalBarChart(chart, [{ value: 1 }], {
      ariaLabel: 'Fallback chart', labelAccessor: () => 'Club', valueAccessor: (row) => row.value, colourAccessor: () => '#123456'
    });
  });
  assert.equal(await noObserver.locator('#fallback-chart').getAttribute('tabindex'), '0');
  await noObserver.locator('#fallback-chart').evaluate((el) => { el.style.width = '800px'; window.dispatchEvent(new Event('resize')); });
  assert.equal(await noObserver.locator('#fallback-chart').getAttribute('tabindex'), null);
  await noObserver.close();

  if (!process.argv.includes('--semantic-only')) {
    async function inspectChart(page, selector, summaryPattern) {
      const chart = page.locator(selector);
      await chart.locator('svg').waitFor({ state: 'visible' });
      await page.evaluate(() => document.fonts.ready);
      await page.waitForFunction((s) => {
        const el = document.querySelector(s);
        const overflow = el.clientWidth > 0 && el.scrollWidth > el.clientWidth;
        return el.getAttribute('tabindex') === (overflow ? '0' : null);
      }, selector);
      const dimensions = await chart.evaluate((el) => {
        const svg = el.querySelector('svg');
        return {
          width: svg.getBoundingClientRect().width,
          shellWidth: el.getBoundingClientRect().width,
          viewportWidth: innerWidth,
          scrollable: el.scrollWidth > el.clientWidth,
          overflowX: getComputedStyle(el).overflowX,
          cue: getComputedStyle(el, '::before').content,
          labels: [...svg.querySelectorAll('text')].map((text) => ({
            value: text.textContent,
            height: text.getBoundingClientRect().height,
            renderedFontSize: parseFloat(getComputedStyle(text).fontSize) * text.getScreenCTM().d
          }))
        };
      });
      assert.ok(dimensions.width >= 680, `${selector} SVG width: ${dimensions.width}`);
      assert.ok(dimensions.shellWidth <= dimensions.viewportWidth, `${selector} shell ${dimensions.shellWidth}px exceeds viewport ${dimensions.viewportWidth}px`);
      assert.ok(dimensions.labels.length, `${selector} should have real labels`);
      for (const label of dimensions.labels) {
        assert.ok(label.height >= 8 && label.renderedFontSize >= 11, `${selector} ${JSON.stringify(label)}`);
      }
      assert.match(dimensions.overflowX, /auto|scroll/);
      assert.equal(await chart.getAttribute('role'), 'img');
      const summary = await page.locator(`#${await chart.getAttribute('aria-describedby')}`).textContent();
      assert.match(summary, summaryPattern);
      const name = await chart.getAttribute('aria-label');
      assert.equal(await page.getByRole('img', { name, exact: true }).count(), 1);
      const cdp = await page.context().newCDPSession(page);
      const { root: doc } = await cdp.send('DOM.getDocument');
      const { nodeId } = await cdp.send('DOM.querySelector', { nodeId: doc.nodeId, selector });
      const { nodes } = await cdp.send('Accessibility.getPartialAXTree', { nodeId, fetchRelatives: false });
      assert.equal(nodes[0].role.value, 'image');
      assert.equal(nodes[0].name.value, name);
      assert.equal(nodes[0].description.value, summary);
      await cdp.detach();
      if (dimensions.scrollable) {
        assert.match(name, /scroll horizontally.*arrow keys/i);
        assert.match(dimensions.cue, /scroll/i);
      } else {
        assert.doesNotMatch(name, /arrow keys/i);
      }
      return dimensions.scrollable;
    }

    async function keyboardScroll(page, selector, precedingButton) {
      const chart = page.locator(selector);
      await chart.evaluate((el) => { el.scrollLeft = 0; });
      if (precedingButton) {
        await page.locator(precedingButton).focus();
        await page.keyboard.press('Tab');
        assert.equal(await chart.evaluate((el) => document.activeElement === el), true, `${selector} should be reached by Tab`);
      } else {
        await chart.focus();
      }
      const outline = await chart.evaluate((el) => ({ style: getComputedStyle(el).outlineStyle, width: parseFloat(getComputedStyle(el).outlineWidth) }));
      assert.ok(outline.style !== 'none' && outline.width >= 2, `${selector} focus outline: ${JSON.stringify(outline)}`);
      await page.keyboard.press('ArrowRight');
      await page.waitForFunction((s) => document.querySelector(s).scrollLeft > 0, selector);
      await page.keyboard.press('Tab');
      assert.equal(await chart.evaluate((el) => document.activeElement === el), false, `${selector} must not trap focus`);
    }

    for (const width of [320, 390, 900, 1440]) {
      for (const [route, prefix] of [['/', ''], ['/international/', 'int-']]) {
        const { page, errors } = await setupPage({ viewport: { width, height: 900 } });
        await page.goto(base + route, { waitUntil: 'domcontentloaded' });
        await page.locator(`#${prefix}player-leaders-table`).getByText('Archive player').waitFor();
        const toggle = '[data-panel="player-leaders"][data-view-mode="chart"]';
        const chart = `#${prefix}player-leaders-chart`;
        await page.locator(toggle).click();
        const scrollable = await inspectChart(page, chart, /^1 ranked entries shown\. Highest is Archive player with 12\.$/);
        if (width <= 390) assert.equal(scrollable, true);
        if (scrollable) await keyboardScroll(page, chart, toggle);
        const playerTrendSummary = prefix === 'int-'
          ? /1 series shown from 2024 to 2025\. Latest values: Archive player · Club 14 in 2025\./
          : /1 series shown from 2024 to 2025\. Latest values: Archive player 14 in 2025\./;
        await inspectChart(page, `#${prefix}player-trend-chart`, playerTrendSummary);
        await page.locator('#theme-toggle').click();
        const afterTheme = await inspectChart(page, chart, /Highest is Archive player with 12/);
        if (afterTheme) await keyboardScroll(page, chart, toggle);
        await page.locator(toggle).focus();
        await page.keyboard.press('Shift+Tab');
        assert.equal(await page.locator('[data-panel="player-leaders"][data-view-mode="table"]').evaluate((el) => document.activeElement === el), true);
        await page.keyboard.press('Enter');
        assert.equal(await page.locator(`#${prefix}player-leaders-table`).getByText('Archive player').isVisible(), true);
        const teamToggle = '[data-panel="team-leaders"][data-view-mode="chart"]';
        await page.locator(teamToggle).click();
        const teamChart = `#${prefix}team-leaders-chart`;
        if (await inspectChart(page, teamChart, /^1 ranked entries shown\. Highest is Club with 12\.$/)) {
          await keyboardScroll(page, teamChart, teamToggle);
        }
        await inspectChart(page, `#${prefix}team-trend-chart`, /1 series shown from 2024 to 2025\. Latest values: Club 14 in 2025\./);
        await page.locator(`#${prefix}competition-season-panel > summary`).click();
        await page.locator('[data-panel="competition-season"][data-view-mode="chart"]').click();
        await inspectChart(page, `#${prefix}competition-season-chart`, /^2 seasons shown\. Highest season is 2025 with 14\. Lowest shown is 2024 with 12\.$/);
        assert.deepEqual(errors, []);
        await page.close();
      }

      const { page, errors } = await setupPage({ viewport: { width, height: 900 } });
      await runTeamComparison(page);
      const scrollable = await inspectChart(page, '#compare-trend-chart', /^2 series shown from 2024 to 2025\. Latest values: Club 14 in 2025; Rivals 14 in 2025\.$/);
      if (width <= 390) assert.equal(scrollable, true);
      if (scrollable) await keyboardScroll(page, '#compare-trend-chart', '#compare-citation-copy');
      assert.equal(await page.locator('#compare-table-body').getByText('2025').count(), 1);
      assert.deepEqual(errors, []);
      await page.close();
    }

    // Resize an existing, already-rendered chart in both directions.
    const { page } = await setupPage({ viewport: { width: 1440, height: 900 } });
    await page.goto(base + '/', { waitUntil: 'domcontentloaded' });
    await page.locator('#player-leaders-table').getByText('Archive player').waitFor();
    await page.locator('#competition-season-panel > summary').click();
    const seasonToggle = '[data-panel="competition-season"][data-view-mode="chart"]';
    await page.locator(seasonToggle).click();
    assert.equal(await inspectChart(page, '#competition-season-chart', /2 seasons shown/), false);
    await page.setViewportSize({ width: 320, height: 900 });
    await page.waitForFunction(() => {
      const chart = document.querySelector('#competition-season-chart');
      return chart.clientWidth < 680 && chart.scrollWidth > chart.clientWidth && chart.getAttribute('tabindex') === '0';
    });
    assert.equal(await inspectChart(page, '#competition-season-chart', /2 seasons shown/), true);
    await keyboardScroll(page, '#competition-season-chart', seasonToggle);
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.waitForFunction(() => {
      const chart = document.querySelector('#competition-season-chart');
      return chart.clientWidth > 720 && chart.scrollWidth <= chart.clientWidth && !chart.hasAttribute('tabindex');
    });
    assert.equal(await inspectChart(page, '#competition-season-chart', /2 seasons shown/), false);
    await page.locator(seasonToggle).focus();
    await page.keyboard.press('Tab');
    assert.equal(await page.locator('#competition-season-chart').evaluate((el) => document.activeElement === el), false);
    await page.close();
  }
  console.log(`Fingerprinted chart browser checks passed${process.argv.includes('--semantic-only') ? ' (semantic only)' : ''}.`);
} finally {
  await browser?.close();
  if (server?.listening) await new Promise((resolve) => server.close(resolve));
  await rm(temp, { recursive: true, force: true });
}
