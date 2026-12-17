#!/usr/bin/env node
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../assets/ideas.js", import.meta.url), "utf8");

function makeElement(extra = {}) {
  const listeners = new Map();
  return {
    addEventListener(type, handler) {
      listeners.set(type, handler);
    },
    dispatch(type, event = {}) {
      return listeners.get(type)?.(event);
    },
    ...extra
  };
}

async function boot({ postJson, telemetry = { trackEvent() {} } }) {
  const statusCalls = [];
  const form = makeElement({
    category: { value: "idea" },
    message: { value: "A useful feedback note for the archive." },
    website_url: { value: "" },
    resetCalled: false,
    reset() {
      this.resetCalled = true;
    }
  });
  const status = makeElement({ textContent: "" });
  const submit = makeElement({ disabled: false });
  const domReady = [];
  const document = {
    addEventListener(type, handler) {
      if (type === "DOMContentLoaded") domReady.push(handler);
    },
    getElementById(id) {
      return { "ideas-form": form, "ideas-status": status, "ideas-submit": submit }[id] || null;
    }
  };
  const window = {
    NetballStatsUI: {
      postJson,
      showStatusBanner(element, message, tone, options) {
        statusCalls.push({ element, message, tone, options });
        element.textContent = message;
      }
    },
    NetballStatsTelemetry: telemetry
  };
  const context = { window, document, Date, String, Error, Promise, console };
  vm.runInNewContext(source, context);
  for (const handler of domReady) handler();
  return {
    statusCalls,
    submit(formEvent = { preventDefault() {} }) {
      return form.dispatch("submit", formEvent);
    },
    form,
    status,
    submitButton: submit
  };
}

// Success path uses the shared request wrapper and sends the same payload shape.
{
  const requests = [];
  const events = [];
  const page = await boot({
    postJson: async (path, body) => {
      requests.push({ path, body });
      return { ok: true };
    },
    telemetry: { trackEvent: (name, properties) => events.push({ name, properties }) }
  });
  page.submit();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(requests.length, 1, "Expected one shared postJson request.");
  assert.equal(requests[0].path, "/feedback");
  assert.equal(requests[0].body.category, "idea");
  assert.equal(requests[0].body.message, "A useful feedback note for the archive.");
  assert.equal(requests[0].body.website_url, "");
  assert.equal(typeof requests[0].body.rendered_at, "number");
  assert.equal(page.form.resetCalled, true, "Expected successful submission to reset the form.");
  assert.equal(page.submitButton.disabled, false, "Expected submit button to be re-enabled.");
  assert.equal(page.statusCalls.at(-1).tone, "success");
  assert.equal(events[0]?.name, "feedback_submitted");
}

// Timeout/network failures come back through the shared wrapper and recover the button.
{
  const page = await boot({
    postJson: async () => {
      throw new Error("The request timed out.");
    }
  });
  page.submit();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(page.statusCalls.at(-1).tone, "error");
  assert.match(page.statusCalls.at(-1).message, /took too long/i);
  assert.equal(page.submitButton.disabled, false, "Expected timed-out submit button to recover.");
}

// Rate limits preserve the server message and recover the button.
{
  const page = await boot({
    postJson: async () => {
      const error = new Error("Too many notes sent recently. Try again in an hour.");
      error.status = 429;
      throw error;
    }
  });
  page.submit();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(page.statusCalls.at(-1).tone, "error");
  assert.match(page.statusCalls.at(-1).message, /Too many notes/);
  assert.equal(page.submitButton.disabled, false, "Expected rate-limited submit button to recover.");
}

console.log("Ideas feedback checks passed.");
