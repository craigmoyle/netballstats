import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const corpusPath = path.join(repoRoot, "scripts/fixtures/ask-stats-v1.jsonl");
const cases = readFileSync(corpusPath, "utf8")
  .split(/\r?\n/)
  .filter(Boolean)
  .map((line, index) => {
    try {
      return JSON.parse(line);
    } catch (error) {
      throw new Error(`${corpusPath}:${index + 1} is invalid JSON: ${error.message}`);
    }
  });

const ids = new Set();
const questions = new Set();
const actions = new Set();
const domains = new Set();

for (const testCase of cases) {
  assert.ok(testCase.id && typeof testCase.id === "string", "Every case needs a stable id.");
  assert.ok(!ids.has(testCase.id), `Duplicate case id: ${testCase.id}`);
  ids.add(testCase.id);

  assert.ok(testCase.question && typeof testCase.question === "string", `${testCase.id} needs a question.`);
  const normalizedQuestion = testCase.question.trim().toLocaleLowerCase("en-AU");
  assert.ok(!questions.has(normalizedQuestion), `Duplicate question text: ${testCase.id}`);
  questions.add(normalizedQuestion);

  assert.ok(["domestic", "international"].includes(testCase.domain), `${testCase.id} has an invalid domain.`);
  domains.add(testCase.domain);
  const expected = testCase.expected;
  assert.ok(expected && ["answer", "clarify", "builder", "unsupported"].includes(expected.action), `${testCase.id} has an invalid expected action.`);
  actions.add(expected.action);

  if (expected.action === "answer") {
    assert.ok(Array.isArray(expected.plan) && expected.plan.length >= 1 && expected.plan.length <= 3,
      `${testCase.id} answer must have one to three planned operations.`);
    for (const operation of expected.plan) {
      assert.ok(operation.shape, `${testCase.id} answer plan needs a shape.`);
      if (operation.shape === "combination") {
        assert.ok(Array.isArray(operation.conditions) && operation.conditions.length >= 2,
          `${testCase.id} combination needs at least two independently defined conditions.`);
        assert.ok(operation.conditions.every((condition) => condition.measure && condition.comparator && Number.isFinite(condition.threshold)),
          `${testCase.id} combination conditions need measure, comparator and numeric threshold.`);
      } else {
        assert.ok(operation.measure, `${testCase.id} answer plan needs a measure.`);
      }
    }
    if (/\bscore\b/i.test(testCase.question)) {
      assert.ok(expected.plan.every((operation) => operation.measure === "team_match_score"),
        `${testCase.id} uses “score” but does not query authoritative team match scores.`);
    }
  } else {
    assert.equal(expected.must_not_execute, true, `${testCase.id} must not execute before clarification or fallback.`);
  }
  if (expected.action === "clarify") {
    assert.ok(Array.isArray(expected.missing) && expected.missing.length > 0, `${testCase.id} needs an explicit clarification target.`);
  }
  if (expected.action === "builder") {
    assert.ok(expected.prefill && typeof expected.prefill === "object", `${testCase.id} must preserve understood fields for the builder.`);
  }
  if (expected.action === "unsupported") {
    assert.ok(expected.reason, `${testCase.id} needs a stable unsupported reason.`);
  }
}

assert.ok(cases.length >= 40, `Expected at least 40 distinct questions; got ${cases.length}.`);
for (const action of ["answer", "clarify", "builder", "unsupported"]) {
  assert.ok(actions.has(action), `Corpus is missing expected action: ${action}`);
}
assert.deepEqual([...domains].sort(), ["domestic", "international"]);

console.log(`Ask the Stats v1 corpus is valid: ${cases.length} distinct questions, ${[...actions].sort().join(", ")}.`);
