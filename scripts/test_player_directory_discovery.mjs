import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

class Element {
  constructor(tag = "div") {
    this.tag = tag;
    this.children = [];
    this.dataset = {};
    this.value = "";
    this.textContent = "";
  }
  append(...children) { this.children.push(...children.flatMap((child) => child.tag === "fragment" ? child.children : [child])); }
  appendChild(child) { this.append(child); }
  replaceChildren(...children) { this.children = []; this.append(...children); }
  contains() { return false; }
  querySelector() { return this.children[0]; }
  focus() {}
  addEventListener(event, callback) { this[event] = callback; }
}
const ids = ["directory-status", "directory-total", "directory-summary", "directory-results-meta", "directory-search-input", "directory-grid", "directory-retry"];
const elements = Object.fromEntries(ids.map((id) => [id, new Element()]));
elements["directory-retry"].append(new Element("button"));
const requests = [];
const events = [];
let pendingDebounce;
const context = {
  document: {
    getElementById: (id) => elements[id],
    createElement: (tag) => new Element(tag),
    createDocumentFragment: () => new Element("fragment")
  },
  window: {
    NetballStatsUI: {
      debounce: (fn) => (...args) => { pendingDebounce = () => fn(...args); },
      fetchJson: (path, params) => new Promise((resolve, reject) => requests.push({ path, params, resolve, reject })),
      formatNumber: (n) => String(n),
      showElementStatus: (el, message) => { el.textContent = message; },
      showElementLoadingStatus: (el) => { el.textContent = "Loading"; }
    },
    NetballStatsTelemetry: { trackEvent: (...args) => events.push(args), bucketCount: () => "bucket" }
  },
  Number
};
vm.runInNewContext(await readFile("assets/players.js", "utf8"), context);
const settle = () => new Promise((resolve) => setImmediate(resolve));
const type = (value) => { elements["directory-search-input"].value = value; elements["directory-search-input"].input(); };
const flush = () => { const task = pendingDebounce; pendingDebounce = null; task(); };
const player = { player_id: 1, player_name: "Alex Archer", search_name: "alexarcher", alias_search_names: "alexoneil alexsmith", games_played: 2, first_season: 2024, last_season: 2025 };
assert.equal(requests.length, 1);
assert.equal(requests[0].path, "/players");
type("O’Neil");
flush();
requests[0].resolve({ data: [player, { player_id: 2, player_name: "Zoe Reserve", search_name: "zoereserve", alias_search_names: "", games_played: 0, first_season: null, last_season: null }, { player_id: 3, player_name: "Renée Søren", search_name: "reneesoren" }] });
await settle();
assert.equal(elements["directory-total"].textContent, "3");
assert.equal(elements["directory-grid"].children[0].children[1].textContent, "Alex Archer");
assert.match(elements["directory-grid"].children[0].children[2].textContent, /2 recorded matches.*2024.*2025/);
for (const query of ["alex o-neil", "ALEX O'NEIL", "Alex Archer", "Alex Smith"]) {
  type(query); flush();
  assert.equal(elements["directory-grid"].children[0].children[1].textContent, "Alex Archer", query);
}
type("reserve"); flush();
assert.equal(elements["directory-grid"].children[0].children[2].textContent, "0 recorded matches");
type("RENÉE SØREN"); flush();
assert.equal(elements["directory-grid"].children[0].children[1].textContent, "Renée Søren");
assert.equal(elements["directory-grid"].children[0].children[2].textContent, "");
for (const query of ["missing", "%", "neilalex"]) {
  type(query); flush();
  assert.match(elements["directory-grid"].children[0].textContent, /No players matched/, query);
}
type(""); flush();
assert.equal(elements["directory-grid"].children.length, 3);
assert.equal(requests.length, 1, "Filtering must not make HTTP requests");
assert.ok(!JSON.stringify(events).includes("O’Neil"));

const retryElements = Object.fromEntries(ids.map((id) => [id, new Element()]));
const retryButton = new Element("button");
retryElements["directory-retry"].append(retryButton);
const retries = [];
const retryContext = {
  ...context,
  document: { ...context.document, getElementById: (id) => retryElements[id] },
  window: { ...context.window, NetballStatsUI: { ...context.window.NetballStatsUI,
    fetchJson: (path, params) => new Promise((resolve, reject) => retries.push({ path, params, resolve, reject })) } }
};
vm.runInNewContext(await readFile("assets/players.js", "utf8"), retryContext);
retryElements["directory-search-input"].value = "O’Neil";
retries[0].reject(Object.assign(new Error("private"), { status: 429, retryAfter: "12" }));
await settle();
assert.match(retryElements["directory-status"].textContent, /12 seconds/);
assert.equal(retryElements["directory-retry"].hidden, false);
retryButton.click();
retryButton.click();
assert.equal(retries.length, 2, "Retry is single-flight even for repeated activation");
assert.equal(retryButton.disabled, true);
retries[1].resolve({ data: [player, ...Array.from({ length: 1999 }, (_, i) => ({ player_id: i + 2, player_name: `Player ${i}` }))] });
await settle();
assert.equal(retryElements["directory-total"].textContent, "2000");
assert.match(retryElements["directory-summary"].textContent, /first 2,000/);
assert.equal(retryElements["directory-search-input"].value, "O’Neil");
assert.equal(retryElements["directory-grid"].children.length, 1);
assert.equal(retryElements["directory-retry"].hidden, true);
assert.ok(retries.every(({ path, params }) => path === "/players" && params === undefined));
console.log("Player directory discovery checks passed.");
