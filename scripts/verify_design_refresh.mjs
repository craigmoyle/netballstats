import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const domesticPages = [
  "index.html",
  "compare/index.html",
  "players/index.html",
  "player/index.html",
  "query/index.html",
  "round/index.html",
  "round-preview/index.html",
  "changelog/index.html",
  "home-court-advantage/index.html",
  "ideas/index.html",
  "league-composition/index.html",
  "nwar/index.html",
  "scoreflow/index.html"
];
const internationalPages = [
  "international/index.html",
  "international/query/index.html",
  "international/compare/index.html",
  "international/player/index.html",
  "international/players/index.html"
];
const pages = [...domesticPages, ...internationalPages];

for (const relativePath of pages) {
  const html = readFileSync(path.join(repoRoot, relativePath), "utf8");
  const nav = html.match(/<nav class="page-nav"[\s\S]*?<\/nav>/)?.[0] || "";

  assert.equal((html.match(/<h1\b/g) || []).length, 1, `${relativePath} must expose one primary heading`);
  assert.ok(nav, `${relativePath} is missing the shared page nav`);
  assert.match(nav, /href="\/changelog\/"/, `${relativePath} nav must link to Changelog`);
  assert.match(nav, /href="\/ideas\/"/, `${relativePath} nav must link to Ideas`);
  assert.match(html, /class="page-shell site-footer"/, `${relativePath} is missing the shared source footer`);
  assert.match(html, /Source and scope/, `${relativePath} footer must identify source and scope`);
}

for (const relativePath of domesticPages) {
  const html = readFileSync(path.join(repoRoot, relativePath), "utf8");
  const nav = html.match(/<nav class="page-nav"[\s\S]*?<\/nav>/)?.[0] || "";
  const moreMenu = nav.match(/<details class="page-nav__more"[\s\S]*?<\/details>/)?.[0] || "";
  assert.match(nav, /class="page-nav__more"/, `${relativePath} must retain the specialist research menu`);
  assert.match(moreMenu, /href="\/round\/"/, `${relativePath} must group Round recap under More`);
  assert.match(moreMenu, /href="\/round-preview\/"/, `${relativePath} must group Round preview under More`);
  assert.match(html, /2008 finals/, `${relativePath} must state domestic coverage`);
}

for (const relativePath of internationalPages) {
  const html = readFileSync(path.join(repoRoot, relativePath), "utf8");
  assert.match(html, /senior women's national-team fixtures identified in selected Champion Data catalogues/, `${relativePath} must state the senior national-team scope`);
  assert.match(html, /archive coverage may be incomplete/, `${relativePath} must state that archive coverage is incomplete`);
  assert.doesNotMatch(html, /href="\/round\//, `${relativePath} must not expose domestic round routes`);
  assert.doesNotMatch(html, /class="page-nav__more"/, `${relativePath} must retain the intentionally smaller nav`);
}

const css = readFileSync(path.join(repoRoot, "assets/styles.css"), "utf8");
assert.match(css, /\.hero-panel--masthead/, "Shared masthead hierarchy is missing");
assert.match(css, /\.site-footer/, "Shared footer treatment is missing");
assert.match(css, /\.stack-table \[data-stack-primary="true"\]/, "Dense mobile table primary rows are missing");
assert.match(css, /grid-template-columns: 1fr/, "Narrow-screen table cards must collapse to one column");

console.log(`Design refresh checks passed for ${pages.length} page shells`);
