import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const cases = readFileSync("scripts/fixtures/ask-stats-v1.jsonl", "utf8")
  .trim().split(/\r?\n/).map((line) => JSON.parse(line));
const examples = [];
for (const [domain, file] of [["domestic", "query/index.html"], ["international", "international/query/index.html"]]) {
  const html = readFileSync(file, "utf8");
  const questions = [...html.matchAll(/data-example="([^"]+)"/g)].map((match) => match[1]);
  assert.ok(questions.length >= 2, `Expected at least two ${domain} examples.`);
  for (const question of questions) {
    const fixture = cases.find((entry) => entry.domain === domain && entry.question === question);
    assert.equal(fixture?.expected.action, "answer", `Example must be a supported corpus question: ${question}`);
    examples.push({ domain, question });
  }
}

const baseUrlArg = process.argv.find((value) => value.startsWith("--base-url="));
if (baseUrlArg) {
  const baseUrl = baseUrlArg.slice("--base-url=".length).replace(/\/$/, "");
  for (const example of examples) {
    const response = await fetch(`${baseUrl}/ask`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(example)
    });
    assert.equal(response.status, 200, `Example request failed: ${example.question}`);
    const result = await response.json();
    assert.equal(result.action, "answer", `Example did not answer: ${example.question}`);
    assert.equal(result.status, "supported", `Example was not supported: ${example.question}`);
    assert.ok(result.query_budget.used <= 3, `Example exceeded its query budget: ${example.question}`);
  }
}
console.log(`Query example checks passed for ${examples.length} corpus-backed examples${baseUrlArg ? " against the API" : ""}.`);
