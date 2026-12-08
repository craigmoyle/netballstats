import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";

const shared = readFileSync(path.join(process.cwd(), "assets", "config.js"), "utf8");
const source = readFileSync(path.join(process.cwd(), "assets", "query.js"), "utf8");
const international = readFileSync(path.join(process.cwd(), "assets", "international-query.js"), "utf8");

assert.match(shared, /function addEditableHandoff\(/, "Expected the editable handoff implementation in the shared UI helpers.");
assert.match(shared, /\baddEditableHandoff,/, "Expected the editable handoff helper to be exported.");
for (const page of [source, international]) {
  assert.doesNotMatch(page, /function addEditableHandoff\(/, "Query pages must not duplicate the editable handoff helper.");
  assert.match(page, /\baddEditableHandoff,/, "Query pages must use the shared editable handoff helper.");
}
assert.match(source, /\bpostJson\b/, "Expected the domestic query page to use the shared postJson helper.");
assert.doesNotMatch(source, /postJson\("\/query"/, "Builder queries must not bypass the bounded /ask executor.");
assert.doesNotMatch(source, /postJson\s*=\s*\([^)]*\)\s*=>\s*fetchJson/, "Missing POST support must not put question text into a GET URL.");
assert.match(source, /askContinuation\.send\(\{\s*domain:\s*"domestic",\s*question,\s*clarification_used:/,
  "Expected domestic questions to use the continuation-aware POST flow.");
assert.match(shared, /post\("\/ask",\s*continuing\s*\?/, "Expected continuations to POST to /ask.");
assert.doesNotMatch(source, /url\.searchParams\.set\("q"/,
  "Expected raw question text to stay out of browser URLs.");
assert.match(international, /askContinuation\.send\(\{\s*domain:\s*"international",\s*question:\s*request\.question,\s*clarification_used:/,
  "Expected international questions to use the same continuation-aware flow.");
assert.doesNotMatch(source, /trackEvent\([^)]*\bquestion\s*:/s,
  "Expected raw domestic questions to stay out of telemetry events.");
assert.doesNotMatch(international, /trackEvent\([^)]*\bquestion\s*:/s,
  "Expected raw international questions to stay out of telemetry events.");

console.log("Query frontend contract checks passed.");
