#!/usr/bin/env node
import { spawn } from "node:child_process";
import os from "node:os";

const allScripts = [
  "scripts/test_browser_journeys.mjs",
  "scripts/test_stat_discovery.mjs",
  "scripts/test_stat_discovery_archives.mjs",
  "scripts/test_player_directory_browser.mjs",
  "scripts/test_international_player_profile_render.mjs",
  "scripts/test_ask_usability_browser.mjs",
  "scripts/test_chart_bundle_browser.mjs",
  "scripts/test_editorial_refresh_browser.mjs",
  "scripts/test_mobile_navigation_browser.mjs",
];

// CI runs one shard per job. Groups are balanced by observed duration (editorial ~160 s, journeys
// ~130 s, mobile ~90 s, everything else under 35 s); every script must be listed exactly once so a
// new test cannot be silently skipped. With no shard set (local runs) everything runs.
const shards = {
  1: ["scripts/test_editorial_refresh_browser.mjs", "scripts/test_player_directory_browser.mjs", "scripts/test_stat_discovery.mjs"],
  2: ["scripts/test_browser_journeys.mjs", "scripts/test_ask_usability_browser.mjs"],
  3: ["scripts/test_mobile_navigation_browser.mjs", "scripts/test_stat_discovery_archives.mjs", "scripts/test_chart_bundle_browser.mjs", "scripts/test_international_player_profile_render.mjs"],
};
const sharded = Object.values(shards).flat();
if (sharded.length !== allScripts.length || allScripts.some((script) => sharded.filter((entry) => entry === script).length !== 1)) {
  throw new Error("Every browser test must appear in exactly one shard in scripts/run_browser_tests.mjs.");
}
const shard = process.env.NETBALL_STATS_BROWSER_SHARD;
if (shard && !shards[shard]) throw new Error(`NETBALL_STATS_BROWSER_SHARD must be one of ${Object.keys(shards).join(", ")}.`);
const scripts = shard ? shards[shard] : allScripts;

const available = typeof os.availableParallelism === "function" ? os.availableParallelism() : os.cpus().length;
const requested = Number(process.env.NETBALL_STATS_BROWSER_WORKERS);
const workers = Number.isInteger(requested) && requested > 0 ? requested : Math.max(1, Math.min(3, available));

let next = 0;
let failed = false;
const running = new Set();

function stopRunning() {
  for (const child of running) {
    try { child.kill("SIGTERM"); } catch {}
  }
}

function launch() {
  if (failed || next >= scripts.length) return;
  const script = scripts[next++];
  const startedAt = Date.now();
  const child = spawn(process.execPath, [script], { cwd: process.cwd(), env: process.env, stdio: ["ignore", "pipe", "pipe"] });
  running.add(child);
  let output = "";
  child.stdout.on("data", (chunk) => { output += chunk; });
  child.stderr.on("data", (chunk) => { output += chunk; });
  child.on("error", (error) => {
    running.delete(child);
    failed = true;
    console.error(`Browser test could not start: ${script}: ${error.message}`);
    stopRunning();
    if (!running.size) process.exit(1);
  });
  child.on("close", (code, signal) => {
    running.delete(child);
    if (output) process.stdout.write(output.endsWith("\n") ? output : `${output}\n`);
    // Durations make the slowest scripts visible, so CI can be balanced instead of guessed at.
    console.log(`Browser test ${code === 0 ? "passed" : "finished"}: ${script} (${((Date.now() - startedAt) / 1000).toFixed(1)}s)`);
    if (code !== 0) {
      failed = true;
      console.error(`Browser test failed: ${script}${signal ? ` (${signal})` : ""}`);
      stopRunning();
    }
    if (!failed) launch();
    if (!running.size) process.exit(failed ? 1 : 0);
  });
}

for (let index = 0; index < workers; index += 1) launch();
