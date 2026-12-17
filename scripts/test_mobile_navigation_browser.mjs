#!/usr/bin/env node
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { chromium } from "playwright";
import sharp from "sharp";

// Run npm run build first to exercise both source and split production CSS.
const roots = [process.cwd(), path.resolve("dist")];
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".woff2": "font/woff2" };
const servers = await Promise.all(roots.map(async (root) => {
  const server = http.createServer(async (req, res) => {
    try {
      let name = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
      if (name.startsWith("/api/")) return res.writeHead(200, { "Content-Type": "application/json" }).end('{}');
      if (name.endsWith("/")) name += "index.html";
      const file = path.resolve(root, `.${name}`);
      if (!file.startsWith(`${root}${path.sep}`)) throw new Error("invalid path");
      res.writeHead(200, { "Content-Type": types[path.extname(file)] || "application/octet-stream" }).end(await readFile(file));
    } catch { res.writeHead(404).end(); }
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  return server;
}));
const browser = await chromium.launch({ headless: true });
const luminance = (rgb) => rgb.map((v) => v / 255).map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
async function textContrast(locator) {
  const { color, rects } = await locator.evaluate((el) => {
    const color = getComputedStyle(el).color.match(/[\d.]+/g).slice(0, 3).map(Number);
    const range = document.createRange();
    range.selectNodeContents(el.firstChild);
    const box = el.getBoundingClientRect();
    const rects = [...range.getClientRects()].map((rect) => ({ x: rect.x - box.x, y: rect.y - box.y, width: rect.width, height: rect.height }));
    return { color, rects };
  });
  // Render the actual layered background with only the text made transparent.
  await locator.evaluate((el) => { el.style.color = "transparent"; });
  const image = await locator.screenshot({ animations: "disabled" });
  await locator.evaluate((el) => { el.style.removeProperty("color"); });
  const { data, info } = await sharp(image).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const fg = luminance(color);
  let min = Infinity;
  for (const rect of rects) for (let y = Math.max(0, Math.ceil(rect.y)); y < Math.min(info.height, rect.y + rect.height); y++) {
    for (let x = Math.max(0, Math.ceil(rect.x)); x < Math.min(info.width, rect.x + rect.width); x++) {
      const i = (y * info.width + x) * info.channels;
      const bg = luminance([...data.slice(i, i + 3)]);
      min = Math.min(min, (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05));
    }
  }
  return min;
}
async function originalLinks(page) {
  return page.locator(".page-nav .page-nav__link").evaluateAll((links) => links.map((a) => new URL(a.href).pathname).sort());
}
async function focusRing(locator) {
  await locator.focus();
  assert.ok(await locator.evaluate((el) => document.activeElement === el && getComputedStyle(el).outlineStyle !== "none"), "keyboard focus and visible outline");
}
async function reachableInViewport(locator, label) {
  const result = await locator.evaluate((el) => {
    const r = el.getBoundingClientRect();
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
    const nav = el.closest('.page-nav');
    const n = nav.getBoundingClientRect(), style = getComputedStyle(nav);
    const clipped = (style.overflowX !== 'visible' || style.overflowY !== 'visible') && (r.left < n.left || r.right > n.right || r.top < n.top || r.bottom > n.bottom);
    return { left: r.left, right: r.right, top: r.top, bottom: r.bottom, width: innerWidth, height: innerHeight, hit: el.contains(hit), clipped };
  });
  assert.ok(result.left >= 0 && result.right <= result.width && result.top >= 0 && result.bottom <= result.height && result.hit && !result.clipped, `${label}: clipped or obscured ${JSON.stringify(result)}`);
}
async function tabTo(page, locator, label) {
  for (let i = 0; i < 50; i++) {
    await page.keyboard.press("Tab");
    if (await locator.evaluate((el) => document.activeElement === el)) return;
  }
  assert.fail(`${label}: not reachable by Tab`);
}
try {
  for (const [source, server] of servers.entries()) {
    const origin = `http://127.0.0.1:${server.address().port}`;
    let lowestFooter = { ratio: Infinity, route: "" };
    for (const width of [320, 390, 641, 900, 1240, 1440]) {
      const label = `${source ? "build" : "source"}/${width}`;
      const nojs = await browser.newPage({ viewport: { width, height: 900 }, javaScriptEnabled: false });
      await nojs.goto(`${origin}/query/`);
      const baselineLinks = await originalLinks(nojs);
      const baselineHeight = (await nojs.locator(".page-nav").boundingBox()).height;
      const baselineInputY = await nojs.locator("#query-form textarea").evaluate((el) => el.getBoundingClientRect().top + scrollY);
      await nojs.locator(".page-nav__more > summary").click();
      assert.ok(await nojs.locator('.page-nav__link[href="/scoreflow/"]').isVisible(), `${label} no-JS tools`);
      if (width >= 641 && width <= 1240) {
        for (const link of await nojs.locator('.page-nav__more-menu a').all()) await reachableInViewport(link, `${label} no-JS ${await link.innerText()}`);
        await nojs.reload();
        await tabTo(nojs, nojs.locator('.page-nav__more > summary'), `${label} no-JS tools`);
        await nojs.keyboard.press('Enter');
        for (const link of await nojs.locator('.page-nav__more-menu a').all()) {
          await nojs.keyboard.press('Tab');
          assert.ok(await link.evaluate((el) => document.activeElement === el), `${label} no-JS tool Tab order`);
          await reachableInViewport(link, `${label} no-JS keyboard ${await link.innerText()}`);
        }
        await nojs.keyboard.press('Tab');
        const nojsChangelog = nojs.locator('.page-nav__link[href="/changelog/"]');
        assert.ok(await nojsChangelog.evaluate((el) => document.activeElement === el), `${label} no-JS changelog Tab order`);
        await reachableInViewport(nojsChangelog, `${label} no-JS changelog`);
        await nojs.keyboard.press('Tab');
        const nojsIdeas = nojs.locator('.page-nav__link[href="/ideas/"]');
        assert.ok(await nojsIdeas.evaluate((el) => document.activeElement === el), `${label} no-JS ideas Tab order`);
        await reachableInViewport(nojsIdeas, `${label} no-JS ideas`);
        await nojs.keyboard.press('Tab');
        assert.ok(await nojs.locator('#theme-toggle').evaluate((el) => document.activeElement === el), `${label} no-JS theme Tab order`);
      }
      await nojs.close();
      const page = await browser.newPage({ viewport: { width, height: 900 }, reducedMotion: "reduce" });
      await page.addInitScript(() => { if (!localStorage.getItem("ns-theme")) localStorage.setItem("ns-theme", "light"); window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" }; });
      await page.goto(`${origin}/query/`);
      if (width >= 641 && width <= 1240) {
        for (const theme of ["light", "dark"]) {
          if (theme === "dark") {
            await page.locator("#theme-toggle").click();
            await page.reload();
          }
          assert.equal(await page.locator('html').getAttribute('data-theme') === 'light' ? 'light' : 'dark', theme);
          const tools = page.locator('.page-nav__more > summary');
          await tabTo(page, tools, `${label} ${theme} tools`);
          await page.keyboard.press('Enter');
          for (const link of await page.locator('.page-nav__more-menu a').all()) {
            await page.keyboard.press('Tab');
            assert.ok(await link.evaluate((el) => document.activeElement === el), `${label} ${theme} tool Tab order`);
            await reachableInViewport(link, `${label} ${theme} ${await link.innerText()}`);
          }
          await page.keyboard.press('Tab');
          const changelog = page.locator('.page-nav__link[href="/changelog/"]');
          assert.ok(await changelog.evaluate((el) => document.activeElement === el), `${label} ${theme} changelog Tab order`);
          await reachableInViewport(changelog, `${label} ${theme} changelog`);
          await page.keyboard.press('Tab');
          const ideas = page.locator('.page-nav__link[href="/ideas/"]');
          assert.ok(await ideas.evaluate((el) => document.activeElement === el), `${label} ${theme} ideas Tab order`);
          await reachableInViewport(ideas, `${label} ${theme} ideas`);
          await page.keyboard.press('Tab');
          assert.ok(await page.locator('#theme-toggle').evaluate((el) => document.activeElement === el), `${label} ${theme} theme Tab order`);
          await page.keyboard.press('Shift+Tab');
          await page.keyboard.press('Shift+Tab');
          await page.keyboard.press('Shift+Tab');
          await page.keyboard.press('Escape');
          assert.ok(await tools.evaluate((el) => document.activeElement === el), `${label} ${theme} Escape returns focus`);
        }
        await page.locator('#theme-toggle').click();
        await page.keyboard.press('Tab');
      }
      assert.deepEqual(await originalLinks(page), baselineLinks, `${label} preserves original links without clones`);
      for (const href of ["/", "/players/", "/query/", "/compare/"]) assert.ok(await page.locator(`.page-nav__link[href="${href}"]`).isVisible(), `${label} ${href} visible`);
      assert.equal(await page.locator('.page-nav__link[href="/query/"]').getAttribute("aria-current"), "page");
      for (const selector of ['.page-nav__link[href="/query/"]', '.page-nav__mode-link--active']) {
        const contrast = await textContrast(page.locator(selector));
        assert.ok(contrast >= 4.5, `${label} ${selector} contrast ${contrast.toFixed(2)}`);
      }
      const pages = page.locator(".page-nav__pages");
      if (width <= 640) {
        assert.ok(await pages.isVisible(), `${label} More pages shown`);
        assert.ok(baselineHeight - (await page.locator(".page-nav").boundingBox()).height >= 40, `${label} materially shorter navigation`);
        const inputY = await page.locator("#query-form textarea").evaluate((el) => el.getBoundingClientRect().top + scrollY);
        assert.ok(baselineInputY - inputY >= 40, `${label} question input moves higher`);
        assert.equal(await pages.evaluate((el) => el.open), false);
        const summary = pages.locator(":scope > summary");
        await focusRing(summary);
        await page.keyboard.press("Enter");
        assert.ok(await page.locator('.page-nav__link[href="/round/"]').isVisible());
        await page.keyboard.press("Tab");
        assert.equal(await page.locator('.page-nav__link[href="/round/"]').evaluate((el) => document.activeElement === el), true);
        const tools = page.locator(".page-nav__more > summary");
        await focusRing(tools);
        await page.keyboard.press("Enter");
        const scoreflow = page.locator('.page-nav__link[href="/scoreflow/"]');
        await focusRing(scoreflow);
        await page.keyboard.press("Escape");
        assert.equal(await tools.evaluate((el) => document.activeElement === el), true);
        assert.equal(await page.locator(".page-nav__more").evaluate((el) => el.open), false);
        await page.keyboard.press("Escape");
        assert.equal(await summary.evaluate((el) => document.activeElement === el), true);
        assert.equal(await pages.evaluate((el) => el.open), false);
        assert.ok(await summary.evaluate((el) => parseFloat(getComputedStyle(el).transitionDuration) <= 0.01), `${label} reduced motion`);
      } else {
        assert.equal(await pages.count(), 0, `${label} desktop unchanged`);
        assert.ok(await page.locator(".page-nav__more > summary").isVisible());
        const tools = page.locator(".page-nav__more > summary");
        await focusRing(tools);
        await page.keyboard.press("Enter");
        assert.ok(await page.locator('.page-nav__link[href="/round/"]').isVisible());
        await focusRing(page.locator('.page-nav__link[href="/scoreflow/"]'));
        await page.keyboard.press("Escape");
        assert.equal(await tools.evaluate((el) => document.activeElement === el), true);
      }
      assert.ok(await page.locator("#theme-toggle").isVisible());
      if (width > 640) {
        const kicker = page.locator('.theme-toggle__kicker');
        assert.ok(await kicker.evaluate((el) => parseFloat(getComputedStyle(el).fontSize) >= 13), `${label} readable theme kicker`);
        assert.ok(await textContrast(kicker) >= 4.5, `${label} theme kicker contrast`);
      }
      await focusRing(page.locator("#theme-toggle"));
      await page.keyboard.press("Enter");
      assert.notEqual(await page.locator("html").getAttribute("data-theme"), "light");
      assert.ok(await textContrast(page.locator('.page-nav__link[href="/query/"]')) >= 4.5, `${label} dark active nav`);
      assert.ok(await textContrast(page.locator(".hero-copy .eyebrow").first()) >= 4.5, `${label} dark eyebrow`);
      await page.keyboard.press("Enter");
      assert.equal(await page.locator("html").getAttribute("data-theme"), "light");
      assert.ok(await page.evaluate(() => matchMedia('(prefers-reduced-motion: reduce)').matches));
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), `${label} no horizontal overflow`);
      for (const route of ["/", "/query/", "/compare/", "/players/", "/international/", "/scoreflow/"]) {
        await page.goto(`${origin}${route}`);
        const contrast = await textContrast(page.locator(".hero-copy .eyebrow").first());
        assert.ok(contrast >= 4.5, `${label} ${route} eyebrow contrast ${contrast.toFixed(2)}`);
        const footer = await textContrast(page.locator('.site-footer__eyebrow'));
        assert.ok(footer >= 4.5, `${label} ${route} footer contrast ${footer.toFixed(2)}`);
        if (footer < lowestFooter.ratio) lowestFooter = { ratio: footer, route: `${route} ${width}px` };
      }
      await page.goto(`${origin}/round/`);
      if (width <= 640) {
        assert.match(await page.locator(".page-nav__pages > summary").innerText(), /Round recap/);
        assert.equal(await page.locator('.page-nav__link[href="/round/"]').getAttribute("aria-current"), "page");
        const summary = page.locator(".page-nav__pages > summary");
        assert.ok(await textContrast(summary) >= 4.5, `${label} active More pages contrast`);
        assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), `${label} active More pages fits`);
      }
      await page.goto(`${origin}/scoreflow/`);
      assert.equal(await page.locator('.page-nav__mode-link').last().getAttribute("href"), "/international/");
      assert.match(await page.locator('.page-nav__mode-link').last().getAttribute("title"), /no International equivalent/);
      if (width <= 640) {
        assert.match(await page.locator(".page-nav__pages > summary").innerText(), /Scoreflow/);
        assert.equal(await page.locator('.page-nav__link[href="/scoreflow/"]').getAttribute("aria-current"), "page");
        assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), `${label} specialist label fits`);
      }
      await page.goto(`${origin}/international/query/`);
      assert.equal(await page.locator('.page-nav__link[href="/international/query/"]').getAttribute("aria-current"), "page");
      assert.equal(await page.locator('.page-nav__mode-link--active').innerText(), "International");
      assert.equal(await page.locator('.page-nav__mode-link').first().getAttribute("href"), "/query/");
      await page.evaluate(() => localStorage.setItem("ns-site-mode", "international"));
      await page.goto(`${origin}/ideas/`);
      assert.equal(await page.evaluate(() => localStorage.getItem("ns-site-mode")), "international", `${label} ideas preserves stored mode`);
      await page.goto(`${origin}/international/query/`);
      await page.goto(`${origin}/changelog/`);
      for (const [mode, prefix] of [["International", "/international"], ["Super Netball", ""], ["International", "/international"], ["Super Netball", ""]]) {
        await page.locator(".page-nav__mode-link").getByText(mode, { exact: true }).click();
        assert.equal(await page.locator(".page-nav__mode-link--active").innerText(), mode, `${label} changelog active mode`);
        assert.equal(await page.locator(".page-nav__mode-link--active").getAttribute("aria-current"), "true");
        const activePages = page.locator(".page-nav__pages:visible");
        if (await activePages.count() && !await activePages.evaluate((el) => el.open)) {
          await activePages.locator(":scope > summary").click();
        }
        for (const href of [`${prefix}/`, `${prefix}/players/`, `${prefix}/query/`, `${prefix}/compare/`, "/changelog/", "/ideas/"]) {
          assert.ok(await page.locator(`.page-nav__link[href="${href}"]:visible`).count(), `${label} changelog ${mode} ${href}`);
        }
      }
      await page.reload();
      assert.equal(await page.locator(".page-nav__mode-link--active").innerText(), "Super Netball", `${label} stored changelog mode`);
      if (width <= 640) {
        assert.ok(await page.locator(".page-nav__pages").isVisible());
        await page.locator(".page-nav__pages > summary").click();
        assert.ok(await page.locator('.page-nav__link[href="/round/"]').isVisible());
        await page.setViewportSize({ width: 1440, height: 900 });
        await page.waitForFunction(() => !document.querySelector('.page-nav__pages'));
        const desktopTools = page.locator(".page-nav__more");
        if (!await desktopTools.evaluate((el) => el.open)) await desktopTools.locator(":scope > summary").click();
        assert.ok(await page.locator('.page-nav__link[href="/round/"]').isVisible());
        await page.setViewportSize({ width, height: 900 });
        await page.locator(".page-nav__pages").waitFor({ state: "visible" });
      }
      await page.close();
      console.log(`ok ${label}`);
    }

    // Every static navigation keeps its original links, including no-JS disclosure access.
    const nojs = await browser.newPage({ viewport: { width: 320, height: 900 }, javaScriptEnabled: false });
    const page = await browser.newPage({ viewport: { width: 320, height: 900 }, reducedMotion: "reduce" });
    await page.addInitScript(() => { localStorage.setItem("ns-theme", "light"); window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" }; });
    let lowestEyebrow = { ratio: Infinity, route: "" };
    for (const route of ["/", "/players/",  "/player/", "/query/", "/compare/", "/round/", "/round-preview/", "/league-composition/", "/scoreflow/", "/home-court-advantage/", "/nwar/", "/ideas/", "/international/", "/international/players/", "/international/player/", "/international/query/", "/international/compare/"]) {
      await nojs.goto(`${origin}${route}`);
      const links = await originalLinks(nojs);
      const originalTools = nojs.locator(".page-nav__more");
      if (await originalTools.count()) {
        await originalTools.locator(":scope > summary").click();
        for (const link of await originalTools.locator("a").all()) assert.ok(await link.isVisible(), `${route} no-JS tool available`);
      }
      await page.goto(`${origin}${route}`);
      assert.deepEqual(await originalLinks(page), links, `${route} original links retained`);
      const current = ({ "/player/": "/players/", "/international/player/": "/international/players/" })[route] || route;
      if (links.includes(current)) assert.equal(await page.locator(`.page-nav__link[href="${current}"]`).getAttribute("aria-current"), "page", `${route} current location`);
      const crossRoute = ({ "/player/": "/international/players/", "/compare/": "/international/compare/", "/international/player/": "/players/", "/international/compare/": "/compare/" })[route];
      if (crossRoute) assert.equal(await page.locator('.page-nav__mode-link').nth(route.startsWith('/international/') ? 0 : 1).getAttribute('href'), crossRoute, `${route} cross-mode mapping`);
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), `${route} collapsed nav fits`);
      const disclosure = page.locator(".page-nav__pages");
      if (await disclosure.count()) assert.ok(await disclosure.locator('summary').first().evaluate((el) => el.scrollWidth <= el.clientWidth + 1), `${route} summary fits`);
      if (await disclosure.count()) await disclosure.locator(":scope > summary").click();
      const tools = page.locator(".page-nav__more");
      if (await tools.count() && !await tools.evaluate((el) => el.open)) await tools.locator(":scope > summary").click();
      for (const link of await page.locator(".page-nav .page-nav__link").all()) assert.ok(await link.isVisible(), `${route} ${await link.getAttribute('href')} available`);
      for (const control of await page.locator('.page-nav a:visible, .page-nav summary:visible, .page-nav button:visible').all()) {
        const box = await control.boundingBox();
        assert.ok(box.width >= 44 && box.height >= 44, `${route} ${await control.innerText()} target ${box.width}x${box.height}`);
      }
      const contrast = await textContrast(page.locator(".hero-copy .eyebrow").first());
      assert.ok(contrast >= 4.5, `${route} light eyebrow contrast ${contrast.toFixed(2)}`);
      const footer = await textContrast(page.locator('.site-footer__eyebrow'));
      assert.ok(footer >= 4.5, `${route} light footer eyebrow contrast ${footer.toFixed(2)}`);
      if (footer < lowestFooter.ratio) lowestFooter = { ratio: footer, route };
      if (contrast < lowestEyebrow.ratio) lowestEyebrow = { ratio: contrast, route };
    }
    console.log(`ok ${source ? "build" : "source"} lowest light eyebrow contrast ${lowestEyebrow.ratio.toFixed(2)}:1 (${lowestEyebrow.route}), footer ${lowestFooter.ratio.toFixed(2)}:1 (${lowestFooter.route})`);
    await nojs.goto(`${origin}/changelog/`);
    const changelogLinks = await originalLinks(nojs);
    await page.goto(`${origin}/changelog/`);
    const domesticLinks = await page.locator('.page-nav__links--domestic .page-nav__link').evaluateAll((links) => links.map((a) => new URL(a.href).pathname).sort());
    assert.deepEqual(domesticLinks, changelogLinks, "changelog retains its domestic links");
    await page.goto(`${origin}/query/`);
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.waitForFunction(() => !document.querySelector('.page-nav__pages'));
    await page.locator(".page-nav__more > summary").click();
    const focused = page.locator('.page-nav__link[href="/scoreflow/"]');
    await focused.focus();
    await page.setViewportSize({ width: 320, height: 900 });
    await page.waitForFunction(() => document.querySelector('.page-nav__pages')?.open);
    assert.equal(await focused.evaluate((el) => document.activeElement === el), true, "focus survives resizing into disclosure");
    assert.equal(await page.locator('.page-nav__more').evaluate((el) => el.open), true, "open tools survive resizing");
    await page.keyboard.press("Escape");
    assert.equal(await page.locator('.page-nav__more > summary').evaluate((el) => document.activeElement === el), true);
    await nojs.close();
    await page.close();
  }
} finally {
  await browser.close();
  await Promise.all(servers.map((server) => new Promise((resolve) => server.close(resolve))));
}
