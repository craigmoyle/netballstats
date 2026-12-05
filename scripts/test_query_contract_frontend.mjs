import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";

const source = readFileSync(path.join(process.cwd(), "assets", "query.js"), "utf8");
const international = readFileSync(path.join(process.cwd(), "assets", "international-query.js"), "utf8");

assert.match(source, /\bpostJson\b/, "Expected the domestic query page to use the shared postJson helper.");
assert.match(source, /postJson\("\/query",\s*requestBody\)/, "Expected builder queries to POST JSON to /query.");
assert.match(source, /postJson\("\/query",\s*\{\s*question:\s*trimmed/,
  "Expected natural-language queries to POST JSON instead of placing prompts in URLs.");
assert.doesNotMatch(source, /url\.searchParams\.set\("q"/,
  "Expected raw question text to stay out of browser URLs.");
assert.match(international, /postJson\("\/international\/query",\s*\{\s*question\s*\}\)/,
  "Expected international questions to POST JSON.");
assert.doesNotMatch(source, /trackEvent\([^)]*\bquestion\s*:/s,
  "Expected raw domestic questions to stay out of telemetry events.");
assert.doesNotMatch(international, /trackEvent\([^)]*\bquestion\s*:/s,
  "Expected raw international questions to stay out of telemetry events.");

console.log("Query frontend contract checks passed.");
