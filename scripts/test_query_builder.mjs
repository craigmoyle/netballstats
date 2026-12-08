import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import vm from "node:vm";

class MockElement {}

class ElementStub extends MockElement {
  constructor(id = "") {
    super();
    this.id = id;
    this.textContent = "";
    this.hidden = false;
    this.open = false;
    this.disabled = false;
    this.value = "";
    this.checked = false;
    this.children = [];
    this.attributes = new Map();
    this.dataset = {};
    this.style = {};
    this.className = "";
    this.classList = { add() {} };
    this.parentElement = null;
    this.listeners = {};
  }

  appendChild(child) {
    child.parentElement = this;
    this.children.push(child);
    return child;
  }

  append(...items) {
    items.forEach((item) => {
      if (item instanceof ElementStub) {
        this.appendChild(item);
      } else {
        const textNode = new ElementStub();
        textNode.textContent = String(item);
        this.appendChild(textNode);
      }
    });
  }

  replaceChildren(...items) {
    this.children = [];
    items.forEach((item) => this.appendChild(item));
  }

  querySelector() {
    return null;
  }

  querySelectorAll() {
    return [];
  }

  addEventListener(type, handler) { this.listeners[type] = handler; }
  removeAttribute(name) { this.attributes.delete(name); }
  setAttribute(name, value) { this.attributes.set(name, value); }
  focus() { documentStub.activeElement = this; }
  setSelectionRange() {}
  close() { this.open = false; }
  showModal() { this.open = true; }
  closest() { return new ElementStub("closest"); }
  remove() {}
}

const ids = [
  "api-base", "hero-season-range", "query-season-summary", "query-status", "query-form",
  "query-step-shape", "query-step-compose", "query-step-run", "query-template-strip",
  "query-runway-hint", "question-input", "question-character-count", "clear-question",
  "example-strip", "summary-question-type", "summary-match-count", "summary-stat",
  "summary-status", "answer-headline", "answer-meta", "interpretation-grid", "query-help",
  "query-help-summary", "query-state", "table-meta", "query-table", "query-table-caption",
  "query-table-head", "query-rows-body", "error-banner", "error-banner-message",
  "error-banner-actions", "query-builder-modal", "builder-form", "builder-next", "builder-prev",
  "builder-submit", "builder-step-shape", "builder-step-subjects",
  "builder-step-stat", "builder-step-timeframe", "builder-subject-search",
  "builder-subject-list", "builder-subject-chips", "builder-stat-search", "builder-stat-list",
  "builder-question-preview", "builder-step-progress", "builder-filter-opponent",
  "builder-filter-location", "builder-filter-games", "builder-timeframe-single",
  "builder-timeframe-range", "builder-season-single", "builder-season-from", "builder-season-to",
  "builder-validation-errors", "builder-aggregation", "builder-aggregation-fields"
];

const elements = Object.fromEntries(ids.map((id) => [id, new ElementStub(id)]));
elements["query-form"].querySelector = () => new ElementStub("submit-button");
elements["example-strip"].querySelectorAll = () => [];
elements["query-template-strip"].querySelectorAll = () => [];
elements["error-banner-actions"].querySelector = () => null;

const documentStub = {
  addEventListener() {},
  getElementById(id) {
    if (id.startsWith("builder-threshold-")) {
      const find = (node) => node.id === id ? node : node.children.map(find).find(Boolean);
      return find(elements["builder-step-stat"]) || null;
    }
    return elements[id] || new ElementStub(id);
  },
  querySelector() {
    return new ElementStub("query-selector");
  },
  createElement(tagName) {
    return new ElementStub(tagName);
  },
  createDocumentFragment() {
    return new ElementStub("fragment");
  }
};

const requests = [];
const replies = [];
const events = [];
const historyUrls = [];
const windowListeners = {};
const filters = {
  opponent: new ElementStub(),
  location: new ElementStub(),
  games: new ElementStub()
};
const shapeRadios = ["highest", "lowest", "count", "trend", "comparison"].map((value) => Object.assign(new ElementStub(), { value }));
const timeframeRadios = ["single", "range", "alltime"].map((value) => Object.assign(new ElementStub(), { value }));
Object.entries(filters).forEach(([value, element]) => { element.value = value; });
const opponentInput = new ElementStub();
elements["builder-filter-opponent"].querySelector = () => opponentInput;
elements["builder-step-shape"].querySelectorAll = () => shapeRadios;
elements["builder-step-shape"].querySelector = (selector) => selector === 'input[name="shape"]:checked' ? shapeRadios.find((radio) => radio.checked) || null
  : selector === 'input[name="shape"]' ? shapeRadios[0]
    : shapeRadios.find((radio) => selector === `input[value="${radio.value}"]`) || null;
elements["builder-step-timeframe"].querySelector = (selector) => selector === 'input[name="timeframe"]:checked' ? timeframeRadios.find((radio) => radio.checked) || null
  : selector === 'input[name="timeframe"]' ? timeframeRadios[0] : null;
elements["builder-form"].querySelectorAll = (selector) => selector === '[name="timeframe"]' ? timeframeRadios
  : selector === '[name^="filter-"]' ? Object.values(filters) : [];
elements["builder-form"].querySelector = (selector) => {
  const match = selector.match(/^\[name="filter-(opponent|location|games)"\]$/);
  return match ? filters[match[1]] : timeframeRadios.find((radio) => selector === `[name="timeframe"][value="${radio.value}"]`) || null;
};
elements["builder-form"].reset = () => {
  [...Object.values(filters), ...shapeRadios, ...timeframeRadios].forEach((radio) => { radio.checked = false; });
  opponentInput.value = "";
  elements["builder-aggregation"].value = "total";
  for (const id of ["builder-threshold-operator", "builder-threshold-value"]) {
    const field = documentStub.getElementById(id);
    if (field) field.value = "";
  }
};

const context = {
  console,
  document: documentStub,
  window: {
    location: { href: "https://example.com/query/?view=table", search: "?view=table", hostname: "example.com" },
    history: { replaceState(_state, _title, url) {
      historyUrls.push(String(url));
      context.window.location.href = String(url);
      context.window.location.search = new URL(url).search;
    } },
    addEventListener(type, handler) { windowListeners[type] = handler; },
    dispatchEvent(event) { windowListeners[event.type]?.(event); },
    NETBALL_STATS_CONFIG: {},
    NetballStatsUI: {
      STAT_LABEL_OVERRIDES: { goalAssists: "Goal Assists", intercepts: "Intercepts" },
      buildUrl: (input) => input,
      buildSurfaceCitationText: ({ segments = [] } = {}) => segments.filter(Boolean).join("; "),
      bindSurfaceCitationCopy: () => {},
      updateSurfaceCitation: (container, text, value, options = {}) => {
        if (text) text.textContent = value || "";
        if (container) container.hidden = options.visible === false;
      },
      getMeta: async () => ({ seasons: [2026, 2025, 2024, 2023], completed_seasons: [2025, 2024, 2023], teams: [{ squad_name: "Melbourne Vixens" }, { squad_name: "NSW Swifts" }], player_stats: ["points", "goalAssists", "intercepts", "deflections", "minutesPlayed", "gain"], builder_player_stats: ["points", "goalAssists", "intercepts", "deflections", "minutesPlayed"], team_stats: [] }),
      fetchJson: async (path) => { assert.equal(path, "/players"); return { data: [{ player_name: "Liz Watson" }, { player_name: "Sam" }] }; },
      formatDate: (value) => value || "--",
      formatNumber: (value) => value == null ? "--" : String(value),
      formatStatLabel: (value) => ({
        goalAssists: "Goal Assists",
        intercepts: "Intercepts"
      })[value] || String(value || "--"),
      playerProfileUrl: (playerId) => `/player/${playerId}/`,
      renderEmptyTableRow: (tbody, message) => { tbody.textContent = message; },
      clearEmptyTableState: () => {},
      showElementLoadingStatus: () => {},
      showElementStatus: () => {},
      syncResponsiveTable: () => {}
    },
    NetballStatsTelemetry: {
      applyMetaConfig: () => {},
      bucketCount: () => "bucket",
      trackEvent: (name, data) => events.push({ name, data })
    }
  },
  CustomEvent: class {
    constructor(type, init = {}) {
      this.type = type;
      this.detail = init.detail;
    }
  },
  HTMLElement: MockElement,
  setTimeout: () => 0,
  clearTimeout,
  URL,
  URLSearchParams,
  Array,
  Promise
};

// Use the shared transport so the test observes the actual HTTP method, URL and body.
const transport = {
  window: { location: context.window.location, setTimeout: () => 0, clearTimeout() {} },
  document: documentStub,
  URL,
  AbortController,
  fetch: async (url, options) => {
    requests.push({ url: String(url), method: options.method, payload: JSON.parse(options.body) });
    const payload = JSON.parse(options.body);
    const draft = payload.draft;
    const response = draft && !draft.entities ? { action: "answer", status: "supported", answer: "Typed answer", parsed: {
      intent_type: draft.shape === "match_record" ? "record" : "count", subject_type: draft.entity.type,
      [draft.entity.type === "player" ? "player_name" : "team_name"]: draft.entity.name,
      stat: draft.measure === "team_match_score" ? "points" : draft.measure, ranking: draft.ranking,
      comparison: draft.comparator, threshold: draft.threshold, opponent_name: draft.opponent?.name,
      seasons: Array.isArray(draft.seasons) ? draft.seasons : [2023, 2024, 2025, 2026]
    }, plan: [draft], summary: { question_type: draft.shape }, rows: [] } : { action: "answer", status: "supported", summary: {}, rows: [] };
    const reply = await (replies.shift() || response);
    if (!reply.httpError && (reply.action === "builder" || reply.action === "clarify" || payload.continuation)) {
      reply.continuation ||= `test-bearer-${requests.length}`;
    }
    return { ok: !reply.httpError, status: reply.httpError || 200, json: async () => reply };
  }
};
vm.createContext(transport);
vm.runInContext(readFileSync(path.join(process.cwd(), "assets", "config.js"), "utf8"), transport);
context.window.NetballStatsUI.postJson = transport.window.NetballStatsUI.postJson;
context.window.NetballStatsUI.addEditableHandoff = transport.window.NetballStatsUI.addEditableHandoff;
context.window.NetballStatsUI.createAskContinuation = transport.window.NetballStatsUI.createAskContinuation;
vm.createContext(context);

const source = readFileSync(path.join(process.cwd(), "assets", "query.js"), "utf8");
vm.runInContext(`${source}
;window.__queryBuilderHooks = { submitBuilderQuery, getBuilderState: () => builderState, openBuilderModalUI, runQuestion, getStatsList, loadBuilderMetadata };`, context);

const hooks = context.window.__queryBuilderHooks;
await new Promise(setImmediate);

const open = (prefill) => hooks.openBuilderModalUI(prefill);
const field = (id) => documentStub.getElementById(id);
const errors = elements["builder-validation-errors"];
const assertRejected = async (message) => {
  const before = requests.length;
  await hooks.submitBuilderQuery();
  assert.equal(requests.length, before, "Invalid fields must not send or retry a request.");
  assert.equal(elements["query-builder-modal"].open, true, "Validation must leave the builder open.");
  assert.match(errors.textContent, message);
};
const assertRequest = (payload) => {
  assert.deepEqual(requests.at(-1), { url: "https://example.com/api/ask", method: "POST", payload });
  assert.equal(elements["query-builder-modal"].open, false, errors.textContent);
};
const assertDraft = (draft) => {
  assertRequest({ domain: "domestic", draft });
  assert.equal(elements["question-input"].value, "", "A standalone builder query must not invent a question.");
};
const player = { type: "player", name: "Liz Watson" };
const all = { kind: "all_available" };
const sam = { type: "player", name: "Sam" };
const seasonalReply = (draft) => {
  const subjects = draft.entities || [draft.entity];
  return { action: "answer", status: "supported", answer: "Seasonal answer", plan: [draft],
    parsed: { intent_type: draft.shape, subject_type: subjects[0].type,
      [subjects[0].type === "team" ? "team_name" : "player_name"]: subjects[0].name,
      subject_label: subjects.map((subject) => subject.name).join(" vs "),
      stat: draft.measure === "team_match_score" ? "points" : draft.measure, seasons: draft.seasons },
    scope: { domain: "domestic", seasons: draft.seasons }, summary: {}, rows: [] };
};

// Seasonal drafts preserve subjects, aggregation and the explicit season scope.
const trendDraft = { shape: "trend", entity: player, measure: "intercepts", seasons: [2023, 2024], grain: "season" };
open({ shape: "trend", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2024] });
replies.push(seasonalReply(trendDraft));
await hooks.submitBuilderQuery();
assertDraft(trendDraft);
assert.equal(elements["answer-headline"].textContent, "Seasonal answer");
const comparisonDraft = { shape: "comparison", entities: [player, sam], measure: "intercepts", seasons: [2024], grain: "season", aggregation: "average" };
open({ shape: "comparison", subjects: ["Liz Watson", "Sam"], stat: "intercepts", seasons: [2024] });
field("builder-aggregation").value = "average";
replies.push(seasonalReply(comparisonDraft));
await hooks.submitBuilderQuery();
assertDraft(comparisonDraft);
assert.ok(elements["interpretation-grid"].children.some((card) => card.children.some((item) => item.textContent === "Average per match")));
const teamTrend = { shape: "trend", entity: { type: "team", name: "Melbourne Vixens" }, measure: "team_match_score", seasons: [2025], grain: "season" };
open({ shape: "trend", subjects: ["Melbourne Vixens"], stat: "points", seasons: [2025] });
replies.push(seasonalReply(teamTrend));
await hooks.submitBuilderQuery();
assertDraft(teamTrend);
const teamComparison = { shape: "comparison", entities: [{ type: "team", name: "Melbourne Vixens" }, { type: "team", name: "NSW Swifts" }], measure: "team_match_score", seasons: [2023, 2024], grain: "season", aggregation: "total" };
open({ shape: "comparison", subjects: ["Melbourne Vixens", "NSW Swifts"], stat: "points", seasons: [2023, 2024] });
replies.push(seasonalReply(teamComparison));
await hooks.submitBuilderQuery();
assertDraft(teamComparison);
assert.ok(elements["interpretation-grid"].children.some((card) => card.children.some((item) => item.textContent === "Total")));

for (const prefill of [
  { shape: "comparison", subjects: ["Liz Watson", "Liz Watson"], stat: "intercepts", seasons: [2024] },
  { shape: "comparison", subjects: ["Liz Watson", "Melbourne Vixens"], stat: "intercepts", seasons: [2024] },
  { shape: "trend", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" },
  { shape: "trend", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2025] }
]) {
  open(prefill);
  await assertRejected(/distinct|same type|explicit|cannot preserve/i);
}
open({ shape: "trend", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2024] });
filters.opponent.checked = true;
await assertRejected(/opponent.*not supported/i);
filters.opponent.checked = false;
filters.location.checked = true;
await assertRejected(/location.*not supported/i);
filters.location.checked = false;
hooks.getBuilderState().availableSeasons = [2023, 2025];
await assertRejected(/season.*available/i);
hooks.getBuilderState().availableSeasons = [2023, 2024, 2025];
hooks.getBuilderState().seasonRange = { from: 2015, to: 2025 };
await assertRejected(/up to 10 seasons/i);

open({ shape: "comparison", subjects: ["Liz Watson", "Sam"], stat: "intercepts", seasons: [2024] });
field("builder-aggregation").value = "average";
const verified = seasonalReply(comparisonDraft);
for (const mismatch of [
  { plan: [{ ...comparisonDraft, aggregation: "total" }] },
  { plan: [{ ...comparisonDraft, grain: "match" }] },
  { plan: [{ ...comparisonDraft, seasons: [2023] }] },
  { plan: [{ ...comparisonDraft, entities: [player, player] }] },
  { plan: [{ ...comparisonDraft, opponent: { type: "team", name: "NSW Swifts" } }] },
  { parsed: { ...verified.parsed, subject_label: "Liz Watson vs Someone Else" } },
  { parsed: { ...verified.parsed, subject_label: null } },
  { parsed: { ...verified.parsed, opponent_name: "NSW Swifts" } },
  { parsed: { ...verified.parsed, seasons: [2023] } },
  { parsed: { ...verified.parsed, location: "home" } },
  { parsed: { ...verified.parsed, aggregation: "total" } },
  { scope: { domain: "domestic", seasons: [2023] } },
  { scope: { domain: "international", seasons: [2024] } },
  { scope: null }
]) {
  replies.push({ ...verified, ...mismatch, answer: "WRONG SEASONAL" });
  await hooks.submitBuilderQuery();
  assert.match(errors.textContent, /could not confirm/i);
  assert.notEqual(elements["answer-headline"].textContent, "WRONG SEASONAL");
}
let resolveSeasonal;
replies.push(new Promise((resolve) => { resolveSeasonal = resolve; }));
const pendingSeasonal = hooks.submitBuilderQuery();
field("builder-aggregation").value = "total";
resolveSeasonal({ ...verified, answer: "STALE SEASONAL" });
await pendingSeasonal;
assert.match(errors.textContent, /changed while checking/i);
assert.notEqual(elements["answer-headline"].textContent, "STALE SEASONAL");

// Ensure the browser's explicit list cannot silently drift from the compiler.
const compiler = readFileSync(path.join(process.cwd(), "R", "ask_stats_builder.R"), "utf8");
const compilerList = compiler.match(/!measure %in% c\(([\s\S]*?)\)\s*\|\|/);
assert.ok(compilerList, "Typed-draft stat allowlist must be found in the compiler.");
const typedStats = Array.from(compilerList[1].matchAll(/"([^"]+)"/g), (match) => match[1]).sort();
const savedStats = hooks.getBuilderState().availablePlayerStats;
hooks.getBuilderState().availablePlayerStats = [...typedStats, "minutesPlayed"];
open({ shape: "highest", subjects: ["Liz Watson"] });
assert.deepEqual(Array.from(hooks.getStatsList()).sort(), typedStats);
hooks.getBuilderState().availablePlayerStats = savedStats;

// Only observed, typed-safe stats and completed seasons are offered, even with stale metadata.
open({ shape: "highest", subjects: ["Liz Watson"] });
assert.deepEqual(Array.from(hooks.getStatsList()).sort(), ["deflections", "goalAssists", "intercepts", "points"]);
assert.deepEqual(Array.from(hooks.getBuilderState().availableSeasons).sort(), [2023, 2024, 2025]);
assert.ok(!elements["builder-season-single"].children.some((option) => option.value === "2026"));
open({ shape: "highest", subjects: ["Melbourne Vixens"] });
assert.deepEqual(Array.from(hooks.getStatsList()), ["points"]);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2024] });
elements["builder-subject-list"].children.find((item) => item.textContent === "Melbourne Vixens").listeners.click();
assert.equal(hooks.getBuilderState().stat, null);
assert.equal(elements["builder-stat-search"].value, "");
assert.deepEqual(Array.from(hooks.getStatsList()), ["points"]);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "minutesPlayed", seasons: [2024] });
await assertRejected(/stat.*available/i);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "gain", seasons: [2024] });
await assertRejected(/stat.*available/i);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2026] });
await assertRejected(/season.*available/i);
await hooks.loadBuilderMetadata({ seasons: [2026, 2025], player_stats: ["points", "minutesPlayed"] });
assert.deepEqual(Array.from(hooks.getBuilderState().availableSeasons).sort(), [2025, 2026], "Older metadata keeps the seasons fallback.");
assert.deepEqual(Array.from(hooks.getStatsList()), [], "Legacy defaults must not masquerade as observed stats.");
open({ shape: "highest", subjects: ["Liz Watson"] });
assert.match(elements["builder-stat-list"].children[0].textContent, /metadata.*refresh/i);
await hooks.loadBuilderMetadata({ seasons: [2026, 2025], completed_seasons: [], builder_player_stats: ["intercepts"] });
assert.deepEqual(Array.from(hooks.getBuilderState().availableSeasons), []);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" });
await assertRejected(/season.*available/i);
await hooks.loadBuilderMetadata({ seasons: [2026, 2025], completed_seasons: null });
assert.deepEqual(Array.from(hooks.getBuilderState().availableSeasons), [], "Malformed new metadata must not broaden seasons.");
await hooks.loadBuilderMetadata(await context.window.NetballStatsUI.getMeta());

// Shape changes stay on the radio group; navigation focuses the destination control.
open({});
elements["builder-next"].focus();
elements["builder-next"].listeners.click();
assert.equal(hooks.getBuilderState().currentStep, 1);
assert.equal(documentStub.activeElement, elements["builder-next"], "Invalid navigation must not move focus.");
shapeRadios[0].checked = true;
shapeRadios[0].listeners.change();
assert.equal(hooks.getBuilderState().currentStep, 1);
shapeRadios[0].checked = false;
shapeRadios[1].checked = true;
shapeRadios[1].listeners.change();
assert.equal(hooks.getBuilderState().currentStep, 1);
assert.equal(hooks.getBuilderState().shape, "lowest");
assert.match(elements["builder-question-preview"].textContent, /lowest/);
elements["builder-next"].listeners.click();
assert.equal(documentStub.activeElement, elements["builder-subject-search"]);
elements["builder-prev"].listeners.click();
assert.equal(documentStub.activeElement, shapeRadios[1]);
elements["builder-next"].listeners.click();
elements["builder-subject-search"].value = "Liz Watson";
elements["builder-next"].listeners.click();
assert.equal(documentStub.activeElement, elements["builder-stat-search"]);
elements["builder-stat-search"].value = "Intercepts";
elements["builder-stat-search"].listeners.input();
elements["builder-next"].listeners.click();
assert.equal(documentStub.activeElement, timeframeRadios[0]);
timeframeRadios[2].checked = true;
timeframeRadios[2].listeners.change();
elements["builder-prev"].listeners.click();
assert.equal(documentStub.activeElement, elements["builder-stat-search"]);
elements["builder-next"].listeners.click();
assert.equal(documentStub.activeElement, timeframeRadios[2]);
elements["builder-prev"].listeners.click();
elements["builder-prev"].listeners.click();
assert.equal(documentStub.activeElement, elements["builder-subject-search"]);

// A supported single-season record with an opponent is one bounded POST, not /query.
context.window.location.href = "https://example.com/query/?q=private+old+question&view=table";
context.window.location.search = "?q=private+old+question&view=table";
open({});
shapeRadios[0].checked = true;
shapeRadios[0].listeners.change();
elements["builder-next"].listeners.click();
elements["builder-subject-search"].value = "Liz Watson";
elements["builder-subject-search"].listeners.input();
elements["builder-next"].listeners.click();
elements["builder-stat-search"].value = "Goal Assists";
elements["builder-stat-search"].listeners.input();
elements["builder-next"].listeners.click();
timeframeRadios[0].checked = true;
timeframeRadios[0].listeners.change();
elements["builder-season-single"].value = "2023";
elements["builder-season-single"].listeners.change();
filters.opponent.checked = true;
filters.opponent.listeners.change();
opponentInput.value = "NSW Swifts";
elements["builder-form"].listeners.submit({ preventDefault() {} });
await new Promise(setImmediate);
assertDraft({ shape: "match_record", entity: player, measure: "goalAssists", ranking: "highest", seasons: [2023], opponent: { type: "team", name: "NSW Swifts" } });
assert.ok(historyUrls.length);
assert.equal(new URL(historyUrls.at(-1)).searchParams.has("q"), false);
assert.equal(new URL(historyUrls.at(-1)).searchParams.get("view"), "table");
assert.ok(!historyUrls.some((url) => url.includes("Liz") || url.includes("question")), "Raw prompts must not enter browser URLs.");

open({ shape: "lowest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2024, 2025] });
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: player, measure: "intercepts", ranking: "lowest", seasons: [2023, 2024, 2025] });

// All available seasons stay explicit in the typed request.
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" });
assert.equal(hooks.getBuilderState().timeframe, "alltime");
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: player, measure: "intercepts", ranking: "highest", seasons: all });
// Metadata may include future fixtures, while the answer covers completed seasons only.
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" });
replies.push({ action: "answer", status: "supported", answer: "Completed seasons", parsed: { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "intercepts", ranking: "highest", seasons: [2023, 2024, 2025] }, plan: [{ shape: "match_record", entity: player, measure: "intercepts", ranking: "highest", seasons: all }], scope: { seasons: [2023, 2024, 2025] }, summary: {}, rows: [] });
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: player, measure: "intercepts", ranking: "highest", seasons: all });
assert.equal(elements["answer-headline"].textContent, "Completed seasons");

open({ shape: "highest", subjects: ["Melbourne Vixens"], stat: "points", seasons: [2024] });
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: { type: "team", name: "Melbourne Vixens" }, measure: "team_match_score", ranking: "highest", seasons: [2024] });
open({ shape: "lowest", subjects: ["Liz Watson"], stat: "deflections", seasons: [2024] });
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: player, measure: "deflections", ranking: "lowest", seasons: [2024] });
open({ shape: "highest", subjects: ["Liz Watson"], stat: "points", seasons: [2024] });
await hooks.submitBuilderQuery();
assertDraft({ shape: "match_record", entity: player, measure: "points", ranking: "highest", seasons: [2024] });

open({ shape: "count", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" });
const operator = field("builder-threshold-operator");
const threshold = field("builder-threshold-value");
assert.ok(operator && threshold, "The count controls must exist in the actual builder step.");
assert.equal(field("builder-threshold-fields").hidden, false);
await assertRejected(/comparator.*threshold/i);
assert.equal(documentStub.activeElement, operator);
operator.value = ">=";
for (const value of ["", " ", "-1", "1.5", "1000"]) {
  threshold.value = value;
  await assertRejected(/whole-number threshold from 0 to 999/i);
  assert.equal(documentStub.activeElement, threshold);
}
threshold.value = "0";
operator.value = "";
await assertRejected(/comparator.*threshold/i);
operator.value = ">=";
await hooks.submitBuilderQuery();
assertDraft({ shape: "threshold_count", entity: player, measure: "intercepts", comparator: ">=", threshold: 0, grain: "match", seasons: all });
open({ shape: "count", subjects: ["Liz Watson"], stat: "intercepts", scope: "all_time" });
operator.value = ">=";
threshold.value = "0";
const zeroPlan = { shape: "threshold_count", entity: player, measure: "intercepts", comparator: ">=", threshold: 0, grain: "match", seasons: all };
const zeroParsed = { intent_type: "count", subject_type: "player", player_name: "Liz Watson", stat: "intercepts", comparison: ">=", threshold: 0, seasons: [2023, 2024, 2025, 2026] };
for (const mismatch of [{ threshold: null }, { threshold: 1 }, { comparison: "<=" }]) {
  replies.push({ action: "answer", status: "supported", answer: "WRONG ZERO", parsed: { ...zeroParsed, ...mismatch }, plan: [zeroPlan], summary: {}, rows: [] });
  await hooks.submitBuilderQuery();
  assert.match(errors.textContent, /could not confirm/i);
  assert.notEqual(elements["answer-headline"].textContent, "WRONG ZERO");
}
open({ shape: "count", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023] });
operator.value = "<=";
threshold.value = "999";
await hooks.submitBuilderQuery();
assertDraft({ shape: "threshold_count", entity: player, measure: "intercepts", comparator: "<=", threshold: 999, grain: "match", seasons: [2023] });

for (const [prefill, message] of [
  [{}, /question shape/i],
  [{ shape: "highest", stat: "intercepts", seasons: [2023] }, /at least one subject/i],
  [{ shape: "highest", subjects: ["Liz Watson"], seasons: [2023] }, /pick a stat/i],
  [{ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts" }, /timeframe/i],
  [{ shape: "record", stat: "intercepts", scope: "all_time" }, /only single-subject/i],
  [{ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2021, 2023] }, /cannot preserve/i]
]) {
  open(prefill);
  await assertRejected(message);
}
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2024] });
hooks.getBuilderState().seasonRange = { from: 2024, to: 2023 };
await assertRejected(/first season.*after/i);
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023] });
elements["builder-subject-search"].value = "Sam";
await assertRejected(/select the searched subject/i);
elements["builder-subject-search"].value = "";
filters.location.checked = true;
await assertRejected(/location.*not supported/i);
filters.location.checked = false;
filters.opponent.checked = true;
await assertRejected(/enter an opponent/i);
filters.opponent.checked = false;
opponentInput.value = "Swifts";
filters.opponent.checked = true;
await assertRejected(/opponent.*exact|exact.*opponent/i);
filters.opponent.checked = false;
filters.games.checked = true;
await assertRejected(/minimum games/i);
open({ shape: "highest", subjects: ["Vixens"], stat: "points", seasons: [2023] });
await assertRejected(/exact.*name|name.*exact/i);
open({ shape: "highest", subjects: ["Unknown Person"], stat: "intercepts", seasons: [2023] });
await assertRejected(/exact.*name|name.*exact/i);
hooks.getBuilderState().availablePlayers.push("NSW Swifts");
open({ shape: "highest", subjects: ["NSW Swifts"], stat: "points", seasons: [2023] });
await assertRejected(/ambiguous/i);
hooks.getBuilderState().availablePlayers.pop();
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023, 2024] });
hooks.getBuilderState().availableSeasons = [2023, 2025];
await assertRejected(/season.*available/i);
hooks.getBuilderState().availableSeasons = [2023, 2024, 2025, 2026];
open({ shape: "highest", subjects: ["Melbourne Vixens"], stat: "points", seasons: [2023] });
filters.opponent.checked = true;
opponentInput.value = "Melbourne Vixens";
await assertRejected(/different opponent/i);
open({ shape: "highest", subjects: ["Melbourne Vixens"], stat: "intercepts", seasons: [2023] });
await assertRejected(/team.*points/i);
open({ shape: "count", subjects: ["Melbourne Vixens"], stat: "points", seasons: [2023] });
await assertRejected(/player.*count|count.*player/i);

// Server revalidation catches stale metadata; only known validation messages are shown.
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023] });
for (const message of ["That season is not available in the archive.", "That stat is not available in the archive."]) {
  replies.push({ httpError: 400, error: message });
  await hooks.submitBuilderQuery();
  assert.equal(errors.textContent, message);
  assert.equal(elements["query-builder-modal"].open, true);
}
replies.push({ httpError: 503, error: "private server detail" });
await hooks.submitBuilderQuery();
assert.match(errors.textContent, /could not be completed/i);
assert.doesNotMatch(errors.textContent, /private server detail/);

// A response must confirm the submitted fields and must not overwrite edits or a later query.
open({ shape: "highest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2023] });
replies.push({ action: "answer", status: "supported", answer: "WRONG", parsed: { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "gain", ranking: "highest", seasons: [2023] }, summary: {}, rows: [] });
await hooks.submitBuilderQuery();
assert.equal(elements["query-builder-modal"].open, true);
assert.notEqual(elements["answer-headline"].textContent, "WRONG");
assert.match(errors.textContent, /could not confirm/i);
const expectedPlan = { shape: "match_record", entity: player, measure: "intercepts", ranking: "highest", seasons: [2023] };
const expectedParsed = { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "intercepts", ranking: "highest", seasons: [2023] };
for (const response of [
  { parsed: { ...expectedParsed, seasons: [2024] }, plan: [expectedPlan] },
  { parsed: { ...expectedParsed, opponent_name: "NSW Swifts" }, plan: [expectedPlan] },
  { parsed: { ...expectedParsed, team_filter: "NSW Swifts" }, plan: [expectedPlan] },
  { parsed: expectedParsed, plan: [{ ...expectedPlan, ranking: "lowest" }] },
  { parsed: expectedParsed, plan: [{ ...expectedPlan, opponent: { type: "team", name: "NSW Swifts" } }] },
  { parsed: expectedParsed, plan: [expectedPlan, expectedPlan] },
  { parsed: expectedParsed },
  { parsed: expectedParsed, plan: [expectedPlan], scope: { seasons: [2024] } }
]) {
  replies.push({ action: "answer", status: "supported", answer: "WRONG", summary: {}, rows: [], ...response });
  await hooks.submitBuilderQuery();
  assert.match(errors.textContent, /could not confirm/i);
  assert.notEqual(elements["answer-headline"].textContent, "WRONG");
}
let resolveStale;
replies.push(new Promise((resolve) => { resolveStale = resolve; }));
const stale = hooks.submitBuilderQuery();
filters.games.checked = true;
resolveStale({ action: "answer", status: "supported", answer: "STALE", parsed: { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "intercepts", ranking: "highest", seasons: [2023] }, summary: {}, rows: [] });
await stale;
assert.notEqual(elements["answer-headline"].textContent, "STALE");
assert.equal(elements["query-builder-modal"].open, true);
assert.match(errors.textContent, /changed while checking/i);
filters.games.checked = false;
let resolveOldModal;
replies.push(new Promise((resolve) => { resolveOldModal = resolve; }));
const oldModal = hooks.submitBuilderQuery();
open({ shape: "lowest", subjects: ["Liz Watson"], stat: "intercepts", seasons: [2024] });
resolveOldModal({ action: "answer", status: "supported", answer: "OLD MODAL", parsed: expectedParsed, plan: [expectedPlan], summary: {}, rows: [] });
await oldModal;
assert.notEqual(elements["answer-headline"].textContent, "OLD MODAL");
assert.equal(elements["query-builder-modal"].open, true);
assert.equal(hooks.getBuilderState().shape, "lowest");
assert.ok(!JSON.stringify(events).includes("Liz Watson"));
assert.ok(!JSON.stringify(events).includes("NSW Swifts"));

// A /ask handoff opens an editable question; unchanged or oversized details never retry.
const original = "Liz Watson intercepts";
replies.push({ action: "builder", missing: ["opponent"], builder_prefill: { subject: "Liz Watson", stat: "intercepts" } });
elements["question-input"].value = original;
await hooks.runQuestion(original);
assert.equal(requests.at(-1).url, "https://example.com/api/ask");
assert.equal(requests.at(-1).method, "POST");
assert.deepEqual(requests.at(-1).payload, { domain: "domestic", question: original, clarification_used: false });
assert.equal(elements["query-builder-modal"].open, true);
const handoffToken = `test-bearer-${requests.length}`;
const handoffForm = elements["query-builder-modal"].children.at(-1).children.at(-1);
assert.ok(handoffForm.children.some((child) => /reference only/i.test(child.textContent)), "Incomplete handoffs must explain why structured editing is unavailable.");
const missing = handoffForm.children.find((child) => child.id === "domestic-builder-missing-0");
const beforeHandoff = requests.length;
await handoffForm.listeners.submit({ preventDefault() {} });
missing.value = "x".repeat(500);
await handoffForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.length, beforeHandoff, "Invalid handoffs must not retry /ask.");
missing.value = "against Swifts";
await handoffForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.length, beforeHandoff + 1);
assertRequest({ domain: "domestic", question: "Liz Watson intercepts against Swifts", clarification_used: true, continuation: handoffToken });

// A complete handoff uses the shared editable fields and verifies the returned interpretation.
const structuredQuestion = "What is Liz Watson's highest intercepts in a single match in 2023?";
const plan = { domain: "domestic", shape: "match_record", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "intercepts", ranking: "highest", seasons: [2023] };
replies.push({ action: "builder", builder_prefill: { domain: "domestic", shape: "highest", subject_type: "player", subjects: ["Liz Watson"], subject: "Liz Watson", stat: "intercepts", seasons: [2023], ranking: "highest", interpreted: plan } });
elements["question-input"].value = structuredQuestion;
await hooks.runQuestion(structuredQuestion);
const structuredToken = `test-bearer-${requests.length}`;
const structuredForm = elements["query-builder-modal"].children.at(-1).children.at(-1);
const seasonField = structuredForm.children.find((child) => child.id === "domestic-handoff-seasons");
const runFields = structuredForm.children.find((child) => child.id === "domestic-handoff-run");
assert.ok(seasonField && runFields, "Complete handoffs must expose the shared editable fields.");
seasonField.value = "2024";
const parsed = { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "intercepts", ranking: "highest", seasons: [2024] };
const draft = { shape: "match_record", entity: { type: "player", name: "Liz Watson" }, measure: "intercepts", ranking: "highest", seasons: [2024] };
replies.push({ httpError: 400, error: "Invalid draft.", code: "unavailable", continuation: "rotated-after-validation" });
await runFields.listeners.click();
assert.deepEqual(requests.at(-1).payload, { domain: "domestic", draft, continuation: structuredToken });
assert.ok(structuredForm.children.some((child) => /could not validate/i.test(child.textContent)));
replies.push({ action: "answer", status: "supported", plan: [draft], parsed: { ...parsed, seasons: [2023] }, summary: {}, rows: [] });
await runFields.listeners.click();
assert.equal(elements["query-builder-modal"].open, true, "A mismatched interpretation must not close the handoff.");
assert.ok(structuredForm.children.some((child) => /could not confirm/i.test(child.textContent)));
assert.deepEqual(requests.at(-1).payload, { domain: "domestic", draft, continuation: "rotated-after-validation" });
const rotatedToken = `test-bearer-${requests.length}`;
replies.push({ action: "answer", status: "supported", plan: [draft], parsed, answer: "Verified answer", summary: {}, rows: [] });
await runFields.listeners.click();
assertRequest({ domain: "domestic", draft, continuation: rotatedToken });
assert.equal(elements["answer-headline"].textContent, "Verified answer");
assert.ok(requests.every(({ url, method }) => url === "https://example.com/api/ask" && method === "POST"), "No question may be placed in a request URL.");
assert.ok(historyUrls.every((url) => !new URL(url).searchParams.has("q")));
assert.ok(!JSON.stringify(events).includes("test-bearer-"), "Continuation tokens must not enter telemetry.");

console.log("Query builder checks passed.");
