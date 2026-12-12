import assert from "node:assert/strict";
import { chromium } from "playwright";
import path from "node:path";

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ reducedMotion: "reduce" });
  await page.setContent(`<button id="open">Open filters</button><details id="desk"><summary>Filters</summary></details>
    <input id="search" type="search"><select id="stat"></select><small id="note" role="status"></small><div id="chips"></div>`);
  await page.addScriptTag({ path: path.resolve("assets/config.js") });
  await page.evaluate(() => {
    const ui = window.NetballStatsUI;
    window.picker = ui.createStatPicker({ select: document.querySelector('#stat'), search: document.querySelector('#search'), note: document.querySelector('#note'), scope: 'domestic', entity: 'player' });
    picker.setStats(['points', 'goals', 'netPoints', 'feeds', 'goalAssists', 'intercepts']);
    document.querySelector('#stat').value = 'points';
    picker.refresh();
    document.querySelector('#desk').scrollIntoView = (options) => { window.scrollOptions = options; };
    ui.bindArchiveFilterRailOpen(document.querySelector('#open'), document.querySelector('#desk'));
    ui.renderArchiveFilterChips(document.querySelector('#chips'), ['All seasons · full archive', 'Player Points', 'Total']);
  });
  assert.equal(await page.locator('#stat optgroup').count(), 4);
  assert.match(await page.locator('#note').textContent(), /1.point.*super shot/i);
  await page.locator('#stat').focus();
  await page.keyboard.press('ArrowDown');
  await page.keyboard.press('End');
  await page.keyboard.press('Enter');
  assert.equal(await page.locator('#stat').evaluate((el) => el === document.activeElement), true, 'Native select must retain keyboard focus');
  await page.locator('#stat').selectOption('points');
  await page.locator('#search').fill('assist');
  assert.deepEqual(await page.locator('#stat option').evaluateAll((options) => options.map((o) => o.value)), ['points', 'goalAssists']);
  assert.equal(await page.locator('#stat').inputValue(), 'points');
  await page.locator('#stat').selectOption('goalAssists');
  await page.evaluate(() => picker.refresh());
  assert.match(await page.locator('#note').textContent(), /directly.*goal/i);
  await page.locator('#search').fill('no such stat');
  assert.equal(await page.locator('#stat').inputValue(), 'goalAssists');
  assert.match(await page.locator('#note').textContent(), /no matching stats/i);
  await page.evaluate(() => picker.setResult({ empty: true, filtered: true }));
  assert.match(await page.locator('#note').textContent(), /no results for current filters/i);
  await page.evaluate(() => picker.setResult({ empty: true, filtered: false }));
  assert.match(await page.locator('#note').textContent(), /no recorded results/i);
  await page.evaluate(() => picker.setResult(null));
  assert.doesNotMatch(await page.locator('#note').textContent(), /no recorded results/i);
  await page.evaluate(() => {
    const note = document.createElement('small');
    const select = document.createElement('select');
    document.body.append(select, note);
    const international = NetballStatsUI.createStatPicker({ select, note, scope: 'international', entity: 'team' });
    international.setStats(['points']);
    international.setResult({ empty: true, filtered: false });
    window.internationalNote = note.textContent;
  });
  assert.match(await page.evaluate(() => window.internationalNote), /final scores.*no verified results/i);
  assert.equal(await page.evaluate(() => NetballStatsUI.formatStatAbbrev('goals')), 'Goals');
  assert.equal(await page.locator('#chips span').count(), 3);
  await page.locator('#open').click();
  assert.equal(await page.locator('#desk').evaluate((el) => el.open), true);
  assert.equal(await page.locator('#desk > summary').evaluate((el) => el === document.activeElement), true);
  assert.equal(await page.evaluate(() => window.scrollOptions.behavior), 'instant');
  console.log('Stat discovery helper checks passed.');
} finally {
  await browser.close();
}
