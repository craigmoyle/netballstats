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
    this.children.forEach((child) => { child.parentElement = null; });
    this.children = [];
    items.forEach((item) => this.appendChild(item));
  }


  querySelector() {
    return new ElementStub();
  }

  querySelectorAll() {
    return [];
  }

  addEventListener(type, handler) { this.listeners[type] = handler; }
  closest() { return new ElementStub("closest"); }
  removeAttribute(name) { this.attributes.delete(name); }
  setAttribute(name, value) { this.attributes.set(name, value); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  focus() { this.focused = true; }
  remove() {
    if (this.parentElement) this.parentElement.children = this.parentElement.children.filter((child) => child !== this);
    this.parentElement = null;
  }
  setSelectionRange() {}
  close() { this.open = false; }
  showModal() { this.open = true; }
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
  "builder-validation-errors", "builder-threshold-operator", "builder-threshold-value"
];

const elements = Object.fromEntries(ids.map((id) => [id, new ElementStub(id)]));
const evidenceSection = new ElementStub("evidence-section");
const evidenceWrapper = evidenceSection.appendChild(new ElementStub("evidence-wrapper"));
evidenceWrapper.appendChild(elements["query-table"]);
elements["query-table"].append(elements["query-table-caption"], elements["query-table-head"], elements["query-rows-body"]);
elements["query-form"].querySelector = () => new ElementStub("submit-button");
elements["example-strip"].querySelectorAll = () => [];
elements["query-template-strip"].querySelectorAll = () => [];
elements["query-builder-modal"].querySelector = (selector) => selector === '[data-builder-handoff="true"]'
  ? elements["query-builder-modal"].children.find((child) => child.dataset.builderHandoff === "true") || null
  : new ElementStub();

const documentStub = {
  addEventListener() {},
  getElementById(id) {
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

const context = {
  console,
  document: documentStub,
  window: {
    location: { href: "https://example.com/query/" },
    history: { replaceState() {} },
    addEventListener() {},
    dispatchEvent() {},
    NETBALL_STATS_CONFIG: {},
    NetballStatsUI: {
      buildUrl: (input) => input,
      buildSurfaceCitationText: ({ segments = [] } = {}) => segments.filter(Boolean).join("; "),
      bindSurfaceCitationCopy: () => {},
      updateSurfaceCitation: (container, text, value, options = {}) => {
        if (text) text.textContent = value || "";
        if (container) container.hidden = options.visible === false;
      },
      fetchJson: () => new Promise(() => {}),
      formatDate: (value) => value || "--",
      formatNumber: (value) => value == null ? "--" : String(value),
      formatStatLabel: (value) => value === "goalAssists" ? "Goal Assists" : String(value || "--"),
      playerProfileUrl: (playerId) => `/player/${playerId}/`,
      renderEmptyTableRow: (tbody, message) => { tbody.textContent = message; },
      clearEmptyTableState: () => {},
      showElementLoadingStatus: () => {},
      showElementStatus: (element, message) => { element.textContent = message; },
      syncResponsiveTable: () => {}
    },
    NetballStatsTelemetry: {
      applyMetaConfig: () => {},
      bucketCount: () => "bucket",
      trackEvent: () => {}
    }
  },
  CustomEvent: class {
    constructor(type, init = {}) {
      this.type = type;
      this.detail = init.detail;
    }
  },
  HTMLElement: MockElement,
  setTimeout,
  clearTimeout,
  URL,
  URLSearchParams,
  Array,
  Promise
};

vm.createContext(context);

const configSource = readFileSync(path.join(process.cwd(), "assets", "config.js"), "utf8");
const domesticMocks = context.window.NetballStatsUI;
vm.runInContext(configSource, context);
context.window.NetballStatsUI = { ...domesticMocks, addEditableHandoff: context.window.NetballStatsUI.addEditableHandoff, createAskContinuation: context.window.NetballStatsUI.createAskContinuation };

const source = readFileSync(path.join(process.cwd(), "assets", "query.js"), "utf8");

// Legacy questions must disappear from the URL synchronously, even if metadata hangs or validation rejects them.
for (const [question, metadataFails] of [["[subject] gain", false], ["x".repeat(501), false], ["", false], ["Liz Watson gain", false], ["[subject] gain", true]]) {
  const pageElements = Object.fromEntries(ids.map((id) => [id, new ElementStub(id)]));
  pageElements["query-form"].querySelector = () => new ElementStub("submit-button");
  let resolveMeta, rejectMeta;
  const meta = new Promise((resolve, reject) => { resolveMeta = resolve; rejectMeta = reject; });
  const sent = [];
  const location = new URL(`https://example.com/query/?keep=yes&q=${encodeURIComponent(question)}&q=second#section`);
  const page = {
    ...context,
    document: { ...documentStub, getElementById: (id) => pageElements[id] || new ElementStub(id) },
    window: {
      ...context.window, location,
      history: { replaceState(_state, _title, url) { location.href = String(url); } },
      NetballStatsUI: { ...context.window.NetballStatsUI, getMeta: () => meta, postJson: async (_path, body) => { sent.push(body); return { action: "answer", status: "supported", summary: {}, rows: [] }; } }
    }
  };
  vm.createContext(page);
  vm.runInContext(source, page);
  assert.equal(location.search, "?keep=yes", "Remove all legacy q parameters before waiting for metadata.");
  assert.equal(location.hash, "#section");
  assert.equal(sent.length, 0);
  if (metadataFails) rejectMeta(new Error("metadata unavailable"));
  else resolveMeta({});
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(sent.length, question === "Liz Watson gain" ? 1 : 0);
  if (sent.length) assert.equal(sent[0].question, question);
  assert.equal(location.search, "?keep=yes", "Validation early exits must not leave the question in the URL.");
}

// Slow legacy metadata must not overwrite edits, clear, submissions, examples or a new builder action.
for (const action of ["edit", "clear", "submit", "blankSubmit", "example", "builder"]) {
  const pageElements = Object.fromEntries(ids.map((id) => [id, new ElementStub(id)]));
  pageElements["query-form"].querySelector = () => new ElementStub("submit-button");
  let resolveMeta;
  const meta = new Promise((resolve) => { resolveMeta = resolve; });
  const sent = [];
  const location = new URL("https://example.com/query/?q=Old+question");
  const page = {
    ...context,
    document: { ...documentStub, getElementById: (id) => pageElements[id] || (pageElements[id] = new ElementStub(id)) },
    window: {
      ...context.window, location,
      history: { replaceState(_state, _title, url) { location.href = String(url); } },
      NetballStatsUI: { ...context.window.NetballStatsUI, getMeta: () => meta, postJson: async (_path, body) => { sent.push(body); return { action: "answer", status: "supported", summary: {}, rows: [] }; } }
    }
  };
  vm.createContext(page);
  vm.runInContext(source, page);
  if (action === "builder") pageElements["open-builder-trigger"].listeners.click();
  else if (action === "blankSubmit") await pageElements["query-form"].listeners.submit({ preventDefault() {} });
  else if (action === "example") {
    const button = new ElementStub();
    button.setAttribute("data-example", "Example question");
    await pageElements["example-strip"].listeners.click({ target: { closest: () => button } });
  } else {
    pageElements["question-input"].value = "New question";
    pageElements["question-input"].listeners.input();
    if (action === "clear") pageElements["clear-question"].listeners.click();
    if (action === "submit") await pageElements["query-form"].listeners.submit({ preventDefault() {} });
  }
  resolveMeta({});
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(pageElements["question-input"].value, ["clear", "builder", "blankSubmit"].includes(action) ? "" : action === "example" ? "Example question" : "New question", action);
  assert.deepEqual(sent.map((body) => body.question), action === "submit" ? ["New question"] : action === "example" ? ["Example question"] : [], action);
}

vm.runInContext(`${source}\n;window.__queryTestHooks = { renderResult, runQuestion, elements };`, context);

const { renderResult, elements: renderedElements } = context.window.__queryTestHooks;

renderResult({
  status: "supported",
  intent_type: "trend",
  subject: "Grace Nweke",
  subject_type: "player",
  stat: "goalAssists",
  stat_label: "Goal Assists",
  seasons: [2023, 2024, 2025],
  results: [
    { season: 2023, total: 12, games: 10, average: 1.2 },
    { season: 2024, total: 18, games: 14, average: 1.29, yoy_change: 50, yoy_change_label: "+6 assists" },
    { season: 2025, total: 26, games: 16, average: 1.62, yoy_change: 44.4, yoy_change_label: "+8 assists" }
  ]
});

assert.notEqual(renderedElements.answerHeadline.textContent, "No answer.", "Expected supported trend results to render a real headline.");
assert.notEqual(renderedElements.summaryQuestionType.textContent, "--", "Expected supported trend results to show the trend question type.");
assert.notEqual(renderedElements.summaryStat.textContent, "--", "Expected supported trend results to show the stat label.");

renderResult({
  status: "supported",
  answer: "Liz Watson's highest Goals match was 50 in 2023 against England.",
  parsed: {
    intent_type: "record",
    subject_type: "player",
    player_name: "Liz Watson",
    stat: "goals",
    stat_label: "Goals",
    seasons: [2023]
  },
  summary: { question_type: "match_record", match_count: 1, stat_label: "Goals" },
  scope: { seasons: [2023], coverage: "available international catalogues only" },
  rows: [{ player_id: 9010, player_name: "Liz Watson", team_name: "Australian Diamonds", opponent: "England", season: 2023, round_number: 1, total_value: 50 }]
});
assert.equal(renderedElements.answerHeadline.textContent, "Liz Watson's highest Goals match was 50 in 2023 against England.");
assert.match(renderedElements.answerMeta.textContent, /Seasons used: 2023.*available international catalogues/);
assert.match(renderedElements.tableMeta.textContent, /1 matching performance/);

// The /ask response uses comparison, team_name and local_start_time, not the legacy labels.
renderResult({
  status: "supported", answer: "25 matches.",
  parsed: { intent_type: "count", subject_type: "player", player_name: "Liz Watson", stat: "goalAssists", comparison: ">=", threshold: 10 },
  summary: { question_type: "threshold_count", match_count: 25 },
  rows: [{ player_name: "Liz Watson", team_name: "Vixens", opponent: "Swifts", season: 2025, local_start_time: "2025-05-01", total_value: 10 }]
});
const cards = renderedElements.interpretationGrid.children.map((card) => card.children.map((child) => child.textContent).join(": "));
assert.ok(cards.includes("Filter: >= 10"), "Comparator and threshold must be visible.");
const domesticRow = renderedElements.queryRowsBody.children[0].children[0];
assert.equal(domesticRow.children[1].textContent, "Vixens");
assert.equal(domesticRow.children[6].textContent, "2025-05-01");
assert.match(renderedElements.tableMeta.textContent, /truncat/i);

const textTree = (node) => [node.textContent, ...node.children.flatMap(textTree)].join(" ");
const requests = [];
const events = [];
const replies = [];
context.window.NetballStatsUI.postJson = async (path, body) => {
  requests.push({ path, ...body });
  const reply = await replies.shift();
  if (reply instanceof Error) throw reply;
  if (reply && (reply.action === "clarify" || reply.action === "builder" || body.continuation) && !Object.hasOwn(reply, "continuation")) reply.continuation = `domestic-secret-${requests.length}`;
  if (reply && body.draft && reply.action === "answer" && !reply.plan) reply.plan = [body.draft];
  return reply;
};
// postJson is destructured at startup, so use a fresh context for the interaction checks.
const domSource = source;
context.window.NetballStatsTelemetry.trackEvent = (name, data) => events.push({ name, data });
const dispatched = [];
context.window.dispatchEvent = (event) => dispatched.push(event);
vm.runInContext(`{ ${domSource}\n;window.__queryInteraction = { runQuestion, elements, openBuilderModalUI, submitBuilderQuery, getBuilderState: () => builderState }; }`, context);
const domestic = context.window.__queryInteraction;
replies.push({ action: "clarify", clarification: "Which stat should I use?" }, { action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "How many times did Liz Watson reach 10?";
await domestic.runQuestion(domestic.elements.questionInput.value);
assert.equal(domestic.elements.answerHeadline.textContent, "Which stat should I use?");
assert.equal(domestic.elements.questionInput.value, "How many times did Liz Watson reach 10?");
let followupForm = domestic.elements.errorBannerActions.children.at(-1);
assert.equal(followupForm.children[0].textContent, "Your answer to the follow-up");
assert.equal(followupForm.children[1].focused, true);
followupForm.children[1].value = "goal assists";
await followupForm.listeners.submit({ preventDefault() {} });
assert.equal(requests[1].question, "How many times did Liz Watson reach 10? goal assists");
assert.deepEqual(JSON.parse(JSON.stringify(requests[0])), { path: "/ask", domain: "domestic", question: "How many times did Liz Watson reach 10?", clarification_used: false });
assert.deepEqual(JSON.parse(JSON.stringify(requests[1])), { path: "/ask", domain: "domestic", question: "How many times did Liz Watson reach 10? goal assists", clarification_used: true, continuation: "domestic-secret-1" });
replies.push({ action: "clarify", clarification: "Which stat?" }, { action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "How many times did Liz Watson reach 10?";
await domestic.runQuestion(domestic.elements.questionInput.value);
domestic.elements.questionInput.value = "Swifts gain";
domestic.elements.questionInput.listeners.input();
await domestic.runQuestion(domestic.elements.questionInput.value);
assert.equal(requests[3].question, "Swifts gain");
assert.equal(requests[3].clarification_used, true);
replies.push({ action: "clarify", clarification: "Which stat?" }, { action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "How many times did Liz Watson reach 10?";
await domestic.runQuestion(domestic.elements.questionInput.value);
domestic.elements.clearQuestion.listeners.click();
domestic.elements.questionInput.value = "gain";
await domestic.runQuestion("gain");
assert.equal(requests[5].question, "gain");
assert.equal(requests[5].clarification_used, false);
replies.push({ action: "clarify", clarification: "Which stat?" }, { action: "builder", reason: "More detail needed", missing: ["opponent"], unresolved: ["scope"], builder_prefill: { domain: "domestic", subject: "Liz Watson", subjects: ["Liz Watson", "Sam"], stat: "goalAssists", seasons: [2021, 2023], season_window: { kind: "latest_available", count: 2 }, ranking: "lowest", team_filter: "Vixens", opponent: { name: "Swifts" }, competition: "Cup", filters: [{ operator: ">=", threshold: 10, stat: "goalAssists" }, { operator: "<", threshold: 3, stat: "gain" }], logical_operator: "AND", interpreted_plan: [{ shape: "comparison" }, { shape: "trend" }] } });
domestic.elements.questionInput.value = "How many times did Liz Watson reach 10?";
await domestic.runQuestion(domestic.elements.questionInput.value);
followupForm = domestic.elements.errorBannerActions.children.at(-1);
followupForm.children[1].value = "goal assists";
await followupForm.listeners.submit({ preventDefault() {} });
assert.equal(dispatched.at(-1).detail.prefill.subject, "Liz Watson");
assert.equal(dispatched.at(-1).detail.prefill.filters[0].operator, ">=");
assert.equal(domestic.elements.questionInput.value, requests[7].question);
domestic.openBuilderModalUI(dispatched.at(-1).detail.prefill);
const domesticHandoff = elements["query-builder-modal"].children.at(-1);
assert.ok(domesticHandoff, "A handoff must provide an editable question.");
const handoffForm = domesticHandoff.children.at(-1);
const handoffQuestion = handoffForm.children.find((child) => child.id === "domestic-builder-question");
assert.equal(handoffQuestion.value, requests[7].question);
const beforeUnchanged = requests.length;
await handoffForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.length, beforeUnchanged, "An unchanged handoff must not silently rerun.");
await domestic.runQuestion(domestic.elements.questionInput.value);
assert.equal(requests.length, beforeUnchanged, "The main form must not silently repeat a builder handoff either.");
for (const value of ["Liz Watson", "Sam", "2021, 2023", "Latest 2", "lowest", "Vixens", "Swifts", "Cup", ">= 10", "< 3", "AND", "comparison", "trend"]) {
  assert.ok(textTree(domesticHandoff).includes(value), `Domestic handoff must retain ${value}.`);
}
assert.equal(handoffForm.children.find((child) => child.id === "domestic-builder-missing-0").type, "text");
assert.equal(handoffForm.children.find((child) => child.id === "domestic-builder-missing-1").type, "text");
replies.push({ action: "clarify", clarification: "Which stat?" }, new Error("Network error"), { action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "How many times did Liz Watson reach 10?";
await domestic.runQuestion(domestic.elements.questionInput.value);
followupForm = domestic.elements.errorBannerActions.children.at(-1);
followupForm.children[1].value = "goal assists";
await followupForm.listeners.submit({ preventDefault() {} });
assert.match(elements["query-status"].textContent, /start a new question/i);
await followupForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.length, 10, "A failed continuation must not be replayed or sent independently.");
await domestic.runQuestion(domestic.elements.questionInput.value);
assert.equal(requests[10].clarification_used, false);
assert.equal(requests[10].continuation, undefined);
replies.push({ action: "clarify", clarification: "Which stat?" });
domestic.elements.questionInput.value = "x".repeat(500);
await domestic.runQuestion(domestic.elements.questionInput.value);
followupForm = domestic.elements.errorBannerActions.children.at(-1);
assert.match(followupForm.children[0].textContent, /shorten/i);
followupForm.children[1].value = "gain";
await followupForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.length, 12, "Oversized combined questions must not be sent.");
domestic.elements.clearQuestion.listeners.click();
let resolveDomestic;
replies.push(new Promise((resolve) => { resolveDomestic = resolve; }));
domestic.elements.questionInput.value = "A question";
const domesticInFlight = domestic.runQuestion("A question");
domestic.elements.clearQuestion.listeners.click();
resolveDomestic({ action: "clarify", clarification: "Stale clarification" });
await domesticInFlight;
assert.notEqual(domestic.elements.answerHeadline.textContent, "Stale clarification");
replies.push({ action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "gain";
await domestic.runQuestion("gain");
assert.equal(requests.at(-1).clarification_used, false);
assert.ok(!JSON.stringify(events).includes("Liz Watson"), "Questions must not reach telemetry.");

// A revised handoff sends the original plus the explicit missing detail to /ask.
replies.push({ action: "builder", missing: ["opponent"], builder_prefill: { subject: "Liz Watson", stat: "gain" } },
  { action: "answer", status: "supported", summary: {}, rows: [] });
domestic.elements.questionInput.value = "Liz Watson gain";
await domestic.runQuestion("Liz Watson gain");
domestic.openBuilderModalUI(dispatched.at(-1).detail.prefill);
const retryForm = elements["query-builder-modal"].children.at(-1).children.at(-1);
retryForm.children.find((child) => child.id === "domestic-builder-missing-0").value = "against Swifts";
await retryForm.listeners.submit({ preventDefault() {} });
assert.equal(requests.at(-1).path, "/ask");
assert.equal(requests.at(-1).question, "Liz Watson gain against Swifts");
assert.equal(requests.at(-1).clarification_used, true);
assert.equal(requests.at(-1).continuation, `domestic-secret-${requests.length - 1}`);

// Manual builder sends a new typed query, not a continuation or a reconstructed prompt.
Object.assign(domestic.getBuilderState(), { availableSeasons: [2023, 2024], availableTeams: [{ squad_name: "NSW Swifts" }], availablePlayers: ["Liz Watson", "Sam"], availablePlayerStats: ["goalAssists", "gain"] });
const recordParsed = { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "goalAssists", ranking: "highest", seasons: [2023] };
replies.push({ action: "answer", status: "supported", answer: "Typed record", parsed: recordParsed, plan: [{ shape: "match_record", entity: { type: "player", name: "Liz Watson" }, measure: "goalAssists", ranking: "highest", seasons: [2023] }], summary: {}, rows: [] });
domestic.openBuilderModalUI({ shape: "highest", subjects: ["Liz Watson"], stat: "goalAssists", seasons: [2023] });
await domestic.submitBuilderQuery();
assert.deepEqual(JSON.parse(JSON.stringify(requests.at(-1))), { path: "/ask", domain: "domestic", draft: { shape: "match_record", entity: { type: "player", name: "Liz Watson" }, measure: "goalAssists", ranking: "highest", seasons: [2023] } });
assert.equal(domestic.elements.answerHeadline.textContent, "Typed record");
assert.equal(domestic.elements.questionInput.value, "");
const beforeMissingThreshold = requests.length;
domestic.openBuilderModalUI({ shape: "count", subjects: ["Liz Watson"], stat: "gain", scope: "all_time" });
await domestic.submitBuilderQuery();
assert.equal(requests.length, beforeMissingThreshold);
elements["builder-threshold-operator"].value = "<=";
elements["builder-threshold-value"].value = "0";
replies.push({ action: "answer", status: "supported", answer: "Zero count", parsed: { intent_type: "count", subject_type: "player", player_name: "Liz Watson", stat: "gain", comparison: "<=", threshold: 0, seasons: [2023, 2024] }, plan: [{ shape: "threshold_count", entity: { type: "player", name: "Liz Watson" }, measure: "gain", comparator: "<=", threshold: 0, grain: "match", seasons: { kind: "all_available" } }], summary: { question_type: "threshold_count", match_count: 0 }, rows: [] });
await domestic.submitBuilderQuery();
assert.deepEqual(JSON.parse(JSON.stringify(requests.at(-1).draft)), { shape: "threshold_count", entity: { type: "player", name: "Liz Watson" }, measure: "gain", comparator: "<=", threshold: 0, grain: "match", seasons: { kind: "all_available" } });
assert.equal(domestic.elements.answerHeadline.textContent, "Zero count");
assert.equal(domestic.elements.summaryMatchCount.textContent, "0", "A zero result must remain visible.");
assert.match(textTree(domestic.elements.interpretationGrid), /<= 0/);
const beforeUnsupported = requests.length;
domestic.openBuilderModalUI({ shape: "comparison", subjects: ["Liz Watson", "Sam"], stat: "gain", seasons: [2023] });
await domestic.submitBuilderQuery();
assert.equal(requests.length, beforeUnsupported, "Unsupported builder shapes must not be sent as something else.");
domestic.openBuilderModalUI({ shape: "highest", subjects: ["Liz Watson"], stat: "gain", seasons: [2021, 2023] });
await domestic.submitBuilderQuery();
assert.equal(requests.length, beforeUnsupported, "Non-contiguous seasons must not become a range.");
domestic.openBuilderModalUI({ shape: "highest", subjects: ["Liz Watson"], stat: "gain", seasons: [2023] });
elements["builder-subject-search"].value = "Sam";
await domestic.submitBuilderQuery();
assert.equal(requests.length, beforeUnsupported, "An unselected search must not silently use the previous subject.");
elements["builder-subject-search"].value = "";
const originalFormQuerySelector = elements["builder-form"].querySelector;
elements["builder-form"].querySelector = (selector) => selector === '[name="filter-location"]' ? { checked: true } : new ElementStub();
await domestic.submitBuilderQuery();
assert.equal(requests.length, beforeUnsupported, "Unsupported filters must not be silently discarded.");
elements["builder-form"].querySelector = originalFormQuerySelector;

// An unexpected plan or stale response must never replace the displayed answer.
domestic.openBuilderModalUI({ shape: "highest", subjects: ["Liz Watson"], stat: "goalAssists", seasons: [2023] });
replies.push({ action: "answer", status: "supported", answer: "WRONG PLAN", parsed: recordParsed, plan: [{ shape: "match_record", entity: { type: "player", name: "Liz Watson" }, measure: "goalAssists", ranking: "highest", seasons: [2023], team_filter: { type: "team", name: "NSW Swifts" } }], summary: {}, rows: [] });
await domestic.submitBuilderQuery();
assert.notEqual(domestic.elements.answerHeadline.textContent, "WRONG PLAN");
assert.equal(elements["query-builder-modal"].open, true);
replies.push(new Error("network"));
await domestic.submitBuilderQuery();
assert.match(elements["builder-validation-errors"].textContent, /could not be completed/i);
assert.equal(elements["query-builder-modal"].open, true);
let resolveBuilder;
replies.push(new Promise((resolve) => { resolveBuilder = resolve; }));
const builderInFlight = domestic.submitBuilderQuery();
domestic.elements.questionInput.value = "A different question";
domestic.elements.questionInput.listeners.input();
resolveBuilder({ action: "answer", status: "supported", answer: "STALE BUILDER", parsed: recordParsed, summary: {}, rows: [] });
await builderInFlight;
assert.notEqual(domestic.elements.answerHeadline.textContent, "STALE BUILDER");
assert.equal(domestic.elements.questionInput.value, "A different question");
assert.ok(!JSON.stringify(events).includes("Liz Watson"));

// Exercise the international dynamic table, follow-up, and builder with the same DOM stubs.
const intlElements = Object.fromEntries(["query-form", "question-input", "query-status", "query-help", "query-results", "results-question", "results-content", "query-builder", "query-builder-content", "comparison-start", "comparison-panel", "comparison-form", "comparison-team-1", "comparison-team-2", "comparison-competition", "comparison-season", "comparison-aggregation", "comparison-status", "comparison-submit"].map((id) => [id, new ElementStub(id)]));
const synced = [];
const intlRequests = [];
const intlReplies = [];
const intlContext = {
  document: { ...documentStub, readyState: "complete", getElementById: (id) => intlElements[id] },
  window: {
    location: { hostname: "example.com" },
    NetballStatsUI: {
      postJson: async (path, body) => {
        intlRequests.push({ path, ...body });
        const reply = await intlReplies.shift();
        if (reply instanceof Error) throw reply;
        if (reply && (reply.action === "clarify" || reply.action === "builder" || body.continuation) && !Object.hasOwn(reply, "continuation")) reply.continuation = `international-secret-${intlRequests.length}`;
        if (reply && body.draft && reply.action === "answer" && !reply.plan) reply.plan = [body.draft];
        return reply;
      },
      formatNumber: (value) => value == null ? "--" : String(value),
      formatDate: (value) => value || "--",
      formatStatLabel: (value) => value || "--",
      syncResponsiveTable: (table) => synced.push(table),
      showElementStatus: (element, message) => { element.textContent = message; }, showElementLoadingStatus: () => {}
    },
    NetballStatsTelemetry: { trackEvent: (name, data) => events.push({ name, data }) }
  }, console
};
vm.createContext(intlContext);
const intlMocks = intlContext.window.NetballStatsUI;
vm.runInContext(configSource, intlContext);
intlContext.window.NetballStatsUI = { ...intlMocks, addEditableHandoff: intlContext.window.NetballStatsUI.addEditableHandoff, createAskContinuation: intlContext.window.NetballStatsUI.createAskContinuation };
const intlSource = readFileSync(path.join(process.cwd(), "assets", "international-query.js"), "utf8");
vm.runInContext(`${intlSource}\n;window.__hooks = { renderResult, renderBuilder, submitQuery, elements };`, intlContext);
const intl = intlContext.window.__hooks;
intl.renderResult("test", {
  status: "supported", answer: "25 matches.",
  parsed: { intent_type: "count", subject_type: "player", stat: "goalAssists", comparison: ">=", threshold: 10, team_filter: "Diamonds" },
  summary: { question_type: "threshold_count", match_count: 25 },
  rows: [{ player_name: "Liz Watson", team_name: "Diamonds", opponent: "England", season: 2023, local_start_time: "2023-08-01", competition_name: "World Cup", total_value: 10 }]
});
const intlText = textTree(intlElements["results-content"]);
for (const value of [">= 10", "Diamonds", "2023-08-01", "World Cup", "truncat"]) assert.match(intlText, new RegExp(value, "i"));
assert.equal(synced.length, 1, "Dynamic international tables must receive responsive labels.");
const intlTable = synced[0];
assert.deepEqual(intlTable.children[1].children[0].children.map((cell) => cell.textContent), ["Player", "Team", "Opponent", "Season", "Date", "Competition", "goalAssists"]);
assert.ok(intlTable.children[1].children[0].children.every((cell) => cell.scope === "col"));
intl.renderResult("test", {
  status: "supported", answer: "Highest score.",
  parsed: { intent_type: "record", subject_type: "team", stat: "points", ranking: "highest", competition: "World Cup" },
  scope: { seasons: [2023], coverage: "selected catalogues only" },
  summary: { question_type: "match_record", match_count: 1 },
  rows: [{ squad_name: "Diamonds", opponent: "England", season: 2023, local_start_time: "2023-08-06", competition_name: "World Cup", total_value: 61 }]
});
const teamText = textTree(intlElements["results-content"]);
for (const value of ["Diamonds", "England", "2023-08-06", "World Cup", "selected catalogues", "highest"]) assert.match(teamText, new RegExp(value, "i"));
assert.deepEqual(synced[1].children[1].children[0].children.map((cell) => cell.textContent), ["Team", "Opponent", "Season", "Date", "Competition", "points"]);
assert.doesNotMatch(teamText, /truncated/i);
intl.renderResult("test", { status: "supported", summary: { match_count: 0 }, rows: [] });
assert.match(textTree(intlElements["results-content"]), /No matching records/);
intlReplies.push({ action: "clarify", clarification: "Which stat?" }, { action: "builder", reason: "More detail needed", missing: ["opponent"], unresolved: ["scope"], builder_prefill: { subject: "Liz Watson", subjects: ["Liz Watson", "Sam"], team_filter: "Diamonds", opponent: { name: "England" }, seasons: [2021, 2023], season_window: { kind: "latest_available", count: 2 }, stat: "goalAssists", competition: "World Cup", ranking: "highest", filters: [{ operator: ">=", threshold: 10, stat: "goalAssists" }, { operator: "<", threshold: 3, stat: "gain" }], logical_operator: "AND", interpreted_plan: [{ shape: "comparison" }, { shape: "trend" }] } });
intl.elements.input.value = "How many times did Liz Watson reach 10?";
await intl.submitQuery(intl.elements.input.value);
assert.equal(intl.elements.input.value, "How many times did Liz Watson reach 10?");
followupForm = intlElements["results-content"].children.at(-1);
assert.equal(followupForm.children[0].textContent, "Your answer to the follow-up");
assert.equal(followupForm.children[1].focused, true);
followupForm.children[1].value = "goal assists";
await followupForm.listeners.submit({ preventDefault() {} });
assert.equal(intlRequests[1].question, "How many times did Liz Watson reach 10? goal assists");
assert.deepEqual(JSON.parse(JSON.stringify(intlRequests[0])), { path: "/ask", domain: "international", question: "How many times did Liz Watson reach 10?", clarification_used: false });
assert.deepEqual(JSON.parse(JSON.stringify(intlRequests[1])), { path: "/ask", domain: "international", question: "How many times did Liz Watson reach 10? goal assists", clarification_used: true, continuation: "international-secret-1" });
for (const value of ["Liz Watson", "Sam", "Diamonds", "England", "2021, 2023", "Latest 2", "World Cup", "highest", ">= 10", "< 3", "AND", "comparison", "trend"]) {
  assert.ok(textTree(intlElements["query-builder-content"]).includes(value), `Builder must retain ${value}.`);
}
const intlHandoff = intlElements["query-builder-content"].children.at(-1);
const intlHandoffQuestion = intlHandoff.children.find((child) => child.id === "international-builder-question");
assert.equal(intlHandoffQuestion.value, intlRequests[1].question);
const beforeIntlUnchanged = intlRequests.length;
await intlHandoff.listeners.submit({ preventDefault() {} });
assert.equal(intlRequests.length, beforeIntlUnchanged, "An unchanged handoff must not silently rerun.");
await intl.submitQuery(intl.elements.input.value);
assert.equal(intlRequests.length, beforeIntlUnchanged, "The international main form must not silently repeat a handoff.");
assert.ok(intlHandoff.children.find((child) => child.id === "international-builder-missing-0"));
assert.ok(intlHandoff.children.find((child) => child.id === "international-builder-missing-1"));
intlReplies.push({ action: "clarify", clarification: "Which stat?" }, { action: "answer", status: "supported", summary: {}, rows: [] });
intl.elements.input.value = "How many times did Liz Watson reach 10?";
await intl.submitQuery(intl.elements.input.value);
intl.elements.input.value = "Diamonds gain";
intl.elements.input.listeners.input();
await intl.submitQuery("Diamonds gain");
assert.equal(intlRequests[3].question, "Diamonds gain");
assert.equal(intlRequests[3].clarification_used, true);
intlReplies.push({ action: "clarify", clarification: "Which stat?" }, { action: "answer", status: "supported", summary: {}, rows: [] });
intl.elements.input.value = "How many times did Liz Watson reach 10?";
await intl.submitQuery(intl.elements.input.value);
intl.elements.input.value = "";
intl.elements.input.listeners.input();
intl.elements.input.value = "gain";
await intl.submitQuery("gain");
assert.equal(intlRequests[5].question, "gain");
assert.equal(intlRequests[5].clarification_used, true);
let resolveIntl;
intlReplies.push(new Promise((resolve) => { resolveIntl = resolve; }));
intl.elements.input.value = "A question";
const intlInFlight = intl.submitQuery("A question");
intl.elements.input.value = "";
intl.elements.input.listeners.input();
resolveIntl({ action: "clarify", clarification: "Stale clarification" });
await intlInFlight;
assert.doesNotMatch(textTree(intlElements["results-content"]), /Stale clarification/);
intlReplies.push({ action: "answer", status: "supported", summary: {}, rows: [] });
intl.elements.input.value = "gain";
await intl.submitQuery("gain");
assert.equal(intlRequests.at(-1).clarification_used, false);
assert.ok(!JSON.stringify(events).includes("Liz Watson"), "International questions must not reach telemetry.");
intlReplies.push({ action: "builder", missing: ["opponent"], unresolved: { season: "Choose a season" }, builder_prefill: { subject: "Liz Watson", stat: "gain" } },
  { action: "answer", status: "supported", summary: {}, rows: [] });
intl.elements.input.value = "Liz Watson gain";
await intl.submitQuery("Liz Watson gain");
const intlRetryForm = intlElements["query-builder-content"].children.at(-1);
assert.ok(textTree(intlRetryForm).includes("season: Choose a season"));
intlRetryForm.children.find((child) => child.id === "international-builder-missing-0").value = "against England";
await intlRetryForm.listeners.submit({ preventDefault() {} });
assert.equal(intlRequests.at(-1).path, "/ask");
assert.equal(intlRequests.at(-1).question, "Liz Watson gain against England");
assert.equal(intlRequests.at(-1).clarification_used, true);
assert.equal(intlRequests.at(-1).continuation, `international-secret-${intlRequests.length - 1}`);

// Standalone international comparisons never inherit a handoff, and verify the returned plan and filters.
const cf = intlElements;
cf["comparison-form"].reset = () => {
  for (const id of ["comparison-team-1", "comparison-team-2", "comparison-competition", "comparison-season"]) cf[id].value = "";
  cf["comparison-aggregation"].value = "total";
};
cf["comparison-start"].listeners.click();
assert.equal(cf["comparison-panel"].hidden, false);
assert.equal(cf["comparison-team-1"].focused, true);
Object.assign(cf["comparison-team-1"], { value: "Australian Diamonds" });
cf["comparison-team-2"].value = " australian diamonds ";
cf["comparison-competition"].value = "Netball World Cup";
cf["comparison-season"].value = "2023";
const beforeComparison = intlRequests.length;
await cf["comparison-form"].listeners.submit({ preventDefault() {} });
assert.equal(intlRequests.length, beforeComparison);
assert.match(cf["comparison-status"].textContent, /distinct/i);
cf["comparison-team-2"].value = "England";
cf["comparison-season"].value = "23";
await cf["comparison-form"].listeners.submit({ preventDefault() {} });
assert.equal(intlRequests.length, beforeComparison);
cf["comparison-season"].value = "2023";
cf["comparison-aggregation"].value = "average";
const comparisonDraft = { shape: "comparison", entities: [{ type: "team", name: "Australian Diamonds" }, { type: "team", name: "England" }], measure: "team_match_score", seasons: [2023], grain: "season", aggregation: "average", competition: "Netball World Cup" };
const comparisonAnswer = { action: "answer", status: "supported", answer: "Comparison ready", plan: [comparisonDraft], parsed: { intent_type: "comparison", subject_type: "team", subject_label: "Australian Diamonds vs England", stat: "points", seasons: [2023], competition: "Netball World Cup" }, scope: { domain: "international", seasons: [2023], competition: "Netball World Cup" }, summary: {}, seasonal_results: [], rows: [] };
intlReplies.push({ ...comparisonAnswer, plan: [{ ...comparisonDraft, opponent: { type: "team", name: "New Zealand" } }] });
await cf["comparison-form"].listeners.submit({ preventDefault() {} });
assert.notEqual(cf["results-content"].children[0]?.textContent, "Comparison ready");
assert.match(cf["comparison-status"].textContent, /could not confirm/i);
for (const changed of [
  { parsed: { ...comparisonAnswer.parsed, team_filter: "England" } },
  { parsed: { ...comparisonAnswer.parsed, aggregation: "total" } },
  { parsed: { ...comparisonAnswer.parsed, conditions: {} } },
  { scope: { ...comparisonAnswer.scope, competition: "Constellation Cup" } },
  { scope: { ...comparisonAnswer.scope, seasons: [2022] } },
  { plan: [{ ...comparisonDraft, entities: [...comparisonDraft.entities].reverse() }] },
  { plan: [{ ...comparisonDraft, aggregation: "total" }] },
  { plan: [{ ...comparisonDraft, unknown_filter: null }] }
]) {
  intlReplies.push({ ...comparisonAnswer, ...changed });
  await cf["comparison-form"].listeners.submit({ preventDefault() {} });
  assert.match(cf["comparison-status"].textContent, /could not confirm/i);
  assert.notEqual(cf["results-content"].children[0]?.textContent, "Comparison ready");
}
intlReplies.push(comparisonAnswer);
await cf["comparison-form"].listeners.submit({ preventDefault() {} });
assert.deepEqual(JSON.parse(JSON.stringify(intlRequests.at(-1))), { path: "/ask", domain: "international", draft: comparisonDraft });
assert.match(textTree(cf["results-content"]), /Comparison ready/);
assert.match(textTree(cf["results-content"]), /Compare by: Average per match/);
assert.equal(cf["comparison-panel"].hidden, true);
cf["comparison-start"].listeners.click();
cf["comparison-team-1"].value = "Australian Diamonds";
cf["comparison-team-2"].value = "England";
cf["comparison-competition"].value = "Netball World Cup";
cf["comparison-season"].value = "2023";
let resolveComparison;
intlReplies.push(new Promise((resolve) => { resolveComparison = resolve; }));
const comparisonInFlight = cf["comparison-form"].listeners.submit({ preventDefault() {} });
cf["comparison-team-2"].value = "New Zealand";
cf["comparison-form"].listeners.input();
resolveComparison({ ...comparisonAnswer, answer: "STALE COMPARISON" });
await comparisonInFlight;
assert.doesNotMatch(textTree(cf["results-content"]), /STALE COMPARISON/);
// Editing allows a fresh request immediately; an older completion cannot unlock or replace it.
cf["comparison-team-2"].value = "England";
cf["comparison-aggregation"].value = "average";
let resolveOld, resolveNew;
intlReplies.push(new Promise((resolve) => { resolveOld = resolve; }), new Promise((resolve) => { resolveNew = resolve; }));
const oldComparison = cf["comparison-form"].listeners.submit({ preventDefault() {} });
cf["comparison-form"].listeners.input();
const newComparison = cf["comparison-form"].listeners.submit({ preventDefault() {} });
resolveOld({ ...comparisonAnswer, answer: "OLD COMPARISON" });
await oldComparison;
assert.equal(cf["comparison-submit"].disabled, true);
assert.doesNotMatch(textTree(cf["results-content"]), /OLD COMPARISON/);
resolveNew(comparisonAnswer);
await newComparison;
assert.match(textTree(cf["results-content"]), /Comparison ready/);
cf["comparison-start"].listeners.click();
cf["comparison-team-1"].value = "Australian Diamonds";
cf["comparison-team-2"].value = "England";
cf["comparison-competition"].value = "Netball World Cup";
cf["comparison-season"].value = "2023";
intlReplies.push(new Error("network"));
await cf["comparison-form"].listeners.submit({ preventDefault() {} });
assert.match(cf["comparison-status"].textContent, /could not be completed/i);
// Starting a natural question invalidates a pending comparison without hiding the new answer.
cf["comparison-team-2"].value = "England";
intlReplies.push(new Promise((resolve) => { resolveComparison = resolve; }), { action: "answer", status: "supported", answer: "New natural answer", summary: {}, rows: [] });
const interruptedComparison = cf["comparison-form"].listeners.submit({ preventDefault() {} });
intl.elements.input.value = "A new question";
intl.elements.input.listeners.input();
await intl.submitQuery("A new question");
resolveComparison({ ...comparisonAnswer, answer: "STALE AFTER QUESTION" });
await interruptedComparison;
assert.match(textTree(cf["results-content"]), /New natural answer/);
assert.doesNotMatch(textTree(cf["results-content"]), /STALE AFTER QUESTION/);
assert.ok(!JSON.stringify(events).includes("Australian Diamonds"));

// An unavailable season is replaced, not added alongside the invalid year.
for (const [ui, queue, sent, content, status, run, clear] of [
  [domestic, replies, requests, domestic.elements.answerHeadline, elements["query-status"], (q) => domestic.runQuestion(q), () => domestic.elements.clearQuestion.listeners.click()],
  [intl, intlReplies, intlRequests, intlElements["results-content"], intlElements["query-status"], (q) => intl.submitQuery(q), () => intlElements["comparison-start"].listeners.click()]
]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const form = () => ui === domestic ? ui.elements.errorBannerActions.children.at(-1) : content.children.at(-1);
  const initial = "How many times did Liz Watson record at least 10 goal assists against England in 2035?";
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = initial;
  await run(initial);
  form().children[1].value = "2023";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, initial.replace("2035", "2023"));
  assert.equal(sent.at(-1).clarification_used, true);
  assert.equal(input.value, sent.at(-1).question);

  // A correction must not silently add an opponent or replace a numeric threshold.
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = initial;
  await run(initial);
  let beforeRejected = sent.length;
  form().children[1].value = "2023 against Swifts";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, beforeRejected);
  assert.equal(input.value, initial);
  form().children[1].value = "in the 2023 season";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, initial.replace("2035", "2023"));

  // A correction does not need extra room in an already full-length question.
  const longQuestion = "Liz Watson in 2035".padEnd(500, "?");
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = longQuestion;
  await run(longQuestion);
  assert.ok(form().children[1].maxLength >= 4);
  form().children[1].value = "2023";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, longQuestion.replace("2035", "2023"));

  // A failed continuation is not replayed, even from a detached form.
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" }, new Error("Network error"));
  input.value = initial;
  await run(initial);
  const failedForm = form();
  failedForm.children[1].value = "2023";
  await failedForm.listeners.submit({ preventDefault() {} });
  assert.equal(input.value, initial);
  const afterFailure = sent.length;
  await failedForm.listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, afterFailure);
  assert.match(status.textContent, /start a new question/i);

  // If the corrected question still needs work, the builder receives the revised text.
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" },
    { action: "builder", missing: ["opponent"], builder_prefill: {} });
  input.value = initial;
  await run(initial);
  form().children[1].value = "2023";
  await form().listeners.submit({ preventDefault() {} });
  const revised = initial.replace("2035", "2023");
  assert.equal(input.value, revised);
  if (ui === domestic) {
    assert.equal(dispatched.at(-1).detail.prefill.question, revised);
  } else {
    assert.equal(intlElements["query-builder-content"].children.at(-1).children.find((child) => child.id === "international-builder-question").value, revised);
  }

  const threshold = "Liz Watson recorded at least 2035 goal assists";
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" });
  input.value = threshold;
  await run(threshold);
  beforeRejected = sent.length;
  form().children[1].value = "2023";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, beforeRejected);
  assert.equal(input.value, threshold);
  assert.match(status.textContent, /edit.*original/i);
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" });
  input.value = "Liz Watson in 2035 goal assists";
  await run(input.value);
  beforeRejected = sent.length;
  form().children[1].value = "2023";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, beforeRejected, "A four-digit stat threshold is not a season.");

  // Do not guess which year or other filter to replace when the request is ambiguous.
  const ambiguous = "Liz Watson goal assists in 2023 and 2035 against England";
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" });
  input.value = ambiguous;
  await run(ambiguous);
  const before = sent.length;
  form().children[1].value = "2024";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, before);
  assert.match(status.textContent, /edit.*original/i);
  assert.equal(input.value, ambiguous);

  clear();
  queue.push({ action: "clarify", missing: ["measure"], clarification: "Which stat?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = "Liz Watson in 2023";
  await run(input.value);
  form().children[1].value = "goal assists";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, "Liz Watson in 2023 goal assists");

  // Editing the original continues the same question and its accumulated budget.
  queue.push({ action: "clarify", missing: ["season_not_in_archive"], clarification: "Which available season?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = initial;
  await run(initial);
  input.value = "Liz Watson gain in 2023";
  input.listeners.input();
  await run(input.value);
  assert.equal(sent.at(-1).question, "Liz Watson gain in 2023");
  assert.equal(sent.at(-1).clarification_used, true);
  assert.equal(sent.at(-1).continuation, `${ui === domestic ? "domestic" : "international"}-secret-${sent.length - 1}`);

  for (const [reason, expected] of [
    ["prediction_not_in_archive", /predict/i],
    ["not_evidence_backed_by_archive", /archive/i],
    ["future_fixture_prediction_not_in_archive", /predict/i],
    ["some_unknown_reason", /archive/i]
  ]) {
    queue.push({ action: "unsupported", status: "unsupported", reason });
    input.value = "A question outside the archive";
    await run(input.value);
    const visible = ui === domestic
      ? [content.textContent, ui.elements.answerMeta.textContent, textTree(ui.elements.queryState), status.textContent].join(" ")
      : [textTree(content), status.textContent].join(" ");
    assert.match(visible, expected);
    assert.doesNotMatch(visible, /prediction_not_in_archive|not_evidence_backed_by_archive|some_unknown_reason|builder/i);
  }
}

// Revised questions consume the clarification once; a subsequent handoff uses the rotated budget token.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const run = (question) => ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question);
  const original = "Watson gain in 2023";
  const revised = "Liz Watson gain in 2023";
  input.value = original;
  input.listeners.input();
  queue.push({ action: "clarify", missing: ["entity"], continuation: `${domain}-initial-budget`, query_budget: { used: 1, maximum: 3 } },
    { action: "builder", missing: ["scope"], builder_prefill: { domain }, continuation: `${domain}-next-budget`, query_budget: { used: 2, maximum: 3 } },
    { action: "answer", status: "supported", summary: {}, rows: [], query_budget: { used: 3, maximum: 3 } });
  await run(original);
  input.value = "";
  input.listeners.input();
  input.value = original;
  input.listeners.input();
  const before = sent.length;
  await run(original);
  assert.equal(sent.length, before, "Reverting the edit must not consume the clarification unchanged.");
  input.value = revised;
  input.listeners.input();
  await run(revised);
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { path: "/ask", domain, question: revised, clarification_used: true, continuation: `${domain}-initial-budget` });
  if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const form = (ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"]).children.at(-1);
  form.children.find((child) => child.id === `${domain}-builder-missing-0`).value = "against England";
  await form.listeners.submit({ preventDefault() {} });
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { path: "/ask", domain, question: `${revised} against England`, clarification_used: true, continuation: `${domain}-next-budget` });
}

// Editing during an in-flight clarification invalidates the response and cannot replay its bearer.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const run = (question) => ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question);
  input.value = "Watson gain";
  input.listeners.input();
  let finish;
  queue.push({ action: "clarify", missing: ["entity"], continuation: `${domain}-spent` }, new Promise((resolve) => { finish = resolve; }));
  await run(input.value);
  input.value = "Liz Watson gain";
  input.listeners.input();
  const pending = run(input.value);
  input.value = "Liz Watson gain in 2023";
  input.listeners.input();
  input.value = "Liz Watson gain";
  input.listeners.input();
  finish({ action: "answer", status: "supported", answer: "STALE CLARIFICATION ANSWER", continuation: `${domain}-late`, summary: {}, rows: [] });
  await pending;
  assert.match((ui === domestic ? elements["query-status"] : intlElements["query-status"]).textContent, /start a new question/i, "A late response must not erase the restart guidance.");
  const before = sent.length;
  await run(input.value);
  assert.equal(sent.length, before, "An invalidated continuation must not be sent again or restarted silently.");
  assert.doesNotMatch(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /STALE CLARIFICATION ANSWER/);
  assert.match((ui === domestic ? elements["query-status"] : intlElements["query-status"]).textContent, /start a new question/i);
  if (ui === domestic) ui.elements.clearQuestion.listeners.click();
  else intlElements["comparison-start"].listeners.click();
}

// Entity corrections identify the exact text to replace rather than appending another name.
for (const [ui, queue, sent, content, status, run] of [
  [domestic, replies, requests, domestic.elements.answerHeadline, elements["query-status"], (q) => domestic.runQuestion(q)],
  [intl, intlReplies, intlRequests, intlElements["results-content"], intlElements["query-status"], (q) => intl.submitQuery(q)]
]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const form = () => ui === domestic ? ui.elements.errorBannerActions.children.at(-1) : content.children.at(-1);
  const original = "How many times did Jane Doe record at least 10 gains against England in 2023?";
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = original;
  await run(original);
  const target = form().children.find((child) => child.id.endsWith("clarification-target"));
  assert.ok(target, "Entity correction must identify the original text to replace.");
  form().children[1].value = "Liz Watson";
  const before = sent.length;
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, before, "An unspecified entity span must not be appended.");
  assert.match(status.textContent, /edit.*original/i);
  target.value = "Jane Doe";
  form().children[1].value = "Jane Doe";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, before, "An identical replacement must not be sent.");
  form().children[1].value = "Liz Watson";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, original.replace("Jane Doe", "Liz Watson"));
  assert.equal(sent.at(-1).clarification_used, true);
  assert.equal(input.value, sent.at(-1).question);

  // A full candidate may contain the original alias.
  const alias = "What was Watson's highest gains in 2023?";
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = alias;
  await run(alias);
  form().children[1].value = "Liz Watson";
  form().children.find((child) => child.id.endsWith("clarification-target")).value = "Watson";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, alias.replace("Watson", "Liz Watson"));
  assert.equal(sent.at(-1).clarification_used, true);
  assert.equal(sent.at(-1).continuation, `${ui === domestic ? "domestic" : "international"}-secret-${sent.length - 1}`);

  // Possessive punctuation is retained in an explicit correction.
  const possessive = "What was Jane Doe's highest gains against England in 2023?";
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" },
    { action: "builder", missing: ["measure"], builder_prefill: {} });
  input.value = possessive;
  await run(possessive);
  form().children[1].value = "Liz Watson";
  form().children.find((child) => child.id.endsWith("clarification-target")).value = "Jane Doe";
  await form().listeners.submit({ preventDefault() {} });
  const revised = possessive.replace("Jane Doe", "Liz Watson");
  assert.equal(sent.at(-1).question, revised);
  assert.equal(input.value, revised);
  if (ui === domestic) {
    assert.equal(dispatched.at(-1).detail.prefill.question, revised);
  } else {
    assert.equal(intlElements["query-builder-content"].children.at(-1).children.find((child) => child.id.endsWith("builder-question")).value, revised);
  }

  // A named comparison target can be replaced without losing the other subject or seasons.
  const comparison = "Compare Alex Archer and Jane Doe in points across 2024 and 2025.";
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = comparison;
  await run(comparison);
  form().children[1].value = "Tahlia Turner";
  form().children.find((child) => child.id.endsWith("clarification-target")).value = "Jane Doe";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, comparison.replace("Jane Doe", "Tahlia Turner"));

  const ambiguous = "Compare Jane Doe and jane doe in points across 2024 and 2025.";
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" });
  input.value = ambiguous;
  await run(ambiguous);
  form().children[1].value = "Liz Watson";
  form().children.find((child) => child.id.endsWith("clarification-target")).value = "Jane Doe";
  const beforeAmbiguous = sent.length;
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, beforeAmbiguous, "Repeated spans must not be guessed.");
  assert.match(status.textContent, /edit.*original/i);
  assert.equal(input.value, ambiguous);

  // Partial words and absent names are not safe replacements either.
  for (const targetText of ["Jane", "missing"]) {
    form().children.find((child) => child.id.endsWith("clarification-target")).value = targetText;
    await form().listeners.submit({ preventDefault() {} });
    assert.equal(sent.length, beforeAmbiguous);
  }
  // Corrections can fit a full-length question but must not exceed the limit.
  const longQuestion = "Jane Doe gains ".padEnd(500, "?");
  queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = longQuestion;
  await run(longQuestion);
  form().children[1].value = "Longer Name";
  form().children.find((child) => child.id.endsWith("clarification-target")).value = "Jane Doe";
  const beforeLong = sent.length;
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, beforeLong);
  form().children[1].value = "Liz";
  await form().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, longQuestion.replace("Jane Doe", "Liz"));

  // A substring inside a single word, a hyphenated name, or an apostrophe name is not a span.
  for (const [question, partial] of [["Jane Doer gains", "Doe"], ["Jane-Doe gains", "Jane"], ["O'Connor gains", "O"]]) {
    queue.push({ action: "clarify", missing: ["entity"], clarification: "Which player?" });
    input.value = question;
    await run(question);
    form().children[1].value = "Liz Watson";
    form().children.find((child) => child.id.endsWith("clarification-target")).value = partial;
    const beforePartial = sent.length;
    await form().listeners.submit({ preventDefault() {} });
    assert.equal(sent.length, beforePartial);
  }
  input.value = "Compare Liz Watson and Jane Doe in points across 2024 and 2025.";
  input.listeners.input();
  queue.push({ action: "answer", status: "supported", summary: {}, rows: [] });
  await run(input.value);
  assert.equal(sent.at(-1).clarification_used, true);
  assert.equal(sent.at(-1).continuation, `${ui === domestic ? "domestic" : "international"}-secret-${sent.length - 1}`);
}

// A revised question and a structured handoff cannot spend the same token concurrently.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const run = (question) => ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question);
  for (const kind of ["run", "new"]) {
    const question = "What is Liz Watson's highest gains in a single match in 2023?";
    const plan = { domain, shape: "match_record", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "gain", ranking: "highest", seasons: [2023] };
    const prefill = { domain, question, shape: "highest", subject_type: "player", subject: "Liz Watson", subjects: ["Liz Watson"], stat: "gain", seasons: [2023], ranking: "highest", interpreted: plan };
    input.value = question;
    input.listeners.input();
    queue.push({ action: "builder", builder_prefill: prefill, query_budget: { used: 1, maximum: 3 } });
    await run(question);
    if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
    const form = (ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"]).children.at(-1);
    const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
    const originalField = form.children.find((child) => child.id === `${domain}-builder-question`);
    let finish;
    queue.push(new Promise((resolve) => { finish = resolve; }));
    const pending = field(kind).listeners.click();
    const before = sent.length;
    originalField.value = `${question} against England`;
    await form.listeners.submit({ preventDefault() {} });
    assert.equal(sent.length, before, "A revised question must wait for the in-flight field request.");
    assert.equal(input.value, question, "A blocked revised question must not replace the main input.");
    finish({ action: "answer", status: "supported", query_budget: { used: 2, maximum: 3 }, continuation: `${domain}-rotated`, summary: {}, rows: [] });
    await pending;
    let finishRevised;
    queue.push(new Promise((resolve) => { finishRevised = resolve; }));
    const revisedPending = form.listeners.submit({ preventDefault() {} });
    assert.equal(sent.at(-1).question, `${question} against England`);
    assert.equal(sent.at(-1).clarification_used, true);
    assert.equal(sent.at(-1).continuation, `${domain}-rotated`);
    const afterRevised = sent.length;
    await field("new").listeners.click();
    assert.equal(sent.length, afterRevised, "A stale handoff cannot start a fresh query while the revised question runs.");
    finishRevised({ action: "answer", status: "supported", answer: "Revised answer", query_budget: { used: 3, maximum: 3 }, summary: {}, rows: [] });
    await revisedPending;
  }
}

// A clarification returned by structured fields retains its candidates and continuation.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const question = "What is Liz Watson's highest gains in a single match in 2023?";
  const plan = { domain, shape: "match_record", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "gain", ranking: "highest", seasons: [2023] };
  const prefill = { domain, question, shape: "highest", subject_type: "player", subject: "Liz Watson", subjects: ["Liz Watson"], stat: "gain", seasons: [2023], ranking: "highest", interpreted: plan };
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  input.value = question;
  input.listeners.input();
  queue.push({ action: "builder", builder_prefill: prefill },
    { action: "clarify", clarification: "Which player?", missing: ["entity"], candidates: [{ name: "Liz Watson" }], continuation: `${domain}-candidate` },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  await (ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question));
  if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const form = (ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"]).children.at(-1);
  form.children.find((child) => child.id === `${domain}-handoff-subject`).value = "Watson";
  await form.children.find((child) => child.id === `${domain}-handoff-run`).listeners.click();
  const content = ui === domestic ? ui.elements.errorBannerActions : intlElements["results-content"];
  assert.match(textTree(content), /Possible matches: Liz Watson/);
  const followup = content.children.at(-1);
  followup.children[1].value = "Liz Watson";
  followup.children.find((child) => child.id.endsWith("clarification-target")).value = "Watson";
  await followup.listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, question);
  assert.equal(sent.at(-1).continuation, `${domain}-candidate`);
  assert.equal(sent.at(-1).clarification_used, true);
}

// Structured handoffs must send edited fields, not just the original text.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const question = "How many times did Liz Watson record >= 10 goal assists in a match in 2023 against England?";
  const plan = { domain, shape: "threshold_count", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "goalAssists", ranking: "highest", seasons: [2023], comparator: ">=", threshold: 10, grain: "match", opponent: { type: "team", id: 2, name: "England" } };
  const prefill = { domain, question, shape: "count", subject_type: "player", subjects: ["Liz Watson"], subject: "Liz Watson", stat: "goalAssists", seasons: [2023], ranking: "highest", opponent: plan.opponent, filters: [{ stat: "goalAssists", operator: ">=", threshold: 10 }], interpreted: plan };
  queue.push({ action: "builder", builder_prefill: prefill });
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  input.value = question;
  await (ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question));
  if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const root = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
  const form = root.children.at(-1);
  const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
  assert.equal(field("subject").value, "Liz Watson");
  assert.equal(field("measure").value, "goalAssists");
  assert.equal(field("measure").children.find((option) => option.value === "goalAssists").textContent, domain === "domestic" ? "Goal Assists" : "goalAssists");
  assert.equal(field("seasons").value, "2023");
  assert.equal(field("comparator").value, ">=");
  field("subject").value = "Sam Smith";
  field("measure").value = "intercepts";
  field("seasons").value = "2021, 2023";
  field("comparator").value = "<";
  field("threshold").value = "0";
  field("opponent").value = "Jamaica";
  if (domain === "international") field("competition").value = "Netball World Cup";
  const button = form.children.find((child) => child.id === `${domain}-handoff-run`);
  const before = sent.length;
  field("threshold").value = "-1";
  await button.listeners.click();
  assert.equal(sent.length, before, "Invalid thresholds must not be sent.");
  field("threshold").value = "0";
  field("subject").value = '<img src=x onerror=alert(1)>';
  await button.listeners.click();
  assert.equal(sent.length, before, "Markup cannot enter a generated query.");
  field("subject").value = "Sam Smith";
  const originalField = form.children.find((child) => child.id === `${domain}-builder-question`);
  originalField.value += " changed";
  await button.listeners.click();
  assert.equal(sent.length, before, "Question edits cannot be silently ignored.");
  originalField.value = question;
  field("seasons").value = "2021, 2021";
  await button.listeners.click();
  assert.equal(sent.length, before, "Duplicate seasons must be rejected.");
  field("seasons").value = "2021, 2023";
  const expected = { intent_type: "count", subject_type: "player", player_name: "Sam Smith", stat: "intercepts", seasons: [2021, 2023], comparison: "<", threshold: 0, opponent_name: "Jamaica", competition: domain === "international" ? "Netball World Cup" : null };
  for (const mismatch of [{ comparison: ">=" }, { seasons: [2023] }, { opponent_name: null }, { player_name: "Other" }, { stat: "gain" }, { team_filter: "Diamonds" }, ...(domain === "international" ? [{ competition: null }] : [])]) {
    queue.push({ action: "answer", status: "supported", parsed: { ...expected, ...mismatch }, answer: "WRONG ANSWER", summary: {}, rows: [] });
    await button.listeners.click();
    assert.match(textTree(form), /could not confirm all edited fields/i);
    assert.doesNotMatch(textTree(root), /WRONG ANSWER/, "A mismatched interpretation must never be shown.");
  }
  let finish;
  queue.push(new Promise((resolve) => { finish = resolve; }));
  const inFlight = button.listeners.click();
  field("threshold").value = "1";
  finish({ action: "answer", status: "supported", answer: "STALE ANSWER", parsed: { intent_type: "count", subject_type: "player", player_name: "Sam Smith", stat: "intercepts", seasons: [2021, 2023], comparison: "<", threshold: 0, opponent_name: "Jamaica", competition: domain === "international" ? "Netball World Cup" : null }, summary: {}, rows: [] });
  await inFlight;
  assert.match(textTree(form), /changed while checking/i);
  assert.doesNotMatch(textTree(root), /STALE ANSWER/);
  field("threshold").value = "0";
  queue.push({ action: "answer", status: "supported", parsed: { intent_type: "count", subject_type: "player", player_name: "Sam Smith", stat: "intercepts", seasons: [2021, 2023], comparison: "<", threshold: 0, opponent_name: "Jamaica", competition: domain === "international" ? "Netball World Cup" : null }, summary: {}, rows: [] });
  await button.listeners.click();
  assert.equal(sent.at(-1).path, "/ask");
  assert.equal(sent.at(-1).domain, domain);
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { path: "/ask", domain, continuation: `${domain}-secret-${sent.length - 1}`, draft: {
    shape: "threshold_count", entity: { type: "player", name: "Sam Smith" }, measure: "intercepts", seasons: [2021, 2023], comparator: "<", threshold: 0, grain: "match", opponent: { type: "team", name: "Jamaica" }, ...(domain === "international" ? { competition: "Netball World Cup" } : {})
  } });
  assert.match(input.value, /Sam Smith record < 0 intercepts/);
}

// A response belongs to its exact handoff, not a later one with the same question.
for (const [ui, queue, domain] of [[domestic, replies, "domestic"], [intl, intlReplies, "international"]]) {
  const question = "What is Liz Watson's highest gains in a single match in 2023?";
  const plan = { domain, shape: "match_record", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "gain", ranking: "highest", seasons: [2023] };
  const prefill = { domain, question, shape: "highest", subject_type: "player", subjects: ["Liz Watson"], subject: "Liz Watson", stat: "gain", seasons: [2023], ranking: "highest", interpreted: plan };
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const result = { action: "answer", status: "supported", answer: "STALE HANDOFF ANSWER", parsed: { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "gain", ranking: "lowest", seasons: [2023] }, summary: {}, rows: [] };
  const open = async () => {
    queue.push({ action: "builder", builder_prefill: prefill });
    input.value = question;
    await (ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question));
    if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
    return (ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"]).children.at(-1);
  };
  let form = await open();
  const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
  field("ranking").value = "lowest";
  let finish;
  queue.push(new Promise((resolve) => { finish = resolve; }));
  let pending = field("run").listeners.click();
  // Closing and reopening with the same question must not make the old response current again.
  if (ui === domestic) {
    elements["query-builder-modal"].listeners.keydown({ key: "Escape" });
    ui.openBuilderModalUI(prefill);
    form = elements["query-builder-modal"].children.at(-1).children.at(-1);
  } else {
    intl.renderResult("other", { status: "supported", summary: {}, rows: [] });
    // Reopen a new instance without issuing another request.
    intl.renderBuilder(question, { builder_prefill: prefill });
    form = intlElements["query-builder-content"].children.at(-1);
  }
  finish(result);
  await pending;
  assert.equal(input.value, question, "A superseded handoff must not replace the main question.");
  assert.equal(ui === domestic ? elements["query-builder-modal"].open : !intlElements["query-builder"].hidden, true, "A stale response must not close the new handoff.");
  assert.doesNotMatch(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /STALE HANDOFF ANSWER/);

  // Editing and restoring a field still invalidates the response.
  field("ranking").value = "lowest";
  queue.push(new Promise((resolve) => { finish = resolve; }));
  pending = field("run").listeners.click();
  field("ranking").value = "highest";
  form.listeners.change?.();
  field("ranking").value = "lowest";
  form.listeners.change?.();
  finish(result);
  await pending;
  assert.equal(input.value, question, "Changed then restored fields cannot accept an old response.");
  assert.match(textTree(form), /changed while checking/i);

  // A rotated token permits a fresh run after stale fields.
  queue.push({ ...result, answer: "FRESH HANDOFF ANSWER" });
  await field("run").listeners.click();
  assert.match(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /FRESH HANDOFF ANSWER/);

  form = await open();
  field("ranking").value = "lowest";
  let fail;
  queue.push(new Promise((_resolve, reject) => { fail = reject; }));
  pending = field("run").listeners.click();
  fail(new Error("expired or replayed"));
  await pending;
  assert.match(textTree(form), /start a new question/i);
  const count = ui === domestic ? requests.length : intlRequests.length;
  await field("run").listeners.click();
  assert.equal(ui === domestic ? requests.length : intlRequests.length, count, "Failed tokens cannot be retried.");
  queue.push({ action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = "Reset";
  await (ui === domestic ? ui.runQuestion("Reset") : ui.submitQuery("Reset"));
  form = await open();
  field("ranking").value = "lowest";
  queue.push(new Promise((resolve) => { finish = resolve; }), { action: "answer", status: "supported", answer: "NEW QUESTION ANSWER", summary: {}, rows: [] });
  pending = field("run").listeners.click();
  if (ui === domestic) elements["query-builder-modal"].listeners.keydown({ key: "Escape" });
  input.value = "A new question";
  input.listeners.input();
  await (ui === domestic ? ui.runQuestion(input.value) : ui.submitQuery(input.value));
  finish(result);
  await pending;
  assert.equal(input.value, "A new question");
  assert.match(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /NEW QUESTION ANSWER/);
}

// A late response cannot replace a newer question's bearer.
{
  let finishOld;
  const sent = [];
  const manager = context.window.NetballStatsUI.createAskContinuation(async (_path, body) => {
    sent.push(body);
    if (body.question === "old") return new Promise((resolve) => { finishOld = resolve; });
    if (body.question === "new") return { action: "clarify", continuation: "new-secret" };
    return { action: "answer" };
  });
  const old = manager.send({ domain: "domestic", question: "old", clarification_used: false });
  await manager.send({ domain: "domestic", question: "new", clarification_used: false });
  finishOld({ action: "clarify", continuation: "old-secret" });
  await old;
  await manager.send({ domain: "domestic", question: "new gain", clarification_used: true }, true);
  assert.equal(sent.at(-1).continuation, "new-secret");
  await assert.rejects(manager.send({ domain: "domestic", question: "retry", clarification_used: true }, true), /start a new question/i);
  assert.equal(sent.length, 3);
}

// Missing tokens fail closed; rotation follows the server across clarification and handoff.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const run = (q) => ui === domestic ? ui.runQuestion(q) : ui.submitQuery(q);
  const followup = () => ui === domestic ? ui.elements.errorBannerActions.children.at(-1) : intlElements["results-content"].children.at(-1);
  input.value = "Missing token";
  queue.push({ action: "clarify", clarification: "Which stat?", continuation: null });
  await run(input.value);
  const form = followup();
  form.children[1].value = "gain";
  const before = sent.length;
  await form.listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, before, "A missing bearer must not become an independent request.");
  assert.match((ui === domestic ? elements["query-status"] : intlElements["query-status"]).textContent, /start a new question/i);

  input.value = "Rotate token";
  queue.push({ action: "clarify", clarification: "Which stat?", continuation: `${domain}-first-bearer` },
    { action: "builder", missing: ["scope"], builder_prefill: {}, continuation: `${domain}-rotated-bearer` },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  await run(input.value);
  followup().children[1].value = "gain";
  await followup().listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).continuation, `${domain}-first-bearer`);
  if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const root = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
  const handoff = root.children.at(-1);
  handoff.children.find((child) => child.id === `${domain}-builder-missing-0`).value = "in 2023";
  await handoff.listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).continuation, `${domain}-rotated-bearer`);
  assert.equal(sent.at(-1).clarification_used, true);
}
assert.doesNotMatch(JSON.stringify(events), /(?:domestic|international)-(?:secret|first-bearer|rotated-bearer)/);

// The API's real second clarification handoff has a partial plan and an invalid year.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const question = "How many times did Liz Watson record at least 10 goal assists in a match in 2035?";
  const prefill = { domain, question, shape: null, subject_type: "player", subjects: ["Liz Watson"], subject: "Liz Watson", stat: "goalAssists", seasons: null, filters: [], interpreted: { domain, entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "goalAssists" } };
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  queue.push({ action: "builder", missing: ["season_not_in_archive"], builder_prefill: prefill });
  input.value = question;
  await (ui === domestic ? ui.runQuestion(question) : ui.submitQuery(question));
  if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const root = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
  const form = root.children.at(-1);
  const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
  assert.equal(field("seasons").value, "2035");
  assert.equal(field("comparator").value, ">=");
  field("seasons").value = "2023";
  queue.push({ action: "answer", status: "supported", parsed: { intent_type: "count", subject_type: "player", player_name: "Liz Watson", stat: "goalAssists", comparison: ">=", threshold: 10, seasons: [2023] }, summary: {}, rows: [] });
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), { shape: "threshold_count", entity: { type: "player", name: "Liz Watson" }, measure: "goalAssists", seasons: [2023], comparator: ">=", threshold: 10, grain: "match" });
}

// Group thresholds require a new explicit season and preserve only represented constraints.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const question = "Which players had at least 8 gains in 2035?";
  const plan = { domain, shape: "threshold_count", entity: { type: "players" }, measure: "gain", comparator: ">=", threshold: 8, ranking: "highest", seasons: [], grain: "match" };
  const prefill = { domain, question, shape: "list", subject_type: "players", subjects: [], subject: null, stat: "gain", seasons: [], ranking: "highest", filters: [{ stat: "gain", operator: ">=", threshold: 8 }], interpreted: plan };
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const open = async (item, missing = ["season_not_in_archive"], unresolved = []) => {
    queue.push({ action: "answer", status: "supported", summary: {}, rows: [] });
    input.value = "Reset group handoff";
    await (ui === domestic ? ui.runQuestion(input.value) : ui.submitQuery(input.value));
    queue.push({ action: "builder", missing, unresolved, builder_prefill: item });
    input.value = item.question;
    await (ui === domestic ? ui.runQuestion(input.value) : ui.submitQuery(input.value));
    if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
    return (ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"]).children.at(-1);
  };
  let form = await open(prefill);
  const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
  assert.equal(field("subject"), undefined);
  assert.equal(field("opponent"), undefined);
  assert.equal(field("measure").value, "gain");
  assert.equal(field("comparator").value, ">=");
  assert.equal(field("threshold").value, "8");
  assert.equal(field("seasons").value, "");
  assert.equal(field("seasons").required, true);
  let before = sent.length;
  await field("run").listeners.click();
  assert.equal(sent.length, before, "A missing season must not become all-time.");
  assert.match(textTree(form), /choose seasons/i);
  field("seasons").value = "2025, 2025";
  await field("run").listeners.click();
  assert.equal(sent.length, before, "Duplicate seasons must not be sent.");
  field("measure").value = "intercepts";
  field("comparator").value = ">";
  field("threshold").value = "4";
  field("seasons").value = "2025";
  const draft = { shape: "threshold_count", entity: { type: "players" }, measure: "intercepts", comparator: ">", threshold: 4, grain: "match", seasons: [2025] };
  const canonical = { ...draft, grain: "player_match" };
  const parsed = { intent_type: "count", subject_type: "player", stat: "intercepts", comparison: ">", threshold: 4, seasons: [2025] };
  const answer = { action: "answer", status: "supported", answer: "GROUP ANSWER", plan: [canonical], parsed, scope: { domain, seasons: [2025], team: null, opponent: null, competition: null }, summary: {}, rows: [] };
  for (const mismatch of [
    { plan: [{ ...canonical, grain: "match" }] }, { plan: [{ ...canonical, comparator: ">=" }] },
    { plan: [{ ...canonical, extra: null }] }, { plan: [{ ...canonical, entity: { type: "players", team: "Hawks" } }] },
    { scope: null }, { scope: { ...answer.scope, seasons: [2024] } }, { scope: { ...answer.scope, team: "Hawks" } },
    { scope: { ...answer.scope, unknown: null } }, { parsed: { ...parsed, seasons: [2024] } },
    { parsed: { ...parsed, comparison: ">=" } }, { parsed: { ...parsed, player_name: "Alex" } }
  ]) {
    queue.push({ ...answer, ...mismatch, answer: "WRONG GROUP ANSWER" });
    await field("run").listeners.click();
    assert.match(textTree(form), /could not confirm/i);
    assert.doesNotMatch(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /WRONG GROUP ANSWER/);
  }
  let finish;
  queue.push(new Promise((resolve) => { finish = resolve; }));
  const pending = field("run").listeners.click();
  field("seasons").value = "2024";
  form.listeners.input?.();
  finish({ ...answer, answer: "STALE GROUP ANSWER" });
  await pending;
  assert.match(textTree(form), /changed while checking/i);
  assert.doesNotMatch(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /STALE GROUP ANSWER/);
  field("seasons").value = "2025";
  queue.push(answer);
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), draft);
  assert.equal(sent.at(-1).domain, domain);
  assert.equal(sent.at(-1).question, undefined);
  assert.match(ui === domestic ? ui.elements.answerHeadline.textContent : textTree(intlElements["results-content"]), /GROUP ANSWER/);
  assert.doesNotMatch(JSON.stringify(events), /Which players had at least 8 gains/);

  for (const [invalid, missing, unresolved] of [
    [{ ...prefill, question: "Which players had at least 8 gains in 2035 at home?" }],
    [{ ...prefill, question: "Which players had at least 8 gains in 2035 against Hawks?" }],
    [{ ...prefill, filters: [...prefill.filters, { stat: "intercepts", operator: ">=", threshold: 2 }] }],
    [{ ...prefill, filters: [{ ...prefill.filters[0], position: "GK" }] }],
    [{ ...prefill, interpreted: { ...plan, team_filter: { name: "Hawks" } } }],
    [{ ...prefill, interpreted: { ...plan, conditions: [{ measure: "gain", comparator: ">=", threshold: 8 }] } }],
    [{ ...prefill, interpreted: { ...plan, seasons: [2023] } }],
    [{ ...prefill, interpreted: { ...plan, comparator: "<" } }],
    [{ ...prefill, interpreted: { ...plan, unknown: null } }],
    [{ ...prefill, unknown: null }],
    [{ ...prefill, interpreted: { ...plan, entity: { type: "players", position: "GK" } } }],
    [prefill, ["season_not_in_archive", "opponent"]], [prefill, ["season_not_in_archive"], ["wording"]]
  ]) {
    form = await open(invalid, missing, unresolved);
    assert.equal(form.children.some((child) => child.id === `${domain}-handoff-run`), false);
    assert.match(textTree(form), /reference only/i);
    assert.ok(form.children.some((child) => child.id === `${domain}-builder-question`));
  }
}

// International score comparison handoffs retain their competition and require explicit choices.
{
  const question = "Compare Australian Diamonds and England match scores in the 2035 Netball World Cup?";
  const entities = [{ type: "team", id: 1, name: "Australian Diamonds" }, { type: "team", id: 2, name: "England" }];
  const plan = { domain: "international", shape: "comparison", entity: entities[0], entities, measure: "team_match_score", ranking: "highest", seasons: [], grain: "season", competition: "Netball World Cup" };
  const prefill = { domain: "international", question, shape: "comparison", subject_type: "team", subject: entities[0].name, subjects: entities.map((e) => e.name), stat: "points", seasons: [], ranking: "highest", filters: [], competition: plan.competition, missing: ["season_not_in_archive"], unresolved: [], candidates: [], interpreted: plan };
  const draft = { shape: "comparison", entities: entities.map(({ type, name }) => ({ type, name })), measure: "team_match_score", seasons: [2023], grain: "season", aggregation: "total", competition: plan.competition };
  const parsed = { intent_type: "comparison", subject_type: "team", subject_label: "Australian Diamonds vs England", stat: "points", seasons: [2023], competition: draft.competition };
  const scope = { domain: "international", seasons: [2023], competition: draft.competition, coverage: "archive" };
  const rows = entities.map((e, i) => ({ squad_id: e.id, squad_name: e.name, season: 2023, match_id: 5001, competition_name: draft.competition, total_value: 60 - i, measure: draft.measure }));
  const seasonal_results = entities.map((e, i) => ({ entity_id: e.id, entity_name: e.name, season: 2023, total_value: 60 - i, matches_played: 1, average_per_match: 60 - i }));
  const answer = { action: "answer", status: "supported", answer: "TEAM ANSWER", plan: [draft], parsed, scope, rows, seasonal_results, summary: { question_type: "comparison", match_count: 2, evidence_count: 2, evidence_truncated: false }, query_budget: { used: 2, maximum: 3 } };
  let response, sent = [], shown = [], current = true, generation = 0;
  const open = (item) => {
    const form = new ElementStub();
    const original = new ElementStub("international-builder-question"); original.value = item.question; form.appendChild(original);
    context.window.NetballStatsUI.addEditableHandoff(form, item, "international", (q, result) => shown.push({ q, result }), () => current,
      { sendDraft: async (body) => { sent.push(body); return await response; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => generation });
    return form;
  };
  let form = open(prefill);
  const field = (name) => form.children.find((child) => child.id === `international-handoff-${name}`);
  assert.equal(field("subject-1").value, entities[0].name);
  assert.equal(field("subject-2").value, entities[1].name);
  assert.equal(field("competition").value, draft.competition);
  assert.equal(field("competition").required, true);
  assert.equal(field("seasons").value, "");
  assert.equal(field("seasons").required, true);
  assert.equal(field("aggregation").value, "");
  assert.equal(field("aggregation").required, true);
  await field("run").listeners.click();
  field("seasons").value = "2023, 2024"; field("aggregation").value = "total";
  await field("run").listeners.click();
  field("seasons").value = "2023"; field("competition").value = "";
  await field("run").listeners.click();
  field("competition").value = draft.competition; field("subject-2").value = "australian diamonds";
  await field("run").listeners.click();
  field("subject-2").value = "England"; form.children[0].value += " ";
  await field("run").listeners.click(); form.children[0].value = question;
  assert.equal(sent.length, 0);
  for (const mismatch of [
    { plan: [{ ...draft, extra: null }] }, { plan: [{ ...draft, competition: "Other" }] }, { plan: [{ ...draft, seasons: [2024] }] },
    { plan: [{ ...draft, entities: [...draft.entities].reverse() }] }, { plan: [{ ...draft, aggregation: "average" }] },
    { parsed: { ...parsed, team_filter: "England" } }, { parsed: { ...parsed, hidden: null } }, { parsed: { ...parsed, competition: "Other" } },
    { scope: { ...scope, opponent: "England" } }, { scope: { ...scope, competition: "Other" } }, { scope: { ...scope, seasons: [2024] } }, { scope: { ...scope, season_range: "2024–2024" } }, { scope: { ...scope, hidden: null } },
    { rows: [{ ...rows[0], competition_name: "Other" }] }, { rows: [{ ...rows[0], season: 2024 }] }, { rows: [{ ...rows[0], squad_name: "Other" }] },
    { rows: [{ ...rows[0], total_value: 1 }, rows[1]] }, { rows: [rows[0], rows[0]] },
    { seasonal_results: [{ ...seasonal_results[0], season: 2024 }] }, { seasonal_results: [{ ...seasonal_results[0], average_per_match: 2 }] },
    { summary: { ...answer.summary, evidence_count: 1 } }, { query_budget: { used: 4, maximum: 3 } }
  ]) {
    response = { ...answer, ...mismatch };
    await field("run").listeners.click();
    assert.match(textTree(form), /could not confirm/i);
    assert.equal(shown.length, 0);
  }
  let finish;
  response = new Promise((resolve) => { finish = resolve; });
  const pending = field("run").listeners.click();
  field("seasons").value = "2024"; form.listeners.input(); field("seasons").value = "2023"; form.listeners.input();
  finish(answer); await pending; assert.equal(shown.length, 0);
  response = new Promise((resolve) => { finish = resolve; });
  const superseded = field("run").listeners.click(); current = false; generation++; finish(answer); await superseded;
  assert.equal(shown.length, 0); current = true;
  response = answer; await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain: "international", draft });
  assert.equal(shown.length, 1);
  assert.equal(shown[0].result.parsed.aggregation, "total");
  field("subject-1").value = "England"; field("subject-2").value = "Australian Diamonds";
  field("competition").value = "Constellation Cup"; field("aggregation").value = "average";
  const edited = { ...draft, entities: [...draft.entities].reverse(), competition: "Constellation Cup", aggregation: "average" };
  response = { ...answer, plan: [edited], parsed: { ...parsed, subject_label: "England vs Australian Diamonds", competition: edited.competition },
    scope: { ...scope, competition: edited.competition }, rows: rows.map((row) => ({ ...row, competition_name: edited.competition })) };
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain: "international", draft: edited });
  assert.equal(shown.length, 2);
  assert.equal(shown[1].result.parsed.aggregation, "average");
  for (const invalid of [
    { ...prefill, question: question.replace("?", " at home?") }, { ...prefill, question: question.replace("2035", "2035 and 2024") },
    { ...prefill, question: question.replace("match scores", "average match scores") }, { ...prefill, extra: null },
    { ...prefill, competition: "Other" }, { ...prefill, filters: [{ stat: "gain" }] }, { ...prefill, missing: ["season_not_in_archive", "opponent"] },
    { ...prefill, unresolved: ["scope"] }, { ...prefill, subjects: [entities[0].name, entities[0].name] },
    { ...prefill, scope: "" }, { ...prefill, interpreted: { ...plan, extra: null } }, { ...prefill, interpreted: { ...plan, opponent: entities[1] } },
    { ...prefill, interpreted: { ...plan, conditions: [{ measure: "gain" }] } }, { ...prefill, interpreted: { ...plan, threshold: "" } },
    { ...prefill, interpreted: { ...plan, seasons: [2023] } }, { ...prefill, interpreted: { ...plan, aggregation: "total" } },
    { ...prefill, interpreted: { ...plan, entities: [entities[0], { ...entities[1], id: 1 }] } }
  ]) {
    form = open(invalid); assert.equal(field("run"), undefined); assert.match(textTree(form), /reference only/i);
  }
  form = open({ ...prefill, question: question.replace("match scores", "average match scores"), interpreted: { ...plan, aggregation: "average" } });
  assert.equal(field("aggregation").value, "average");
}

// Domestic two-player seasonal comparison handoffs are deliberately narrow.
{
  const question = "Compare Alex Archer and Tahlia Turner on intercepts in 2035?";
  const entities = [{ type: "player", id: 1, name: "Alex Archer" }, { type: "player", id: 2, name: "Tahlia Turner" }];
  const plan = { domain: "domestic", shape: "comparison", entity: entities[0], entities, measure: "intercepts", ranking: "highest", seasons: [], grain: "season" };
  const prefill = { domain: "domestic", question, shape: "comparison", subject_type: "player", subjects: entities.map((e) => e.name), subject: entities[0].name, stat: "intercepts", seasons: [], ranking: "highest", filters: [], missing: ["season_not_in_archive"], unresolved: [], candidates: [], interpreted: plan };
  const draft = { shape: "comparison", entities: entities.map(({ type, name }) => ({ type, name })), measure: "intercepts", seasons: [2025], grain: "season", aggregation: "total" };
  const parsed = { intent_type: "comparison", subject_type: "player", player_name: "Alex Archer", subject_label: "Alex Archer vs Tahlia Turner", stat: "intercepts", seasons: [2025], ranking: null, comparison: null, threshold: null, team_filter: null, opponent_name: null, competition: null };
  const scope = { domain: "domestic", seasons: [2025], season_range: "2025–2025", team: null, opponent: null, competition: null, coverage: "archive" };
  const rows = entities.map((e, i) => ({ player_id: e.id, player_name: e.name, season: 2025, match_id: 5001, total_value: 9 - i, measure: "intercepts" }));
  const seasonal_results = entities.map((e, i) => ({ entity_id: e.id, entity_name: e.name, season: 2025, total_value: 9 - i, matches_played: 1, average_per_match: 9 - i }));
  const answer = { action: "answer", status: "supported", answer: "COMPARISON ANSWER", plan: [draft], parsed, scope, rows, seasonal_results, summary: { question_type: "comparison", match_count: 2, evidence_count: 2, evidence_truncated: false }, query_budget: { used: 2, maximum: 3 } };
  let response, sent = [], shown = [], current = true, inputGeneration = 0;
  const open = (item) => {
    const form = new ElementStub();
    const original = new ElementStub("domestic-builder-question"); original.value = item.question; form.appendChild(original);
    context.window.NetballStatsUI.addEditableHandoff(form, item, "domestic", (q, result) => shown.push({ q, result }), () => current,
      { sendDraft: async (body) => { sent.push(body); return await response; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => inputGeneration });
    return form;
  };
  let form = open(prefill);
  const field = (name) => form.children.find((child) => child.id === `domestic-handoff-${name}`);
  assert.equal(field("subject-1").value, "Alex Archer");
  assert.equal(field("subject-2").value, "Tahlia Turner");
  assert.equal(field("subject-1").required, true);
  assert.equal(field("subject-2").required, true);
  assert.equal(field("measure").value, "intercepts");
  assert.ok(field("measure").children.some((option) => option.value === "deflections"));
  assert.ok(field("measure").children.some((option) => option.value === "penalties"));
  assert.equal(field("seasons").value, "");
  assert.equal(field("seasons").required, true);
  assert.equal(field("aggregation").value, "");
  assert.equal(field("aggregation").required, true);
  await field("run").listeners.click();
  field("seasons").value = "2025";
  await field("run").listeners.click();
  assert.equal(sent.length, 0, "Season and aggregation must both be explicit.");
  field("aggregation").value = "total";
  field("subject-2").value = "alex archer";
  await field("run").listeners.click();
  field("subject-2").value = "Tahlia Turner";
  form.children[0].value += " ";
  await field("run").listeners.click();
  form.children[0].value = question;
  field("seasons").value = "2025, 2025";
  await field("run").listeners.click();
  field("seasons").value = "2025";
  assert.equal(sent.length, 0, "Duplicates and question edits must not be sent.");
  for (const mismatch of [
    { plan: [{ ...draft, extra: null }] }, { plan: [{ ...draft, entities: [draft.entities[0], { type: "player", name: "Other" }] }] },
    { plan: [{ ...draft, aggregation: "average" }] }, { parsed: { ...parsed, subject_label: "Alex Archer vs Other" } },
    { parsed: { ...parsed, conditions: [{ measure: "gain" }] } }, { scope: { ...scope, team: "Hawks" } },
    { scope: { ...scope, seasons: [2024] } }, { rows: [{ ...rows[0], player_name: "Other" }] },
    { rows: [{ ...rows[0], measure: "gain" }] }, { rows: [rows[0], rows[0]] },
    { seasonal_results: [{ ...seasonal_results[0], season: 2024 }] }, { seasonal_results: null },
    { seasonal_results: [{ ...seasonal_results[0], average_per_match: 2 }] },
    { summary: { ...answer.summary, evidence_count: 1 } }, { query_budget: { used: 4, maximum: 3 } }
  ]) {
    response = { ...answer, ...mismatch };
    await field("run").listeners.click();
    assert.match(textTree(form), /could not confirm/i);
    assert.equal(shown.length, 0);
  }
  let finish;
  response = new Promise((resolve) => { finish = resolve; });
  const pending = field("run").listeners.click();
  field("seasons").value = "2024"; form.listeners.input();
  field("seasons").value = "2025"; form.listeners.input();
  finish(answer); await pending;
  assert.equal(shown.length, 0);
  assert.match(textTree(form), /changed while checking/i);
  response = new Promise((resolve) => { finish = resolve; });
  const superseded = field("run").listeners.click();
  current = false;
  inputGeneration++;
  finish(answer); await superseded;
  assert.equal(shown.length, 0, "A superseded handoff must not show its answer.");
  current = true;
  response = answer;
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain: "domestic", draft });
  assert.equal(shown[0].result.parsed.aggregation, "total");
  assert.equal(shown[0].q, "Compare Alex Archer and Tahlia Turner on total intercepts in 2025?");
  field("subject-1").value = "Tahlia Turner";
  field("subject-2").value = "Alex Archer";
  field("measure").value = "gain";
  field("aggregation").value = "average";
  field("seasons").value = "2024, 2025";
  const editedDraft = { ...draft, entities: [...draft.entities].reverse(), measure: "gain", seasons: [2024, 2025], aggregation: "average" };
  response = { ...answer, plan: [editedDraft], parsed: { ...parsed, player_name: "Tahlia Turner", subject_label: "Tahlia Turner vs Alex Archer", stat: "gain", seasons: [2024, 2025] },
    scope: { ...scope, seasons: [2024, 2025] }, rows: rows.map((row) => ({ ...row, measure: "gain" })) };
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), editedDraft);
  assert.equal(shown[1].result.parsed.aggregation, "average");
  assert.equal(shown[1].q, "Compare Tahlia Turner and Alex Archer on average gains in 2024, 2025?");
  response = { ...response, rows: [], seasonal_results: [], summary: { question_type: "comparison", match_count: 0, evidence_count: 0, evidence_truncated: false } };
  await field("run").listeners.click();
  assert.equal(shown.length, 3, "An empty but scoped archive result remains valid.");
  response = { ...answer, plan: [editedDraft], parsed: { ...parsed, player_name: "Tahlia Turner", subject_label: "Tahlia Turner vs Alex Archer", stat: "gain", seasons: [2024, 2025] },
    scope: { ...scope, seasons: [2024, 2025] }, rows: rows.map((row) => ({ ...row, measure: "gain" })),
    seasonal_results: [{ ...seasonal_results[0], total_value: 1, matches_played: 3, average_per_match: 0.3333 }, seasonal_results[1]],
    summary: { question_type: "comparison", match_count: 4, evidence_count: 2, evidence_truncated: true } };
  await field("run").listeners.click();
  assert.equal(shown.length, 4, "Serialized rounded averages remain valid.");
  assert.ok(!JSON.stringify(events).includes(question));
  for (const invalid of [
    { ...prefill, question: question.replace("?", " at home?") },
    { ...prefill, question: question.replace("?", " against Hawks?") },
    { ...prefill, question: question.replace("intercepts", "average intercepts") },
    { ...prefill, extra: null }, { ...prefill, missing: ["season_not_in_archive", "opponent"] },
    { ...prefill, unresolved: ["wording"] }, { ...prefill, filters: [{ stat: "gain" }] },
    { ...prefill, subjects: ["Alex Archer", "Alex Archer"] },
    { ...prefill, interpreted: { ...plan, extra: null } }, { ...prefill, interpreted: { ...plan, conditions: [{ measure: "gain" }] } },
    { ...prefill, interpreted: { ...plan, entity: entities[1] } }, { ...prefill, interpreted: { ...plan, seasons: [2025] } },
    { ...prefill, interpreted: { ...plan, entities: [entities[0], { ...entities[1], id: 1 }] } },
    { ...prefill, interpreted: { ...plan, aggregation: "total" } }
  ]) {
    form = open(invalid);
    assert.equal(field("run"), undefined);
    assert.match(textTree(form), /reference only/i);
  }
  const explicit = { ...prefill, question: question.replace("intercepts", "average intercepts"), interpreted: { ...plan, aggregation: "average" } };
  form = open(explicit);
  assert.equal(field("aggregation").value, "average");
  const namesOnly = entities.map(({ type, name }) => ({ type, name }));
  form = open({ ...prefill, interpreted: { ...plan, entity: namesOnly[0], entities: namesOnly } });
  assert.ok(field("run"), "Canonical names do not require IDs in the prefill.");
}

// Team-wins handoffs preserve both sides, the explicit season and score evidence.
{
  const question = "How many times did the Harbour Hawks beat the Desert Sparks in 2035?";
  const team = { type: "team", id: 101, name: "Harbour Hawks" };
  const opponent = { type: "team", id: 202, name: "Desert Sparks" };
  const plan = { domain: "domestic", shape: "team_wins", entity: team, opponent, measure: "wins", ranking: "highest", seasons: [] };
  const prefill = { domain: "domestic", question, shape: "wins", subject_type: "team", subject: team.name, subjects: [team.name], stat: "wins", opponent, missing: ["season_not_in_archive"], interpreted: plan };
  const draft = { shape: "team_wins", entity: { type: "team", name: team.name }, opponent: { type: "team", name: opponent.name }, measure: "wins", seasons: [2025] };
  const parsed = { intent_type: "count", subject_type: "team", team_name: team.name, stat: "points", stat_label: "Points", measure: "wins", filter_label: `Wins against ${opponent.name}`, ranking: null, seasons: [2025], threshold: null, comparison: null, opponent_name: opponent.name, team_filter: null, competition: null };
  const scope = { domain: "domestic", seasons: [2025], season_range: "2025–2025", team: null, opponent: opponent.name, competition: null, coverage: "archive" };
  const row = { squad_id: 101, squad_name: team.name, opponent_id: 202, opponent: opponent.name, season: 2025, match_id: 5001, team_score: 58, opponent_score: 54, total_value: 58, measure: "wins" };
  const answer = { action: "answer", status: "supported", answer: "WINS ANSWER", plan: [draft], parsed, scope, rows: [row], summary: { question_type: "team_wins", match_count: 1, recorded_match_count: 1, evidence_count: 1, evidence_truncated: false }, query_budget: { used: 3, maximum: 3 } };
  let response, sent = [], shown = [], current = true, inputGeneration = 0;
  const open = (item) => {
    const form = new ElementStub();
    const original = new ElementStub("domestic-builder-question"); original.value = item.question; form.appendChild(original);
    context.window.NetballStatsUI.addEditableHandoff(form, item, "domestic", (q, result) => shown.push({ q, result }), () => current,
      { sendDraft: async (body) => { sent.push(body); return await response; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => inputGeneration });
    return form;
  };
  let form = open(prefill);
  const field = (name) => form.children.find((child) => child.id === `domestic-handoff-${name}`);
  assert.equal(field("subject").value, team.name);
  assert.equal(field("opponent").value, opponent.name);
  assert.equal(field("opponent").required, true);
  assert.equal(field("seasons").value, "");
  assert.equal(field("seasons").required, true);
  assert.equal(field("subject").required, true);
  assert.equal(field("measure"), undefined);
  assert.equal(field("ranking"), undefined);
  for (const [subject, rival, seasons] of [[team.name, opponent.name, ""], ["", opponent.name, "2025"], [team.name, "", "2025"], [team.name, "harbour hawks", "2025"], [team.name, opponent.name, "2025, 2025"], [team.name, opponent.name, "2025 at home"], [team.name, opponent.name, "2025,"], ["<img>", opponent.name, "2025"], [team.name, opponent.name, Array.from({ length: 21 }, (_, i) => 2000 + i).join(", ")]]) {
    field("subject").value = subject; field("opponent").value = rival; field("seasons").value = seasons;
    await field("run").listeners.click();
  }
  assert.equal(sent.length, 0);
  field("opponent").value = opponent.name; field("seasons").value = "2025";
  form.children[0].value += " at home";
  await field("run").listeners.click();
  assert.equal(sent.length, 0);
  form.children[0].value = question;
  for (const mismatch of [
    { plan: [{ ...draft, opponent: { type: "team", name: "Other" } }] }, { plan: [{ ...draft, extra: null }] },
    { parsed: { ...parsed, measure: "points" } }, { parsed: { ...parsed, extra: null } }, { parsed: { ...parsed, threshold: 1 } },
    { scope: { ...scope, opponent: null } }, { scope: { ...scope, seasons: [2024] } }, { scope: { ...scope, team: "Other" } }, { scope: { ...scope, season_range: "2024–2025" } },
    { rows: [{ ...row, opponent_score: 58 }] }, { rows: [{ ...row, team_score: null }] }, { rows: [{ ...row, total_value: 54 }] },
    { rows: [{ ...row, squad_name: "Other" }] }, { rows: [{ ...row, opponent_id: 101 }] }, { rows: [{ ...row, season: 2024 }] },
    { rows: [{ ...row, opponent_score: -1 }] }, { rows: [{ ...row, measure: "points" }] }, { rows: [] },
    { rows: [row, row] }, { summary: { ...answer.summary, recorded_match_count: 0 } }, { summary: { ...answer.summary, evidence_count: 0 } },
    { summary: { ...answer.summary, evidence_truncated: true } }, { query_budget: { used: 4, maximum: 3 } }, { query_budget: null }
  ]) {
    response = { ...answer, ...mismatch };
    await field("run").listeners.click();
    assert.match(textTree(form), /could not confirm/i);
    assert.equal(shown.length, 0);
  }
  let finish;
  response = new Promise((resolve) => { finish = resolve; });
  const pending = field("run").listeners.click();
  field("seasons").value = "2024"; form.listeners.input();
  field("seasons").value = "2025"; form.listeners.input();
  finish(answer); await pending;
  assert.equal(shown.length, 0);
  response = answer;
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain: "domestic", draft });
  assert.equal(shown[0].q, "How many times did Harbour Hawks beat Desert Sparks in 2025?");
  response = { ...answer, rows: [], summary: { ...answer.summary, match_count: 0, evidence_count: 0 } };
  await field("run").listeners.click();
  assert.equal(shown.length, 2, "A verified zero-win answer is valid.");
  field("subject").value = opponent.name; field("opponent").value = team.name; field("seasons").value = "2024, 2025";
  const editedDraft = { ...draft, entity: draft.opponent, opponent: draft.entity, seasons: [2024, 2025] };
  const editedRow = { ...row, squad_id: 202, squad_name: opponent.name, opponent_id: 101, opponent: team.name, team_score: 59, opponent_score: 58, total_value: 59 };
  response = { ...answer, plan: [editedDraft], parsed: { ...parsed, team_name: opponent.name, opponent_name: team.name, filter_label: `Wins against ${team.name}`, seasons: [2024, 2025] },
    scope: { ...scope, opponent: team.name, seasons: [2024, 2025], season_range: "2024–2025" }, rows: [editedRow] };
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), editedDraft);
  assert.equal(shown[2].q, "How many times did Desert Sparks beat Harbour Hawks in 2024, 2025?");
  response = new Promise((resolve) => { finish = resolve; });
  const superseded = field("run").listeners.click();
  current = false; inputGeneration++;
  finish(answer); await superseded;
  assert.equal(shown.length, 3, "A superseded handoff must not show its answer.");
  current = true;
  for (const invalid of [
    { ...prefill, question: question.replace("?", " at home?") }, { ...prefill, question: question.replace("2035", "2035 and 2024") },
    { ...prefill, question: question.replace("Desert Sparks", "Other") }, { ...prefill, question: question.replace("beat", "almost beat") }, { ...prefill, extra: null },
    { ...prefill, missing: ["season_not_in_archive", "opponent"] }, { ...prefill, unresolved: ["venue"] }, { ...prefill, candidates: [team] },
    { ...prefill, seasons: [2035] }, { ...prefill, filters: [{ stat: "gain" }] }, { ...prefill, competition: "Cup" }, { ...prefill, logical_operator: "AND" },
    { ...prefill, opponent: { ...opponent, id: 101 } }, { ...prefill, subjects: [team.name, opponent.name] },
    { ...prefill, interpreted: { ...plan, extra: null } }, { ...prefill, interpreted: { ...plan, grain: "match" } },
    { ...prefill, interpreted: { ...plan, seasons: [2035] } }, { ...prefill, interpreted: { ...plan, opponent: { ...opponent, name: "Other" } } }
  ]) {
    form = open(invalid);
    assert.equal(field("run"), undefined);
    assert.match(textTree(form), /reference only/i);
  }
}

// Records expose ranking too. Unknown constraints and inconsistent plans stay reference-only.
for (const [ui, queue, sent, domain] of [[domestic, replies, requests, "domestic"], [intl, intlReplies, intlRequests, "international"]]) {
  const question = "What was Liz Watson's highest gains in a match in 2023?";
  const plan = { domain, shape: "match_record", entity: { type: "player", id: 1, name: "Liz Watson" }, measure: "gain", ranking: "highest", seasons: [2023] };
  const prefill = { domain, question, shape: "highest", subject_type: "player", subjects: ["Liz Watson"], subject: "Liz Watson", stat: "gain", seasons: [2023], ranking: "highest", interpreted: plan };
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const open = async (item) => {
    queue.push({ action: "builder", builder_prefill: item });
    input.value = item.question;
    await (ui === domestic ? ui.runQuestion(item.question) : ui.submitQuery(item.question));
    if (ui === domestic) ui.openBuilderModalUI(dispatched.at(-1).detail.prefill);
    const root = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
    return root.children.at(-1);
  };
  let form = await open(prefill);
  const field = (name) => form.children.find((child) => child.id === `${domain}-handoff-${name}`);
  assert.equal(field("ranking").value, "highest");
  field("ranking").value = "lowest";
  field("seasons").value = "2022, 2023";
  queue.push({ action: "answer", status: "supported", parsed: { intent_type: "record", subject_type: "player", player_name: "Liz Watson", stat: "gain", ranking: "lowest", seasons: [2022, 2023] }, summary: {}, rows: [] });
  await field("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), { shape: "match_record", entity: { type: "player", name: "Liz Watson" }, measure: "gain", seasons: [2022, 2023], ranking: "lowest" });
  for (const invalid of [
    { ...prefill, question: `${question} at home` },
    { ...prefill, interpreted: { ...plan, venue: "home" } },
    { ...prefill, season_window: { kind: "latest_available", count: 2 } },
    { ...prefill, interpreted: { ...plan, measure: "intercepts" } },
    { ...prefill, interpreted_plan: [plan] },
    { ...prefill, subjects: ["Liz Watson", "Sam"] }
  ]) {
    // Reset the unchanged-question guard between separate handoffs.
    queue.push({ action: "answer", status: "supported", summary: {}, rows: [] });
    input.value = "Reset";
    await (ui === domestic ? ui.runQuestion("Reset") : ui.submitQuery("Reset"));
    form = await open(invalid);
    assert.equal(form.children.some((child) => child.id === `${domain}-handoff-run`), false);
    assert.match(textTree(form), /reference only/i);
  }
}

// A builder handoff cannot resolve an unknown name by appending another one.
for (const [ui, queue, sent, run] of [
  [domestic, replies, requests, (q) => domestic.runQuestion(q)],
  [intl, intlReplies, intlRequests, (q) => intl.submitQuery(q)]
]) {
  const input = ui === domestic ? ui.elements.questionInput : ui.elements.input;
  const original = "How many times did Jane Doe record at least 10 gains?";
  queue.push({ action: "builder", missing: ["entity"], builder_prefill: { question: original, stat: "gain" } },
    { action: "answer", status: "supported", summary: {}, rows: [] });
  input.value = original;
  await run(original);
  if (ui === domestic) domestic.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const handoff = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
  const form = handoff.children.at(-1);
  assert.match(textTree(form), /edit.*question/i);
  assert.equal(form.children.some((child) => child.id.endsWith("builder-missing-0")), false);
  const before = sent.length;
  await form.listeners.submit({ preventDefault() {} });
  assert.equal(sent.length, before);
  form.children.find((child) => child.id.endsWith("builder-question")).value = original.replace("Jane Doe", "Liz Watson");
  await form.listeners.submit({ preventDefault() {} });
  assert.equal(sent.at(-1).question, original.replace("Jane Doe", "Liz Watson"));
  assert.equal(sent.at(-1).path, "/ask");
  assert.equal(sent.at(-1).clarification_used, true);

  const opponentQuestion = "Liz Watson gain against Mystery United in 2023";
  queue.push({ action: "builder", missing: ["opponent", "season_not_in_archive"], builder_prefill: { question: opponentQuestion } });
  input.value = opponentQuestion;
  await run(opponentQuestion);
  if (ui === domestic) domestic.openBuilderModalUI(dispatched.at(-1).detail.prefill);
  const opponentHandoff = ui === domestic ? elements["query-builder-modal"].children.at(-1) : intlElements["query-builder-content"];
  const opponentForm = opponentHandoff.children.at(-1);
  assert.match(textTree(opponentForm), /edit.*question.*opponent/i);
  assert.equal(opponentForm.children.some((child) => child.id.endsWith("builder-missing-0") || child.id.endsWith("builder-missing-1")), false);
}

// V1 responses carry aggregate results and separately capped match evidence.
const rankingResult = {
  action: "answer", status: "supported", answer: "Recorded leaderboard.",
  parsed: { intent_type: "leaderboard", subject_type: "player", stat: "gain", seasons: [2025] },
  summary: { question_type: "leaderboard", match_count: 2, performance_count: 24, result_count: 21, results_truncated: true, evidence_truncated: true },
  scope: { seasons: [2025], coverage: "Confirmed matches only" },
  results: [{ player_id: 7, player_name: "Alex Archer", total_value: 35, matches_played: 4 }],
  rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, total_value: 9, utc_start_time: "2025-05-01 23:00:00", competition_name: "Cup" }]
};
const combinationResult = {
  action: "answer", status: "supported", answer: "Matching conditions.",
  parsed: { intent_type: "combination", subject_type: "player", stat: "gain", conditions: [{ measure: "gain", comparator: ">=", threshold: 5 }, { measure: "intercepts", comparator: ">=", threshold: 2 }], logic: "AND" },
  summary: { question_type: "combination", match_count: 1, performance_count: 2, evidence_truncated: true },
  rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, gain: 5, intercepts: 2, total_value: 5 }]
};
const seasonalResult = {
  action: "answer", status: "supported", answer: "Missing data is not zero; shared fixtures can appear twice.",
  parsed: { intent_type: "comparison", subject_type: "player", stat: "gain", seasons: [2024, 2025] },
  summary: { question_type: "comparison", match_count: 4, evidence_truncated: true },
  scope: { seasons: [2024, 2025], coverage: "Available archive only" },
  seasonal_results: [{ entity_id: 7, entity_name: "Alex Archer", season: 2024, total_value: 10, matches_played: 2, average_per_match: 5 }],
  rows: [{ player_id: 7, player_name: "Alex Archer", team_name: "Hawks", opponent: "Swifts", season: 2024, match_id: 5002, total_value: 6 }]
};
const winsResult = {
  action: "answer", status: "supported", answer: "Hawks won 1 of 2 recorded matches.",
  parsed: { intent_type: "count", subject_type: "team", measure: "wins", stat: "points" },
  summary: { question_type: "team_wins", match_count: 1 },
  rows: [{ squad_name: "Hawks", opponent: "Swifts", season: 2025, round_number: 3, match_id: 5001, team_score: 62, opponent_score: 58, total_value: 62 }]
};
for (const [result, expected] of [
  [rankingResult, ["Alex Archer", "35", "5001", "24", "21", "truncated"]],
  [combinationResult, ["gain", "intercepts", "5", "2", "5001"]],
  [seasonalResult, ["Alex Archer", "10", "5", "5002", "Missing data is not zero"]],
  [winsResult, ["62", "58", "5001"]]
]) {
  renderResult(result);
  const domesticText = textTree(evidenceSection) + " " + renderedElements.tableMeta.textContent + " " + textTree(renderedElements.interpretationGrid) + " " + renderedElements.answerHeadline.textContent;
  intl.renderResult("test", result);
  const internationalText = textTree(intlElements["results-content"]);
  for (const value of expected) {
    assert.ok(domesticText.toLowerCase().includes(value.toLowerCase()), `Domestic evidence must show ${value}`);
    assert.ok(internationalText.toLowerCase().includes(value.toLowerCase()), `International evidence must show ${value}`);
  }
  if (result === rankingResult) {
    assert.match(renderedElements.tableMeta.textContent, /1 of 24 matching performances/);
    assert.match(internationalText, /1 of 24 matching performances/);
    assert.match(domesticText, /1 of 21 ranked subjects/);
    assert.match(internationalText, /1 of 21 ranked subjects/);
    const domesticPlayer = renderedElements.queryRowsBody.children[0].children[0].children[0].children[0];
    assert.equal(domesticPlayer.href, "/player/7/");
    const roundLink = renderedElements.queryRowsBody.children[0].children[0].children[4].children[0];
    assert.equal(roundLink.href, "/round/?season=2025&round=3");
    assert.match(internationalText, /2025-05-01 \(UTC\)/);
  }
  if (result === combinationResult) {
    const headings = renderedElements.queryTableHead.children[0].children.map((cell) => cell.textContent);
    assert.ok(headings.includes("gain") && headings.includes("intercepts"));
    assert.match(domesticText, />= 5 AND intercepts >= 2/i);
    assert.match(internationalText, />= 5 AND intercepts >= 2/i);
    assert.doesNotMatch(domesticText, /Leaderboard results/);
  }
  if (result === seasonalResult) {
    assert.match(renderedElements.tableMeta.textContent, /1 of 4 subject-match records/);
    assert.match(internationalText, /1 of 4 subject-match records/);
  }
}

// Typed seasonal answers retain both subjects and match evidence, and replace the previous aggregate.
renderResult({ ...seasonalResult,
  parsed: { intent_type: "trend", subject_type: "team", team_name: "Harbour Hawks", subject_label: "Harbour Hawks", stat: "points", seasons: [2024, 2025] },
  seasonal_results: [{ entity_id: 101, entity_name: "Harbour Hawks", season: 2024, total_value: 61, matches_played: 1, average_per_match: 61 },
    { entity_id: 101, entity_name: "Harbour Hawks", season: 2025, total_value: 58, matches_played: 1, average_per_match: 58 }],
  rows: [{ squad_id: 101, squad_name: "Harbour Hawks", opponent: "Desert Sparks", season: 2025, match_id: 5001, total_value: 58 }]
});
assert.match(textTree(evidenceSection), /Seasonal results.*Harbour Hawks.*2024.*61.*2025.*58/s);
assert.match(textTree(evidenceSection), /5001/);
assert.doesNotMatch(textTree(evidenceSection), /Alex Archer/);
renderResult({ ...seasonalResult,
  parsed: { intent_type: "comparison", subject_type: "player", player_name: "Alex Archer", subject_label: "Alex Archer vs Tahlia Turner", stat: "intercepts", seasons: [2025] },
  seasonal_results: [{ entity_id: 1, entity_name: "Alex Archer", season: 2025, total_value: 9, matches_played: 1, average_per_match: 9 },
    { entity_id: 2, entity_name: "Tahlia Turner", season: 2025, total_value: 5, matches_played: 1, average_per_match: 5 }]
});
assert.match(textTree(evidenceSection), /Seasonal results.*Alex Archer.*9.*Tahlia Turner.*5/s);
assert.doesNotMatch(textTree(evidenceSection), /Harbour Hawks/);

const teamLeaderboard = {
  ...rankingResult,
  parsed: { intent_type: "leaderboard", subject_type: "team", stat: "gain", seasons: [2025] },
  results: [{ squad_id: 8, squad_name: "Swifts", total_value: 35, matches_played: 4 }],
  rows: [{ squad_id: 8, squad_name: "Swifts", opponent: "Hawks", season: 2025, round_number: 3, match_id: 5001, total_value: 9 }]
};
renderResult(teamLeaderboard);
intl.renderResult("test", teamLeaderboard);
assert.match(textTree(evidenceSection), /Leaderboard results.*Swifts.*35.*4/s);
assert.match(textTree(intlElements["results-content"]), /Leaderboard results.*Swifts.*35.*4/s);
const tiedLeaderboard = {
  ...teamLeaderboard,
  results: [
    { squad_id: 8, squad_name: "Swifts", total_value: 35, matches_played: 4, result_rank: 1 },
    { squad_id: 9, squad_name: "Hawks", total_value: 35, matches_played: 4, result_rank: 1 }
  ]
};
renderResult(tiedLeaderboard);
intl.renderResult("test", tiedLeaderboard);
assert.match(textTree(evidenceSection), /1\s+Swifts.*1\s+Hawks/s);
assert.match(textTree(intlElements["results-content"]), /1\s+Swifts.*1\s+Hawks/s);
const zeroValueCount = {
  action: "answer", status: "supported", answer: "One recorded match met the threshold.",
  parsed: { intent_type: "count", subject_type: "player", stat: "gain", comparison: "<=", threshold: 0 },
  summary: { question_type: "threshold_count", match_count: 1, recorded_match_count: 2 },
  rows: [{ player_id: 7, player_name: "Alex Archer", season: 2025, match_id: 5001, total_value: 0 }]
};
renderResult(zeroValueCount);
intl.renderResult("test", zeroValueCount);
assert.ok(renderedElements.queryRowsBody.children[0].children[0].children.some((cell) => cell.textContent === "0"));
assert.match(textTree(intlElements["results-content"]), /<= 0/);
assert.match(textTree(intlElements["results-content"]), /5001.*0|0.*5001/);

const cappedResult = {
  ...rankingResult,
  summary: { ...rankingResult.summary, match_count: 21, performance_count: 21, result_count: 21 },
  results: Array.from({ length: 21 }, (_, i) => ({ player_id: i + 1, player_name: `Player ${i + 1}`, total_value: i, matches_played: 1 })),
  rows: Array.from({ length: 21 }, (_, i) => ({ player_name: `Player ${i + 1}`, season: 2025, match_id: i + 1, total_value: i }))
};
renderResult(cappedResult);
assert.match(renderedElements.tableMeta.textContent, /Showing 20 of 21.*truncated/i);
assert.equal(renderedElements.queryRowsBody.children[0].children.length, 20);
assert.match(textTree(evidenceSection), /Showing 20 of 21 ranked subjects.*truncated/i);
intl.renderResult("test", cappedResult);
assert.match(textTree(intlElements["results-content"]), /Showing 20 of 21 ranked subjects.*truncated/i);
assert.match(textTree(intlElements["results-content"]), /Showing 20 of 21 matching performances.*truncated/i);
const zeroCount = { action: "answer", status: "supported", answer: "No recorded data.", parsed: { intent_type: "count", subject_type: "player", stat: "gain", comparison: ">=", threshold: 5 }, summary: { question_type: "threshold_count", match_count: 0, recorded_match_count: 0 }, rows: [] };
renderResult(zeroCount);
intl.renderResult("test", zeroCount);
assert.match(renderedElements.answerHeadline.textContent, /No recorded data/);
assert.match(textTree(intlElements["results-content"]), /No recorded data/);
assert.doesNotMatch(textTree(evidenceSection), /Leaderboard results/);

// The API serializes PostgreSQL UTC timestamps without a timezone suffix. The
// answer uses their UTC date, not the viewer's date or the local_start_time field.
const previousTz = process.env.TZ;
try {
  for (const timezone of ["Australia/Sydney", "America/Los_Angeles"]) {
    process.env.TZ = timezone;
    const dateElements = Object.fromEntries(Object.keys(intlElements).map((id) => [id, new ElementStub(id)]));
    let table;
    const page = {
      document: { ...documentStub, readyState: "complete", getElementById: (id) => dateElements[id] },
      window: { location: { hostname: "example.com" }, NetballStatsTelemetry: {} },
      console
    };
    vm.createContext(page);
    vm.runInContext(configSource, page);
    const sharedUI = page.window.NetballStatsUI;
    const instant = "2023-08-05T23:30:00Z";
    assert.equal(sharedUI.formatDate(instant), new Intl.DateTimeFormat("en-AU", { day: "numeric", month: "short", year: "numeric" }).format(new Date(instant)), "Unrelated date formatting must remain viewer-local.");
    page.window.NetballStatsUI = { ...sharedUI, syncResponsiveTable: (value) => { table = value; } };
    vm.runInContext(`${intlSource}\n;window.__dateHooks = { renderResult };`, page);
    const renderDateResult = page.window.__dateHooks.renderResult;
    const row = { player_name: "Liz Watson", team_name: "Diamonds", opponent: "England", season: 2023, competition_name: "World Cup", total_value: 10 };
    renderDateResult("test", {
      status: "supported", answer: "Liz Watson's highest recorded match was on 2023-08-05 (UTC).",
      parsed: { intent_type: "record", subject_type: "player", stat: "gain" },
      summary: { question_type: "match_record", match_count: 1 },
      rows: [{ ...row, utc_start_time: "2023-08-05 23:30:00", local_start_time: "2023-08-06 09:30:00" }]
    });
    assert.match(textTree(dateElements["results-content"]), /2023-08-05 \(UTC\)/);
    assert.equal(table.children[2].children[0].children[4].textContent, "2023-08-05 (UTC)", `Record evidence must match the UTC answer in ${timezone}.`);
    renderDateResult("test", {
      status: "supported", answer: "6 matches.",
      parsed: { intent_type: "count", subject_type: "player", stat: "gain" },
      summary: { question_type: "threshold_count", match_count: 6 },
      rows: [
        { ...row, utc_start_time: "2023-08-05 00:30:00", local_start_time: "2023-08-05 00:30:00" },
        { ...row, utc_start_time: "2023-08-05 23:30:00", local_start_time: "2023-08-05 23:30:00" },
        { ...row, utc_start_time: "2023-08-05T23:30:00Z", local_start_time: null },
        { ...row, utc_start_time: null, local_start_time: "2023-08-06 09:30:00" },
        { ...row, utc_start_time: null, local_start_time: null, date: "2023-08-07T00:30:00Z" },
        { ...row, utc_start_time: null, local_start_time: null }
      ]
    });
    assert.deepEqual(table.children[2].children.map((tr) => tr.children[4].textContent), ["2023-08-05 (UTC)", "2023-08-05 (UTC)", "2023-08-05 (UTC)", "2023-08-06 (as recorded)", "2023-08-07 (as recorded)", "--"], `Threshold evidence dates must not depend on ${timezone}.`);
  }
} finally {
  if (previousTz === undefined) delete process.env.TZ;
  else process.env.TZ = previousTz;
}

// Complex handoffs require explicit replacement of every understood or unresolved item.
{
  const cases = [
    { group_type: "teams", season_window: { kind: "since", from: 2017 }, unresolved: ["measure", "venue", "opponent"] },
    { measure: "feeds", secondary_measure: "netPoints", match_evidence: { limit: 3 }, unresolved: ["improvement_definition", "evidence_matches"] },
    { entity_groups: [{ type: "players", domain: "international" }, { type: "players", domain: "domestic" }], unresolved: ["cross_archive_comparison", "measure"] },
    { entity: { type: "team", name: "Melbourne Vixens" }, measure: "team_match_score", unresolved: ["quarter_split", "multi_step_explanation"] },
    { measure: "generalPlayTurnovers", ranking: "lowest", unresolved: ["home_away_split", "evidence_matches"] },
    { group_type: "players", measure: "goals", aggregation: "average", unresolved: ["competition", "seasons", "evidence_limit"] }
  ];
  const corpus = readFileSync("scripts/fixtures/ask-stats-v1.jsonl", "utf8").trim().split("\n").map(JSON.parse);
  for (const [index, item] of cases.entries()) {
    const fixture = corpus.find((entry) => entry.id === `B0${index + 1}`);
    const { domain, question } = fixture;
    const form = new ElementStub();
    const original = new ElementStub(`${domain}-builder-question`); original.value = question; form.append(original);
    const prefill = { domain, question, interpreted: { ...item, unresolved: undefined, extra_constraint: { venue: "home" },
      conditions: Array.from({ length: 4 }, (_, n) => ({ measure: `extra${n}`, threshold: n })) }, unresolved: item.unresolved, future_field: { limit: 9 }, future_empty: null };
    Object.defineProperty(prefill, "__proto__", { value: null, enumerable: true });
    const sent = [], shown = [];
    let answer = null, current = true, generation = 0;
    context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, (q, result) => shown.push({ q, result }), () => current,
      { sendDraft: async (body) => { sent.push(body); return answer; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => generation });
    const field = (name) => form.children.find((child) => child.id === `${domain}-generic-${name}`);
    const acks = form.children.filter((child) => child.id.startsWith(`${domain}-generic-ack-`));
    assert.ok(acks.length >= 4);
    for (const value of [...item.unresolved, "extra_constraint", "future_field", "future_empty", "__proto__", "extra3"]) assert.ok(textTree(form).includes(value), `B0${index + 1} must show ${value}`);
    await field("run").listeners.click();
    assert.equal(sent.length, 0);
    acks.forEach((ack) => { ack.checked = true; });
    await field("run").listeners.click();
    assert.equal(sent.length, 0, "Selections cannot be guessed.");
    field("shape").value = "threshold_count"; field("subject").value = "players"; field("subject-name").value = "";
    field("measure").value = "intercepts"; field("comparator").value = ">="; field("threshold").value = "3"; field("seasons").value = "2025";
    for (const ack of acks) {
      ack.checked = false;
      await field("run").listeners.click(); assert.equal(sent.length, 0, "Every item must be acknowledged.");
      ack.checked = true;
    }
    original.value += " edited"; await field("run").listeners.click(); assert.equal(sent.length, 0); original.value = question;
    field("seasons").value = "2025, 2025"; await field("run").listeners.click(); assert.equal(sent.length, 0); field("seasons").value = "2025";
    const draft = { shape: "threshold_count", entity: { type: "players" }, measure: "intercepts", comparator: ">=", threshold: 3, grain: "match", seasons: [2025] };
    const parsed = { intent_type: "count", subject_type: "player", stat: "intercepts", comparison: ">=", threshold: 3, seasons: [2025] };
    answer = { action: "answer", status: "supported", answer: "OK", plan: [{ ...draft, grain: "player_match" }], parsed, scope: { domain, seasons: [2025], team: null, opponent: null, competition: null }, query_budget: { used: 2, maximum: 3 }, summary: { question_type: "threshold_count", match_count: 0, performance_count: 0, recorded_match_count: 0, recorded_performance_count: 0, evidence_count: 0, evidence_truncated: false }, rows: [] };
    for (const mismatch of [{ plan: [{ ...answer.plan[0], unexpected: null }] }, { scope: { ...answer.scope, opponent: "England" } }, { parsed: { ...parsed, team_filter: "Hawks" } }, { query_budget: { used: 4, maximum: 3 } }]) {
      const valid = answer; answer = { ...valid, ...mismatch }; await field("run").listeners.click(); answer = valid;
      assert.equal(shown.length, 0, "Mismatched canonical responses cannot render.");
    }
    if (index === 0) {
      let finish;
      const valid = answer;
      answer = new Promise((resolve) => { finish = resolve; });
      const pending = field("run").listeners.click();
      field("threshold").value = "4"; form.listeners.input(); finish(valid); await pending;
      assert.equal(shown.length, 0, "A stale replacement cannot render.");
      assert.match(textTree(form), /changed while checking/i);
      field("threshold").value = "3";
      answer = new Promise((resolve) => { finish = resolve; });
      const superseded = field("run").listeners.click(); current = false; finish(valid); await superseded;
      assert.equal(shown.length, 0, "A superseded handoff cannot render.");
      current = true; answer = valid;
    }
    await field("run").listeners.click();
    assert.ok(sent.length, `B0${index + 1} should send: ${textTree(form)}`);
    assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft });
    assert.equal(shown.length, 1); assert.equal(shown[0].q, question);
    assert.match(shown[0].result.answer, /replacement/i);
    assert.equal(original.value, question);
  }
  // Unknown handoff details stay visible and must be acknowledged before replacement.
  const form = new ElementStub();
  const original = new ElementStub("domestic-builder-question"); original.value = "Unrecognized request"; form.append(original);
  context.window.NetballStatsUI.addEditableHandoff(form, { domain: "domestic", question: original.value,
    interpreted: { unknown: { opponent: "England" }, null_field: null }, unresolved: { evidence: "every match" }, excess: [1, 2, 3, 4] }, "domestic", () => {}, () => true,
    { sendDraft: () => { throw new Error("must not send"); }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => 0 });
  assert.match(textTree(form), /England/); assert.match(textTree(form), /every match/); assert.match(textTree(form), /null_field/);
  const unknownRun = form.children.find((child) => child.id === "domestic-generic-run");
  assert.ok(unknownRun);
  const unknownAcks = form.children.filter((child) => child.id.startsWith("domestic-generic-ack-"));
  assert.ok(unknownAcks.length > 1 && unknownAcks.every((item) => !item.checked));
  await unknownRun.listeners.click();
  assert.match(textTree(form), /Acknowledge every item/);
  assert.equal(original.value, "Unrecognized request");
}

// Generic replacements cover the four typed contracts without inheriting unrepresented filters.
for (const domain of ["domestic", "international"]) {
  const prefill = { domain, question: "An unsupported question at home", interpreted: { measure: "gain", venue: "home" }, unresolved: ["venue"] };
  const sent = [], shown = [];
  let response, current = true, generation = 0;
  const form = new ElementStub();
  const original = new ElementStub(`${domain}-builder-question`); original.value = prefill.question; form.append(original);
  context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, (q, result) => shown.push(result), () => current,
    { sendDraft: async (body) => { sent.push(body); return await response; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => generation });
  const f = (name) => form.children.find((child) => child.id === `${domain}-generic-${name}`);
  const acks = form.children.filter((child) => child.id.startsWith(`${domain}-generic-ack-`));
  acks.forEach((ack) => { ack.checked = true; });
  const cases = [
    { shape: "leaderboard", subject: "players", measure: "gain", ranking: "highest", team: "Hawks",
      draft: { shape: "leaderboard", entity: { type: "players" }, measure: "gain", ranking: "highest", seasons: [2025], team_filter: { type: "team", name: "Hawks" } },
      plan: { shape: "leaderboard", entity: { type: "players", team: { type: "team", name: "Hawks" } }, measure: "gain", ranking: "highest", seasons: [2025] },
      parsed: { intent_type: "leaderboard", subject_type: "player", stat: "gain", ranking: "highest", seasons: [2025], team_filter: "Hawks" } },
    { shape: "combination", subject: "players", team: "Hawks", conditions: [["gain", ">=", "5"], ["intercepts", ">", "2"]],
      draft: { shape: "combination", entity: { type: "players" }, conditions: [{ measure: "gain", comparator: ">=", threshold: 5 }, { measure: "intercepts", comparator: ">", threshold: 2 }], logic: "AND", grain: "match", seasons: [2025], team_filter: { type: "team", name: "Hawks" } },
      plan: { shape: "combination", entity: { type: "players", team: { type: "team", name: "Hawks" } }, conditions: [{ measure: "gain", comparator: ">=", threshold: 5 }, { measure: "intercepts", comparator: ">", threshold: 2 }], logic: "AND", grain: "player_match", seasons: [2025] },
      parsed: { intent_type: "combination", subject_type: "player", stat: "gain", conditions: [{ measure: "gain", comparator: ">=", threshold: 5 }, { measure: "intercepts", comparator: ">", threshold: 2 }], logic: "AND", seasons: [2025], team_filter: "Hawks" } },
    { shape: "match_record", subject: "team", name: "Hawks", measure: "team_match_score", ranking: "lowest",
      draft: { shape: "match_record", entity: { type: "team", name: "Hawks" }, measure: "team_match_score", ranking: "lowest", seasons: [2025] },
      plan: { shape: "match_record", entity: { type: "team", name: "Hawks" }, measure: "team_match_score", ranking: "lowest", seasons: [2025] },
      parsed: { intent_type: "record", subject_type: "team", team_name: "Hawks", stat: "points", ranking: "lowest", seasons: [2025] } },
    { shape: "threshold_count", subject: "player", name: "Alex Archer", measure: "gain", comparator: ">=", threshold: "3",
      draft: { shape: "threshold_count", entity: { type: "player", name: "Alex Archer" }, measure: "gain", comparator: ">=", threshold: 3, grain: "match", seasons: [2025] },
      plan: { shape: "threshold_count", entity: { type: "player", name: "Alex Archer" }, measure: "gain", comparator: ">=", threshold: 3, grain: "match", seasons: [2025] },
      parsed: { intent_type: "count", subject_type: "player", player_name: "Alex Archer", stat: "gain", comparison: ">=", threshold: 3, seasons: [2025] } },
    { shape: "threshold_count", subject: "players", measure: "gain", comparator: ">=", threshold: "3",
      draft: { shape: "threshold_count", entity: { type: "players" }, measure: "gain", comparator: ">=", threshold: 3, grain: "match", seasons: [2025] },
      plan: { shape: "threshold_count", entity: { type: "players" }, measure: "gain", comparator: ">=", threshold: 3, grain: "player_match", seasons: [2025] },
      parsed: { intent_type: "count", subject_type: "player", stat: "gain", comparison: ">=", threshold: 3, seasons: [2025] } }
  ];
  for (const item of cases) {
    for (const name of ["shape", "subject", "subject-name", "measure", "ranking", "seasons", "team-filter", "comparator", "threshold", ...[1, 2, 3].flatMap((i) => [`condition-${i}-measure`, `condition-${i}-comparator`, `condition-${i}-threshold`])]) f(name).value = "";
    f("shape").value = item.shape; f("subject").value = item.subject; f("subject-name").value = item.name || "";
    f("measure").value = item.measure || ""; f("ranking").value = item.ranking || ""; f("seasons").value = "2025";
    f("team-filter").value = item.team || ""; f("comparator").value = item.comparator || ""; f("threshold").value = item.threshold || "";
    (item.conditions || []).forEach((condition, i) => ["measure", "comparator", "threshold"].forEach((part, j) => { f(`condition-${i + 1}-${part}`).value = condition[j]; }));
    response = { action: "answer", status: "supported", answer: "OK", plan: [item.plan], parsed: item.parsed,
      scope: { domain, seasons: [2025], team: item.team || null, opponent: null, competition: null },
      summary: { question_type: item.shape, match_count: 0, recorded_match_count: 0, evidence_count: 0, evidence_truncated: false,
        ...(["leaderboard", "combination"].includes(item.shape) || item.subject === "players" && item.shape === "threshold_count" ? { performance_count: 0, recorded_performance_count: 0 } : {}),
        ...(item.shape === "leaderboard" ? { result_count: 0, results_truncated: false } : {}) }, rows: [], results: item.shape === "leaderboard" ? [] : null, query_budget: { used: 2, maximum: 3 } };
    const before = shown.length;
    for (const mismatch of [{ plan: [{ ...item.plan, extra: null }] }, { parsed: { ...item.parsed, stat: "feeds" } },
      { scope: { ...response.scope, domain: domain === "domestic" ? "international" : "domestic" } },
      { scope: { ...response.scope, opponent: "Other" } }, { query_budget: { used: 4, maximum: 3 } },
      { rows: [{ player_id: 999, player_name: "Other", season: 2024, match_id: 10, total_value: 2, measure: "gain" }] },
      { results: [{ player_id: 999, player_name: "Other", total_value: 2 }] },
      { seasonal_results: [{ entity_id: 999, entity_name: "Other", season: 2024, total_value: 2 }] }]) {
      const valid = response; response = { ...valid, ...mismatch }; await f("run").listeners.click(); response = valid;
      assert.equal(shown.length, before, `${item.shape} mismatch must not render`);
    }
    await f("run").listeners.click();
    assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft: item.draft });
    assert.equal(shown.length, before + 1, `${item.shape} valid response must render`);
    const teamRecord = item.subject === "team";
    const evidence = { [teamRecord ? "squad_id" : "player_id"]: 1, [teamRecord ? "squad_name" : "player_name"]: item.name || "Alex Archer",
      season: 2025, match_id: 5001, total_value: item.shape === "threshold_count" ? 5 : item.shape === "match_record" ? 50 : 8,
      measure: item.shape === "combination" ? "gain" : item.measure, ...(item.team ? { team_name: item.team } : {}),
      ...(item.shape === "combination" ? { gain: 8, intercepts: 3 } : item.shape === "leaderboard" ? { gain: 8 } : item.shape === "threshold_count" && item.subject === "players" ? { gain: 5 } : {}) };
    const group = ["leaderboard", "combination"].includes(item.shape) || item.shape === "threshold_count" && item.subject === "players";
    response = { ...response, rows: [evidence], summary: { ...response.summary, match_count: 1, recorded_match_count: 1, evidence_count: 1,
      ...(group ? { performance_count: 1, recorded_performance_count: 1 } : {}), ...(item.shape === "leaderboard" ? { result_count: 1 } : {}) },
      results: item.shape === "leaderboard" ? [{ player_id: 1, player_name: "Alex Archer", total_value: 8, matches_played: 1, result_rank: 1 }] : null };
    const verified = shown.length;
    for (const mismatch of [{ rows: [{ ...evidence, season: 2024 }] }, { rows: [{ ...evidence, measure: "feeds" }] },
      ...(item.name ? [{ rows: [{ ...evidence, player_name: "Other", squad_name: "Other" }] }] : []), { rows: [evidence, evidence] },
      { summary: { ...response.summary, evidence_count: 0 } }, { seasonal_results: [{ entity_id: 999 }] },
      ...(item.shape === "combination" ? [{ rows: [{ ...evidence, intercepts: 1 }] }] : []),
      ...(item.shape === "threshold_count" ? [{ rows: [{ ...evidence, total_value: 1 }] }] : []),
      ...(item.shape === "leaderboard" ? [{ results: [...response.results, response.results[0]] }] : [])]) {
      const valid = response; response = { ...valid, ...mismatch }; await f("run").listeners.click(); response = valid;
      assert.equal(shown.length, verified, `${item.shape} must reject invalid evidence`);
    }
    await f("run").listeners.click(); assert.equal(shown.length, verified + 1, `${item.shape} valid evidence should render`);
    if (item.name || item.team) {
      const valid = response;
      if (item.name) f("subject-name").value = item.name.toLowerCase();
      if (item.team) f("team-filter").value = item.team.toLowerCase();
      await f("run").listeners.click();
      assert.equal(shown.length, verified + 2, `${item.shape} must accept case-only canonical names`);
      if (item.name) f("subject-name").value = `${item.name} Alias`;
      else f("team-filter").value = `${item.team} Alias`;
      await f("run").listeners.click();
      assert.equal(shown.length, verified + 2, "An unverified alias must not render.");
      response = valid;
      if (item.name) f("subject-name").value = item.name;
      if (item.team) f("team-filter").value = item.team;
    }
    const nameKey = teamRecord ? "squad_name" : "player_name";
    const valid = response, beforeMixed = shown.length;
    response = { ...valid, rows: [{ ...evidence, [nameKey]: evidence[nameKey].toLowerCase(), ...(item.team ? { team_name: item.team.toUpperCase() } : {}) }],
      ...(item.shape === "leaderboard" ? { results: [{ ...valid.results[0], player_name: "ALEX ARCHER" }] } : {}) };
    await f("run").listeners.click();
    assert.equal(shown.length, beforeMixed + 1, "Evidence names with the same case-folded identity should match.");
    if (item.name || item.shape === "leaderboard") {
      response = { ...response, rows: [{ ...response.rows[0], [nameKey]: `${evidence[nameKey]} Alias` }] };
      await f("run").listeners.click();
      assert.equal(shown.length, beforeMixed + 1, "Different evidence names must not match an identity.");
    }
    response = valid;
  }
  // Irrelevant values are never dropped, even when switching shapes.
  f("shape").value = "leaderboard"; f("subject").value = "teams"; f("subject-name").value = "";
  f("measure").value = "gain"; f("ranking").value = "highest"; f("comparator").value = ">="; f("threshold").value = "3";
  let beforeSent = sent.length;
  await f("run").listeners.click(); assert.equal(sent.length, beforeSent);
  f("comparator").value = ""; f("threshold").value = "";
  if (domain === "international") {
    await f("run").listeners.click(); assert.equal(sent.length, beforeSent, "International team leaderboards are excluded.");
  } else {
    const plan = { shape: "leaderboard", entity: { type: "teams" }, measure: "gain", ranking: "highest", seasons: [2025] };
    response = { action: "answer", status: "supported", plan: [plan], parsed: { intent_type: "leaderboard", subject_type: "team", stat: "gain", ranking: "highest", seasons: [2025] },
      scope: { domain, seasons: [2025] }, summary: { question_type: "leaderboard", match_count: 0, recorded_match_count: 0, performance_count: 0, recorded_performance_count: 0, evidence_count: 0, evidence_truncated: false, result_count: 0, results_truncated: false }, rows: [], results: [], query_budget: { used: 3, maximum: 3 } };
    await f("run").listeners.click(); assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft)), plan);
  }
  f("shape").value = "combination"; f("subject").value = "players"; f("measure").value = ""; f("ranking").value = "";
  const conditions = [["gain", ">=", "5"], ["intercepts", ">", "2"], ["feeds", "<=", "10"]];
  conditions.forEach((c, i) => ["measure", "comparator", "threshold"].forEach((part, j) => { f(`condition-${i + 1}-${part}`).value = c[j]; }));
  beforeSent = sent.length;
  f("condition-3-measure").value = "gain"; await f("run").listeners.click(); assert.equal(sent.length, beforeSent, "Duplicate measures are invalid.");
  f("condition-3-measure").value = "feeds"; f("condition-3-threshold").value = "";
  await f("run").listeners.click(); assert.equal(sent.length, beforeSent, "A partial third condition cannot be discarded.");
  f("condition-3-threshold").value = "10"; f("team-filter").value = "Hawks";
  f("seasons").value = "2025,"; await f("run").listeners.click(); assert.equal(sent.length, beforeSent);
  f("seasons").value = "2025, 2025"; await f("run").listeners.click(); assert.equal(sent.length, beforeSent);
  f("seasons").value = "2025"; f("condition-3-threshold").value = "9007199254740992";
  await f("run").listeners.click(); assert.equal(sent.length, beforeSent, "Unsafe integers must not be sent.");
  f("condition-3-threshold").value = "10";
  const typedConditions = conditions.map(([measure, comparator, threshold]) => ({ measure, comparator, threshold: Number(threshold) }));
  const plan = { shape: "combination", entity: { type: "players", team: { type: "team", name: "Hawks" } }, conditions: typedConditions, logic: "AND", grain: "player_match", seasons: [2025] };
  response = { action: "answer", status: "supported", answer: "OK", plan: [plan], parsed: { intent_type: "combination", subject_type: "player", stat: "gain", conditions: typedConditions, logic: "AND", seasons: [2025], team_filter: "Hawks" },
    scope: { domain, seasons: [2025], team: "Hawks" }, summary: { question_type: "combination", match_count: 0, recorded_match_count: 0, performance_count: 0, recorded_performance_count: 0, evidence_count: 0, evidence_truncated: false }, rows: [], query_budget: { used: 2, maximum: 3 } };
  const good = response, beforeShown = shown.length;
  for (const mismatch of [{ plan: [{ ...plan, conditions: typedConditions.slice(0, 2) }] }, { plan: [{ ...plan, logic: "OR" }] },
    { plan: [{ ...plan, entity: { type: "players" } }] }, { parsed: { ...good.parsed, conditions: [...typedConditions].reverse() } },
    { scope: { ...good.scope, team: null } }, { scope: { ...good.scope, season_range: "2024–2025" } },
    { parsed: { ...good.parsed, ranking: "highest" } }, { plan: [plan, plan] }, { plan: null }, { parsed: null }, { scope: null }]) {
    response = { ...good, ...mismatch }; await f("run").listeners.click(); assert.equal(shown.length, beforeShown);
  }
  let finish;
  response = new Promise((resolve) => { finish = resolve; });
  const pending = f("run").listeners.click();
  f("condition-3-threshold").value = "11"; form.listeners.input(); f("condition-3-threshold").value = "10"; form.listeners.input();
  finish(good); await pending; assert.equal(shown.length, beforeShown, "Reverted in-flight edits are still stale.");
  response = new Promise((resolve) => { finish = resolve; });
  const superseded = f("run").listeners.click(); current = false; generation++; finish(good); await superseded;
  assert.equal(shown.length, beforeShown); current = true;
  response = good; await f("run").listeners.click();
  assert.equal(shown.length, beforeShown + 1);
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1).draft.conditions)), typedConditions);
  assert.match(textTree(form), /cross.archive/i);
  assert.match(textTree(form), /international team leaderboard/i);
}

// A generic typed replacement consumes the archive-bound continuation exactly once.
{
  const sent = [], shown = [];
  const draft = { shape: "leaderboard", entity: { type: "players" }, measure: "gain", ranking: "highest", seasons: [2025] };
  const answer = { action: "answer", status: "supported", answer: "OK", plan: [draft], parsed: { intent_type: "leaderboard", subject_type: "player", stat: "gain", ranking: "highest", seasons: [2025] },
    scope: { domain: "domestic", seasons: [2025] }, summary: { question_type: "leaderboard", match_count: 0, recorded_match_count: 0, performance_count: 0, recorded_performance_count: 0, evidence_count: 0, evidence_truncated: false, result_count: 0, results_truncated: false }, results: [], rows: [], query_budget: { used: 3, maximum: 3 } };
  const manager = context.window.NetballStatsUI.createAskContinuation(async (path, body) => {
    sent.push({ path, ...body }); return body.draft ? answer : { action: "builder", continuation: "one-use-token" };
  });
  await manager.send({ domain: "domestic", question: "Complex" });
  const form = new ElementStub(), original = new ElementStub("domestic-builder-question"); original.value = "Complex"; form.append(original);
  context.window.NetballStatsUI.addEditableHandoff(form, { domain: "domestic", question: "Complex", unresolved: ["venue"] }, "domestic", (q, result) => shown.push(result), () => true,
    { sendDraft: (body) => manager.send(body, true), canContinue: () => manager.ready(), formatStatLabel: (s) => s, getInputGeneration: () => 0 });
  const f = (name) => form.children.find((child) => child.id === `domestic-generic-${name}`);
  form.children.filter((child) => child.id.startsWith("domestic-generic-ack-")).forEach((ack) => { ack.checked = true; });
  f("shape").value = "leaderboard"; f("subject").value = "players"; f("measure").value = "gain"; f("ranking").value = "highest"; f("seasons").value = "2025";
  await f("run").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent[1])), { path: "/ask", domain: "domestic", draft, continuation: "one-use-token" });
  assert.equal(shown.length, 1);
  await f("run").listeners.click(); assert.equal(sent.length, 2);
  assert.match(textTree(form), /start a new question/i);
}

// Recovery uses the same validated draft, never silently resets the continuation, and keeps edits.
for (const domain of ["domestic", "international"]) for (const generic of [false, true]) {
  const question = generic ? "Complex private question" : "How many times did Alex Archer record >= 3 gains in a match in 2025?";
  const plan = { domain, shape: "threshold_count", entity: { type: "player", id: 1, name: "Alex Archer" }, measure: "gain", ranking: "highest", seasons: [2025], comparator: ">=", threshold: 3, grain: "match" };
  const prefill = generic ? { domain, question, unresolved: ["venue"] } : { domain, question, shape: "count", subject_type: "player", subjects: ["Alex Archer"], subject: "Alex Archer", stat: "gain", seasons: [2025], ranking: "highest", filters: [{ stat: "gain", operator: ">=", threshold: 3 }], interpreted: plan };
  const draft = { shape: "threshold_count", entity: { type: "player", name: "Alex Archer" }, measure: "gain", seasons: [2025], comparator: ">=", threshold: 3, grain: "match" };
  const answer = { action: "answer", status: "supported", answer: "RECOVERED", plan: [draft], parsed: { intent_type: "count", subject_type: "player", player_name: "Alex Archer", stat: "gain", seasons: [2025], comparison: ">=", threshold: 3 }, scope: { domain, seasons: [2025] }, summary: { question_type: "threshold_count", match_count: 0, recorded_match_count: 0, evidence_count: 0, evidence_truncated: false }, rows: [], query_budget: { used: 2, maximum: 3 } };
  const sent = [], shown = [];
  let response = { action: "builder", continuation: "private-token" };
  const manager = context.window.NetballStatsUI.createAskContinuation(async (_path, body) => { sent.push(body); if (response instanceof Error) throw response; return await response; });
  await manager.send({ domain, question });
  const form = new ElementStub(), original = new ElementStub(`${domain}-builder-question`); original.value = question; form.append(original);
  context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, (q, result) => shown.push({ q, result }), () => true,
    { sendDraft: (body, continuing) => manager.send(body, continuing), canContinue: () => manager.ready(), formatStatLabel: (s) => s, getInputGeneration: () => 0 });
  const f = (name) => form.children.find((child) => child.id === `${domain}-${generic ? "generic" : "handoff"}-${name}`);
  const acks = form.children.filter((child) => child.id.startsWith(`${domain}-generic-ack-`));
  if (generic) {
    f("shape").value = "threshold_count"; f("subject").value = "player"; f("subject-name").value = "Alex Archer";
    f("measure").value = "gain"; f("comparator").value = ">="; f("threshold").value = "3"; f("seasons").value = "2025";
    await f("new").listeners.click(); assert.equal(sent.length, 1, "Fresh requests require acknowledgements.");
    acks.forEach((ack) => { ack.checked = true; });
  }
  assert.match(textTree(form), /2 minutes/i);
  f("seasons").value = "bad"; await f("new").listeners.click(); assert.equal(sent.length, 1);
  f("seasons").value = "2025";
  original.value += " edited"; await f("new").listeners.click(); assert.equal(sent.length, 1); original.value = question;
  const extra = new ElementStub(`${domain}-builder-missing-0`); extra.value = "extra constraint"; form.append(extra);
  await f("new").listeners.click(); assert.equal(sent.length, 1, "Additional question details cannot be ignored."); extra.value = "";
  response = Object.assign(new Error("invalid"), { code: "unavailable", continuation: "retry-token" });
  await f("run").listeners.click(); assert.equal(sent.at(-1).continuation, "private-token"); assert.match(textTree(form), /try again/i);
  response = new Error("expired"); await f("run").listeners.click(); assert.equal(sent.at(-1).continuation, "retry-token");
  const count = sent.length; await f("run").listeners.click(); assert.equal(sent.length, count, "Expired continuation must not reset implicitly.");
  assert.match(textTree(form), /start a new query/i);
  let finish; response = new Promise((resolve) => { finish = resolve; });
  const pending = f("new").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft });
  f("threshold").value = "4"; form.listeners.input(); finish(answer); await pending;
  assert.equal(shown.length, 0); assert.match(textTree(form), /start a new query/i);
  assert.equal(f("threshold").value, "4"); assert.equal(original.value, question); assert.ok(acks.every((ack) => ack.checked));
  f("threshold").value = "3";
  f(generic ? "subject-name" : "subject").value = "alex archer";
  const revisedDraft = { ...draft, entity: { type: "player", name: "alex archer" } };
  response = Object.assign(new Error("unavailable"), { code: "unavailable" });
  await f("new").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft: revisedDraft });
  assert.match(textTree(form), /new query could not be completed/i);
  response = answer; await f("new").listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft: revisedDraft });
  assert.equal(shown.length, 1); assert.equal(shown[0].q, question);
}

// Only unambiguous supported values are prefilled; original constraints still need consent.
{
  const domain = "domestic", question = "Ambiguous archive question";
  const plan = { domain, shape: "combination", logic: "AND", grain: "match", entity: { type: "players" }, seasons: [2025], conditions: [
    { measure: "gain", comparator: ">=", threshold: 5 }, { measure: "feeds", comparator: ">", threshold: 2 }
  ], team_filter: { type: "team", name: "Hawks" } };
  const open = (prefill) => {
    const form = new ElementStub(); const original = new ElementStub(`${domain}-builder-question`); original.value = question; form.append(original);
    context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, () => {}, () => true,
      { sendDraft: () => { throw new Error("must not send"); }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => 0 });
    return form;
  };
  let form = open({ domain, question, interpreted: plan, unresolved: ["venue"] });
  let f = (name) => form.children.find((child) => child.id === `${domain}-generic-${name}`);
  assert.equal(f("shape").value, "combination"); assert.equal(f("subject").value, "players");
  assert.equal(f("condition-1-measure").value, "gain"); assert.equal(f("condition-2-threshold").value, "2");
  assert.equal(f("team-filter").value, "Hawks"); assert.equal(f("seasons").value, "2025");
  await f("run").listeners.click(); assert.match(textTree(form), /acknowledge/i);
  form = open({ domain, question, seasons: [2024], interpreted: plan, unresolved: ["conditions", "team_filter", "season"] });
  assert.equal(f("condition-1-measure").value, ""); assert.equal(f("seasons").value, ""); assert.equal(f("team-filter").value, "");
  form = open({ domain: "international", question, interpreted: plan, unresolved: ["venue"] });
  assert.equal(f("shape").value, ""); assert.equal(f("subject").value, ""); assert.equal(f("seasons").value, "");
  form = open({ domain, question, interpreted: { ...plan, logic: "OR" }, unresolved: ["venue"] });
  assert.equal(f("shape").value, ""); assert.equal(f("condition-1-measure").value, "");
}

// Complex replacements also support named seasonal and head-to-head queries.
for (const domain of ["domestic", "international"]) {
  const question = "Complex request with a venue constraint";
  const prefill = { domain, question, interpreted: { venue: "home" }, unresolved: ["venue"], extra: { limit: 3 } };
  const form = new ElementStub(), original = new ElementStub(`${domain}-builder-question`); original.value = question; form.append(original);
  let response, current = true, generation = 0;
  const sent = [], shown = [];
  context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, (q, result) => shown.push(result), () => current,
    { sendDraft: async (body) => { sent.push(body); return await response; }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => generation });
  const f = (name) => form.children.find((child) => child.id === `${domain}-generic-${name}`);
  const acks = form.children.filter((child) => child.id.startsWith(`${domain}-generic-ack-`));
  assert.match(textTree(form), /home/); assert.match(textTree(form), /limit/);
  acks.forEach((ack) => { ack.checked = true; });
  assert.ok(f("shape").children.some((o) => o.value === "trend"));
  assert.ok(f("shape").children.some((o) => o.value === "team_wins"));
  const types = domain === "domestic" ? [["trend", "player"], ["trend", "team"], ["comparison", "player"], ["comparison", "team"], ["team_wins", "team"]] : [["comparison", "team", true], ["trend", "team"], ["team_wins", "team"], ["team_wins", "team", true]];
  for (const [shape, type, withCompetition] of types) {
    for (const name of ["shape", "subject", "subject-name", "second-subject", "measure", "ranking", "aggregation", "seasons", "team-filter", "opponent", "competition", "comparator", "threshold"]) f(name).value = "";
    const names = type === "team" ? ["Hawks", "Sparks"] : ["Alex Archer", "Tahlia Turner"];
    const measure = shape === "team_wins" ? "wins" : domain === "international" && shape === "trend" ? "intercepts" : type === "team" ? "team_match_score" : "gain";
    f("shape").value = shape; f("subject").value = type; f("subject-name").value = names[0]; f("measure").value = measure; f("seasons").value = "2025";
    if (shape === "comparison") { f("second-subject").value = names[1]; f("aggregation").value = "total"; }
    if (shape === "team_wins") f("opponent").value = names[1];
    if (withCompetition) f("competition").value = "Netball World Cup";
    const entity = { type, name: names[0] }, second = { type, name: names[1] };
    const draft = shape === "team_wins" ? { shape, entity, opponent: second, measure, seasons: [2025], ...(withCompetition ? { competition: "Netball World Cup" } : {}) } : shape === "trend" ? { shape, entity, measure, grain: "season", seasons: [2025] } : { shape, entities: [entity, second], measure, grain: "season", seasons: [2025], aggregation: "total", ...(withCompetition ? { competition: "Netball World Cup" } : {}) };
    const seasonal = shape !== "team_wins", competition = domain === "international" ? draft.competition : null;
    const parsed = shape === "team_wins" ? { intent_type: "count", subject_type: "team", team_name: names[0], stat: "points", measure: "wins", filter_label: `Wins against ${names[1]}`, seasons: [2025], opponent_name: names[1], competition } : { intent_type: shape, subject_type: type, subject_label: shape === "comparison" ? names.join(" vs ") : names[0], stat: measure === "team_match_score" ? "points" : measure, seasons: [2025], competition, ...(domain === "domestic" || shape === "trend" ? { [type === "team" ? "team_name" : "player_name"]: names[0] } : {}) };
    const scope = { domain, seasons: [2025], opponent: shape === "team_wins" ? names[1] : null, competition, ...(domain === "international" ? { coverage: "available international catalogues only" } : {}) };
    const rows = shape === "team_wins" ? [{ squad_id: 1, squad_name: names[0], opponent_id: 2, opponent: names[1], season: 2025, match_id: 10, team_score: 50, opponent_score: 40, total_value: 50, measure, ...(domain === "international" ? { competition_name: competition || "Other Cup", utc_start_time: null } : {}) }] : (shape === "comparison" ? names : [names[0]]).map((name, i) => ({ [type === "team" ? "squad_id" : "player_id"]: i + 1, [type === "team" ? "squad_name" : "player_name"]: name, season: 2025, match_id: 10 + i, total_value: 10 + i, measure, ...(domain === "international" ? { competition_name: competition || "Other Cup", utc_start_time: null, opponent_id: 3, opponent: "Other" } : {}) }));
    const totals = rows.map((row, i) => ({ entity_id: i + 1, entity_name: names[i], season: 2025, total_value: row.total_value, matches_played: 1, average_per_match: row.total_value }));
    const answer = { action: "answer", status: "supported", answer: "OK", plan: [draft], parsed, scope, rows, ...(seasonal ? { seasonal_results: totals } : {}), summary: { question_type: shape, match_count: rows.length, evidence_count: rows.length, evidence_truncated: false, ...(seasonal ? {} : { recorded_match_count: 1 }) }, query_budget: { used: 2, maximum: 3 } };
    const before = shown.length;
    const beforeSent = sent.length;
    for (const [key, value] of [["team-filter", "Hawks"], ["ranking", "highest"], ["comparator", ">="], ["condition-1-measure", "gain"]]) {
      f(key).value = value; await f("run").listeners.click(); f(key).value = "";
      assert.equal(sent.length, beforeSent, `${key} cannot be ignored.`);
    }
    for (const key of ["shape", "subject", "subject-name", "seasons", ...(shape === "team_wins" ? ["opponent"] : [])]) {
      const saved = f(key).value; f(key).value = ""; await f("run").listeners.click(); f(key).value = saved;
      assert.equal(sent.length, beforeSent, `${key} must be explicit.`);
    }
    if (shape === "comparison") { f("aggregation").value = ""; await f("run").listeners.click(); assert.equal(sent.length, beforeSent); f("aggregation").value = "total"; }
    for (const mismatch of [{ plan: [{ ...draft, extra: null }] }, { plan: [draft, draft] }, { plan: [{ ...draft, seasons: [2024] }] },
      { scope: { ...scope, team: "Other" } }, { scope: { ...scope, season_range: "2024–2025" } }, { scope: { ...scope, extra: null } },
      { parsed: { ...parsed, extra: null } }, { parsed: { ...parsed, opponent_name: "Other" } }, { parsed: { ...parsed, stat: "feeds" } },
      { rows: [{ ...rows[0], season: 2024 }] }, { rows: [rows[0], rows[0]] }, { rows: [{ ...rows[0], measure: "feeds" }] },
      { rows: [{ ...rows[0], extra: "unverified" }, ...rows.slice(1)] }, { rows: [{ ...rows[0], [type === "team" ? "player_name" : "squad_name"]: "Other" }, ...rows.slice(1)] },
      { summary: { ...answer.summary, performance_count: 100 } }, { summary: { ...answer.summary, evidence_count: 0 } }, { query_budget: { used: 4, maximum: 3 } },
      ...(seasonal ? [{ seasonal_results: [{ ...totals[0], entity_name: "Other" }] }, { seasonal_results: [{ ...totals[0], average_per_match: 999 }] },
        { rows: [{ ...rows[0], total_value: 999 }] }, { plan: [{ ...draft, grain: "match" }] },
        ...(shape === "comparison" ? [{ plan: [{ ...draft, entities: [second, entity] }] }, { plan: [{ ...draft, aggregation: "average" }] }, { parsed: { ...parsed, subject_label: `${names[0]} vs Other` } }] : []),
        ...(competition ? [{ scope: { ...scope, competition: "Other" } }, { rows: [{ ...rows[0], competition_name: "Other" }] }] : []),
        ...(domain === "international" && shape === "trend" ? [{ scope: { ...scope, coverage: "" } }, { scope: { ...scope, coverage: "Complete international coverage" } }, { plan: [{ ...draft, competition: "Other Cup" }] }, { rows: [{ ...rows[0], total_value: -1 }] }, { rows: [{ ...rows[0], opponent_id: 1 }] }, { rows: [{ ...rows[0], opponent: null }] }, { rows: [{ ...rows[0], competition_name: 17 }] }, { seasonal_results: [{ ...totals[0], matches_played: 2 }] }] : [])] :
        [{ rows: [{ ...rows[0], opponent_score: 50 }] }, { plan: [{ ...draft, opponent: { type: "team", name: "Other" } }] }, { parsed: { ...parsed, measure: "points" } },
          ...(domain === "international" ? [{ rows: [{ ...rows[0], competition_name: 17 }] }] : []),
          ...(domain === "international" ? [{ parsed: { ...parsed, competition: competition ? "Other" : "Other Cup" } }, { scope: { ...scope, competition: competition ? "Other" : "Other Cup" } }, { scope: { ...scope, coverage: "" } }, { scope: { ...scope, coverage: "Complete international coverage" } }, ...(competition ? [{ rows: [{ ...rows[0], competition_name: "Other" }] }, { rows: [{ ...rows[0], competition_name: null }] }] : [])] : [])])]) {
      response = { ...answer, ...mismatch }; await f("run").listeners.click(); assert.equal(shown.length, before, `${shape} must reject mismatches`);
    }
    let finish; response = new Promise((resolve) => { finish = resolve; });
    const pending = f("run").listeners.click(); f("seasons").value = "2024"; form.listeners.input(); f("seasons").value = "2025"; form.listeners.input(); finish(answer); await pending; assert.equal(shown.length, before);
    response = new Promise((resolve) => { finish = resolve; });
    const superseded = f("run").listeners.click(); current = false; generation++; finish(answer); await superseded; assert.equal(shown.length, before); current = true;
    response = answer; await f("run").listeners.click();
    assert.deepEqual(JSON.parse(JSON.stringify(sent.at(-1))), { domain, draft });
    assert.equal(shown.length, before + 1, `${shape} ${type} should render`);
    f("subject-name").value = names[0].toLowerCase();
    if (shape === "comparison") f("second-subject").value = names[1].toUpperCase();
    if (shape === "team_wins") f("opponent").value = names[1].toUpperCase();
    if (competition) f("competition").value = competition.toLowerCase();
    await f("run").listeners.click();
    assert.equal(shown.length, before + 2, `${shape} must accept case-only canonical names throughout the response`);
    f("subject-name").value = `${names[0]} Alias`;
    await f("run").listeners.click();
    assert.equal(shown.length, before + 2, "A different name must not render.");
    f("subject-name").value = names[0];
    if (shape === "comparison") f("second-subject").value = names[1];
    if (shape === "team_wins") f("opponent").value = names[1];
    if (competition) f("competition").value = competition;
    if (domain === "international" && shape === "team_wins" && competition) {
      const canonical = "Cup (Test) 2025";
      f("competition").value = canonical;
      response = { ...answer, plan: [{ ...draft, competition: canonical }], parsed: { ...parsed, competition: canonical }, scope: { ...scope, competition: canonical }, rows: [{ ...rows[0], competition_name: canonical }] };
      await f("run").listeners.click();
      assert.equal(shown.length, before + 3, "Canonical competition punctuation and years are not subject names.");
      f("competition").value = competition;
    }
    const beforeEmpty = shown.length;
    response = { ...answer, rows: [], ...(seasonal ? { seasonal_results: [] } : {}), summary: { ...answer.summary, match_count: 0, evidence_count: 0 } };
    await f("run").listeners.click(); assert.equal(shown.length, beforeEmpty + 1, "A verified empty answer should render.");
  }
  const sentBefore = sent.length;
  for (const [shape, subject, name, second, measure, seasons, aggregation, opponent, competition] of [
    ["trend", "players", "", "", "gain", "2025", "", "", ""],
    ["comparison", "player", "Alex Archer", "Alex Archer", "gain", "2025", "total", "", domain === "international" ? "Cup" : ""],
    ["comparison", "player", "Alex Archer", "Tahlia Turner", "gain", "2025", "total", "", domain === "international" ? "Cup" : ""],
    ["team_wins", "player", "Alex Archer", "", "wins", "2025", "", "Sparks", ""],
    ["comparison", "team", "Hawks", "Sparks", "team_match_score", "2025, 2025", "total", "", domain === "international" ? "Cup" : ""],
    ["comparison", "team", "Hawks", "Sparks", "team_match_score", Array.from({ length: 11 }, (_, i) => 2000 + i).join(","), "total", "", domain === "international" ? "Cup" : ""],
    ...(domain === "international" ? [["comparison", "team", "Hawks", "Sparks", "team_match_score", "2025", "total", "", ""], ["comparison", "team", "Hawks", "Sparks", "team_match_score", "2024,2025", "total", "", "Cup"], ["trend", "team", "Hawks", "", "team_match_score", "2025", "", "", ""], ["trend", "player", "Alex Archer", "", "intercepts", "2025", "", "", ""], ["trend", "team", "Hawks", "", "intercepts", "2025", "", "", "Cup"], ["team_wins", "team", "Hawks", "", "wins", "2025", "", "", ""], ["team_wins", "team", "Hawks", "", "wins", "2025", "", "Hawks", ""], ["team_wins", "team", "Hawks", "", "wins", "", "", "Sparks", ""]] : [])
  ]) {
    if (domain === "domestic" && shape === "comparison" && subject === "player" && second === "Tahlia Turner") continue;
    for (const [key, value] of Object.entries({ shape, subject, "subject-name": name, "second-subject": second, measure, seasons, aggregation, opponent, competition })) f(key).value = value;
    await f("run").listeners.click(); assert.equal(sent.length, sentBefore, `${domain} must reject invalid ${shape} fields`);
  }
  assert.doesNotMatch(JSON.stringify(events), /Complex request with a venue constraint/);
}

// Typed international handoffs seed only explicitly represented shape and fields.
{
  const question = "International request with an unsupported split";
  const open = (plan, unresolved = ["venue"]) => {
    const form = new ElementStub(), original = new ElementStub("international-builder-question"); original.value = question; form.append(original);
    context.window.NetballStatsUI.addEditableHandoff(form, { domain: "international", question, interpreted: plan, unresolved }, "international", () => {}, () => true,
      { sendDraft: () => { throw new Error("must not send"); }, canContinue: () => false, formatStatLabel: (s) => s, getInputGeneration: () => 0 });
    return form;
  };
  const entity = { type: "team", name: "Australian Diamonds" }, opponent = { type: "team", name: "New Zealand" };
  let form = open({ shape: "team_wins", entity, opponent, measure: "wins", seasons: [2023], competition: "Netball World Cup" });
  const f = (name) => form.children.find((child) => child.id === `international-generic-${name}`);
  assert.equal(f("shape").value, "team_wins"); assert.equal(f("subject-name").value, entity.name);
  assert.equal(f("opponent").value, opponent.name); assert.equal(f("competition").value, "Netball World Cup");
  assert.equal(f("seasons").value, "2023");
  await f("run").listeners.click(); assert.match(textTree(form), /no longer continue/i);
  form = open({ entity, measure: "intercepts", seasons: [2023] });
  assert.equal(f("shape").value, "", "No shape may be inferred.");
  form = open({ shape: "trend", entity, measure: "intercepts", grain: "season", seasons: [2023] }, ["subject", "seasons"]);
  assert.equal(f("shape").value, "trend"); assert.equal(f("subject-name").value, ""); assert.equal(f("seasons").value, "");
  form = open({ shape: "trend", entity, measure: "intercepts", seasons: [2023] });
  assert.equal(f("shape").value, "", "A missing grain cannot imply a trend.");
}

// A safe typed interpretation can seed fields, but contradictory or unresolved metadata cannot.
{
  const domain = "domestic", question = "Comparison with complex context";
  const entities = [{ type: "player", name: "Alex Archer" }, { type: "player", name: "Tahlia Turner" }];
  const plan = { domain, shape: "comparison", entities, measure: "gain", grain: "season", seasons: [2025], aggregation: "average" };
  const open = (prefill) => {
    const form = new ElementStub(), original = new ElementStub("domestic-builder-question"); original.value = question; form.append(original);
    context.window.NetballStatsUI.addEditableHandoff(form, prefill, domain, () => {}, () => true,
      { sendDraft: () => { throw new Error("must not send"); }, canContinue: () => true, formatStatLabel: (s) => s, getInputGeneration: () => 0 });
    return form;
  };
  let form = open({ domain, question, interpreted: plan, unresolved: ["venue"], subjects: entities.map((e) => e.name) });
  const f = (name) => form.children.find((child) => child.id === `domestic-generic-${name}`);
  assert.equal(f("shape").value, "comparison"); assert.equal(f("subject").value, "player");
  assert.equal(f("subject-name").value, entities[0].name); assert.equal(f("second-subject").value, entities[1].name);
  assert.equal(f("aggregation").value, "average"); assert.equal(f("seasons").value, "2025");
  form = open({ domain, question, interpreted: plan, unresolved: ["subject", "aggregation", "seasons"] });
  assert.equal(f("subject-name").value, ""); assert.equal(f("second-subject").value, ""); assert.equal(f("aggregation").value, ""); assert.equal(f("seasons").value, "");
  form = open({ domain, question, interpreted: plan, unresolved: ["venue"], subjects: [entities[0].name, "Other"], aggregation: "total" });
  assert.equal(f("subject-name").value, ""); assert.equal(f("second-subject").value, ""); assert.equal(f("aggregation").value, "");
  form = open({ domain, question, interpreted: { ...plan, aggregation: null }, unresolved: ["venue"] });
  assert.equal(f("aggregation").value, "", "Aggregation must never be inferred.");
}

console.log("Query rendering checks passed.");
