#!/usr/bin/env node
// Acceptance against the public HTTP route; expected values are fixture literals, never API-derived.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const fixture = (name) => fileURLToPath(new URL(`./fixtures/${name}`, import.meta.url));
function jsonl(name) {
  const path = fixture(name);
  return readFileSync(path, "utf8").split(/\r?\n/).filter((line) => line.trim()).map((line, i) => {
    try { return JSON.parse(line); } catch (error) { throw new Error(`${path}:${i + 1}: ${error.message}`); }
  });
}
const corpus = jsonl("ask-stats-v1.jsonl");
const results = jsonl("ask-stats-v1-results.jsonl");
const byId = new Map(results.map((result) => [result.id, result]));
// Literal headline anchors are checked against the synthetic SQL fixture, not the response.
const headlines = {
  D01: [["Melbourne Vixens", 80]], D02: [["Melbourne Vixens", 80]], D03: [["Liz Watson", 3]],
  D04: [[null, 2]], D05: [["Liz Watson", 10]], D06: [["Sunshine Coast Lightning", 8]],
  D07: [["Melbourne Vixens", 2]], D08: [["Grace Nweke", 50]], D09: [["Liz Watson", 35]],
  D10: [["Sunshine Coast Lightning", 240]], D11: [[null, 1]], D12: [["Melbourne Vixens", 2]],
  D13: [["West Coast Fever", 48]], D14: [["Grace Nweke", 45]], D15: [["Melbourne Vixens", 1]],
  D16: [["NSW Swifts", 72.5]], I01: [["Australian Diamonds", 78]], I02: [["Australian Diamonds", 75]],
  I03: [["Liz Watson", 2]], I04: [["Liz Watson", 26]], I05: [["Australian Diamonds", 1]],
  I06: [["Liz Watson", 50]], I07: [["New Zealand", 40]], I08: [["Australian Diamonds", 16]],
  I09: [["Jane Smith", 115]], I10: [["Australian Diamonds", 385], ["England", 299]]
};
// Leaderboards count subject-match performances, not distinct matches or ranked subjects.
const leaderboardEvidenceTotals = { D06: 10, D14: 2, I04: 2, I09: 1 };
assert.equal(corpus.length, 48, "The canonical corpus must contain exactly 48 cases");
assert.equal(new Set(corpus.map((c) => c.id)).size, 48, "Duplicate corpus IDs");
assert.equal(new Set(corpus.map((c) => c.question.trim().toLowerCase())).size, 48, "Duplicate questions");
assert.equal(results.length, 48, "Expected a result fixture for every case");
assert.equal(byId.size, results.length, "Duplicate result fixture IDs");
for (const c of corpus) {
  const expected = byId.get(c.id);
  assert.ok(expected, `${c.id}: missing result fixture`);
  assert.equal(expected.action, c.expected.action, `${c.id}: conflicting expected actions`);
  if (expected.action === "answer") {
    assert.ok(Array.isArray(expected.seasons) && expected.seasons.length, `${c.id}: missing fixture seasons`);
    assert.ok(headlines[c.id]?.length, `${c.id}: missing independent headline anchors`);
    assert.ok(Number.isInteger(leaderboardEvidenceTotals[c.id] ?? expected.summary?.match_count), `${c.id}: missing independent evidence total`);
    assert.ok(expected.first || expected.evidence?.length || expected.seasonal?.length, `${c.id}: missing fixture result`);
    assert.ok(expected.first?.match_id || expected.evidence?.some((row) => row.match_id), `${c.id}: missing source match evidence`);
  }
}

const pretty = (value) => value === undefined ? "<missing>" : JSON.stringify(value);
function compare(actual, expected, path, errors) {
  if (Array.isArray(expected)) {
    if (!Array.isArray(actual)) {
      errors.push(`${path}: expected ${pretty(expected)}, got ${pretty(actual)}`);
    } else {
      if (actual.length !== expected.length) errors.push(`${path}.length: expected ${expected.length}, got ${actual.length}`);
      expected.forEach((value, i) => compare(actual[i], value, `${path}[${i}]`, errors));
    }
  } else if (expected && typeof expected === "object") {
    for (const [key, value] of Object.entries(expected)) compare(actual?.[key], value, `${path}.${key}`, errors);
  } else if (actual !== expected) {
    errors.push(`${path}: expected ${pretty(expected)}, got ${pretty(actual)}`);
  }
}
// Plans are contracts, unlike result rows: missing, null and extra fields all matter.
function comparePlan(actual, expected, path, errors) {
  if (Array.isArray(expected)) {
    if (!Array.isArray(actual)) { errors.push(`${path}: expected ${pretty(expected)}, got ${pretty(actual)}`); return; }
    if (actual.length !== expected.length) errors.push(`${path}.length: expected ${expected.length}, got ${actual.length}`);
    expected.forEach((value, i) => comparePlan(actual[i], value, `${path}[${i}]`, errors));
  } else if (expected !== null && typeof expected === "object") {
    if (actual === null || typeof actual !== "object" || Array.isArray(actual)) {
      errors.push(`${path}: expected ${pretty(expected)}, got ${pretty(actual)}`); return;
    }
    for (const key of Object.keys(actual)) if (!Object.hasOwn(expected, key)) errors.push(`${path}.${key}: unexpected field`);
    for (const [key, value] of Object.entries(expected)) comparePlan(actual[key], value, `${path}.${key}`, errors);
  } else if (actual !== expected) errors.push(`${path}: expected ${pretty(expected)}, got ${pretty(actual)}`);
}
function expectedPlan(c) {
  const plan = structuredClone(c.expected.plan);
  for (const step of plan) {
    for (const entity of [step.entity, step.opponent, ...(step.entities ?? [])]) {
      if (entity?.name === "Australia") entity.name = "Australian Diamonds";
      if (entity?.team?.name === "Australia") entity.team.name = "Australian Diamonds";
    }
  }
  return plan;
}
function checkPlan(c, plan, errors) {
  comparePlan(plan, expectedPlan(c), "plan", errors);
}
function includesRows(actual, expected, path, errors) {
  if (!Array.isArray(actual)) {
    errors.push(`${path}: expected rows, got ${pretty(actual)}`);
    return;
  }
  for (const row of expected) {
    if (!actual.some((candidate) => { const diff = []; compare(candidate, row, "row", diff); return diff.length === 0; })) {
      errors.push(`${path}: missing ${pretty(row)}; got ${pretty(actual)}`);
    }
  }
}
function requireText(value, path, errors) {
  if (typeof value !== "string" || !value.trim()) errors.push(`${path}: expected non-empty text, got ${pretty(value)}`);
}
function expectedName(name) { return name === "Australia" ? "Australian Diamonds" : name; }

function checkHeadline(answer, anchors, shape, errors) {
  const clauses = typeof answer === "string" ? answer.split(/[;!?\n]|\.(?!\d)/) : [];
  for (const [subject, value] of anchors) {
    const number = `(?<![\\d.])${String(value).replace(".", "\\.")}(?!\\d|\\.\\d)`;
    const fact = new RegExp(["threshold_count", "team_wins", "combination"].includes(shape)
      ? `${number}\\s+(?:of\\s+\\d+|matches?\\b|wins?\\b|performances?\\b)`
      : `(?:\\b(?:was|were|scored|total|average)\\s*:?\\s*${number}|${number}\\s+(?:points|goals|intercepts|feeds|turnovers|netpoints|goal assists|gains?)\\b)`, "i");
    if (!clauses.some((clause) => (!subject || clause.toLowerCase().includes(subject.toLowerCase())) && fact.test(clause))) {
      errors.push(`headline: missing fixture fact ${pretty({ subject, value })} in ${pretty(answer)}`);
    }
  }
}

function checkAnswer(c, expected, body, errors) {
  const plan = c.expected.plan[0];
  checkPlan(c, body.plan, errors);
  if (JSON.stringify(body.plan)?.includes(c.question)) errors.push("plan: contains the raw question");
  requireText(body.answer, "answer", errors);
  checkHeadline(body.answer, headlines[c.id], plan.shape, errors);
  compare(body.scope?.domain, c.domain, "scope.domain", errors);
  compare(body.scope?.seasons, expected.seasons, "scope.seasons", errors);
  requireText(body.scope?.coverage, "scope.coverage", errors);
  if (c.domain === "international" && !/(?:selected|partial|limited)\s+(?:international\s+)?(?:catalog(?:ue)?s?|coverage|fixtures?|matches?)|(?:not (?:every|all)|only some)\s+(?:international\s+)?(?:fixtures?|matches?)|international\s+(?:catalog(?:ue)?s?|coverage|fixtures?|matches?)\s+(?:is|are)\s+(?:partial|limited|incomplete)/i.test(body.scope?.coverage ?? "")) {
    errors.push(`scope.coverage: missing international coverage caveat: ${pretty(body.scope?.coverage)}`);
  }
  compare(body.summary?.question_type, plan.shape, "summary.question_type", errors);
  const intent = { match_record: "record", threshold_count: "count", leaderboard: "leaderboard", combination: "combination", team_wins: "count", comparison: "comparison", trend: "trend" }[plan.shape];
  if (intent) compare(body.parsed?.intent_type, intent, "parsed.intent_type", errors);
  compare(body.parsed?.seasons, expected.seasons, "parsed.seasons", errors);
  if (plan.shape === "team_wins") {
    compare(body.parsed?.measure, "wins", "parsed.measure", errors);
    compare(body.parsed?.stat, "points", "parsed.stat", errors);
  } else if (plan.measure) compare(body.parsed?.stat, plan.measure === "team_match_score" ? "points" : plan.measure, "parsed.stat", errors);
  if (plan.ranking) compare(body.parsed?.ranking, plan.ranking, "parsed.ranking", errors);
  if (plan.comparator) compare(body.parsed?.comparison, plan.comparator, "parsed.comparison", errors);
  if (plan.threshold !== undefined) compare(body.parsed?.threshold, plan.threshold, "parsed.threshold", errors);
  if (plan.competition) {
    compare(body.parsed?.competition, plan.competition, "parsed.competition", errors);
    compare(body.scope?.competition, plan.competition, "scope.competition", errors);
  }
  if (plan.opponent) {
    compare(body.parsed?.opponent_name, expectedName(plan.opponent.name), "parsed.opponent_name", errors);
    compare(body.scope?.opponent, expectedName(plan.opponent.name), "scope.opponent", errors);
  }
  const entity = plan.entity;
  if (entity) {
    const kind = entity.type === "teams" ? "team" : entity.type === "players" ? "player" : entity.type;
    const subjectType = body.parsed?.subject_type;
    if (!(subjectType === kind || (!entity.name && subjectType === `${kind}s`))) {
      errors.push(`parsed.subject_type: expected ${pretty(kind)}${entity.name ? "" : " (or plural)"}, got ${pretty(subjectType)}`);
    }
    if (entity.name) compare(body.parsed?.[`${kind}_name`], expectedName(entity.name), `parsed.${kind}_name`, errors);
    if (entity.team) {
      compare(body.parsed?.team_filter, expectedName(entity.team.name), "parsed.team_filter", errors);
      compare(body.scope?.team, expectedName(entity.team.name), "scope.team", errors);
    }
  }
  if (plan.entities) {
    compare(body.parsed?.subject_type, plan.entities[0].type, "parsed.subject_type", errors);
    const names = plan.entities.map((item) => expectedName(item.name));
    const label = body.parsed?.subject_label;
    requireText(label, "parsed.subject_label", errors);
    for (const name of names) if (typeof label !== "string" || !label.includes(name)) errors.push(`parsed.subject_label: missing ${pretty(name)} in ${pretty(label)}`);
  }
  if (plan.conditions) compare(body.parsed?.conditions, plan.conditions, "parsed.conditions", errors);
  if (plan.logic) compare(body.parsed?.logic, plan.logic, "parsed.logic", errors);
  if (expected.summary) compare(body.summary, expected.summary, "summary", errors);
  if (expected.first) compare((body.results ?? body.rows)?.[0], expected.first, "first result", errors);
  if (expected.seasonal) {
    includesRows(body.seasonal_results, expected.seasonal, "seasonal_results", errors);
    if (Array.isArray(body.seasonal_results)) compare(body.seasonal_results.length, expected.seasonal.length, "seasonal_results.length", errors);
  }
  if (expected.evidence) includesRows(body.rows, expected.evidence, "rows", errors);
  if (Array.isArray(body.rows)) {
    const total = leaderboardEvidenceTotals[c.id] ?? expected.summary.match_count;
    if (body.rows.length > 20) errors.push(`rows: evidence exceeds 20 rows (${body.rows.length})`);
    if (body.rows.length > total) errors.push(`rows: ${body.rows.length} exceeds ${total} fixture performances`);
    compare(body.summary?.evidence_count, body.rows.length, "summary.evidence_count", errors);
    if (body.summary?.performance_count != null) compare(body.summary.performance_count, total, "summary.performance_count", errors);
    const truncated = total > body.rows.length;
    compare(body.summary?.evidence_truncated, truncated, "summary.evidence_truncated", errors);
    if (truncated && !(typeof body.answer === "string" && new RegExp(`\\bshowing\\s+${body.rows.length}\\s+of\\s+${total}\\b`, "i").test(body.answer))) {
      errors.push(`answer: missing truncation label showing ${body.rows.length} of ${total}`);
    }
  }
  if (!Array.isArray(body.rows) || !body.rows.length || body.rows.some((row) => !Number.isInteger(row?.match_id) || row.match_id <= 0)) {
    errors.push("rows: every evidence row must have a source match ID");
  }
}

function checkPrefill(c, body, errors) {
  const prefill = body.builder_prefill;
  if (!prefill || typeof prefill !== "object") { errors.push("builder_prefill: missing"); return; }
  compare(prefill.question, c.question, "builder_prefill.question", errors);
  compare(prefill.domain, c.domain, "builder_prefill.domain", errors);
  const understood = prefill.interpreted ?? prefill;
  for (const [key, value] of Object.entries(c.expected.prefill)) {
    if (key === "domain") continue;
    else if (key === "entities" && value.type) compare(understood.entities?.type ?? understood.group_type ?? prefill.subject_type, value.type, "builder_prefill.entities.type", errors);
    else if (key === "seasons" && value.from) {
      const seasons = understood.seasons;
      if (Array.isArray(seasons)) compare([seasons[0], seasons.at(-1)], [value.from, 2026], "builder_prefill.season bounds", errors);
      else compare(seasons, value, "builder_prefill.seasons", errors);
    } else if (key === "seasons" && value.kind === "all_available") {
      compare(understood.season_window ?? understood.seasons, value, "builder_prefill.season_window", errors);
    } else compare(understood[key], value, `builder_prefill.interpreted.${key}`, errors);
  }
  for (const item of c.expected.unresolved ?? []) {
    if (!Array.isArray(body.unresolved) || !body.unresolved.includes(item)) errors.push(`unresolved: missing ${pretty(item)} in ${pretty(body.unresolved)}`);
  }
  requireText(body.reason, "reason", errors);
  if (c.expected.reason) compare(body.reason, c.expected.reason, "reason", errors);
}

function check(c, expected, body) {
  const errors = [];
  if (!body || typeof body !== "object" || Array.isArray(body)) return ["response is not a JSON object"];
  compare(body.action, expected.action, "action", errors);
  if (!Number.isInteger(body.query_budget?.used) || body.query_budget.used < 0 || body.query_budget.used > 3 || body.query_budget.maximum !== 3) {
    errors.push(`query_budget: expected used 0..3, maximum 3; got ${pretty(body.query_budget)}`);
  }
  if (c.expected.must_not_execute || ["clarify", "builder", "unsupported"].includes(body.action)) {
    if (body.query_budget?.used > 1) errors.push(`query_budget.used: expected metadata only (<=1), got ${pretty(body.query_budget?.used)}`);
    if (body.answer != null && body.answer !== "") errors.push(`answer: non-answer must not fabricate a result, got ${pretty(body.answer)}`);
    if (!Array.isArray(body.rows) || body.rows.length) errors.push(`rows: non-answer must have no evidence rows, got ${pretty(body.rows)}`);
    for (const field of ["results", "seasonal_results", "evidence"]) {
      if (body[field] != null && (!Array.isArray(body[field]) || body[field].length)) errors.push(`${field}: non-answer must not contain results`);
    }
    for (const field of ["summary", "result", "headline", "interpretation", "count", "match_count", "recorded_match_count", "performance_count", "evidence_count", "result_count", "total_value", "average_per_match"]) {
      if (body[field] != null) errors.push(`${field}: non-answer must not contain a result`);
    }
  }
  if (body.action !== expected.action) return errors;
  if (expected.action === "answer") checkAnswer(c, expected, body, errors);
  if (expected.action === "clarify") {
    requireText(body.clarification, "clarification", errors);
    for (const item of c.expected.missing) if (!Array.isArray(body.missing) || !body.missing.includes(item)) errors.push(`missing: expected ${pretty(item)}, got ${pretty(body.missing)}`);
  }
  if (expected.action === "builder") checkPrefill(c, body, errors);
  if (expected.action === "unsupported") compare(body.reason, c.expected.reason, "reason", errors);
  return errors;
}

if (process.argv.includes("--self-test")) {
  const errors = [];
  includesRows([{ match_id: 1, total_value: 2 }], [{ match_id: 1, total_value: 3 }], "rows", errors);
  assert.equal(errors.length, 1, "A wrong evidence value must fail");
  const arrayErrors = [];
  compare([{ threshold: 40, comparator: ">=", measure: "points", extra: true }],
    [{ measure: "points", comparator: ">=", threshold: 40 }], "conditions", arrayErrors);
  assert.deepEqual(arrayErrors, [], "Object key order and extra fields must not affect array comparisons");
  compare([2024, 2025], [2024], "seasons", arrayErrors);
  assert.ok(arrayErrors.some((error) => error.includes("length")), "Unexpected array entries must fail");
  const c = corpus.find((item) => item.id === "U01");
  assert.ok(check(c, byId.get(c.id), { action: "answer", answer: "invented", rows: [], query_budget: { used: 2, maximum: 3 } }).length >= 3);
  const unsupported = { action: "unsupported", reason: c.expected.reason, rows: [], query_budget: { used: 1, maximum: 3 } };
  assert.deepEqual(check(c, byId.get(c.id), unsupported), []);
  for (const [field, value] of Object.entries({ results: [{ total_value: 10 }], seasonal_results: {}, summary: { match_count: 1 }, result: 0, evidence: "invented", headline: "invented", interpretation: "invented", count: 0 })) {
    assert.ok(check(c, byId.get(c.id), { ...unsupported, [field]: value }).some((error) => error.includes(field)), `Non-answer ${field} must fail`);
  }
  const answerCase = corpus.find((item) => item.id === "D01");
  const answer = { action: "answer", plan: expectedPlan(answerCase), answer: "Melbourne Vixens scored 80 points",  query_budget: { used: 2, maximum: 3 },
    scope: { domain: "domestic", seasons: [2025], coverage: "domestic archive" },
    parsed: { intent_type: "record", subject_type: "team", team_name: "Melbourne Vixens", stat: "points", ranking: "highest", seasons: [2025] },
    summary: { question_type: "match_record", match_count: 3, evidence_count: 3, evidence_truncated: false },
    rows: [byId.get("D01").first, { match_id: 11025 }, { match_id: 11225 }] };
  assert.deepEqual(check(answerCase, byId.get("D01"), answer), []);
  for (const badAnswer of ["Melbourne Vixens scored 79 in 2025", "Melbourne Vixens scored 180", "Melbourne Vixens scored 80.5", "Melbourne Vixens scored 79 and 80 fans attended"]) {
    assert.ok(check(answerCase, byId.get("D01"), { ...answer, answer: badAnswer }).some((error) => error.includes("headline")), `Wrong headline must fail: ${badAnswer}`);
  }
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, rows: Array(21).fill(answer.rows[0]), summary: { ...answer.summary, evidence_count: 21 } }).some((error) => error.includes("20")));
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, summary: { ...answer.summary, evidence_truncated: true } }).some((error) => error.includes("evidence_truncated")));
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, rows: answer.rows.slice(0, 1), summary: { ...answer.summary, evidence_count: 1, evidence_truncated: false } }).some((error) => error.includes("evidence_truncated")));
  const truncatedAnswer = { ...answer, rows: answer.rows.slice(0, 1), summary: { ...answer.summary, evidence_count: 1, evidence_truncated: true } };
  assert.ok(check(answerCase, byId.get("D01"), truncatedAnswer).some((error) => error.includes("truncation")));
  assert.deepEqual(check(answerCase, byId.get("D01"), { ...truncatedAnswer, answer: `${answer.answer}. Showing 1 of 3 matching performances.` }), []);
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, rows: [answer.rows[0], {}, answer.rows[2]] }).some((error) => error.includes("match ID")));
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, parsed: { ...answer.parsed, ranking: undefined } }).some((error) => error.includes("parsed.ranking")));
  const largeExpected = { ...byId.get("D01"), summary: { match_count: 23 } };
  const largeAnswer = { ...answer, answer: `${answer.answer}. Showing 20 of 23 matching performances.`,
    summary: { ...answer.summary, match_count: 23, evidence_count: 20, evidence_truncated: true },
    rows: [answer.rows[0], ...Array(19).fill({ match_id: 11025 })] };
  assert.deepEqual(check(answerCase, largeExpected, largeAnswer), []);
  assert.ok(check(answerCase, largeExpected, { ...largeAnswer, answer: `${answer.answer}. Showing 20 of 22.` }).some((error) => error.includes("truncation")));
  answer.rows = [{ ...answer.rows[0], total_value: 79 }];
  assert.ok(check(answerCase, byId.get("D01"), answer).some((error) => error.includes("total_value")));
  const winCase = corpus.find((item) => item.id === "D07");
  const win = { action: "answer", plan: expectedPlan(winCase), answer: "Melbourne Vixens: 2 wins",  query_budget: { used: 2, maximum: 3 },
    scope: { domain: "domestic", seasons: [2024], coverage: "domestic archive", opponent: "NSW Swifts" },
    parsed: { intent_type: "count", subject_type: "team", team_name: "Melbourne Vixens", measure: "wins", stat: "points", seasons: [2024], opponent_name: "NSW Swifts" },
    summary: { question_type: "team_wins", match_count: 2, evidence_count: 2, evidence_truncated: false }, rows: byId.get("D07").evidence };
  assert.deepEqual(check(winCase, byId.get("D07"), win), []);
  win.parsed.measure = "losses";
  assert.ok(check(winCase, byId.get("D07"), win).some((error) => error.includes("parsed.measure")));
  win.parsed.measure = "wins";
  win.parsed.intent_type = "record";
  assert.ok(check(winCase, byId.get("D07"), win).some((error) => error.includes("parsed.intent_type")));
  const thresholdCase = corpus.find((item) => item.id === "D03");
  const thresholdExpected = byId.get("D03");
  const threshold = { action: "answer", plan: expectedPlan(thresholdCase), answer: "Liz Watson recorded more than 100 netPoints in 3 matches.", query_budget: { used: 2, maximum: 3 },
    scope: { domain: "domestic", seasons: thresholdExpected.seasons, coverage: "domestic archive" },
    parsed: { intent_type: "count", subject_type: "player", player_name: "Liz Watson", stat: "netPoints", seasons: thresholdExpected.seasons, comparison: ">", threshold: 100 },
    summary: { question_type: "threshold_count", match_count: 3, recorded_match_count: 6, evidence_count: 3, evidence_truncated: false }, rows: thresholdExpected.evidence };
  assert.deepEqual(check(thresholdCase, thresholdExpected, threshold), []);
  assert.ok(check(thresholdCase, thresholdExpected, { ...threshold, parsed: { ...threshold.parsed, comparison: ">=" } }).some((error) => error.includes("parsed.comparison")));
  assert.ok(check(thresholdCase, thresholdExpected, { ...threshold, plan: [{ ...threshold.plan[0], grain: "season" }] }).some((error) => error.includes("plan[0].grain")));
  const builderCase = corpus.find((item) => item.id === "B04");
  const builder = { action: "builder", reason: "use builder", query_budget: { used: 1, maximum: 3 }, rows: [],
    unresolved: builderCase.expected.unresolved,
    builder_prefill: { question: builderCase.question, domain: builderCase.domain, interpreted: {
      entity: builderCase.expected.prefill.entity, measure: "team_match_score", seasons: [], season_window: { kind: "all_available" } } } };
  assert.deepEqual(check(builderCase, byId.get("B04"), builder), []);
  assert.ok(check(builderCase, byId.get("B04"), { ...builder, results: [{ total_value: 1 }] }).some((error) => error.includes("results")));
  const clarifyCase = corpus.find((item) => item.id === "C01");
  const clarify = { action: "clarify", clarification: "Which measure?", missing: clarifyCase.expected.missing, rows: [], query_budget: { used: 1, maximum: 3 } };
  assert.deepEqual(check(clarifyCase, byId.get("C01"), clarify), []);
  assert.ok(check(clarifyCase, byId.get("C01"), { ...clarify, summary: { match_count: 2 } }).some((error) => error.includes("summary")));
  builder.builder_prefill.interpreted.season_window.kind = "latest_available";
  assert.ok(check(builderCase, byId.get("B04"), builder).some((error) => error.includes("season_window")));
  const international = corpus.find((item) => item.id === "I01");
  const internationalAnswer = { action: "answer", plan: expectedPlan(international), answer: "Australian Diamonds scored 78", query_budget: { used: 2, maximum: 3 },
    scope: { domain: "international", seasons: byId.get("I01").seasons, coverage: "All international coverage" },
    parsed: { intent_type: "record", subject_type: "team", team_name: "Australian Diamonds", stat: "points", ranking: "highest", seasons: byId.get("I01").seasons },
    summary: { question_type: "match_record", match_count: 14, evidence_count: 14, evidence_truncated: false },
    rows: [byId.get("I01").first, ...Array(13).fill({ match_id: 19022 })] };
  assert.ok(check(international, byId.get("I01"), internationalAnswer).some((error) => error.includes("coverage")), "Unqualified coverage must fail");
  internationalAnswer.scope.coverage = "International coverage is complete; participation metadata may be incomplete.";
  assert.ok(check(international, byId.get("I01"), internationalAnswer).some((error) => error.includes("coverage")), "Incomplete participation is not a partial catalogue caveat");
  internationalAnswer.scope.coverage = "Available international catalogues only; not every international fixture is covered.";
  assert.deepEqual(check(international, byId.get("I01"), internationalAnswer), []);
  const teamTrend = byId.get("I08");
  const trendErrors = [];
  includesRows([{ entity_id: 901, season: 2021, total_value: 2, matches_played: 1 }],
    [teamTrend.seasonal[0]], "seasonal_results", trendErrors);
  assert.equal(trendErrors.length, 1, "Player intercepts must not pass as independent team totals");
  // Mutation tests cover every semantic class, including absent versus explicit null.
  function rejectPlan(id, mutate, label) {
    const testCase = corpus.find((item) => item.id === id);
    const candidate = expectedPlan(testCase);
    mutate(candidate);
    const errors = [];
    checkPlan(testCase, candidate, errors);
    assert.ok(errors.length, `${id}: mutation must fail: ${label}`);
  }
  rejectPlan("D01", (p) => p.push(structuredClone(p[0])), "extra operation");
  rejectPlan("D01", (p) => p.pop(), "missing operation");
  rejectPlan("D01", (p) => { p[0].measure = "points"; }, "team score is not player points");
  rejectPlan("D01", (p) => { delete p[0].ranking; }, "missing ranking");
  rejectPlan("D01", (p) => { p[0].scope = "career"; }, "extra scope");
  rejectPlan("D01", (p) => { p[0].opponent = { type: "team", name: "NSW Swifts" }; }, "extra filter");
  rejectPlan("D01", (p) => { p[0].question = "raw question"; }, "raw question");
  rejectPlan("D02", (p) => { delete p[0].season_window; }, "missing window");
  rejectPlan("D02", (p) => { p[0].season_window.count = 1; }, "window count");
  rejectPlan("D03", (p) => { p[0].grain = null; }, "null grain");
  rejectPlan("D03", (p) => { p[0].seasons.kind = "latest_available"; }, "all seasons");
  rejectPlan("D03", (p) => { p[0].comparator = ">="; }, "comparator");
  rejectPlan("D03", (p) => { p[0].threshold = null; }, "null threshold");
  rejectPlan("D04", (p) => { p[0].grain = "match"; }, "player match grain");
  rejectPlan("D05", (p) => { delete p[0].entity.name; }, "required null name");
  rejectPlan("D07", (p) => { p[0].opponent.name = "Queensland Firebirds"; }, "opponent");
  rejectPlan("D09", (p) => p[0].entities.reverse(), "entity order");
  rejectPlan("D09", (p) => p[0].seasons.reverse(), "season order");
  rejectPlan("D11", (p) => p[0].conditions.reverse(), "condition order");
  rejectPlan("D11", (p) => { p[0].conditions[0].threshold = 41; }, "condition threshold");
  rejectPlan("D11", (p) => { p[0].conditions[0].extra = true; }, "extra condition field");
  rejectPlan("D11", (p) => { p[0].logic = "OR"; }, "logic");
  rejectPlan("D16", (p) => { delete p[0].aggregation; }, "missing aggregation");
  rejectPlan("D16", (p) => { p[0].aggregation = null; }, "null aggregation");
  rejectPlan("I02", (p) => { p[0].competition = null; }, "null competition");
  rejectPlan("I04", (p) => { delete p[0].entity.team; }, "missing team filter");
  const missingPlan = [];
  checkPlan(answerCase, undefined, missingPlan);
  assert.ok(missingPlan.length, "missing plan must fail");
  assert.ok(check(answerCase, byId.get("D01"), { ...answer, plan: null }).some((error) => error.includes("plan")), "answer must require a plan");
  console.log("Fixture integrity and comparator self-tests passed (48 cases).");
} else {
  const base = (process.env.NETBALL_STATS_API_BASE_URL ?? "http://127.0.0.1:8000").replace(/\/$/, "");
  const counts = { passed: 0, failed: 0 };
  for (const category of ["domain", "action", "shape"]) {
    const grouped = {};
    for (const c of corpus) {
      const key = category === "domain" ? c.domain : category === "action" ? c.expected.action : c.expected.plan?.[0]?.shape;
      if (key) grouped[key] = (grouped[key] ?? 0) + 1;
    }
    console.log(`${category}: ${Object.entries(grouped).map(([key, count]) => `${key}=${count}`).join(", ")}`);
  }
  for (const c of corpus) {
    let errors;
    try {
      const response = await fetch(`${base}/ask`, {
        method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ domain: c.domain, question: c.question }), signal: AbortSignal.timeout(30000)
      });
      const text = await response.text();
      let body;
      try { body = JSON.parse(text); } catch { throw new Error(`HTTP ${response.status}: invalid JSON ${text.slice(0, 500)}`); }
      errors = check(c, byId.get(c.id), body);
      if (!response.ok) errors.unshift(`HTTP ${response.status}: ${pretty(body)}`);
    } catch (error) { errors = [`request failed: ${error.message}`]; }
    if (errors.length) {
      counts.failed++;
      console.error(`FAIL ${c.id} (${c.domain}, expected ${c.expected.action}):`);
      for (const error of errors) console.error(`  - ${error}`);
    } else {
      counts.passed++;
      console.log(`PASS ${c.id}`);
    }
  }
  console.log(`Ask v1 live corpus: ${counts.passed} passed, ${counts.failed} failed, ${corpus.length} total.`);
  if (counts.failed) process.exitCode = 1;
}
