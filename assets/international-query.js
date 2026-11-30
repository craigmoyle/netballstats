const {
  postJson,
  formatNumber,
  formatStatLabel = (stat) => stat,
  showElementLoadingStatus = () => {},
  showElementStatus = () => {}
} = window.NetballStatsUI || {};
const {
  trackEvent = () => {}
} = window.NetballStatsTelemetry || {};

const elements = {
  form: document.getElementById("query-form"),
  input: document.getElementById("question-input"),
  status: document.getElementById("query-status"),
  help: document.getElementById("query-help"),
  results: document.getElementById("query-results"),
  resultsQuestion: document.getElementById("results-question"),
  resultsContent: document.getElementById("results-content")
};

function showStatus(message, tone = "neutral", options = {}) {
  if (!elements.status) return;
  if (!message) {
    elements.status.hidden = true;
    return;
  }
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
  const statLabel = result.stat_label || formatStatLabel(result.stat);
  const caption = appendText(table, "caption", `${statLabel} archive results`);
  caption.textContent = result.intent_type === "player_record"
    ? "Matching match records"
    : "Matching archive leaders";

  const thead = document.createElement("thead");
  const headRow = document.createElement("tr");
  const headings = result.intent_type === "player_record"
    ? ["Player", "Season", "Match", statLabel]
    : [result.intent_type.startsWith("team_") ? "Team" : "Player", statLabel, "Matches"];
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
    const subject = rowValue(row, "player_name", "team_name");
    if (playerId) {
      const link = appendText(subjectCell, "a", `${subject}`, "table-link");
      link.href = `/international/player/?player_id=${encodeURIComponent(playerId)}`;
    } else {
      subjectCell.textContent = `${subject}`;
    }
    tr.appendChild(subjectCell);

    if (result.intent_type === "player_record") {
      appendText(tr, "td", `${rowValue(row, "season")}`);
      appendText(tr, "td", `${rowValue(row, "home_squad_name")} vs ${rowValue(row, "away_squad_name")}`);
    }
    appendText(tr, "td", formatNumber(rowValue(row, "total_value")), "num");
    if (result.intent_type !== "player_record") {
      appendText(tr, "td", `${rowValue(row, "matches_played")}`, "num");
    }
    tbody.appendChild(tr);
  });

  table.append(thead, tbody);
  const wrapper = document.createElement("div");
  wrapper.className = "table-wrapper";
  wrapper.appendChild(table);
  content.appendChild(wrapper);
}

function renderResult(question, result) {
  if (elements.resultsQuestion) elements.resultsQuestion.textContent = question;
  if (!elements.resultsContent) return;

  elements.resultsContent.replaceChildren();
  appendText(elements.resultsContent, "p", result.answer || "No answer is available.", "query-answer");
  if (result.status === "supported") {
    renderRows(elements.resultsContent, result);
  }

  if (elements.results) elements.results.hidden = false;
  if (elements.help) elements.help.hidden = true;
}

async function submitQuery(question) {
  if (typeof postJson !== "function") {
    showStatus("The query service is unavailable right now.", "error");
    return;
  }

  showLoadingStatus(["Checking the archive…", "Running the query…", "Preparing the answer…"], "Searching");

  try {
    const result = await postJson("/international/query", { question });
    renderResult(question, result);
    const supported = result.status === "supported" && (result.rows || []).length > 0;
    showStatus(
      supported ? "Archive answer ready." : "That wording is not supported yet.",
      supported ? "success" : "error",
      { kicker: supported ? "Ready" : "Not supported" }
    );
    trackEvent("international_query_submitted", {
      question_length: question.length,
      had_results: supported ? "true" : "false",
      query_status: result.status || "unknown"
    });
  } catch (error) {
    showStatus(error.message || "Unable to process your question right now.", "error");
    trackEvent("international_query_error", {
      question_length: question.length,
      error_type: error.name || "unknown"
    });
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
  elements.form?.addEventListener("submit", handleSubmit);
  if (elements.help) elements.help.hidden = false;
  elements.input?.focus();
  trackEvent("international_query_viewed");
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", initialise);
} else {
  initialise();
}
