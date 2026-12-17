const {
  addEditableHandoff,
  createAskContinuation,
  postJson,
  formatNumber,
  formatStatLabel = (stat) => stat,
  showElementLoadingStatus = () => {},
  showElementStatus = () => {},
  syncResponsiveTable = () => {},
  playerProfileUrl = (playerId) => `/international/player/?player_id=${encodeURIComponent(playerId)}`
} = window.NetballStatsUI || {};
const {
  bucketCount = () => "unknown",
  trackEvent = () => {}
} = window.NetballStatsTelemetry || {};

let pendingClarification = null;
let clarificationForm = null;
let questionRunning = false;
let comparisonRunning = false;
let lastBuilderQuestion = "";
let activeBuilderHandoff = null;
let inputGeneration = 0;
const askContinuation = createAskContinuation(postJson);

const elements = {
  form: document.getElementById("query-form"),
  input: document.getElementById("question-input"),
  clear: document.getElementById("query-clear"),
  status: document.getElementById("query-status"),
  help: document.getElementById("query-help"),
  results: document.getElementById("query-results"),
  resultsQuestion: document.getElementById("results-question"),
  resultsContent: document.getElementById("results-content"),
  builder: document.getElementById("query-builder"),
  builderContent: document.getElementById("query-builder-content"),
  comparisonStart: document.getElementById("comparison-start"),
  comparisonPanel: document.getElementById("comparison-panel"),
  comparisonForm: document.getElementById("comparison-form"),
  comparisonTeam1: document.getElementById("comparison-team-1"),
  comparisonTeam2: document.getElementById("comparison-team-2"),
  comparisonCompetition: document.getElementById("comparison-competition"),
  comparisonSeason: document.getElementById("comparison-season"),
  comparisonAggregation: document.getElementById("comparison-aggregation"),
  comparisonStatus: document.getElementById("comparison-status"),
  comparisonSubmit: document.getElementById("comparison-submit")
};

function showStatus(message, tone = "neutral", options = {}) {
  if (!elements.status) return;
  showElementStatus(elements.status, message, tone, options);
}

function showLoadingStatus(messages, kicker) {
  showElementLoadingStatus(elements.status, messages, kicker);
}

function appendText(parent, tagName, text, className = "") {
  const node = document.createElement(tagName);
  if (className) node.className = className;
  node.textContent = text;
  parent.appendChild(node);
  return node;
}

function rowValue(row, ...keys) {
  for (const key of keys) {
    if (row?.[key] !== undefined && row[key] !== null) return row[key];
  }
  return "-";
}

function renderRows(content, result) {
  const rows = Array.isArray(result.rows) ? result.rows.slice(0, 20) : [];
  if (!rows.length) return;

  const table = document.createElement("table");
  table.className = "table query-table stack-table";
  const intentType = result.parsed?.intent_type || result.intent_type || "";
  const questionType = result.summary?.question_type || "";
  const subjectType = result.parsed?.subject_type || "";
  const stat = result.parsed?.stat || result.stat;
  const statLabel = stat ? formatStatLabel(stat) : (result.parsed?.stat_label || result.stat_label || "Stat total");
  const isMatchRecord = ["player_record", "team_record", "record"].includes(intentType) || questionType === "match_record";
  const isThresholdCount = intentType === "count" || questionType === "threshold_count" || questionType === "team_wins";
  const isTeam = subjectType === "team" || subjectType === "teams" || intentType.startsWith("team_");
  const conditions = Array.isArray(result.parsed?.conditions) ? result.parsed.conditions : [];
  const hasScores = rows.some((row) => row.team_score != null || row.opponent_score != null);
  const hasMatchId = rows.some((row) => row.match_id != null);
  const hasRound = rows.some((row) => row.round_number != null);
  appendText(table, "caption", isMatchRecord ? "Matching match records" : isThresholdCount ? "Qualifying match evidence" : "Supporting match evidence");

  const thead = document.createElement("thead");
  const headRow = document.createElement("tr");
  const headings = [isTeam ? "Team" : "Player", ...(!isTeam ? ["Team"] : []), "Opponent", "Season", "Date", "Competition",
    ...(conditions.length ? conditions.map((condition) => formatStatLabel(condition.measure)) : [statLabel]),
    ...(hasScores ? ["Team score", "Opponent score"] : []), ...(hasRound ? ["Round"] : []), ...(hasMatchId ? ["Match ID"] : [])];
  headings.forEach((heading) => {
    const th = appendText(headRow, "th", heading);
    th.scope = "col";
  });
  thead.appendChild(headRow);

  const tbody = document.createElement("tbody");
  rows.forEach((row) => {
    const tr = document.createElement("tr");
    const subjectCell = document.createElement("td");
    const playerId = row.player_id;
    const subject = rowValue(row, "player_name", "team_name", "squad_name");
    if (playerId) {
      const link = appendText(subjectCell, "a", `${subject}`, "table-link");
      link.href = playerProfileUrl(playerId, "international");
    } else {
      subjectCell.textContent = `${subject}`;
    }
    tr.appendChild(subjectCell);

    if (!isTeam) appendText(tr, "td", `${rowValue(row, "team_name", "squad_name")}`);
    const opponent = rowValue(row, "opponent", "opponent_name");
    const match = opponent !== "-" ? opponent : (row.home_squad_name && row.away_squad_name ? `${row.home_squad_name} vs ${row.away_squad_name}` : "-");
    appendText(tr, "td", `${match}`);
    appendText(tr, "td", `${rowValue(row, "season")}`);
    // Match the API answer's date prefix; its UTC timestamps can lack a timezone suffix.
    const date = row.utc_start_time || row.local_start_time || row.date;
    appendText(tr, "td", date ? `${String(date).slice(0, 10)} (${row.utc_start_time ? "UTC" : "as recorded"})` : "--");
    appendText(tr, "td", `${rowValue(row, "competition_name", "competition")}`);
    if (conditions.length) conditions.forEach((condition) => appendText(tr, "td", formatNumber(rowValue(row, condition.measure)), "num"));
    else appendText(tr, "td", formatNumber(rowValue(row, "total_value")), "num");
    if (hasScores) {
      appendText(tr, "td", formatNumber(rowValue(row, "team_score")), "num");
      appendText(tr, "td", formatNumber(rowValue(row, "opponent_score")), "num");
    }
    if (hasRound) appendText(tr, "td", `${rowValue(row, "round_number")}`);
    if (hasMatchId) appendText(tr, "td", `${rowValue(row, "match_id")}`);
    tbody.appendChild(tr);
  });

  table.append(thead, tbody);
  const wrapper = document.createElement("div");
  wrapper.className = "table-wrapper";
  wrapper.appendChild(table);
  content.appendChild(wrapper);
  syncResponsiveTable(table);
}

function renderAggregateResults(content, result) {
  const seasonal = Array.isArray(result.seasonal_results);
  const allRows = seasonal ? result.seasonal_results : result.results;
  if (!Array.isArray(allRows) || !allRows.length) return;
  const rows = seasonal ? allRows : allRows.slice(0, 20);
  const isTeam = ["team", "teams"].includes(result.parsed?.subject_type);
  const count = result.summary?.result_count ?? allRows.length;
  appendText(content, "p", seasonal
    ? "Recorded totals and averages by subject and season. Missing data is not zero; shared fixtures can appear for multiple subjects."
    : `Showing ${rows.length} of ${formatNumber(count)} ranked subjects.${result.summary?.results_truncated || count > rows.length || allRows.length > rows.length ? " Results truncated." : ""}`, "query-answer__meta");
  const table = document.createElement("table");
  table.className = "table query-table stack-table";
  appendText(table, "caption", seasonal ? "Seasonal results" : "Leaderboard results");
  const thead = document.createElement("thead");
  const head = document.createElement("tr");
  (seasonal ? ["Subject", "Season", "Total", "Recorded matches", "Average per match"] : ["Position", isTeam ? "Team" : "Player", "Total", "Recorded matches"]).forEach((label) => {
    const th = appendText(head, "th", label); th.scope = "col";
  });
  thead.appendChild(head);
  const tbody = document.createElement("tbody");
  rows.forEach((entry, index) => {
    const tr = document.createElement("tr");
    if (!seasonal) appendText(tr, "td", String(entry.result_rank ?? index + 1));
    const subject = document.createElement("td");
    const name = seasonal ? entry.entity_name : (entry.player_name || entry.squad_name);
    const id = seasonal ? entry.entity_id : entry.player_id;
    if (!isTeam && id != null) {
      const link = appendText(subject, "a", name || "--", "table-link");
      link.href = playerProfileUrl(id, "international");
    } else subject.textContent = name || "--";
    tr.appendChild(subject);
    if (seasonal) appendText(tr, "td", `${entry.season ?? "--"}`);
    appendText(tr, "td", formatNumber(entry.total_value), "num");
    appendText(tr, "td", formatNumber(entry.matches_played), "num");
    if (seasonal) appendText(tr, "td", formatNumber(entry.average_per_match), "num");
    tbody.appendChild(tr);
  });
  table.append(thead, tbody);
  const wrapper = document.createElement("div");
  wrapper.className = "table-wrapper";
  wrapper.appendChild(table); content.appendChild(wrapper);
  syncResponsiveTable(table);
}

function correctedSeasonQuestion(original, reply) {
  const years = original.match(/\b[12]\d{3}\b/g) || [];
  // shortcut: ambiguous or complex season wording requires editing the original; use structured season spans if the API provides them.
  const season = original.match(/\b(?:in|during|for|from|since)\s+(?:the\s+)?[12]\d{3}\b(?=\s*(?:$|[?!.;,]|season\b|against\b|for\b|with\b|at\b|by\b|when\b|onwards?\b))|\bin\s+(?:the\s+)?[12]\d{3}(?=\s+[a-z][a-z\s-]*\b(?:cup|trophy|championship)\b)|\bseason\s+[12]\d{3}\b|\b[12]\d{3}(?=\s+season\b)/i);
  const correction = reply.match(/^(?:(?:in|for|during)\s+)?(?:the\s+)?(?:season\s+)?([12]\d{3})(?:\s+season)?[.!?]?$/i);
  if (years.length !== 1 || !season || !correction) return null;
  return original.replace(/\b[12]\d{3}\b/, correction[1]);
}

function isEntityCorrection(missing) {
  return missing.some((item) => ["entity", "opponent", "competition", "comparison_entity", "comparison_entity_or_period"].includes(item));
}

function correctedEntityQuestion(original, target, reply) {
  // shortcut: the API provides no entity spans; require an explicit unique target until it does.
  if (!target || !reply) return null;
  const pattern = new RegExp(target.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "giu");
  const match = pattern.exec(original);
  if (!match) return null;
  pattern.lastIndex = match.index + 1;
  if (pattern.exec(original)) return null;
  const before = original.slice(0, match.index);
  const after = original.slice(match.index + match[0].length);
  if (/[\p{L}\p{N}_'’\-]$/u.test(before) || /^[\p{L}\p{N}_\-]/u.test(after) || /^['’](?!s\b)/i.test(after)) return null;
  if (match[0].toLowerCase() === reply.toLowerCase()) return null;
  return before + reply + after;
}

function unsupportedMessage(reason) {
  if (reason === "prediction_not_in_archive" || reason === "future_fixture_prediction_not_in_archive") {
    return "The archive records past matches; it cannot predict future results.";
  }
  if (reason === "not_evidence_backed_by_archive") {
    return "The archive cannot answer that question from match evidence.";
  }
  if (reason === "percentage_not_supported_in_ask") return `Percentage questions aren't supported in Ask. For ${formatStatLabel("goalShootingPercentage")}, use the international leaderboard.`;
  if (reason === "question_too_long") return "The question must be 500 characters or fewer.";
  return "That question cannot be answered from this archive.";
}

function showClarificationForm(candidates = []) {
  const names = [...new Set(candidates.map((candidate) => typeof candidate === "string" ? candidate : candidate?.name).filter((name) => typeof name === "string" && name.trim()))];
  if (names.length) appendText(elements.resultsContent, "p", `Possible matches: ${names.join(", ")}. Choose a name and identify the text to replace, or edit the original question.`);
  const form = document.createElement("form");
  form.className = "field";
  const label = document.createElement("label");
  label.htmlFor = "international-query-clarification";
  const seasonCorrection = pendingClarification.missing.includes("season_not_in_archive");
  const entityCorrection = isEntityCorrection(pendingClarification.missing);
  label.textContent = !seasonCorrection && !entityCorrection && pendingClarification.question.length >= 499
    ? "Shorten the original question before answering the follow-up."
    : "Your answer to the follow-up";
  const input = document.createElement("input");
  input.id = label.htmlFor;
  input.type = "text";
  input.maxLength = seasonCorrection || entityCorrection ? 500 : Math.max(0, 499 - pendingClarification.question.length);
  form.append(label, input);
  let targetInput;
  if (entityCorrection) {
    const targetLabel = document.createElement("label");
    targetLabel.htmlFor = "international-query-clarification-target";
    targetLabel.textContent = "Name to replace, exactly as written in the question (or edit the original question)";
    targetInput = document.createElement("input");
    targetInput.id = targetLabel.htmlFor;
    targetInput.type = "text";
    targetInput.maxLength = 500;
    form.append(targetLabel, targetInput);
  }
  const button = document.createElement("button");
  button.type = "submit";
  button.className = "button button--primary";
  button.textContent = "Continue";
  form.appendChild(button);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    const reply = input.value.trim();
    if (!reply) {
      showStatus("Add the missing detail first.", "error");
      input.focus();
      return;
    }
    await submitQuery(reply, true, false, targetInput?.value.trim() || "");
  });
  clarificationForm = form;
  elements.resultsContent.appendChild(form);
  input.focus();
}

function renderResult(question, result) {
  activeBuilderHandoff = null;
  if (elements.resultsQuestion) elements.resultsQuestion.textContent = question;
  if (!elements.resultsContent) return;

  elements.resultsContent.replaceChildren();
  clarificationForm = null;
  appendText(elements.resultsContent, "h2", result.action === "unsupported"
    ? unsupportedMessage(result.reason)
    : (result.answer || result.clarification || result.reason || "No answer is available."), "query-answer");
  const scopeMeta = [
    Array.isArray(result.scope?.seasons) && result.scope.seasons.length
      ? `Seasons used: ${result.scope.seasons.join(", ")}`
      : (result.scope?.season_range ? `Season range: ${result.scope.season_range}` : ""),
    result.scope?.coverage || ""
  ].filter(Boolean).join(" · ");
  if (scopeMeta) appendText(elements.resultsContent, "p", scopeMeta, "query-answer__meta");
  if (result.status === "supported") {
    const parsed = result.parsed || {};
    const filter = parsed.filter_label || (Array.isArray(parsed.conditions) && parsed.conditions.length ? parsed.conditions.map((condition) => `${formatStatLabel(condition.measure)} ${condition.comparator} ${formatNumber(condition.threshold)}`).join(` ${parsed.logic || "AND"} `) : "") || ((parsed.comparison_label || parsed.comparison) && parsed.threshold != null
      ? `${parsed.comparison_label || parsed.comparison} ${formatNumber(parsed.threshold)}` : "");
    const details = [
      parsed.stat ? `Stat: ${formatStatLabel(parsed.stat)}` : "",
      filter ? `Filter: ${filter}` : "",
      parsed.ranking ? `Ranking: ${parsed.ranking}` : "",
      parsed.intent_type === "comparison" && ["total", "average"].includes(parsed.aggregation) ? `Compare by: ${parsed.aggregation === "average" ? "Average per match" : "Total"}` : "",
      parsed.team_filter || result.scope?.team ? `Team: ${parsed.team_filter || result.scope.team}` : "",
      parsed.opponent_name || result.scope?.opponent ? `Opponent: ${parsed.opponent_name || result.scope.opponent}` : "",
      parsed.competition || result.scope?.competition ? `Competition: ${parsed.competition || result.scope.competition}` : ""
    ].filter(Boolean).join(" · ");
    if (details) appendText(elements.resultsContent, "p", details, "query-answer__meta");
    const rows = Array.isArray(result.rows) ? result.rows : [];
    const shown = Math.min(rows.length, 20);
    const count = result.summary?.performance_count ?? result.summary?.match_count ?? rows.length;
    const unit = Array.isArray(result.seasonal_results) ? "subject-match records" : "matching performances";
    renderAggregateResults(elements.resultsContent, result);
    if (shown) {
      appendText(elements.resultsContent, "p", `Showing ${shown} of ${formatNumber(count)} ${unit}.${result.summary?.evidence_truncated || count > shown || rows.length > shown ? " Evidence truncated." : ""}`, "query-answer__meta");
    } else {
      appendText(elements.resultsContent, "p", count > 0 ? `Matching performances found, but evidence rows are unavailable.${result.summary?.evidence_truncated ? " Evidence truncated." : ""}` : "No matching records. Try a different season, team or stat, or choose an example above.", "query-answer__meta");
    }
    renderRows(elements.resultsContent, result);
  }

  if (result.action === "unsupported") appendText(elements.resultsContent, "p", "Edit your question or choose an example above.", "query-answer__meta");
  if (elements.results) elements.results.hidden = false;
  if (elements.builder) elements.builder.hidden = true;
  if (result.status === "clarify" && pendingClarification) showClarificationForm(Array.isArray(result.candidates) ? result.candidates : []);
}

function renderBuilder(question, result) {
  activeBuilderHandoff = null;
  const prefill = { ...result.builder_prefill, candidates: result.candidates || result.builder_prefill?.candidates };
  elements.builderContent?.replaceChildren();
  const note = document.createElement("p");
  note.className = "query-builder__lead";
  note.textContent = askContinuation.ready()
    ? "This query could not run as asked. Edit the original question or, where available, rebuild it using the fields below."
    : "This query can no longer continue. Start a new query with the fields below or start a new question in the main form.";
  elements.builderContent?.appendChild(note);

  const labels = {
    domain: "Archive", shape: "Shape", subject_type: "Subject type", subjects: "Subjects", subject: "Subject",
    stat: "Stat", seasons: "Seasons", season_window: "Season window", scope: "Scope", ranking: "Ranking",
    team_filter: "Team", opponent: "Opponent", competition: "Competition", filters: "Thresholds",
    logical_operator: "Filter logic", interpreted: "Full interpretation", interpreted_plan: "Full plan", candidates: "Possible matches"
  };
  const list = document.createElement("dl");
  list.className = "hero-profile-list";
  for (const [key, label] of Object.entries(labels)) {
    const value = prefill[key];
    if (value == null || value === "" || (Array.isArray(value) && !value.length)) continue;
    const term = document.createElement("dt");
    term.textContent = label;
    const detail = document.createElement("dd");
    detail.style.overflowWrap = "anywhere";
    if (key === "stat") {
      detail.textContent = formatStatLabel(value);
    } else if (key === "filters" && Array.isArray(value)) {
      detail.textContent = value.map((filter) => `${filter.operator || "?"} ${filter.threshold ?? "?"} ${filter.stat ? formatStatLabel(filter.stat) : ""}`).join("; ");
    } else if (key === "opponent" && value.name) {
      detail.textContent = value.name;
    } else if (key === "season_window" && value.kind === "latest_available") {
      detail.textContent = `Latest ${value.count} available seasons`;
    } else {
      detail.textContent = Array.isArray(value) && value.every((item) => typeof item !== "object")
        ? value.join(", ") : typeof value === "object" ? JSON.stringify(value) : String(value);
    }
    list.append(term, detail);
  }
  elements.builderContent?.appendChild(list);

  const form = document.createElement("form");
  form.className = "query-form";
  const label = document.createElement("label");
  label.htmlFor = "international-builder-question";
  label.textContent = "Edit your question";
  const input = document.createElement("textarea");
  input.id = label.htmlFor;
  input.maxLength = 500;
  input.value = question;
  input.rows = 3;
  input.className = "builder-search-input";
  form.append(label, input);
  const unresolved = Array.isArray(result.unresolved) ? result.unresolved
    : result.unresolved && typeof result.unresolved === "object" ? Object.entries(result.unresolved).map(([key, value]) => `${key}: ${typeof value === "string" ? value : JSON.stringify(value)}`) : [];
  const missing = [...(Array.isArray(result.missing) ? result.missing : []), ...unresolved];
  const additions = missing.map((item, index) => {
    const key = typeof item === "string" ? item.split(":")[0] : "";
    if ((isEntityCorrection([key]) && (key !== "opponent" || /\b(?:against|beat|beats|beating)\b/i.test(question))) || key === "season_not_in_archive") {
      const instruction = document.createElement("p");
      instruction.textContent = `Edit the question directly to resolve ${key.replaceAll("_", " ")}.`;
      form.appendChild(instruction);
      return null;
    }
    const detailLabel = document.createElement("label");
    detailLabel.htmlFor = `international-builder-missing-${index}`;
    detailLabel.textContent = `Add detail: ${typeof item === "string" ? item.replaceAll("_", " ") : JSON.stringify(item)}`;
    const detail = document.createElement("input");
    detail.id = detailLabel.htmlFor;
    detail.type = "text";
    detail.className = "builder-search-input";
    form.append(detailLabel, detail);
    return detail;
  }).filter(Boolean);
  addEditableHandoff(form, { ...prefill, question, missing: result.missing, unresolved: result.unresolved }, "international", (revised, answer) => {
    if (elements.input) elements.input.value = revised;
    lastBuilderQuestion = answer.action === "builder" ? revised : "";
    if (answer.action === "builder") {
      renderBuilder(revised, answer);
      showStatus(askContinuation.ready() ? "This query still needs a change." : "This query can no longer continue. Start a new question in the main form.", askContinuation.ready() ? "neutral" : "error", { kicker: "Builder" });
      return;
    }
    if (answer.action === "clarify") {
      pendingClarification = { question: revised, missing: answer.missing || [] };
      renderResult(revised, { ...answer, status: "clarify" });
      showStatus(askContinuation.ready() ? (answer.clarification || "One detail is missing.") : "This query can no longer continue. Start a new question in the main form.", askContinuation.ready() ? "neutral" : "error", { kicker: "Need one detail" });
      return;
    }
    pendingClarification = null;
    renderResult(revised, answer);
    const supported = answer.action === "answer" && answer.status === "supported";
    showStatus(supported ? "Archive answer ready." : "Edit your question or choose an example above.", supported ? "success" : "error", { kicker: supported ? "Ready" : "Not supported" });
  }, () => !questionRunning && activeBuilderHandoff === form && !elements.builder?.hidden && form.parentElement === elements.builderContent && elements.input?.value.trim() === question.trim(), { sendDraft: (body, continuing) => askContinuation.send(body, continuing), canContinue: () => askContinuation.ready(), formatStatLabel, getInputGeneration: () => inputGeneration });
  const status = document.createElement("p");
  status.setAttribute("role", "status");
  const button = document.createElement("button");
  button.type = "submit";
  button.className = "button button--primary";
  button.textContent = "Run revised question";
  form.append(status, button);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    const refined = [input.value.trim(), ...additions.map((field) => field.value.trim()).filter(Boolean)].filter(Boolean).join(" ");
    if (!refined || refined === question.trim()) {
      status.textContent = "Edit the question or add a missing detail before trying again.";
      return;
    }
    if (refined.length > 500) {
      status.textContent = "The combined question must be 500 characters or fewer.";
      return;
    }
    if (!askContinuation.ready()) {
      status.textContent = "This query is busy or can no longer continue. Wait or start a new question in the main form.";
      return;
    }
    if (elements.input) elements.input.value = refined;
    await submitQuery(refined, false, true);
  });
  elements.builderContent?.appendChild(form);
  activeBuilderHandoff = form;
  if (elements.builder) elements.builder.hidden = false;
  if (elements.results) elements.results.hidden = true;
  input.focus();
}

function cancelComparisonRequest() {
  comparisonRunning = false;
  if (elements.comparisonSubmit) elements.comparisonSubmit.disabled = false;
  if (elements.comparisonStatus) elements.comparisonStatus.textContent = "";
}

function closeComparison() {
  cancelComparisonRequest();
  if (elements.comparisonPanel) elements.comparisonPanel.hidden = true;
  elements.comparisonStart?.setAttribute("aria-expanded", "false");
}

function startComparison() {
  inputGeneration += 1;
  askContinuation.reset();
  questionRunning = false;
  elements.help?.querySelectorAll("[data-example]").forEach((button) => { button.disabled = false; });
  cancelComparisonRequest();
  pendingClarification = null;
  clarificationForm?.remove();
  clarificationForm = null;
  activeBuilderHandoff = null;
  lastBuilderQuestion = "";
  if (elements.input) elements.input.value = "";
  if (elements.results) elements.results.hidden = true;
  if (elements.builder) elements.builder.hidden = true;
  elements.comparisonForm?.reset();
  if (elements.comparisonStatus) elements.comparisonStatus.textContent = "";
  if (elements.comparisonPanel) elements.comparisonPanel.hidden = false;
  elements.comparisonStart?.setAttribute("aria-expanded", "true");
  showStatus("");
  elements.comparisonTeam1?.focus();
}

function comparisonMatches(result, draft) {
  const sameName = (a, b) => typeof a === "string" && typeof b === "string" && a.trim().toLowerCase() === b.trim().toLowerCase();
  const sameSeasons = (value) => Array.isArray(value) && value.length === 1 && value[0] === draft.seasons[0];
  const plan = Array.isArray(result.plan) && result.plan.length === 1 ? result.plan[0] : null;
  const parsed = result.parsed || {};
  const scope = result.scope || {};
  return result.action === "answer" && result.status === "supported" && plan &&
    Object.keys(plan).every((key) => ["shape", "entities", "measure", "seasons", "grain", "aggregation", "competition"].includes(key)) &&
    plan.shape === draft.shape && plan.measure === draft.measure && plan.grain === draft.grain && plan.aggregation === draft.aggregation &&
    sameName(plan.competition, draft.competition) && sameSeasons(plan.seasons) &&
    Array.isArray(plan.entities) && plan.entities.length === 2 && plan.entities.every((entity, index) =>
      entity && entity.type === "team" && sameName(entity.name, draft.entities[index].name) && Object.keys(entity).every((key) => ["type", "name"].includes(key))) &&
    parsed.intent_type === "comparison" && parsed.subject_type === "team" && parsed.stat === "points" &&
    sameName(parsed.subject_label, draft.entities.map((entity) => entity.name).join(" vs ")) &&
    sameSeasons(parsed.seasons) && sameName(parsed.competition, draft.competition) &&
    (parsed.grain == null || parsed.grain === draft.grain) && (parsed.aggregation == null || parsed.aggregation === draft.aggregation) &&
    (parsed.measure == null || parsed.measure === draft.measure) && (parsed.season == null || parsed.season === draft.seasons[0]) &&
    !parsed.team_name && !parsed.player_name && !parsed.team_filter && !parsed.opponent_name && !parsed.opponent && !parsed.location && !parsed.filter_label &&
    parsed.ranking == null && parsed.comparison == null && parsed.comparator == null && parsed.threshold == null &&
    (parsed.conditions == null || (Array.isArray(parsed.conditions) && !parsed.conditions.length)) &&
    (parsed.filters == null || (Array.isArray(parsed.filters) && !parsed.filters.length)) && !parsed.season_window &&
    scope.domain === "international" && sameSeasons(scope.seasons) && sameName(scope.competition, draft.competition) &&
    !scope.team && !scope.team_filter && !scope.opponent && !scope.location && !scope.season_window && !scope.filters;
}

async function submitComparison(event) {
  event.preventDefault();
  if (comparisonRunning || elements.comparisonPanel?.hidden) return;
  const names = [elements.comparisonTeam1.value.trim(), elements.comparisonTeam2.value.trim()];
  const competition = elements.comparisonCompetition.value.trim();
  const season = elements.comparisonSeason.value.trim();
  const aggregation = elements.comparisonAggregation.value;
  const status = elements.comparisonStatus;
  if (!names[0] || !names[1] || !competition) {
    status.textContent = "Enter both team names and a competition.";
    return;
  }
  if (names[0].toLowerCase() === names[1].toLowerCase()) {
    status.textContent = "Enter two distinct teams.";
    return;
  }
  if (!/^\d{4}$/.test(season) || !["total", "average"].includes(aggregation)) {
    status.textContent = "Enter a 4-digit season and choose total or average.";
    return;
  }
  const draft = { shape: "comparison", entities: names.map((name) => ({ type: "team", name })), measure: "team_match_score", seasons: [Number(season)], grain: "season", aggregation, competition };
  const snapshot = () => JSON.stringify([elements.comparisonTeam1.value, elements.comparisonTeam2.value, elements.comparisonCompetition.value, elements.comparisonSeason.value, elements.comparisonAggregation.value]);
  const fieldsAtRequest = snapshot();
  const generation = ++inputGeneration;
  const stale = () => generation !== inputGeneration || elements.comparisonPanel.hidden || snapshot() !== fieldsAtRequest;
  const runningRequest = {};
  comparisonRunning = runningRequest;
  elements.comparisonSubmit.disabled = true;
  status.textContent = "Checking the archive…";
  try {
    if (typeof postJson !== "function") throw new Error("Query service unavailable");
    const result = await askContinuation.send({ domain: "international", draft });
    if (stale()) return;
    if (!comparisonMatches(result, draft)) {
      status.textContent = "The archive could not confirm the selected fields. No answer is shown; check the fields and try again.";
      return;
    }
    closeComparison();
    renderResult(`Team score comparison: ${names.join(" vs ")} (${season})`, { ...result, parsed: { ...result.parsed, aggregation } });
    showStatus("Archive answer ready.", "success", { kicker: "Ready" });
  } catch (error) {
    if (!stale()) status.textContent = ["unavailable", "ambiguous", "invalid_value"].includes(error.code)
      ? "The archive could not validate those fields. Use exact archive names and an available season."
      : "The query could not be completed. Check the names and season or try again.";
  } finally {
    if (comparisonRunning === runningRequest) {
      comparisonRunning = false;
      elements.comparisonSubmit.disabled = false;
    }
  }
}

async function submitQuery(question, followup = false, builderRetry = false, target = "") {
  if (questionRunning) return;
  question = question.trim();
  if (!question) {
    showStatus("Please enter a question.", "error");
    return;
  }
  if (!followup && question === lastBuilderQuestion) {
    showStatus("This question still needs a change before it can run. Edit it in the builder or above.", "error");
    return;
  }
  if (followup && (!pendingClarification || elements.input?.value.trim() !== pendingClarification.question)) {
    showStatus("Edit the original question and submit it, or start a new question.", "error");
    return;
  }
  const editedClarification = !followup && !builderRetry && pendingClarification;
  if (editedClarification && question === pendingClarification.question) {
    showStatus("Answer the follow-up or edit the original question before continuing.", "error");
    return;
  }
  let request = { question, used: Boolean(editedClarification) };
  if (followup && pendingClarification) {
    const entityCorrection = isEntityCorrection(pendingClarification.missing);
    const revised = entityCorrection
      ? correctedEntityQuestion(pendingClarification.question, target, question)
      : pendingClarification.missing.includes("season_not_in_archive")
        ? correctedSeasonQuestion(pendingClarification.question, question)
        : `${pendingClarification.question} ${question}`;
    if (!revised) {
      showStatus(entityCorrection
        ? "Enter the exact name to replace once, or edit the original question."
        : "Enter a single season year, or edit the original question to change the season.", "error");
      return;
    }
    request = { question: revised, used: true };
  }
  if (request.question.length > 500) {
    showStatus("The combined question must be 500 characters or fewer. Shorten it and try again.", "error");
    return;
  }
  const expectedInput = followup ? pendingClarification.question : question;
  if (!request.used) pendingClarification = null;
  if (typeof postJson !== "function") {
    if (elements.results) elements.results.hidden = true;
    if (elements.builder) elements.builder.hidden = true;
    showStatus("The query service is unavailable. Try again or choose an example above.", "error");
    return;
  }

  inputGeneration += 1;
  closeComparison();
  const inputAtRequest = inputGeneration;
  const runningRequest = {};
  questionRunning = runningRequest;
  elements.help?.querySelectorAll("[data-example]").forEach((button) => { button.disabled = true; });
  showLoadingStatus(["Checking the archive…", "Running the query…", "Preparing the answer…"], "Searching");

  try {
    const result = await askContinuation.send({
      domain: "international",
      question: request.question,
      clarification_used: request.used || builderRetry
    }, request.used || builderRetry);
    const inputUnchanged = inputAtRequest === inputGeneration && elements.input?.value.trim() === expectedInput;
    if (!inputUnchanged) return;
    lastBuilderQuestion = result.action === "builder" ? request.question : "";
    pendingClarification = result.action === "clarify" && inputUnchanged
      ? { question: request.question, missing: Array.isArray(result.missing) ? result.missing : [] } : null;
    if (request.used && inputUnchanged && !pendingClarification) elements.input.value = request.question;
    if (result.action === "builder") {
      renderBuilder(request.question, result);
      showStatus(askContinuation.ready() ? "This question could not run as asked. Edit it before trying again." : "This query can no longer continue. Start a new question in the main form.", askContinuation.ready() ? "neutral" : "error", { kicker: "Builder" });
    } else if (result.action === "clarify") {
      renderResult(request.question, { ...result, status: "clarify" });
      showStatus(askContinuation.ready() ? `${result.clarification || "One detail is missing."} Answer the follow-up, or edit your original question.` : "This query can no longer continue. Start a new question in the main form.", askContinuation.ready() ? "neutral" : "error", { kicker: "Need one detail" });
    } else {
      renderResult(request.question, result);
      const supported = result.action === "answer" && result.status === "supported";
      showStatus(
        supported ? "Archive answer ready." : (result.action === "unsupported" ? unsupportedMessage(result.reason) : (result.reason || "That question is outside the archive.")),
        supported ? "success" : "error",
        { kicker: supported ? "Ready" : "Not supported" }
      );
    }
    trackEvent("international_query_submitted", {
      question_length_bucket: bucketCount(question.length, [0, 20, 40, 80, 120, 180]),
      had_results: result.action === "answer" ? "true" : "false",
      query_status: result.action || result.status || "unknown"
    });
  } catch (error) {
    if (inputAtRequest !== inputGeneration || elements.input?.value.trim() !== expectedInput) return;
    if (request.used || builderRetry) {
      pendingClarification = null;
      clarificationForm?.remove();
      clarificationForm = null;
      showStatus("This query can no longer continue. Start a new question in the main form.", "error");
    } else {
      if (elements.results) elements.results.hidden = true;
      if (elements.builder) elements.builder.hidden = true;
      showStatus("The query could not be completed. Try again or choose an example above.", "error");
    }
    trackEvent("international_query_error", {
      question_length_bucket: bucketCount(question.length, [0, 20, 40, 80, 120, 180]),
      error_type: error.name || "unknown"
    });
  } finally {
    if (questionRunning === runningRequest) {
      questionRunning = false;
      elements.help?.querySelectorAll("[data-example]").forEach((button) => { button.disabled = false; });
    }
  }
}

function handleSubmit(event) {
  event.preventDefault();
  const question = elements.input?.value.trim() || "";
  if (!question) {
    showStatus("Please enter a question.", "error");
    return;
  }
  void submitQuery(question);
}

function initialise() {
  elements.comparisonStart?.addEventListener("click", startComparison);
  elements.comparisonForm?.addEventListener("submit", submitComparison);
  elements.comparisonForm?.addEventListener("input", () => {
    inputGeneration += 1;
    askContinuation.reset();
    cancelComparisonRequest();
  });
  elements.form?.addEventListener("submit", handleSubmit);
  elements.clear?.addEventListener("click", () => {
    inputGeneration += 1;
    askContinuation.reset();
    questionRunning = false;
    pendingClarification = null;
    clarificationForm?.remove();
    clarificationForm = null;
    lastBuilderQuestion = "";
    activeBuilderHandoff = null;
    cancelComparisonRequest();
    elements.help?.querySelectorAll("[data-example]").forEach((button) => { button.disabled = false; });
    if (elements.results) elements.results.hidden = true;
    if (elements.builder) elements.builder.hidden = true;
    if (elements.input) {
      elements.input.value = "";
      elements.input.focus();
    }
    showStatus("");
  });
  elements.help?.addEventListener("click", (event) => {
    const button = event.target.closest("[data-example]");
    if (!button || questionRunning) return;
    askContinuation.reset();
    pendingClarification = null;
    clarificationForm?.remove();
    clarificationForm = null;
    lastBuilderQuestion = "";
    const question = button.getAttribute("data-example") || "";
    elements.input.value = question;
    void submitQuery(question);
  });
  elements.input?.addEventListener("input", () => {
    inputGeneration += 1;
    if (!pendingClarification || questionRunning) askContinuation.reset();
    if (questionRunning) showStatus("");
    questionRunning = false;
    elements.help?.querySelectorAll("[data-example]").forEach((button) => { button.disabled = false; });
    cancelComparisonRequest();
    if (pendingClarification) {
      showStatus(!askContinuation.ready()
        ? "This query can no longer continue. Clear it to start a new question."
        : elements.input.value.trim() === pendingClarification.question
          ? "Answer the follow-up, or edit the original question."
          : "Submit the edited question to continue, or clear it to start a new question.");
    }
  });
  if (elements.help) elements.help.hidden = false;
  trackEvent("international_query_viewed");
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", initialise);
} else {
  initialise();
}
