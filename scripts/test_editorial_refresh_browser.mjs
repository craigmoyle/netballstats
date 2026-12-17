#!/usr/bin/env node
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { chromium } from "playwright";
import sharp from "sharp";

// Run npm run build first: both the original stylesheet and the split build matter.
const roots = [process.cwd(), path.resolve("dist")];
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".woff2": "font/woff2" };
const servers = await Promise.all(roots.map(async (root) => {
  const server = http.createServer(async (req, res) => {
    try {
      let name = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
      if (name.endsWith("/")) name += "index.html";
      const file = path.resolve(root, `.${name}`);
      if (!file.startsWith(`${root}${path.sep}`)) throw new Error("invalid path");
      const contents = await readFile(file);
      res.writeHead(200, { "Content-Type": types[path.extname(file)] || "application/octet-stream" }).end(contents);
    } catch { res.writeHead(404).end(); }
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  return server;
}));
const profile = {
  player: { player_id: 1, player_name: "Test Shooter" },
  stats: {
    games_played: 5, available: ["goals", "goalAttempts", "goalAssists"],
    career: ["goals", "goalAttempts", "goalAssists"].map((stat, i) => ({ stat, total: 123 + i, average: 2.5, games: 5 })),
    seasons: { 2024: ["goals", "goalAttempts", "goalAssists"].map((stat, i) => ({ stat, total: 23 + i, average: 2.5, games: 5 })) },
    season_teams: [{ season: 2024, squad_id: 11, squad_name: "Australian Diamonds", games: 5 }]
  }
};
const domesticProfile = {
  player: { player_id: 1, player_name: "Test Wing Attack" },
  overview: { games_played: 5, seasons_played: 1, teams_played: 1, first_season: 2024, last_season: 2024, squad_names: ["Melbourne Vixens"] },
  available_stats: ["goalAssists", "feeds", "centrePassReceives"],
  season_summaries: [{ season: 2024, squad_names: ["Melbourne Vixens"], matches_played: 5, stats: ["goalAssists", "feeds", "centrePassReceives"].map((stat, i) => ({ stat, total_value: 23 + i, average_value: 4.6, matches_played: 5 })) }]
};
const evidence = Array.from({ length: 3 }, (_, i) => ({
  player_id: i + 1, player_name: ['Liz Watson', 'Jhaniele Fowler', 'Gretel Bueta'][i],
  squad_name: 'Melbourne Vixens', opponent_name: 'Sunshine Coast Lightning',
  season: 2023, round_number: i + 1, local_start_time: '2023-08-06T14:00:00',
  total_value: 27 - i, match_id: 120001 + i
}));
const meta = { seasons: [2025, 2024, 2023], default_season: 2025,
  teams: [{ squad_id: 1, squad_name: 'Melbourne Vixens' }, { squad_id: 2, squad_name: 'NSW Swifts' }],
  player_stats: ['goalAssists'], team_stats: ['gain'] };
const browser = await chromium.launch({ headless: true });
async function contrast(page, locator, pseudo = null) {
  const fg = await locator.evaluate((el, pseudo) => {
    const canvas = document.createElement("canvas"); canvas.width = canvas.height = 1;
    const ctx = canvas.getContext("2d"); ctx.fillStyle = getComputedStyle(el, pseudo).color; ctx.fillRect(0, 0, 1, 1);
    return [...ctx.getImageData(0, 0, 1, 1).data].slice(0, 3);
  }, pseudo);
  const image = await locator.screenshot({ animations: "disabled" });
  const { data, info } = await sharp(image).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const offset = (Math.min(4, info.height - 1) * info.width + Math.floor(info.width / 2)) * info.channels;
  const bg = [...data.slice(offset, offset + 3)];
  const luminance = (rgb) => rgb.map((v) => v / 255).map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((a, v, i) => a + v * [0.2126, 0.7152, 0.0722][i], 0);
  const [a, b] = [luminance(fg), luminance(bg)].sort((x, y) => y - x);
  return (a + 0.05) / (b + 0.05);
}
// Sample the rendered background under every text line, including gradients and translucent layers.
async function textContrast(locator) {
  const { fg, rects, style } = await locator.evaluate((el) => {
    const canvas = document.createElement('canvas'), ctx = canvas.getContext('2d');
    canvas.width = canvas.height = 1;
    ctx.fillStyle = getComputedStyle(el).color; ctx.fillRect(0, 0, 1, 1);
    const fg = [...ctx.getImageData(0, 0, 1, 1).data].slice(0, 3);
    const range = document.createRange(); range.selectNodeContents(el);
    const box = el.getBoundingClientRect();
    const rects = [...range.getClientRects()].map((r) => ({ left: r.left - box.left, right: r.right - box.left, top: r.top - box.top, bottom: r.bottom - box.top }));
    const style = el.getAttribute('style'); el.style.setProperty('color', 'transparent', 'important');
    return { fg, rects, style };
  });
  const image = await locator.screenshot({ animations: 'disabled' });
  await locator.evaluate((el, style) => style === null ? el.removeAttribute('style') : el.setAttribute('style', style), style);
  const { data, info } = await sharp(image).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const luminance = (rgb) => rgb.map((v) => v / 255).map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((a, v, i) => a + v * [0.2126, 0.7152, 0.0722][i], 0);
  let min = Infinity;
  for (const rect of rects) for (let y = Math.max(0, Math.ceil(rect.top)); y < Math.min(info.height, rect.bottom); y++) for (let x = Math.max(0, Math.ceil(rect.left)); x < Math.min(info.width, rect.right); x++) {
    const i = (y * info.width + x) * info.channels;
    const [a, b] = [luminance(fg), luminance([...data.slice(i, i + 3)])].sort((a, b) => b - a);
    min = Math.min(min, (a + 0.05) / (b + 0.05));
  }
  assert.ok(Number.isFinite(min), 'text background sampled');
  return min;
}
async function statusFits(page, input, label, tone) {
  const status = page.locator('#query-status');
  await page.waitForFunction((tone) => document.querySelector('#query-status')?.dataset.tone === tone, tone);
  assert.equal(await status.getAttribute('role'), tone === 'error' ? 'alert' : 'status', `${label} ${tone} role`);
  assert.equal(await status.evaluate((el) => getComputedStyle(el).position), 'relative', `${label} ${tone} in flow`);
  const ratio = await textContrast(status);
  assert.ok(ratio >= 4.5, `${label} ${tone} contrast ${ratio.toFixed(2)}`);
  if (await status.getAttribute('data-kicker')) {
    const kicker = await contrast(page, status, '::before');
    assert.ok(kicker >= 4.5, `${label} ${tone} kicker contrast ${kicker.toFixed(2)}`);
  }
  const bannerBox = await status.boundingBox(), inputBox = await input.boundingBox();
  assert.ok(bannerBox.y + bannerBox.height <= inputBox.y, `${label} ${tone} does not cover input`);
}
async function captionFits(page, selector, label) {
  const caption = page.locator(selector);
  await caption.waitFor({ state: 'visible' });
  const fit = await caption.evaluate((el) => {
    const caption = el.getBoundingClientRect(), table = el.closest('table').getBoundingClientRect();
    const range = document.createRange(); range.selectNodeContents(el);
    return { width: caption.width, tableWidth: table.width, height: caption.height, lines: range.getClientRects().length, overflow: el.scrollWidth > el.clientWidth + 1 };
  });
  assert.ok(fit.width >= fit.tableWidth * 0.9 && fit.lines <= 3 && !fit.overflow, `${label} caption spans table: ${JSON.stringify(fit)}`);
}
async function careerHeadings(page, label) {
  const table = page.locator('#career-stats-body').locator('xpath=..');
  assert.equal(await table.evaluate((el) => getComputedStyle(el).display), 'table', `${label} real career table`);
  assert.ok(await table.evaluate((el) => el.getBoundingClientRect().width <= el.parentElement.clientWidth + 1), `${label} career table fits`);
  for (const name of ['Stat', 'Total', 'Avg/game', 'Games']) {
    assert.equal(await table.getByRole('columnheader', { name, exact: true }).count(), 1, `${label} accessible ${name}`);
  }
  const boxes = await table.locator('thead th').evaluateAll((heads) => heads.map((head) => {
    const cell = head.getBoundingClientRect(), range = document.createRange(); range.selectNodeContents(head);
    return [...range.getClientRects()].map((r) => ({ left: r.left, right: r.right, cellLeft: cell.left, cellRight: cell.right }));
  }));
  assert.ok(boxes.every((lines) => lines.length === 1 && lines.every((r) => r.left >= r.cellLeft - 1 && r.right <= r.cellRight + 1)), `${label} career headings fit without splitting: ${JSON.stringify(boxes)}`);
}
async function placeholderContrast(page, locator) {
  const { rgba, left, right, top, bottom } = await locator.evaluate((el) => {
    const style = getComputedStyle(el), placeholder = getComputedStyle(el, '::placeholder');
    const canvas = document.createElement('canvas'), ctx = canvas.getContext('2d');
    canvas.width = canvas.height = 1;
    ctx.fillStyle = placeholder.color;
    ctx.fillRect(0, 0, 1, 1);
    const rgba = [...ctx.getImageData(0, 0, 1, 1).data];
    rgba[3] *= Number(placeholder.opacity);
    ctx.font = `${placeholder.fontWeight} ${placeholder.fontSize} ${placeholder.fontFamily}`;
    const left = parseFloat(style.borderLeftWidth) + parseFloat(style.paddingLeft);
    const lineHeight = parseFloat(style.lineHeight) || parseFloat(style.fontSize) * 1.2;
    const center = el.tagName === 'TEXTAREA' ? parseFloat(style.borderTopWidth) + parseFloat(style.paddingTop) + lineHeight / 2 : el.offsetHeight / 2;
    return { rgba, left, right: Math.min(el.clientWidth - parseFloat(style.paddingRight), left + ctx.measureText(el.placeholder).width), top: center - lineHeight * 0.35, bottom: center + lineHeight * 0.35 };
  });
  const mask = await page.addStyleTag({ content: 'input::placeholder, textarea::placeholder { color: transparent !important; }' });
  const image = await locator.screenshot({ animations: 'disabled' });
  await mask.evaluate((el) => el.remove());
  const { data, info } = await sharp(image).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const luminance = (rgb) => rgb.map((v) => v / 255).map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((a, v, i) => a + v * [0.2126, 0.7152, 0.0722][i], 0);
  let min = Infinity;
  for (let y = Math.ceil(top); y < Math.min(info.height, bottom); y++) for (let x = Math.ceil(left); x < Math.min(info.width, right); x++) {
    const i = (y * info.width + x) * info.channels;
    const bg = [...data.slice(i, i + 3)];
    const fg = bg.map((v, j) => rgba[j] * rgba[3] / 255 + v * (1 - rgba[3] / 255));
    const [a, b] = [luminance(fg), luminance(bg)].sort((a, b) => b - a);
    min = Math.min(min, (a + 0.05) / (b + 0.05));
  }
  assert.ok(Number.isFinite(min), 'placeholder background sampled');
  return min;
}
async function seasonNames(page, label, stat) {
  const wrapper = page.getByRole('region', { name: 'Season ledger' });
  assert.equal(await wrapper.getAttribute('tabindex'), '0', `${label} explicit tab stop`);
  const names = await wrapper.locator('th.season-table__stat-head').evaluateAll((heads) => heads.map((head) => head.title));
  assert.ok(names.includes('Games') && names.includes(stat), `${label} expected stat headings`);
  for (const name of names) {
    assert.equal(await wrapper.getByRole('columnheader', { name, exact: true }).count(), 1, `${label} one full ${name} heading`);
  }
}
async function keyboardSeasonTable(page, label) {
  const wrapper = page.getByRole('region', { name: 'Season ledger' });
  let previous;
  for (let i = 0; i < 80; i++) {
    previous = await page.evaluate(() => document.activeElement?.outerHTML);
    await page.keyboard.press('Tab');
    if (await wrapper.evaluate((el) => document.activeElement === el)) break;
  }
  assert.ok(await wrapper.evaluate((el) => document.activeElement === el), `${label} scroller reachable by Tab`);
  assert.match(previous, /data-metric="average"/, `${label} scroller follows metric controls`);
  assert.ok(await wrapper.evaluate((el) => el.scrollWidth > el.clientWidth), `${label} season table scrolls`);
  assert.notEqual(await wrapper.evaluate((el) => getComputedStyle(el).outlineStyle), 'none', `${label} visible scroller focus`);
  for (let i = 0; i < 8; i++) await page.keyboard.press('ArrowRight');
  await page.waitForTimeout(200);
  assert.ok(await wrapper.evaluate((el) => el.scrollLeft > 0), `${label} season scroller keyboard movement`);
  const year = page.locator('#season-stats-body tr').first().locator('td').first();
  assert.ok(Math.abs((await year.boundingBox()).x - (await wrapper.boundingBox()).x) < 3, `${label} season stays visible while scrolling`);
}
async function noOverflow(page, label) {
  const result = await page.evaluate(() => ({ viewport: document.documentElement.clientWidth, width: document.documentElement.scrollWidth }));
  assert.ok(result.width <= result.viewport + 1, `${label}: document overflow ${JSON.stringify(result)}`);
}
let lowestPlaceholder = { ratio: Infinity, label: '' };
try {
  for (const [source, server] of servers.entries()) for (const theme of ["dark", "light"]) for (const width of [320, 375, 390, 900, 1440]) {
    const label = `${source ? "build" : "source"}/${theme}/${width}`;
    const page = await browser.newPage({ viewport: { width, height: 800 }, reducedMotion: "reduce" });
    await page.addInitScript((theme) => { localStorage.setItem("ns-theme", theme); window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" }; }, theme);
    await page.route("**/api/**", (route) => {
      const pathname = new URL(route.request().url()).pathname;
      if (pathname.endsWith("/international/player-profile")) return route.fulfill({ json: profile });
      if (pathname.endsWith("/player-profile")) return route.fulfill({ json: domesticProfile });
      if (pathname.endsWith("/ask")) {
        if (route.request().postDataJSON().question === 'Trigger fixture error') return route.fulfill({ status: 503, json: { error: 'unavailable' } });
        return route.fulfill({ json: { action: "answer", status: "supported", answer: "Answer ready", parsed: { intent_type: 'player_record', subject_type: 'player', player_name: 'Liz Watson', stat: 'goalAssists', season: 2023, seasons: [2023], ranking: 'highest' }, scope: { seasons: [2023] }, summary: { match_count: 3, question_type: 'match_record' }, rows: evidence } });
      }
      if (pathname.endsWith('/meta')) return route.fulfill({ json: meta });
      return route.fulfill({ json: { seasons: [], teams: [], player_stats: [], team_stats: [], data: [] } });
    });
    const origin = `http://127.0.0.1:${server.address().port}`;
    await page.goto(`${origin}/international/query/`);
    const input = page.getByLabel("Ask a question"), submit = page.getByRole("button", { name: "Submit question" });
    assert.equal(await input.evaluate((el) => getComputedStyle(el).fontSize), "16px", `${label} input font`);
    assert.ok(await contrast(page, input, "::placeholder") >= 4.5, `${label} placeholder contrast`);
    const inputBorder = await input.evaluate((el) => getComputedStyle(el).borderTopColor);
    await input.hover();
    await page.waitForTimeout(50);
    assert.notEqual(await input.evaluate((el) => getComputedStyle(el).borderTopColor), inputBorder, `${label} input hover`);
    const bounds = await submit.boundingBox();
    assert.ok(bounds.width >= 44 && bounds.height >= 44, `${label} submit target`);
    await input.focus();
    assert.ok(await input.evaluate((el) => getComputedStyle(el).outlineStyle !== "none"), `${label} input focus`);
    await input.fill("Who had the most goal assists for the Diamonds in 2023?");
    for (const state of ["default", "hover"]) {
      if (state === "hover") await submit.hover();
      assert.ok(await contrast(page, submit) >= 4.5, `${label} submit ${state} contrast`);
    }
    await submit.focus();
    assert.ok(await submit.evaluate((el) => getComputedStyle(el).outlineStyle !== "none"), `${label} submit focus`);
    await page.keyboard.press("Enter");
    await page.getByText("Answer ready", { exact: true }).waitFor();
    await statusFits(page, input, `${label} international`, 'success');
    if (width <= 390) {
      await input.fill('Trigger fixture error');
      await submit.click();
      await statusFits(page, input, `${label} international`, 'error');
      await input.fill('Who had the most goal assists for the Diamonds in 2023?');
      await submit.click();
      await statusFits(page, input, `${label} international recovery`, 'success');
    }
    const example = page.locator("#query-help button[data-example]").first();
    await example.focus();
    const exampleRequest = page.waitForRequest((request) => new URL(request.url()).pathname === "/api/ask");
    const exampleResponse = page.waitForResponse((response) => new URL(response.url()).pathname === '/api/ask');
    await page.keyboard.press("Enter");
    assert.equal((await exampleRequest).postDataJSON().question, await example.getAttribute("data-example"), `${label} keyboard example`);
    await exampleResponse;
    await page.waitForFunction((question) => document.querySelector('#results-question').textContent === question, await example.getAttribute('data-example'));
    await statusFits(page, input, `${label} example`, 'success');
    await noOverflow(page, `${label} international answer`);
    if (width <= 760) {
      await captionFits(page, '#results-content .query-table caption', `${label} international evidence`);
      const row = page.locator('#results-content .query-table tbody tr').first();
      assert.ok(await row.locator('td[data-label]').count() >= 5, `${label} international evidence labels`);
      const layout = await row.evaluate((el) => ({ columns: getComputedStyle(el).gridTemplateColumns, display: getComputedStyle(el).display, table: el.closest('table').className, width: el.getBoundingClientRect().width }));
      assert.equal(layout.columns.split(' ').length, 2, `${label} international evidence columns ${JSON.stringify(layout)}`);
    }
    assert.ok(await page.locator('#query-help').evaluate((el) => parseFloat(getComputedStyle(el).paddingTop) >= 12), `${label} example inset`);

    await page.goto(`${origin}/query/`);
    const question = page.locator('#question-input');
    assert.equal(await question.getAttribute('maxlength'), '500', `${label} question maxlength`);
    assert.equal(await page.locator('#question-character-count').textContent(), '0 / 500 characters', `${label} question counter`);
    if (width <= 390) {
      await question.fill('Who had the most goal assists for the Vixens in 2024?');
      const fit = await question.evaluate((el) => ({ width: el.getBoundingClientRect().width, row: el.parentElement.getBoundingClientRect().width, scroll: el.scrollHeight, client: el.clientHeight }));
      assert.ok(fit.width >= fit.row * 0.95 && fit.scroll <= fit.client + 1, `${label} question width and visible text: ${JSON.stringify(fit)}`);
    }
    await question.fill('Who had the most goal assists in 2024?');
    await page.locator('#query-form button[type="submit"]').click();
    await page.getByText('Answer ready', { exact: true }).first().waitFor();
    const metaContrast = await textContrast(page.locator('#answer-meta'));
    assert.ok(metaContrast >= 4.5, `${label} answer meta contrast ${metaContrast.toFixed(2)}`);
    if (width <= 760) {
      await captionFits(page, '#query-table-caption', `${label} domestic evidence`);
      const row = page.locator('#query-rows-body tr').first();
      assert.ok(await row.locator('td[data-label]').count() >= 5, `${label} populated evidence labels`);
      assert.equal(await row.evaluate((el) => getComputedStyle(el).gridTemplateColumns.split(' ').length), 2, `${label} compact evidence columns`);
      const height = (await row.boundingBox()).height;
      assert.ok(height < 600, `${label} compact populated row ${height}: ${JSON.stringify(await row.locator('td').evaluateAll((els) => els.map((el) => ({ label: el.dataset.label, text: el.textContent, rect: [el.offsetWidth, el.offsetHeight], col: getComputedStyle(el).gridColumn }))))}`);
    }
    await page.locator('#query-interpretation > summary').click();
    await noOverflow(page, `${label} expanded populated interpretation`);
    if (width <= 640) assert.equal(await page.locator('.query-pulse').evaluate((el) => getComputedStyle(el).gridTemplateColumns.split(' ').length), 2, `${label} pulse columns`);
    if (theme === 'light') {
      const aside = page.locator('.hero-aside__label').first();
      if (await aside.isVisible()) assert.ok(await textContrast(aside) >= 4.5, `${label} query aside label contrast`);
      for (const selector of ['.query-input-shell label', '#query-rows-body .table-link']) {
        const el = page.locator(selector).first();
        const ratio = await textContrast(el);
        assert.ok(ratio >= 4.5, `${label} ${selector} contrast ${ratio.toFixed(2)}`);
      }
      if (width > 760) {
        const ratio = await textContrast(page.locator('#query-table-head th').first());
        assert.ok(ratio >= 4.5, `${label} table heading contrast ${ratio.toFixed(2)}`);
      }
    }
    await statusFits(page, question, `${label} domestic`, 'success');
    if (width <= 390) {
      await question.fill('Trigger fixture error');
      await page.locator('#query-form button[type="submit"]').click();
      await statusFits(page, question, `${label} domestic`, 'error');
      await question.fill('Who had the most goal assists in 2024?');
      await page.locator('#query-form button[type="submit"]').click();
      await statusFits(page, question, `${label} domestic recovery`, 'success');
    }
    if (!await page.locator('.query-support').evaluate((el) => el.open)) await page.locator('.query-support > summary').click();
    assert.ok(await page.locator('.query-support__body').evaluate((el) => parseFloat(getComputedStyle(el).paddingTop) >= 12), `${label} starters inset`);
    if (theme === 'light') {
      for (const selector of ['.query-support__section-label', '.query-template-button__label']) {
        const ratio = await textContrast(page.locator(selector).first());
        assert.ok(ratio >= 4.5, `${label} ${selector} contrast ${ratio.toFixed(2)}`);
      }
    }
    const trigger = page.getByRole("button", { name: "Open the builder" });
    await trigger.hover();
    assert.ok(await contrast(page, trigger) >= 4.5, `${label} builder hover contrast`);
    await page.keyboard.press('Tab');
    await trigger.focus();
    assert.ok(await trigger.evaluate((el) => getComputedStyle(el).outlineStyle !== "none"), `${label} builder focus`);
    await page.keyboard.press("Enter");
    assert.ok(await page.locator("#query-builder-modal").isVisible(), `${label} keyboard builder`);
    assert.ok(await page.locator('#builder-step-shape .builder-step__content').evaluate((el) => parseFloat(getComputedStyle(el).paddingLeft) >= 7), `${label} builder inset`);
    await page.keyboard.press("Escape");

    await page.goto(`${origin}/international/player/?player_id=1`);
    await page.getByRole("heading", { name: "Test Shooter" }).waitFor();
    const citation = page.locator("#player-citation-text");
    await citation.evaluate((el) => { el.parentElement.hidden = false; el.textContent = `Citation https://statsball.net/international/player/?filters=${"unbrokenlongidentifier".repeat(10)}`; });
    await noOverflow(page, `${label} long citation`);
    const citationFit = await citation.evaluate((el) => el.scrollWidth <= el.clientWidth + 1);
    assert.ok(citationFit, `${label} citation wraps`);
    await seasonNames(page, `${label} international`, 'Goals');
    if (width <= 760) {
      const career = page.locator("#career-stats-body tr").first();
      assert.equal(await page.locator("#career-stats-body").locator("xpath=../thead").evaluate((el) => getComputedStyle(el).display), "table-header-group", `${label} career headings visible`);
      assert.ok((await career.boundingBox()).height < 100, `${label} career row compact`);
      await careerHeadings(page, `${label} international`);
      const season = page.locator("#season-stats-body tr").first();
      const heads = page.locator("#season-stats-head th");
      assert.equal(await heads.nth(2).evaluate((el) => getComputedStyle(el, "::after").content), '" Games"', `${label} full season heading`);
      assert.equal(await heads.nth(3).evaluate((el) => getComputedStyle(el, "::after").content), '" Goals"', `${label} stat heading`);
      assert.ok((await season.boundingBox()).height < 60, `${label} season row compact`);
      await keyboardSeasonTable(page, `${label} international`);
    }
    await noOverflow(page, `${label} profile`);
    await page.goto(`${origin}/player/?player_id=1`);
    await page.getByRole("heading", { name: "Test Wing Attack" }).waitFor();
    assert.ok(await page.locator("#career-stats-body tr").count() >= 3, `${label} domestic career data`);
    await seasonNames(page, `${label} domestic`, 'Goal Assists');
    if (theme === 'light') {
      const value = page.locator('.player-dossier__summary .summary-card--accent .summary-card__value').first();
      const ratio = await textContrast(value);
      assert.ok(ratio >= 4.5, `${label} profile accent contrast ${ratio.toFixed(2)}`);
    }
    if (width <= 760) {
      assert.ok((await page.locator("#career-stats-body tr").first().boundingBox()).height < 100, `${label} domestic career row compact`);
      await careerHeadings(page, `${label} domestic`);
      await keyboardSeasonTable(page, `${label} domestic`);
    }
    await noOverflow(page, `${label} domestic profile`);
    await page.goto(`${origin}/compare/`);
    if (theme === 'light') {
      const aside = page.locator('.hero-aside__label').first();
      if (await aside.isVisible()) assert.ok(await textContrast(aside) >= 4.5, `${label} compare aside label contrast`);
    }
    for (const mode of ['players', 'teams', 'players']) {
      await page.locator(`[data-compare-mode="${mode}"]`).click();
      for (const [field, expected] of [['#player-picker-field', mode === 'players'], ['#team-picker-field', mode === 'teams']]) {
        assert.equal(await page.locator(field).isVisible(), expected, `${label} ${field} visible in ${mode}`);
        assert.equal(await page.locator(field).evaluate((el) => el.hidden), !expected, `${label} ${field} hidden in ${mode}`);
      }
    }
    const season = page.locator('#compare-season-choices label').first();
    await season.waitFor();
    await page.keyboard.press('Tab');
    await season.focus();
    assert.notEqual(await season.locator(':scope > span').evaluate((el) => getComputedStyle(el).outlineStyle), 'none', `${label} season focus`);
    const checkedBefore = await season.locator('input').isChecked();
    await page.keyboard.press('Space');
    assert.notEqual(await season.locator('input').isChecked(), checkedBefore, `${label} season keyboard selection`);
    await page.keyboard.press('ArrowRight');
    assert.ok(await page.locator('#compare-season-choices label').nth(1).evaluate((el) => document.activeElement === el), `${label} season arrow navigation`);
    await page.locator('[data-compare-mode="teams"]').click();
    const team = page.locator('#team-choices label').first();
    await team.waitFor();
    const teamInput = team.locator('input');
    await page.keyboard.press('Tab');
    await teamInput.focus();
    assert.notEqual(await team.locator(':scope > span').evaluate((el) => getComputedStyle(el).outlineStyle), 'none', `${label} team focus`);
    await page.keyboard.press('Space');
    assert.ok(await teamInput.isChecked(), `${label} team selected by keyboard`);
    assert.ok(await team.locator('.team-swatch').evaluate((el) => el.getBoundingClientRect().width <= 16 && el.getBoundingClientRect().height <= 16), `${label} compact team swatch`);
    assert.equal(await team.locator('.compare-team-choice__text').evaluate((el) => getComputedStyle(el).borderTopWidth), '0px', `${label} no nested pill`);
    await page.locator('[data-compare-mode="players"]').click();
    await page.locator('#player-picker-field').evaluate((el) => { el.style.display = 'none'; });
    assert.equal(await page.locator('#player-picker-field').isVisible(), false, `${label} other display conditions remain effective`);
    await page.goto(`${origin}/scoreflow/`);
    await page.waitForFunction(() => document.getElementById("scoreflow-hero-label")?.textContent !== "Loading…");
    assert.notEqual(await page.locator("#scoreflow-hero-label").innerText(), "Loading…", `${label} scoreflow hero resolves`);
    if (theme === 'light') {
      for (const [selector, minimum] of [['.scoreflow-hero h1', 3], ['.scoreflow-hero .intro-copy', 4.5], ['.scoreflow-hero .hero-aside strong', 4.5], ['.scoreflow-hero .hero-aside__label', 4.5]]) {
        const ratio = await textContrast(page.locator(selector));
        assert.ok(ratio >= minimum, `${label} ${selector} contrast ${ratio.toFixed(2)}`);
      }
      await page.goto(`${origin}/changelog/`);
      const link = page.locator('.changelog-link').first();
      const ratio = await textContrast(link);
      assert.ok(ratio >= 4.5, `${label} changelog contrast ${ratio.toFixed(2)}`);
      const footer = page.locator('.site-footer__links a').first();
      await footer.hover();
      assert.ok(await textContrast(footer) >= 4.5, `${label} footer hover contrast`);
      await footer.focus();
      assert.ok(await textContrast(footer) >= 4.5, `${label} footer focus contrast`);
    }
    await page.goto(`${origin}/`, { waitUntil: "networkidle" });
    const seasonLabel = page.locator('label.season-choice').first();
    await seasonLabel.waitFor();
    await seasonLabel.focus();
    await page.keyboard.press('Tab');
    assert.notEqual(
      await page.evaluate(() => document.activeElement?.type || ''),
      'checkbox',
      `${label} hidden season checkboxes stay out of Tab order`
    );
    if (width <= 900) {
      await page.evaluate(() => {
        document.querySelector('#competition-season-panel').open = true;
        document.querySelector('#competition-season-table tbody').innerHTML = '<tr><td>2025</td><td>Points</td><td>103</td><td>2</td></tr>';
        NetballStatsUI.syncResponsiveTable(document.querySelector('#competition-season-table'));
      });
      const seasonView = page.locator('[data-panel-view="competition-season"][data-panel-mode="table"]');
      const sizes = await seasonView.evaluate((el) => ({ view: el.getBoundingClientRect().width, rail: el.parentElement.clientWidth }));
      assert.ok(sizes.view >= sizes.rail - 2, `${label} season table fills its rail: ${JSON.stringify(sizes)}`);
    }
    await page.evaluate(async () => {
      const charts = await NetballStatsUI.ensureChartsModule();
      const shell = document.querySelector('#player-leaders-chart');
      const view = shell.closest('[data-panel-view]'); view.hidden = false;
      shell.closest('.chart-card').style.width = 'min(100%, 420px)';
      charts.renderHorizontalBarChart(shell, [{ name: 'Liz Watson', value: 27 }], {
        ariaLabel: 'Player results', labelAccessor: (row) => row.name,
        valueAccessor: (row) => row.value, colourAccessor: () => 'var(--chart-palette-1)'
      });
    });
    const chart = page.locator('#player-leaders-chart');
    await page.waitForFunction(() => document.querySelector('#player-leaders-chart').getAttribute('tabindex') === '0');
    assert.ok(await chart.evaluate((el) => el.scrollWidth > el.clientWidth && getComputedStyle(el).overflowX === 'auto'), `${label} narrow container chart scrolls`);
    assert.equal(await chart.evaluate((el) => getComputedStyle(el, '::before').content), '"Scroll horizontally"', `${label} visible scroll cue`);
    await page.keyboard.press('Tab');
    await chart.focus();
    assert.notEqual(await chart.evaluate((el) => getComputedStyle(el).outlineStyle), 'none', `${label} chart keyboard focus`);
    for (let i = 0; i < 8; i++) await page.keyboard.press('ArrowRight');
    await page.waitForTimeout(100);
    assert.ok(await chart.evaluate((el) => el.scrollLeft > 0), `${label} chart keyboard scroll`);
    await noOverflow(page, `${label} chart`);
    if (width === 1440) {
      await chart.locator('xpath=..').evaluate((el) => { el.style.width = '900px'; });
      await page.waitForFunction(() => !document.querySelector('#player-leaders-chart').hasAttribute('tabindex'));
      assert.equal(await chart.evaluate((el) => getComputedStyle(el, '::before').content), 'none', `${label} no scroll cue when chart fits`);
      await chart.locator('xpath=..').evaluate((el) => { el.style.width = 'min(100%, 420px)'; });
    }
    await page.locator('[data-panel-view="player-leaders"][data-panel-mode="chart"]').evaluate((el) => { el.hidden = true; });
    if (theme === 'light') {
      await page.locator('#archive-advanced > summary').click();
      for (const [route, selectors] of [
        [null, ['#player-search', '#round']],
        ['/players/', ['#directory-search-input']],
        ['/compare/', ['#compare-player-search']],
        ['/international/players/', ['#players-search']],
        ['/international/compare/', ['#player-a-search', '#player-b-search']],
        ['/ideas/', ['#ideas-message']]
      ]) {
        if (route) await page.goto(`${origin}${route}`);
        for (const selector of selectors) {
          const ratio = await placeholderContrast(page, page.locator(selector));
          assert.ok(ratio >= 4.5, `${label} ${selector} placeholder contrast ${ratio.toFixed(2)}`);
          if (ratio < lowestPlaceholder.ratio) lowestPlaceholder = { ratio, label: `${label} ${selector}` };
        }
      }
      await page.goto(`${origin}/`, { waitUntil: 'networkidle' });
    }
    const mobilePages = page.locator(".page-nav__pages > summary");
    if (await mobilePages.isVisible()) await mobilePages.click();
    const more = page.locator(".page-nav__more > summary");
    await more.focus();
    await page.keyboard.press("Enter");
    assert.ok(await page.getByRole("link", { name: /Scoreflow/ }).isVisible(), `${label} specialist links remain reachable`);
    await page.keyboard.press("Enter");
    const primary = page.getByRole("link", { name: "Find a player" });
    for (const state of ["default", "hover"]) {
      if (state === "hover") await primary.hover();
      assert.ok(await contrast(page, primary) >= 4.5, `${label} primary ${state} contrast`);
    }
    const splitWords = await page.locator(".hero-copy--home h1").evaluate((heading) => {
      const text = heading.firstChild, matches = [...text.textContent.matchAll(/\S+/g)];
      return matches.filter((match) => {
        const range = document.createRange(); range.setStart(text, match.index); range.setEnd(text, match.index + match[0].length);
        return range.getClientRects().length > 1;
      }).map((match) => match[0]);
    });
    assert.deepEqual(splitWords, [], `${label} heading must not split words`);
    await page.evaluate(() => {
      const rail = document.querySelector("#archive-filter-rail"); rail.hidden = false; rail.classList.add("is-visible");
      document.querySelector("#archive-filter-rail-summary").textContent = "2022, 2023, 2024, 2025 · Player: Goal Assists · Team: General Play Turnovers · Average per game";
      const p = document.querySelector("#archive-citation-text"); p.parentElement.hidden = false;
      p.textContent = `Citation https://statsball.net/?q=${"averylongparameter".repeat(15)}`;
      const grid = document.createElement("div"); grid.className = "chart-stack";
      grid.innerHTML = '<div class="chart-card">Chart</div>'; p.parentElement.append(grid);
    });
    await noOverflow(page, `${label} archive citation`);
    assert.ok(await page.locator("#archive-citation-text").evaluate((el) => el.scrollWidth <= el.clientWidth + 1), `${label} archive citation wraps`);
    const rail = page.locator("#archive-filter-rail");
    assert.ok((await rail.innerText()).includes("General Play Turnovers"), `${label} scope visible`);
    if (width <= 390) assert.ok((await rail.boundingBox()).height < 180, `${label} compact rail`);
    await page.locator("body").click({ position: { x: 1, y: 1 } });
    assert.equal(await rail.evaluate((el) => getComputedStyle(el).position), "sticky", `${label} rail sticks during pointer use`);
    await rail.scrollIntoViewIfNeeded();
    await rail.evaluate((el) => window.scrollTo(0, el.getBoundingClientRect().top + window.scrollY + 150));
    assert.ok(await rail.evaluate((el) => Math.abs(el.getBoundingClientRect().top - parseFloat(getComputedStyle(el).top)) < 2), `${label} rail remains at the viewport edge`);
    await page.locator("#archive-filter-rail-open").focus();
    await page.keyboard.press("Enter");
    assert.equal(await page.evaluate(() => document.activeElement === document.querySelector("#archive-filter-desk > summary")), true, `${label} filters focus`);
    await page.waitForTimeout(100);
    const focus = await page.locator("#archive-filter-desk > summary").boundingBox();
    assert.ok(focus.y >= 0 && focus.y + focus.height <= 800, `${label} focused filters in viewport`);
    assert.equal(await rail.evaluate((el) => getComputedStyle(el).position), "relative", `${label} rail does not cover keyboard focus`);
    if (width <= 390) {
      await page.setViewportSize({ width, height: 500 });
      await page.locator("body").click({ position: { x: 1, y: 1 } });
      assert.equal(await rail.evaluate((el) => getComputedStyle(el).position), "relative", `${label} rail yields on short screens`);
    }
    if (width >= 681) assert.equal(await page.locator("#player-leaders-table").evaluate((el) => getComputedStyle(el.querySelector("th")).whiteSpace), "nowrap", `${label} leader nowrap`);
    if (width === 1440) {
      // 1440 physical pixels at 200% leave a 720 CSS-pixel layout viewport.
      await page.setViewportSize({ width: 720, height: 450 });
      await page.goto(`${origin}/query/`);
      await page.locator('#question-input').fill('Who had the most goal assists in 2023?');
      await page.locator('#query-form button[type="submit"]').click();
      await page.getByText('Answer ready', { exact: true }).first().waitFor();
      await page.locator('#query-interpretation > summary').click();
      await noOverflow(page, `${label} 200% reflow`);
      assert.equal(await page.locator('.query-pulse').evaluate((el) => getComputedStyle(el).gridTemplateColumns.split(' ').length), 2, `${label} 200% pulse columns`);
    }
    await page.close();
    console.log(`ok ${label}`);
  }
  console.log(`ok lowest light non-Ask placeholder contrast ${lowestPlaceholder.ratio.toFixed(2)}:1 (${lowestPlaceholder.label})`);
} finally {
  await browser.close();
  await Promise.all(servers.map((server) => new Promise((resolve) => server.close(resolve))));
}
