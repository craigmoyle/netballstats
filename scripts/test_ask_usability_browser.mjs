#!/usr/bin/env node
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import { chromium } from "playwright";

const root = process.cwd();
const corpus = (await readFile("scripts/fixtures/ask-stats-v1.jsonl", "utf8")).trim().split("\n").map(JSON.parse);
const expected = new Map(corpus.filter((item) => item.expected.action === "answer").map((item) => [item.question, item.domain]));
const server = http.createServer(async (req, res) => {
  try {
    const pathname = new URL(req.url, "http://localhost").pathname;
    const file = path.resolve(root, `.${pathname.endsWith("/") ? `${pathname}index.html` : pathname}`);
    if (!file.startsWith(`${root}${path.sep}`)) throw new Error("invalid path");
    const content = await readFile(file);
    const type = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css" }[path.extname(file)] || "application/octet-stream";
    res.writeHead(200, { "Content-Type": type }).end(content);
  } catch { res.writeHead(404).end(); }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
let browser;
try {
  browser = await chromium.launch({ headless: true });
  const page = await browser.newPage();
  const origin = `http://127.0.0.1:${server.address().port}`;
  const requests = [], events = [], errors = [], urls = [], logs = [];
  page.on("pageerror", () => errors.push("pageerror"));
  page.on("request", (request) => urls.push(request.url()));
  page.on("console", (message) => logs.push(message.text()));
  const nextAsk = () => page.waitForResponse((response) => new URL(response.url()).pathname === "/api/ask");
  await page.addInitScript(() => {
    window.NETBALL_STATS_CONFIG = { apiBaseUrl: "/api" };
    window.__events = [];
    window.__copied = "";
    Object.defineProperty(navigator, "clipboard", { configurable: true, value: { writeText: async (text) => { window.__copied = text; } } });
    let telemetry;
    Object.defineProperty(window, "NetballStatsTelemetry", { configurable: true, get: () => telemetry, set: (value) => {
      telemetry = value;
      if (value?.trackEvent) {
        const track = value.trackEvent;
        value.trackEvent = (name, data) => { window.__events.push({ name, data }); track(name, data); };
      }
    } });
  });
  let response = { action: "answer", status: "supported", answer: "Answer ready", parsed: { intent_type: "highest", subject_type: "player", player_name: "Test Player", stat: "gain", season: 2025 }, summary: { match_count: 1 }, rows: [{ match_id: 1, total_value: 1 }] };
  await page.route("**/api/**", async (route) => {
    const url = new URL(route.request().url());
    if (url.pathname === "/api/ask") {
      requests.push(route.request().postDataJSON());
      const reply = await response;
      if (reply === "error") return route.fulfill({ status: 503, contentType: "application/json", body: JSON.stringify({ error: "private error" }) });
      return route.fulfill({ json: reply });
    }
    return route.fulfill({ json: url.pathname.endsWith("/meta") ? { seasons: [], teams: [], player_stats: [], team_stats: [] } : { data: [] } });
  });
  for (const domain of ["domestic", "international"]) {
    await page.goto(`${origin}/${domain === "domestic" ? "query" : "international/query"}/`);
    if (domain === "international") {
      assert.notEqual(await page.evaluate(() => document.activeElement?.id), "question-input", "Loading the page must not skip the navigation for keyboard users");
      await page.keyboard.press("Tab");
      assert.equal(await page.evaluate(() => document.activeElement?.getAttribute("href")), "#main-content", "The skip link must be first in keyboard order");
    }
    if (domain === "domestic") await page.locator("#query-support summary").click();
    const buttons = page.locator(domain === "domestic" ? "#example-strip button[data-example]" : "#query-help button[data-example]");
    assert.ok(await buttons.count() >= 2);
    for (let i = 0; i < await buttons.count(); i++) {
      const button = buttons.nth(i), question = await button.getAttribute("data-example");
      assert.equal(expected.get(question), domain, "Starter must be a corpus direct-answer question");
      await button.focus();
      const before = requests.length, pending = nextAsk();
      await page.keyboard.press(i % 2 ? "Space" : "Enter");
      await pending;
      assert.equal(requests.length, before + 1, "Keyboard activation runs exactly once");
      assert.deepEqual(requests.at(-1), { domain, question, clarification_used: false });
      assert.match(await page.locator(domain === "domestic" ? "#answer-headline" : "#results-content .query-answer").innerText(), /Answer ready/);
      if (domain === "international") {
        assert.equal(await page.locator("#results-content .query-answer").evaluate((el) => el.tagName), "H2", "The answer leads the results hierarchy");
        assert.equal(await page.locator("#results-question").evaluate((el) => el.tagName), "P", "The question is supporting context");
      }
      assert.ok(await page.locator(domain === "domestic" ? "#query-rows-body td" : "#results-content tbody td").count(), "Evidence remains visible");
      assert.equal(await button.isVisible(), true, "Examples stay available after results");
      assert.equal(new URL(page.url()).searchParams.has("q"), false);
    }
    if (domain === "domestic") {
      const order = await page.evaluate(() => {
        const ids = ["answer-headline", "query-table", "query-interpretation", "query-citation"];
        return ids.every((id, i) => !i || Boolean(document.getElementById(ids[i - 1]).compareDocumentPosition(document.getElementById(id)) & Node.DOCUMENT_POSITION_FOLLOWING));
      });
      assert.equal(order, true, "Answer and evidence precede secondary details");
      const interpretation = page.locator("#query-interpretation");
      const citation = page.locator("#query-citation details");
      assert.equal(await interpretation.evaluate((el) => el.open), false);
      assert.equal(await citation.evaluate((el) => el.open), false);
      await interpretation.locator("summary").focus();
      await page.keyboard.press("Enter");
      assert.equal(await page.locator("#interpretation-grid").isVisible(), true);
      assert.match(await page.locator("#interpretation-grid").innerText(), /Test Player/);
      await citation.locator("summary").focus();
      await page.keyboard.press("Space");
      assert.equal(await page.locator("#query-citation-text").isVisible(), true);
      await page.getByRole("button", { name: "Copy citation" }).click();
      assert.match(await page.evaluate(() => window.__copied), /Question:/);
      const headline = await page.locator("#answer-headline").textContent();
      const evidence = await page.locator("#query-rows-body").textContent();
      await page.getByRole("button", { name: "Open the builder" }).click();
      assert.equal(await page.locator("#answer-headline").textContent(), headline, "Opening the builder must preserve the previous answer");
      assert.equal(await page.locator("#query-rows-body").textContent(), evidence, "Opening the builder must preserve the evidence");
      await page.locator("#query-builder-modal .builder-modal__close").click();

      let releaseInterrupted;
      response = new Promise((resolve) => { releaseInterrupted = resolve; });
      const started = page.waitForRequest((request) => new URL(request.url()).pathname === "/api/ask");
      const interrupted = nextAsk();
      await buttons.first().click();
      await started;
      await page.getByRole("button", { name: "Open the builder" }).click();
      releaseInterrupted({ action: "answer", status: "supported", answer: "Stale answer", summary: {}, rows: [] });
      await interrupted;
      await page.locator("#query-builder-modal .builder-modal__close").click();
      await page.waitForFunction(() => !document.querySelector("#example-strip button")?.disabled);
      assert.notEqual(await page.locator("#answer-headline").textContent(), "Stale answer", "Interrupted results must not overwrite the builder");

      response = { action: "clarify", clarification: "Which player?", missing: ["entity"], continuation: "abandoned-builder-token" };
      const clarification = nextAsk();
      await buttons.first().click();
      await clarification;
      await page.getByLabel("Your answer to the follow-up").waitFor();
      await page.getByRole("button", { name: "Open the builder" }).click();
      await page.locator("#query-builder-modal .builder-modal__close").click();
      assert.equal(await page.getByLabel("Your answer to the follow-up").count(), 0, "Starting a builder abandons the old clarification");
      response = { action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [] };
      const fresh = nextAsk();
      await buttons.first().click();
      await fresh;
      assert.equal(requests.at(-1).clarification_used, false);
      assert.equal(requests.at(-1).continuation, undefined, "An abandoned continuation must not be reused");
      await page.waitForFunction(() => !document.querySelector("#example-strip button")?.disabled);
    }
    let release;
    response = new Promise((resolve) => { release = resolve; });
    const requestStarted = page.waitForRequest((request) => new URL(request.url()).pathname === "/api/ask");
    const delayedAnswer = nextAsk();
    await buttons.first().click();
    await requestStarted;
    assert.equal(await buttons.last().isDisabled(), true, "Starters cannot overwrite an in-flight question");
    release({ action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [] });
    await delayedAnswer;
    await buttons.first().waitFor({ state: "visible" });
    await page.waitForFunction((selector) => !document.querySelector(selector)?.disabled, domain === "domestic" ? "#example-strip button" : "#query-help button");
    response = { action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [] };
    if (domain === "international") {
      response = new Promise((resolve) => { release = resolve; });
      const started = page.waitForRequest((request) => new URL(request.url()).pathname === "/api/ask");
      const stale = nextAsk();
      await buttons.first().click();
      await started;
      await page.locator("#comparison-start").click();
      assert.equal(await buttons.first().isEnabled(), true, "Starting a comparison unlocks examples");
      release({ action: "answer", status: "supported", answer: "Stale answer", summary: {}, rows: [] });
      await stale;
      assert.equal(await page.locator("#query-results").isVisible(), false, "An interrupted answer stays hidden");
      response = { action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [] };
    }
    const input = page.locator("#question-input");
    if (domain === "domestic") {
      assert.equal(await page.locator('[data-template*="quarter"]').count(), 0);
      const templates = page.locator("[data-template]");
      assert.equal(await templates.count(), 2);
      for (let i = 0; i < await templates.count(); i++) {
        const before = requests.length;
        await templates.nth(i).click();
        const template = await input.inputValue();
        assert.match(template, /\[/);
        assert.equal(await page.locator('#query-form button[type="submit"]').isDisabled(), true);
        assert.match(await page.locator("#query-hint").innerText(), /replace.*bracket/i);
        assert.equal(requests.length, before, "Templates fill the form without running");
        const filled = template.replace("[team]", "the Vixens").replace("[opponent]", "the Swifts").replace("[threshold]", "8").replace("[season]", "2024");
        assert.equal(expected.get(filled), domain, "Filled template corresponds to a corpus answer");
        await input.fill(filled);
        assert.equal(await page.locator('#query-form button[type="submit"]').isEnabled(), true);
      }
    }
    const formSubmit = page.locator('#query-form button[type="submit"]');
    async function ask(question) {
      await input.fill(question);
      const before = requests.length, pending = nextAsk();
      await formSubmit.click();
      await pending;
      assert.equal(requests.length, before + 1);
    }
    response = { action: "clarify", clarification: "Which player?", missing: ["entity"], candidates: [{ type: "player", id: 1, name: "Jane Smith" }, { type: "player", id: 2, name: "Jo Smith" }, { name: "<img src=x>" }], continuation: "secret", query_budget: { used: 1, maximum: 3 } };
    const original = "How many times did Example reach 10 gains?";
    await ask(original);
    const guidance = page.locator(domain === "domestic" ? "#error-banner-actions" : "#results-content");
    await guidance.getByText(/Jane Smith/).waitFor();
    assert.equal(await page.getByLabel("Your answer to the follow-up").evaluate((el) => document.activeElement === el), true);
    if (domain === "domestic") {
      assert.equal(await page.locator("#query-interpretation").isVisible(), false);
      assert.equal(await page.locator("#query-citation").isVisible(), false);
      assert.equal(await page.locator("#table-meta").textContent(), "", "Prior evidence counts must not survive clarification");
      assert.match(await page.locator("#query-rows-body").innerText(), /No rows yet/);
    }
    assert.match(await guidance.innerText(), /Jane Smith/);
    assert.match(await guidance.innerText(), /Jo Smith/);
    assert.equal(await guidance.locator("img").count(), 0);
    assert.equal(await input.inputValue(), original);
    const count = requests.length;
    await page.getByLabel("Your answer to the follow-up").fill("Jane Smith");
    await page.getByRole("button", { name: "Continue", exact: true }).click();
    assert.equal(requests.length, count, "Never guess the target to replace");
    await page.getByLabel(/Name to replace/).fill("Example");
    let releaseContinuation;
    response = new Promise((resolve) => { releaseContinuation = resolve; });
    const continued = nextAsk();
    const continuationStarted = page.waitForRequest((request) => new URL(request.url()).pathname === "/api/ask");
    await page.getByLabel("Your answer to the follow-up").evaluate((el) => {
      const form = el.form;
      form.requestSubmit(); form.requestSubmit(); form.requestSubmit();
    });
    await continuationStarted;
    await page.waitForTimeout(100);
    assert.equal(requests.length, count + 1, "A continuation cannot spend the budget twice while in flight");
    releaseContinuation({ action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [], query_budget: { used: 2, maximum: 3 } });
    await continued;
    assert.equal(requests.at(-1).question, original.replace("Example", "Jane Smith"));
    assert.equal(requests.at(-1).clarification_used, true);
    assert.equal(requests.at(-1).continuation, "secret");

    response = { action: "clarify", clarification: "Which player?", missing: ["entity"], candidates: [{ name: "Liz Watson" }], continuation: "alias-secret", query_budget: { used: 1, maximum: 3 } };
    await ask("What was Watson's highest gain in 2023?");
    await page.getByLabel("Your answer to the follow-up").fill("Liz Watson");
    await page.getByLabel(/Name to replace/).fill("Watson");
    response = { action: "answer", status: "supported", answer: "Alias answer", summary: { match_count: 1 }, rows: [], query_budget: { used: 2, maximum: 3 } };
    const aliasAnswer = nextAsk();
    await page.getByRole("button", { name: "Continue", exact: true }).click();
    await aliasAnswer;
    assert.deepEqual(requests.at(-1), { domain, question: "What was Liz Watson's highest gain in 2023?", clarification_used: true, continuation: "alias-secret" });

    response = { action: "clarify", clarification: "Which player?", missing: ["entity"], continuation: "edit-secret", query_budget: { used: 1, maximum: 3 } };
    await ask("What was Watson's highest gain in 2023?");
    await input.fill("");
    await input.fill("What was Liz Watson's highest gain in 2023?");
    const beforeEdited = requests.length;
    await page.getByLabel("Your answer to the follow-up").fill("Liz Watson");
    await page.getByLabel(/Name to replace/).fill("Watson");
    await page.getByRole("button", { name: "Continue", exact: true }).click();
    assert.equal(requests.length, beforeEdited, "A follow-up cannot use a now-edited original.");
    response = { action: "builder", reason: "More detail needed", builder_prefill: { domain }, continuation: "rotated-secret", query_budget: { used: 2, maximum: 3 } };
    const editedAnswer = nextAsk();
    await formSubmit.click();
    await editedAnswer;
    assert.deepEqual(requests.at(-1), { domain, question: "What was Liz Watson's highest gain in 2023?", clarification_used: true, continuation: "edit-secret" });
    const editedBuilder = page.locator(domain === "domestic" ? "#query-builder-modal" : "#query-builder");
    await editedBuilder.waitFor({ state: "visible" });
    if (domain === "domestic") await editedBuilder.locator(".builder-modal__close").click();
    response = { action: "clarify", clarification: "Which player?", missing: ["entity"], continuation: "abandoned-secret" };
    await ask("What was Watson's highest gain in 2023?");
    await input.fill("A different question");
    response = { action: "answer", status: "supported", answer: "Fresh starter", summary: { match_count: 1 }, rows: [] };
    const freshStarter = nextAsk();
    await buttons.first().click();
    await freshStarter;
    assert.deepEqual(requests.at(-1), { domain, question: await buttons.first().getAttribute("data-example"), clarification_used: false }, "Choosing an example starts a fresh query even after editing a clarification.");
    if (domain === "international") {
      response = { action: "clarify", clarification: "Which player?", missing: ["entity"], continuation: "clear-secret" };
      await ask("What was Watson's highest gain in 2023?");
      await page.getByRole("button", { name: "Clear question" }).click();
      assert.equal(await input.inputValue(), "");
      assert.equal(await input.evaluate((element) => element === document.activeElement), true);
      response = { action: "answer", status: "supported", answer: "New question", summary: { match_count: 1 }, rows: [] };
      await ask("A new question");
      assert.deepEqual(requests.at(-1), { domain, question: "A new question", clarification_used: false }, "Clearing starts a new query without the old continuation.");
    }
    response = { action: "unsupported", status: "unsupported", reason: "prediction_not_in_archive" };
    if (domain === "domestic") await page.locator("#query-support summary").click();
    await ask("Will they win?");
    await page.waitForFunction((selector) => document.querySelector(selector)?.textContent.includes("cannot predict"), domain === "domestic" ? "#answer-headline" : "#results-content");
    assert.equal(await buttons.first().isVisible(), true, "Recovery exposes examples even if the disclosure was closed");
    const recovery = page.locator(domain === "domestic" ? "#answer-meta" : "#results-content");
    await recovery.waitFor({ state: "visible" });
    assert.match(await recovery.innerText(), /edit|example|try/i);
    response = { action: "answer", status: "supported", answer: "No matches.", summary: { match_count: 0 }, rows: [] };
    await ask("Find zero matches");
    const empty = page.locator(domain === "domestic" ? "#table-meta" : "#results-content");
    await page.waitForFunction((selector) => document.querySelector(selector)?.textContent.includes("different season"), domain === "domestic" ? "#table-meta" : "#results-content");
    assert.match(await empty.innerText(), /different season/i);
    response = "error";
    await ask("An error question");
    await page.waitForFunction(() => ["#query-status", "#error-banner-message"].some((selector) => document.querySelector(selector)?.textContent.toLowerCase().includes("try again")));
    assert.match(await page.locator("#main-content").innerText(), /try again/i);
    assert.doesNotMatch(await page.locator("#main-content").innerText(), /private error/);
    if (domain === "international") {
      const events = await page.evaluate(() => window.__events.filter((event) => ["international_query_submitted", "international_query_error"].includes(event.name)));
      assert.ok(events.some((event) => event.name === "international_query_error"));
      assert.ok(events.every((event) => typeof event.data.question_length_bucket === "string" && !("question_length" in event.data)), "Question lengths must be bucketed in telemetry");
    }
    assert.equal(await buttons.first().isVisible(), true);
    response = { action: "answer", status: "supported", answer: "Recovered answer", summary: { match_count: 1 }, rows: [] };
    const recovered = nextAsk();
    await buttons.first().click();
    await recovered;
    await page.waitForFunction((selector) => document.querySelector(selector)?.textContent.includes("Recovered answer"), domain === "domestic" ? "#answer-headline" : "#results-content");
    assert.equal(requests.at(-1).clarification_used, false);
    assert.equal(requests.at(-1).continuation, undefined);
    response = { action: "builder", reason: "More detail needed", builder_prefill: { domain }, continuation: "secret" };
    const handoff = nextAsk();
    await buttons.first().click();
    await handoff;
    const builder = page.locator(domain === "domestic" ? "#query-builder-modal" : "#query-builder");
    await builder.waitFor({ state: "visible" });
    if (domain === "domestic") await builder.locator(".builder-modal__close").click();
    response = { action: "answer", status: "supported", answer: "Fresh example", summary: { match_count: 1 }, rows: [] };
    const fresh = nextAsk();
    await buttons.first().click();
    await fresh;
    assert.equal(requests.at(-1).clarification_used, false, "Choosing an example starts a fresh query after a handoff");
    assert.equal(requests.at(-1).continuation, undefined);
    events.push(...await page.evaluate(() => window.__events));
    const observable = JSON.stringify({ events, urls, logs });
    assert.ok(!(await page.evaluate(() => window.__copied)).includes("secret"), "Citation must not contain continuation tokens");
    for (const secret of ["Jane Smith", "Jo Smith", original, "secret", ...corpus.filter((item) => ["D01", "D07", "I01", "I04"].includes(item.id)).map((item) => item.question)]) {
      assert.ok(!observable.includes(secret), "Questions, names and continuation tokens stay out of telemetry, URLs and logs");
    }
    assert.ok(!page.url().includes("Jane"));
    response = { action: "answer", status: "supported", answer: "Answer ready", summary: { match_count: 1 }, rows: [{ match_id: 1, total_value: 1 }] };
  }
  assert.deepEqual(errors, []);
  console.log("Ask usability browser checks passed.");
} finally {
  await browser?.close();
  await new Promise((resolve) => server.close(resolve));
}
