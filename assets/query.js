const config = window.NETBALL_STATS_CONFIG || {};
const API_BASE_URL = (config.apiBaseUrl || "/api").replace(/\/$/, "");
const {
  addEditableHandoff,
  createAskContinuation,
  postJson,
  fetchJson,
  buildSurfaceCitationText,
  bindSurfaceCitationCopy,
  clearEmptyTableState = () => {},
  getMeta,
  formatDate,
  formatNumber,
  formatStatLabel = (stat) => stat,
  playerProfileUrl = (playerId) => `/player/${encodeURIComponent(playerId)}/`,
  renderEmptyTableRow = () => {},
  showElementLoadingStatus = () => {},
  showElementStatus = () => {},
  syncResponsiveTable = () => {},
  updateSurfaceCitation = () => {}
} = window.NetballStatsUI || {};
const {
  applyMetaConfig = () => {},
  bucketCount = () => "unknown",
  trackEvent = () => {}
} = window.NetballStatsTelemetry || {};
const QUERY_LOADING_MESSAGES = [
  "Parsing the question…",
  "Checking the supporting match totals…",
  "Drafting an answer from the archive…"
];
const QUERY_STATUS_LABELS = {
  count: "Count",
  threshold_count: "Match count",
  match_record: "Match record",
  leaderboard: "Leaderboard",
  team_wins: "Team wins",
  highest: "Highest",
  lowest: "Lowest",
  list: "List",
  comparison: "Comparison",
  combination: "Combination",
  trend: "Trend",
  record: "Record"
};
const PARSER_CONFIDENCE_COPY = {
  HIGH: "Ready to run",
  MEDIUM: "Needs a clearer question",
  LOW: "Builder recommended"
};
const DEFAULT_QUERY_STATE = {
  title: "Questions that work well",
  description: "The parser is strongest when you name the subject, the stat, then the kind of answer you want.",
  items: [
    "Ask how many times someone reached a stat total",
    "Ask for the highest or lowest mark against an opponent or across the archive",
    "Ask for a season trend or a head-to-head comparison"
  ]
};
const FALLBACK_EXAMPLES = [
  "What was the Melbourne Vixens' highest match score in 2025?",
  "How many times did the Vixens beat the Swifts in 2024?"
];
const TABLE_SCHEMAS = {
  player: {
    caption: "Matching player performances",
    columns: ["Player", "Team", "Opponent", "Season", "Round", "Stat total", "Local start"]
  },
  team: {
    caption: "Matching team performances",
    columns: ["Team", "Opponent", "Season", "Round", "Stat total", "Local start"]
  },
  trend: {
    caption: "Season-by-season trend",
    columns: ["Season", "Games", "Total", "Average", "Year-over-year change"]
  },
  comparison: {
    caption: "Comparison summary",
    columns: ["Subject", "Type", "Games", "Total", "Average per game"]
  },
  record: {
    caption: "Record context",
    columns: ["Rank", "Subject", "Season", "Value", "Date"]
  },
  combination: {
    caption: "Matching performances",
    columns: ["Player", "Team", "Opponent", "Season", "Date", "Matched stats"]
  }
};

const elements = {
  apiBase: document.getElementById("api-base"),
  heroSeasonRange: document.getElementById("hero-season-range"),
  querySeasonSummary: document.getElementById("query-season-summary"),
  queryHeroAside: document.getElementById("query-hero-aside"),
  queryStatus: document.getElementById("query-status"),
  queryForm: document.getElementById("query-form"),
  queryStepShape: document.getElementById("query-step-shape"),
  queryStepCompose: document.getElementById("query-step-compose"),
  queryStepRun: document.getElementById("query-step-run"),
  queryTemplateStrip: document.getElementById("query-template-strip"),
  querySupport: document.getElementById("query-support"),
  queryRunwayHint: document.getElementById("query-runway-hint"),
  questionInput: document.getElementById("question-input"),
  questionHint: document.getElementById("query-hint"),
  questionCharacterCount: document.getElementById("question-character-count"),
  clearQuestion: document.getElementById("clear-question"),
  exampleStrip: document.getElementById("example-strip"),
  summaryQuestionType: document.getElementById("summary-question-type"),
  summaryMatchCount: document.getElementById("summary-match-count"),
  summaryStat: document.getElementById("summary-stat"),
  summaryStatus: document.getElementById("summary-status"),
  answerHeadline: document.getElementById("answer-headline"),
  answerMeta: document.getElementById("answer-meta"),
  interpretationGrid: document.getElementById("interpretation-grid"),
  interpretationDetails: document.getElementById("query-interpretation"),
  queryHelp: document.getElementById("query-help"),
  queryHelpSummary: document.getElementById("query-help-summary"),
  queryState: document.getElementById("query-state"),
  tableMeta: document.getElementById("table-meta"),
  queryTable: document.getElementById("query-table"),
  queryTableCaption: document.getElementById("query-table-caption"),
  queryTableHead: document.getElementById("query-table-head"),
  queryRowsBody: document.getElementById("query-rows-body"),
  errorBanner: document.getElementById("error-banner"),
  errorBannerMessage: document.getElementById("error-banner-message"),
  errorBannerActions: document.getElementById("error-banner-actions"),
  queryPulseSection: document.getElementById("query-pulse-section"),
  openBuilderTrigger: document.getElementById("open-builder-trigger"),
  queryCitation: document.getElementById("query-citation"),
  queryCitationText: document.getElementById("query-citation-text"),
  queryCitationCopy: document.getElementById("query-citation-copy")
};

elements.submitButton = elements.queryForm.querySelector('[type="submit"]');

let lastQueryCitation = {
  question: "",
  segments: []
};

function buildQueryCitationText() {
  return buildSurfaceCitationText({
    scope: "domestic",
    segments: [
      lastQueryCitation.question ? `Question: ${lastQueryCitation.question}` : "",
      ...lastQueryCitation.segments
    ]
  });
}

function renderQueryCitation({ question = "", segments = [], visible = false } = {}) {
  lastQueryCitation = { question, segments };
  updateSurfaceCitation(
    elements.queryCitation,
    elements.queryCitationText,
    visible ? buildQueryCitationText() : "",
    { visible }
  );
}

function hideQueryCitation() {
  renderQueryCitation({ visible: false });
}

const exampleButtons = Array.from(elements.exampleStrip.querySelectorAll("[data-example]"));
const templateButtons = Array.from((elements.queryTemplateStrip?.querySelectorAll("[data-template]")) || []);
const submitButtonDefaultLabel = elements.submitButton?.textContent || "Run question";

// Builder modal elements
const BUILDER_STEP_COUNT = 4;
const BUILDER_COMMON_STATS = ["points", "goalAssists", "feeds", "gain", "intercepts", "generalPlayTurnovers"];
// Keep in sync with the standalone typed-draft allowlist in R/ask_stats_builder.R.
const BUILDER_PLAYER_STATS = ["points", "goals", "netPoints", "goalAssists", "feeds", "gain", "deflections", "intercepts", "generalPlayTurnovers", "penalties"];
const BUILDER_UNAVAILABLE_SEASON = "That season is not available in the archive.";
const BUILDER_UNAVAILABLE_STAT = "That stat is not available in the archive.";
const BUILDER_SUGGESTED_PLAYERS = [
  "Grace Nweke",
  "Liz Watson",
  "Jamie-Lee Price",
  "Paige Hadley"
];

const BUILDER_SHAPE_PREVIEW = {
  count: "How many times has [subject] recorded [stat]",
  highest: "What is [subject]'s highest [stat]",
  lowest: "What is [subject]'s lowest [stat]",
  comparison: "Compare [subject] and [subject] on [stat]",
  trend: "[subject] [stat] across seasons",
  list: "Which players or teams had [stat]",
  record: "What is the all-time record for [stat]",
  combination: "Combine conditions on [stat]"
};

const builderElements = {
  modal: document.getElementById("query-builder-modal"),
  form: document.getElementById("builder-form"),
  closeBtn: document.querySelector(".builder-modal__close"),
  nextBtn: document.getElementById("builder-next"),
  prevBtn: document.getElementById("builder-prev"),
  submitBtn: document.getElementById("builder-submit"),
  stepProgress: document.getElementById("builder-step-progress"),
  questionPreview: document.getElementById("builder-question-preview"),
  subjectHint: document.getElementById("builder-subject-hint"),
  subjectChips: document.getElementById("builder-subject-chips"),

  // Step elements
  stepShape: document.getElementById("builder-step-shape"),
  stepSubjects: document.getElementById("builder-step-subjects"),
  stepStat: document.getElementById("builder-step-stat"),
  stepTimeframe: document.getElementById("builder-step-timeframe"),

  // Subject selection
  subjectSearch: document.getElementById("builder-subject-search"),
  subjectList: document.getElementById("builder-subject-list"),

  // Stat selection
  statSearch: document.getElementById("builder-stat-search"),
  statList: document.getElementById("builder-stat-list"),
  aggregation: document.getElementById("builder-aggregation"),
  aggregationFields: document.getElementById("builder-aggregation-fields"),

  // Filters
  filterOpponent: document.getElementById("builder-filter-opponent"),
  filterLocation: document.getElementById("builder-filter-location"),
  filterGames: document.getElementById("builder-filter-games"),

  // Timeframe
  timeframeSingle: document.getElementById("builder-timeframe-single"),
  timeframeRange: document.getElementById("builder-timeframe-range"),
  seasonSingle: document.getElementById("builder-season-single"),
  seasonFrom: document.getElementById("builder-season-from"),
  seasonTo: document.getElementById("builder-season-to")
};

let activeBuilderHandoff = null;
let inputGeneration = 0;
let builderGeneration = 0;
let builderSession = 0;
let builderRunning = false;

// Builder state
let builderState = {
  currentStep: 1,
  shape: null,
  subjects: [],
  stat: null,
  filters: {},
  timeframe: null,
  seasonSingle: null,
  seasonRange: null,
  availableSeasons: [],
  availableSubjects: [],
  availablePlayers: [],
  availablePlayerStats: [],
  availableTeams: []
};

if (elements.apiBase) {
  elements.apiBase.textContent = API_BASE_URL;
}

function showErrorBanner(message) {
  if (!elements.errorBanner) return;
  elements.errorBanner.hidden = false;
  if (elements.errorBannerMessage) {
    elements.errorBannerMessage.textContent = message;
  }
}

function hideErrorBanner() {
  if (!elements.errorBanner) return;
  elements.errorBanner.hidden = true;
  if (elements.errorBannerMessage) {
    elements.errorBannerMessage.textContent = "";
  }
  if (elements.errorBannerActions) {
    elements.errorBannerActions.replaceChildren();
  }
}

function showBuilderButton(prefill) {
  if (!elements.errorBannerActions) return;
  const existingButton = elements.errorBannerActions.querySelector("[data-builder-trigger='true']");
  if (existingButton) {
    existingButton.remove();
  }

  const button = document.createElement("button");
  button.type = "button";
  button.className = "button button--primary";
  button.textContent = "Use the builder";
  button.dataset.builderTrigger = "true";
  button.addEventListener("click", () => {
    openBuilderModal(prefill);
  });

  elements.errorBannerActions.appendChild(button);
}

function hasBuilderPrefill(prefill) {
  return Boolean(
    prefill
    && typeof prefill === "object"
    && Object.keys(prefill).length
  );
}

function openBuilderModal(prefill) {
  const event = new CustomEvent("open-builder-modal", {
    detail: { prefill }
  });
  window.dispatchEvent(event);
}

function correctedSeasonQuestion(original, reply) {
  const years = original.match(/\b[12]\d{3}\b/g) || [];
  // shortcut: ambiguous or complex season wording requires editing the original; use structured season spans if the API provides them.
  const season = original.match(/\b(?:in|during|for|from|since)\s+(?:the\s+)?[12]\d{3}\b(?=\s*(?:$|[?!.;,]|season\b|against\b|for\b|with\b|at\b|by\b|when\b|onwards?\b))|\bseason\s+[12]\d{3}\b|\b[12]\d{3}(?=\s+season\b)/i);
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
  if (reason === "percentage_not_supported_in_ask") return "Percentage questions aren't supported in Ask yet.";
  if (reason === "question_too_long") return "The question must be 500 characters or fewer.";
  return "That question cannot be answered from this archive.";
}

function showClarificationForm(reply = "", target = "", candidates = []) {
  if (!elements.errorBannerActions) return;
  const names = [...new Set(candidates.map((candidate) => typeof candidate === "string" ? candidate : candidate?.name).filter((name) => typeof name === "string" && name.trim()))];
  if (names.length) {
    const guidance = document.createElement("p");
    guidance.textContent = `Possible matches: ${names.join(", ")}. Choose a name and identify the text to replace, or edit the original question.`;
    elements.errorBannerActions.appendChild(guidance);
  }
  const form = document.createElement("form");
  form.className = "field";
  const label = document.createElement("label");
  label.htmlFor = "query-clarification";
  const seasonCorrection = pendingClarification.missing.includes("season_not_in_archive");
  const entityCorrection = isEntityCorrection(pendingClarification.missing);
  label.textContent = !seasonCorrection && !entityCorrection && pendingClarification.question.length >= 499
    ? "Shorten the original question before answering the follow-up."
    : "Your answer to the follow-up";
  const input = document.createElement("input");
  input.id = label.htmlFor;
  input.type = "text";
  input.maxLength = seasonCorrection || entityCorrection ? 500 : Math.max(0, 499 - pendingClarification.question.length);
  input.value = reply;
  form.append(label, input);
  let targetInput;
  if (entityCorrection) {
    const targetLabel = document.createElement("label");
    targetLabel.htmlFor = "query-clarification-target";
    targetLabel.textContent = "Name to replace, exactly as written in the question (or edit the original question)";
    targetInput = document.createElement("input");
    targetInput.id = targetLabel.htmlFor;
    targetInput.type = "text";
    targetInput.maxLength = 500;
    targetInput.value = target;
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
    await runQuestion(reply, "clarification", true, targetInput?.value.trim() || "");
  });
  elements.errorBannerActions.appendChild(form);
  input.focus();
}

function rephraseSuggestion(suggestion) {
  pendingClarification = null;
  applyQuestionText(suggestion, { focus: true });
  void runQuestion(suggestion, "suggestion");
}

function attemptComplexParse(question) {
  if (!question || typeof question !== "string") {
    return null;
  }

  const trimmed = question.trim().toLowerCase();
  const confidence = { score: 0 };

  let intentType = null;
  let subjects = [];
  let stat = null;
  let filters = [];
  let seasons = null;
  let operator = "AND";

  const comparisonMarkers = /\bvs\b|\bversus\b|\bcompared to\b|\bvs\./i;
  const trendMarkers = /\bacross\b|\btrend\b/i;
  const recordMarkers = /\ball[- ]?time\b|\bever\b|\branking\b|\brecord\b/i;
  const seasonPattern = /\b(20\d{2})\b/g;
  const seasonRangePattern = /\b(20\d{2})\s*[-–]\s*(20\d{2})\b/;
  const logicalOpPattern = /\b(and|or)\b/i;

  if (comparisonMarkers.test(trimmed)) {
    intentType = "comparison";
    confidence.score += 0.25;
  } else if (recordMarkers.test(trimmed)) {
    intentType = "record";
    confidence.score += 0.25;
  } else if (trendMarkers.test(trimmed) || /\bacross\s+(20\d{2})/.test(trimmed)) {
    intentType = "trend";
    confidence.score += 0.25;
  } else if (logicalOpPattern.test(trimmed) && (trimmed.includes("and ") || trimmed.includes("or "))) {
    intentType = "combination";
    confidence.score += 0.25;
  }

  if (intentType && /\b\d+\+/.test(trimmed)) {
    confidence.score += 0.1;
  }

  const seasonMatches = trimmed.match(seasonPattern);
  if (seasonMatches && seasonMatches.length > 0) {
    seasons = [...new Set(seasonMatches.map(Number))].sort();
    confidence.score += 0.15;
  }

  const seasonRangeMatch = trimmed.match(seasonRangePattern);
  if (seasonRangeMatch) {
    const startYear = parseInt(seasonRangeMatch[1], 10);
    const endYear = parseInt(seasonRangeMatch[2], 10);
    seasons = [];
    for (let year = startYear; year <= endYear; year++) {
      seasons.push(year);
    }
    confidence.score += 0.15;
  }

  if (intentType === "record" || !intentType) {
    return null;
  }

  confidence.score = Math.min(confidence.score, 1.0);

  return {
    intentType,
    subjects,
    stat,
    filters,
    seasons,
    operator,
    confidence: confidence.score
  };
}

function showStatus(message, tone = "neutral", options = {}) {
  showElementStatus(elements.queryStatus, message, tone, options);
}

function showLoadingStatus(messages, kicker) {
  showElementLoadingStatus(elements.queryStatus, messages, kicker);
}

function normalizeQuerySubjectType(subjectType = "player") {
  return subjectType === "team" || subjectType === "teams" ? "team" : "player";
}

let aggregateSection = null;

function setTableSchema(subjectType = "player", result = null) {
  aggregateSection?.remove();
  aggregateSection = null;
  const matchLabel = elements.summaryMatchCount?.parentElement?.querySelector(".query-pulse__label");
  if (matchLabel) matchLabel.textContent = "Matches found";
  const schema = TABLE_SCHEMAS[subjectType] || TABLE_SCHEMAS[normalizeQuerySubjectType(subjectType)] || TABLE_SCHEMAS.player;
  const columns = [...schema.columns];
  if (result) {
    const conditions = result.parsed?.conditions || [];
    if (conditions.length) columns.splice(columns.indexOf("Stat total"), 1, ...conditions.map((condition) => formatStatLabel(condition.measure)));
    else if (result.parsed?.stat && columns.includes("Stat total")) columns[columns.indexOf("Stat total")] = formatStatLabel(result.parsed.stat);
    if (result.rows?.some((row) => row.team_score != null || row.opponent_score != null)) columns.push("Team score", "Opponent score");
    columns.push("Match ID");
  }
  if (elements.queryTableCaption) {
    elements.queryTableCaption.textContent = schema.caption;
  }
  if (elements.queryTableHead) {
    const row = document.createElement("tr");
    columns.forEach((label) => {
      const th = document.createElement("th");
      th.scope = "col";
      th.textContent = label;
      row.appendChild(th);
    });
    elements.queryTableHead.replaceChildren(row);
  }
  syncResponsiveTable(elements.queryTable);
}

function clearTable(message) {
  renderEmptyTableRow(elements.queryRowsBody, message);
}

function createInterpretationCard(label, value) {
  const article = document.createElement("article");
  article.className = "interpretation-card";

  const labelElement = document.createElement("span");
  labelElement.className = "interpretation-card__label";
  labelElement.textContent = label;

  const valueElement = document.createElement("span");
  valueElement.className = "interpretation-card__value";
  valueElement.textContent = value || "--";

  article.append(labelElement, valueElement);
  return article;
}

function setSummaryCards(questionType = "--", matchCount = "--", stat = "--", status = "Ready") {
  elements.summaryQuestionType.textContent = questionType;
  elements.summaryMatchCount.textContent = matchCount;
  elements.summaryStat.textContent = stat;
  elements.summaryStatus.textContent = status;
  [elements.summaryQuestionType, elements.summaryMatchCount, elements.summaryStat, elements.summaryStatus].forEach((value) => {
    value.style.minWidth = "0";
    value.style.overflowWrap = "anywhere";
  });
}

function renderQueryState({ title, description, items = [], extraParagraphs = [] }) {
  elements.queryState.replaceChildren();

  const titleElement = document.createElement("strong");
  titleElement.textContent = title;
  elements.queryState.appendChild(titleElement);

  if (description) {
    const descriptionElement = document.createElement("p");
    descriptionElement.textContent = description;
    elements.queryState.appendChild(descriptionElement);
  }

  extraParagraphs.forEach((paragraph) => {
    if (!paragraph) {
      return;
    }

    const paragraphElement = document.createElement("p");
    paragraphElement.textContent = paragraph;
    elements.queryState.appendChild(paragraphElement);
  });

  if (items.length) {
    const list = document.createElement("ul");
    items.forEach((item) => {
      const listItem = document.createElement("li");
      listItem.textContent = item;
      list.appendChild(listItem);
    });
    elements.queryState.appendChild(list);
  }
}

function renderDefaultQueryState() {
  renderQueryState(DEFAULT_QUERY_STATE);
  if (elements.queryHelpSummary) {
    elements.queryHelpSummary.textContent = "Questions that work well";
  }
}

function setStepState(element, stepState) {
  if (element) {
    element.setAttribute("data-step-state", stepState);
  }
}

function containsTemplatePlaceholders(value = "") {
  return /\[[^\]]+\]/.test(value);
}

function updateQuestionWorkflowState(value = "") {
  const trimmed = value.trim();
  const hasText = Boolean(trimmed);
  const hasPlaceholders = containsTemplatePlaceholders(value);

  setStepState(elements.queryStepCompose, hasText ? "ready" : "active");
  setStepState(elements.queryStepShape, hasPlaceholders ? "ready" : "active");
  setStepState(elements.queryStepRun, hasText && !hasPlaceholders ? "active" : "pending");

  if (!elements.queryRunwayHint) {
    return;
  }

  if (!hasText) {
    elements.queryRunwayHint.textContent = "Write a question or start from a prompt.";
    return;
  }

  if (hasPlaceholders) {
    elements.queryRunwayHint.textContent = "Replace the bracketed placeholders before you run it.";
    return;
  }

  elements.queryRunwayHint.textContent = "Ready to run. The answer and rows will update together.";
}

function updateQuestionComposerState(value = "") {
  const trimmed = value.trim();
  const hasPlaceholders = containsTemplatePlaceholders(value);

  if (elements.questionCharacterCount) {
    const maxLength = elements.questionInput?.maxLength || 500;
    elements.questionCharacterCount.textContent = `${value.length} / ${maxLength} characters`;
  }

  elements.clearQuestion.disabled = trimmed.length === 0 && !pendingClarification;

  [...exampleButtons, ...templateButtons].forEach((button) => { button.disabled = questionRunning; });
  if (elements.questionHint) {
    elements.questionHint.textContent = hasPlaceholders
      ? "Replace every bracketed placeholder before running the question."
      : "Ask about a player or team, a stat and a season, or try an example below.";
  }

  if (elements.submitButton && !questionRunning) {
    elements.submitButton.disabled = trimmed.length === 0 || hasPlaceholders;
  }

  updateQuestionWorkflowState(value);
}

function applyQuestionText(question, { focus = true } = {}) {
  inputGeneration += 1;
  elements.questionInput.value = question;
  updateQuestionComposerState(question);
  if (focus) {
    elements.questionInput.focus();
    elements.questionInput.setSelectionRange(question.length, question.length);
  }
}

function clearInterpretation() {
  elements.interpretationGrid.replaceChildren();
  if (elements.interpretationDetails) {
    elements.interpretationDetails.hidden = true;
    elements.interpretationDetails.open = false;
  }
}

function setIdleState() {
  hideErrorBanner();
  setTableSchema("player");
  elements.answerHeadline.textContent = "Ask about a player, team, or stat.";
  elements.answerMeta.textContent = "The answer appears first, with the matching evidence underneath.";
  clearInterpretation();
  renderDefaultQueryState();
  if (elements.queryPulseSection) {
    elements.queryPulseSection.hidden = true;
  }
  if (elements.queryHelp) {
    elements.queryHelp.hidden = true;
    elements.queryHelp.open = false;
  }
  elements.tableMeta.textContent = "";
  clearTable("Run a question to load the matching rows.");
  hideQueryCitation();
  updateQuestionComposerState(elements.questionInput.value);
}

function renderMeta(meta) {
  if (!meta || !Array.isArray(meta.seasons) || !meta.seasons.length) {
    elements.querySeasonSummary.textContent = "Questions work across the archive.";
    if (elements.queryHeroAside) {
      elements.queryHeroAside.hidden = false;
    }
    return;
  }

  const seasons = [...meta.seasons].sort((left, right) => left - right);
  const firstFullSeason = seasons.length > 1 ? seasons[1] : seasons[0];
  if (elements.heroSeasonRange) elements.heroSeasonRange.textContent = `${seasons[0]} finals + ${firstFullSeason}\u2013${seasons[seasons.length - 1]}`;
  elements.querySeasonSummary.textContent = `${seasons[0]} finals only · full seasons ${firstFullSeason}-${seasons[seasons.length - 1]} · ${meta.player_stats.length} player stats · ${meta.team_stats.length} team stats.`;
  if (elements.queryHeroAside) {
    elements.queryHeroAside.hidden = false;
  }
}

function interpretationFilter(parsed = {}) {
  return parsed.filter_label
    || (Array.isArray(parsed.conditions) && parsed.conditions.length ? parsed.conditions.map((condition) => `${formatStatLabel(condition.measure)} ${condition.comparator} ${formatNumber(condition.threshold)}`).join(` ${parsed.logic || "AND"} `) : "")
    || ((parsed.comparison_label || parsed.comparison) && parsed.threshold != null ? `${parsed.comparison_label || parsed.comparison} ${formatNumber(parsed.threshold)}` : "");
}

function renderInterpretation(parsed = {}) {
  elements.interpretationGrid.replaceChildren();
  if (elements.interpretationDetails) elements.interpretationDetails.hidden = false;
  const seasonValue = Array.isArray(parsed.seasons) && parsed.seasons.length
    ? parsed.seasons.join(", ")
    : (parsed.season || "All seasons");
  const subjectType = normalizeQuerySubjectType(parsed.subject_type);
  const subjectValue = parsed.subject_label
    || parsed.player_name
    || parsed.team_name
    || (parsed.subject_type === "players" ? "Players" : (parsed.subject_type === "teams" ? "Teams" : "--"));
  const statValue = parsed.stat ? formatStatLabel(parsed.stat) : (parsed.stat_label || "--");

  const cards = [
    ["Question type", QUERY_STATUS_LABELS[parsed.intent_type] || "--"],
    ["Subject", subjectValue],
    ["Subject type", subjectType === "team" ? "Team" : "Player"],
    ["Stat", statValue],
    ["Filter", interpretationFilter(parsed) || "None"],
    ["Ranking", parsed.ranking || "--"],
    ["Team filter", parsed.team_filter || "Any"],
    ["Opponent", parsed.opponent_name || "Any"],
    ["Season", seasonValue]
  ];

  if (parsed.intent_type === "comparison" && ["total", "average"].includes(parsed.aggregation)) {
    cards.push(["Compare by", parsed.aggregation === "average" ? "Average per match" : "Total"]);
  }
  cards.forEach(([label, value]) => {
    elements.interpretationGrid.appendChild(createInterpretationCard(label, `${value}`));
  });
}

function formatSignedValue(value, suffix = "") {
  const numericValue = Number(value);
  if (!Number.isFinite(numericValue)) {
    return "--";
  }
  return `${numericValue > 0 ? "+" : ""}${formatNumber(numericValue)}${suffix}`;
}

function normalizeLegacySupportedResult(result) {
  const summary = result.summary || {};
  const parsed = result.parsed || {};
  const subjectType = normalizeQuerySubjectType(parsed.subject_type);
  const allRows = Array.isArray(result.rows) ? result.rows : [];
  const rows = allRows.slice(0, 20);
  const matchCount = summary.match_count ?? allRows.length;
  const evidenceCount = summary.performance_count ?? matchCount;
  const seasonal = Array.isArray(result.seasonal_results);
  const evidenceUnit = seasonal ? "subject-match record" : "matching performance";
  const filter = interpretationFilter(parsed);
  const scopeMeta = [
    Array.isArray(result.scope?.seasons) && result.scope.seasons.length
      ? `Seasons used: ${result.scope.seasons.join(", ")}`
      : (result.scope?.season_range ? `Season range: ${result.scope.season_range}` : ""),
    result.scope?.coverage || "",
    filter ? `Filter: ${filter}` : "",
    parsed.team_filter ? `Team: ${parsed.team_filter}` : "",
    parsed.opponent_name ? `Opponent: ${parsed.opponent_name}` : "",
    parsed.competition ? `Competition: ${parsed.competition}` : "",
    parsed.intent_type === "comparison" && ["total", "average"].includes(parsed.aggregation)
      ? `Compare by: ${parsed.aggregation === "average" ? "Average per match" : "Total"}` : ""
  ].filter(Boolean).join(" · ");

  return {
    answer: result.answer || "No answer.",
    answerMeta: scopeMeta || "Transparent answer with the matching evidence table below.",
    summary: {
      questionType: QUERY_STATUS_LABELS[summary.question_type] || "--",
      matchCount: formatNumber(matchCount),
      stat: parsed.stat ? formatStatLabel(parsed.stat) : (summary.stat_label || "--"),
      status: "Supported"
    },
    parsed,
    tableKind: subjectType,
    rows,
    tableMeta: rows.length
      ? `Showing ${rows.length} of ${formatNumber(evidenceCount)} ${evidenceUnit}${evidenceCount === 1 ? "" : "s"}.${summary.evidence_truncated || evidenceCount > rows.length || allRows.length > rows.length ? " Evidence truncated." : ""}`
      : (evidenceCount > 0 ? `Matching performances found, but evidence rows are unavailable.${summary.evidence_truncated ? " Evidence truncated." : ""}` : "No matching records.")
  };
}

function normalizeTrendResult(result) {
  const rows = Array.isArray(result.results) ? result.results : [];
  const subjectType = normalizeQuerySubjectType(result.subject_type);
  const statLabel = result.stat_label || formatStatLabel(result.stat);
  const totalGames = rows.reduce((sum, entry) => sum + (Number(entry.games) || 0), 0);
  const first = rows[0];
  const last = rows[rows.length - 1];

  let answer = `${result.subject} recorded ${formatNumber(last?.total || 0)} ${statLabel.toLowerCase()} in ${last?.season || "the selected season"}.`;
  if (first && last && rows.length > 1) {
    const firstTotal = Number(first.total) || 0;
    const lastTotal = Number(last.total) || 0;
    const direction = lastTotal > firstTotal ? "rose" : (lastTotal < firstTotal ? "fell" : "held steady");
    answer = `${result.subject}'s ${statLabel.toLowerCase()} ${direction} from ${formatNumber(firstTotal)} in ${first.season} to ${formatNumber(lastTotal)} in ${last.season}.`;
  }

  return {
    answer,
    answerMeta: "Season-by-season totals with per-game averages and year-over-year change.",
    summary: {
      questionType: QUERY_STATUS_LABELS.trend,
      matchCount: formatNumber(totalGames),
      stat: statLabel,
      status: "Supported"
    },
    parsed: {
      intent_type: "trend",
      subject_type: subjectType,
      stat: result.stat,
      stat_label: statLabel,
      seasons: Array.isArray(result.seasons) ? result.seasons : [],
      ...(subjectType === "team" ? { team_name: result.subject } : { player_name: result.subject })
    },
    tableKind: "trend",
    rows: rows.map((entry) => ({
      season: entry.season,
      games: entry.games,
      total: entry.total,
      average: entry.average,
      change: entry.yoy_change_label || (entry.yoy_change != null ? formatSignedValue(entry.yoy_change, "%") : "Baseline")
    })),
    tableMeta: rows.length
      ? `Showing ${rows.length} season row${rows.length === 1 ? "" : "s"} across ${formatNumber(totalGames)} matches.`
      : "No trend data found."
  };
}

function normalizeComparisonResult(result) {
  const rows = Array.isArray(result.results) ? result.results : [];
  const firstType = rows[0]?.subject_type || "player";
  const subjectType = normalizeQuerySubjectType(firstType);
  const statLabel = result.stat_label || formatStatLabel(result.stat);
  const leader = result.comparison?.leader;
  const difference = result.comparison?.difference;
  const percentageAhead = result.comparison?.percentage_ahead;
  const subjectLabel = Array.isArray(result.subjects) && result.subjects.length
    ? result.subjects.join(" vs ")
    : "Comparison";

  return {
    answer: leader
      ? `${leader} led by ${formatNumber(difference)} ${statLabel.toLowerCase()} in ${result.season}.`
      : `${subjectLabel} comparison ready for ${result.season}.`,
    answerMeta: percentageAhead != null
      ? `${leader} finished ${formatNumber(percentageAhead)}% ahead over the selected season.`
      : "Season totals and per-game rates for each subject.",
    summary: {
      questionType: QUERY_STATUS_LABELS.comparison,
      matchCount: formatNumber(rows.length),
      stat: statLabel,
      status: "Supported"
    },
    parsed: {
      intent_type: "comparison",
      subject_type: subjectType,
      subject_label: subjectLabel,
      stat: result.stat,
      stat_label: statLabel,
      season: result.season
    },
    tableKind: "comparison",
    rows: rows.map((entry) => ({
      subject: entry.subject,
      subject_type: normalizeQuerySubjectType(entry.subject_type),
      games: entry.games,
      total: entry.total,
      average_per_game: entry.average_per_game
    })),
    tableMeta: rows.length
      ? `Showing ${rows.length} compared subject${rows.length === 1 ? "" : "s"} for ${result.season}.`
      : "No comparison data found."
  };
}

function normalizeRecordResult(result) {
  const record = result.record || null;
  const rows = Array.isArray(result.context) ? result.context : [];
  const subjectType = record?.team ? "team" : "player";
  const subjectName = record?.player || record?.team || "--";
  const statLabel = result.stat_label || formatStatLabel(result.stat);
  const scopeLabel = result.scope === "seasonal" && record?.season ? `the ${record.season} season` : "all time";

  return {
    answer: record
      ? `${subjectName} holds the ${scopeLabel} ${statLabel.toLowerCase()} record with ${formatNumber(record.value)}.`
      : `No ${statLabel.toLowerCase()} record was found.`,
    answerMeta: record
      ? `${record.opponent ? `Set against ${record.opponent}` : "Record performance"}${record.round ? ` in round ${record.round}` : ""}.`
      : "No matching record context is available.",
    summary: {
      questionType: QUERY_STATUS_LABELS.record,
      matchCount: formatNumber(rows.length || (record ? 1 : 0)),
      stat: statLabel,
      status: "Supported"
    },
    parsed: {
      intent_type: "record",
      subject_type: subjectType,
      stat: result.stat,
      stat_label: statLabel,
      season: record?.season || null,
      ...(subjectType === "team" ? { team_name: subjectName } : { player_name: subjectName })
    },
    tableKind: "record",
    rows: rows.map((entry) => ({
      rank: entry.rank,
      subject: entry.player || entry.team || "--",
      season: entry.season,
      value: entry.value,
      date: entry.date
    })),
    tableMeta: rows.length
      ? `Showing ${rows.length} top record row${rows.length === 1 ? "" : "s"} for context.`
      : "No record context found."
  };
}

function normalizeCombinationResult(result) {
  const rows = Array.isArray(result.results) ? result.results : [];
  const filters = Array.isArray(result.filters) ? result.filters : [];
  const operator = result.logical_operator || "AND";
  const filterSummary = filters.map((filter) => {
    const statLabel = filter.stat_label || formatStatLabel(filter.stat);
    return `${statLabel} ${filter.operator} ${formatNumber(filter.threshold)}`;
  }).join(` ${operator} `);
  const statSummary = filters.map((filter) => filter.stat_label || formatStatLabel(filter.stat)).join(" + ") || "--";

  return {
    answer: rows.length
      ? `${formatNumber(result.total_matches ?? rows.length)} matches met ${filterSummary}${result.season ? ` in ${result.season}` : ""}.`
      : `No matches met ${filterSummary}${result.season ? ` in ${result.season}` : ""}.`,
    answerMeta: "Each row shows the performance that satisfied the requested stat thresholds.",
    summary: {
      questionType: QUERY_STATUS_LABELS.combination,
      matchCount: formatNumber(result.total_matches ?? rows.length),
      stat: statSummary,
      status: "Supported"
    },
    parsed: {
      intent_type: "combination",
      subject_type: "players",
      subject_label: "Matching players",
      filter_label: filterSummary,
      season: result.season || null,
      stat_label: statSummary
    },
    tableKind: "combination",
    rows: rows.map((entry) => ({
      player: entry.player,
      team: entry.team,
      opponent: entry.opponent,
      season: entry.season,
      date: entry.date,
      matched_stats: filters.map((filter) => {
        const statLabel = filter.stat_label || formatStatLabel(filter.stat);
        const value = entry[filter.stat] ?? entry.value;
        return `${statLabel} ${formatNumber(value)}`;
      }).join(" · ")
    })),
    tableMeta: rows.length
      ? `Showing ${rows.length} matched performance${rows.length === 1 ? "" : "s"}.`
      : "No matching records."
  };
}

function normalizeSupportedResult(result) {
  if (!result || result.status !== "supported") {
    return null;
  }

  if (result.action === "answer" || result.parsed) return normalizeLegacySupportedResult(result);

  switch (result.intent_type) {
    case "trend":
      return normalizeTrendResult(result);
    case "comparison":
      return normalizeComparisonResult(result);
    case "record":
      return normalizeRecordResult(result);
    case "combination":
      return normalizeCombinationResult(result);
    default:
      return normalizeLegacySupportedResult(result);
  }
}

function renderRows(rows, subjectType = "player", result = null) {
  if (!Array.isArray(rows) || !rows.length) {
    clearTable("No matching records found.");
    return;
  }

  const normalizedSubjectType = normalizeQuerySubjectType(subjectType);
  clearEmptyTableState(elements.queryRowsBody);
  const fragment = document.createDocumentFragment();
  rows.forEach((entry) => {
    const row = document.createElement("tr");

    let cells;
    if (subjectType === "trend") {
      cells = [
        entry.season != null ? String(entry.season) : "--",
        formatNumber(entry.games),
        formatNumber(entry.total),
        formatNumber(entry.average),
        entry.change || "--"
      ];
    } else if (subjectType === "comparison") {
      cells = [
        entry.subject || "--",
        entry.subject_type === "team" ? "Team" : "Player",
        formatNumber(entry.games),
        formatNumber(entry.total),
        formatNumber(entry.average_per_game)
      ];
    } else if (subjectType === "record") {
      cells = [
        formatNumber(entry.rank),
        entry.subject || "--",
        entry.season != null ? String(entry.season) : "--",
        formatNumber(entry.value),
        formatDate(entry.date)
      ];
    } else if (subjectType === "combination") {
      cells = [
        entry.player || "--",
        entry.team || "--",
        entry.opponent || "--",
        entry.season != null ? String(entry.season) : "--",
        formatDate(entry.date),
        entry.matched_stats || "--"
      ];
    } else if (normalizedSubjectType === "team") {
      cells = [
        entry.squad_name || entry.team_name || "Unknown team",
        entry.opponent || entry.opponent_name || "--",
        entry.season != null ? String(entry.season) : "--",
        formatNumber(entry.round_number),
        formatNumber(entry.total_value),
        formatDate(entry.local_start_time, { includeTime: true })
      ];
    } else {
      const playerCell = document.createElement("td");
      if (entry.player_id) {
        const link = document.createElement("a");
        link.className = "table-link";
        link.href = playerProfileUrl(entry.player_id);
        link.textContent = entry.player_name || "Unknown player";
        playerCell.appendChild(link);
      } else {
        playerCell.textContent = entry.player_name || "Unknown player";
      }

      cells = [
        playerCell,
        entry.squad_name || entry.team_name || "--",
        entry.opponent || entry.opponent_name || "--",
        entry.season != null ? String(entry.season) : "--",
        formatNumber(entry.round_number),
        formatNumber(entry.total_value),
        formatDate(entry.local_start_time, { includeTime: true })
      ];
    }

    if (result) {
      const conditions = result.parsed?.conditions || [];
      if (conditions.length) {
        const valueIndex = normalizedSubjectType === "team" ? 4 : 5;
        cells.splice(valueIndex, 1, ...conditions.map((condition) => formatNumber(entry[condition.measure])));
      }
      if (result.rows?.some((item) => item.team_score != null || item.opponent_score != null)) {
        cells.push(formatNumber(entry.team_score), formatNumber(entry.opponent_score));
      }
      cells.push(entry.match_id != null ? String(entry.match_id) : "--");
      const roundIndex = normalizedSubjectType === "team" ? 3 : 4;
      if (Number.isInteger(Number(entry.season)) && Number(entry.season) > 0 && Number.isInteger(Number(entry.round_number)) && Number(entry.round_number) > 0) {
        const roundCell = document.createElement("td");
        const link = document.createElement("a");
        link.className = "table-link";
        link.href = `/round/?season=${encodeURIComponent(entry.season)}&round=${encodeURIComponent(entry.round_number)}`;
        link.textContent = formatNumber(entry.round_number);
        roundCell.appendChild(link);
        cells[roundIndex] = roundCell;
      }
    }

    cells.forEach((cell) => {
      if (cell instanceof HTMLElement) {
        row.appendChild(cell);
      } else {
        const td = document.createElement("td");
        td.textContent = cell;
        row.appendChild(td);
      }
    });

    fragment.appendChild(row);
  });
  elements.queryRowsBody.replaceChildren(fragment);
  syncResponsiveTable(elements.queryRowsBody.closest("table"));
}

function renderAggregateResults(result) {
  const seasonal = Array.isArray(result.seasonal_results);
  const allRows = seasonal ? result.seasonal_results : result.results;
  if (!Array.isArray(allRows) || !allRows.length) return;
  const rows = seasonal ? allRows : allRows.slice(0, 20);
  const isTeam = normalizeQuerySubjectType(result.parsed?.subject_type) === "team";
  const section = document.createElement("div");
  const meta = document.createElement("p");
  meta.className = "table-meta";
  if (seasonal) {
    meta.textContent = "Recorded totals and averages by subject and season. Missing data is not zero; shared fixtures can appear for multiple subjects.";
  } else {
    const count = result.summary?.result_count ?? allRows.length;
    meta.textContent = `Showing ${rows.length} of ${formatNumber(count)} ranked subjects.${result.summary?.results_truncated || count > rows.length || allRows.length > rows.length ? " Results truncated." : ""}`;
  }
  section.appendChild(meta);
  const wrapper = document.createElement("div");
  wrapper.className = "table-wrapper";
  const table = document.createElement("table");
  table.className = "query-table stack-table";
  const caption = document.createElement("caption");
  caption.textContent = seasonal ? "Seasonal results" : "Leaderboard results";
  const thead = document.createElement("thead");
  const head = document.createElement("tr");
  (seasonal ? ["Subject", "Season", "Total", "Recorded matches", "Average per match"] : ["Position", isTeam ? "Team" : "Player", "Total", "Recorded matches"]).forEach((label) => {
    const th = document.createElement("th"); th.scope = "col"; th.textContent = label; head.appendChild(th);
  });
  thead.appendChild(head);
  const tbody = document.createElement("tbody");
  rows.forEach((entry, index) => {
    const tr = document.createElement("tr");
    const name = seasonal ? entry.entity_name : (entry.player_name || entry.squad_name);
    const id = seasonal ? entry.entity_id : entry.player_id;
    const subject = document.createElement("td");
    if (!isTeam && id != null) {
      const link = document.createElement("a"); link.className = "table-link"; link.href = playerProfileUrl(id); link.textContent = name || "--"; subject.appendChild(link);
    } else subject.textContent = name || "--";
    const values = seasonal ? [subject, entry.season, formatNumber(entry.total_value), formatNumber(entry.matches_played), formatNumber(entry.average_per_match)] : [entry.result_rank ?? index + 1, subject, formatNumber(entry.total_value), formatNumber(entry.matches_played)];
    values.forEach((value) => {
      if (value instanceof HTMLElement) tr.appendChild(value);
      else { const td = document.createElement("td"); td.textContent = value == null ? "--" : String(value); tr.appendChild(td); }
    });
    tbody.appendChild(tr);
  });
  table.append(caption, thead, tbody);
  wrapper.appendChild(table); section.appendChild(wrapper);
  elements.queryTable.parentElement?.parentElement?.appendChild(section);
  aggregateSection = section;
  syncResponsiveTable(table);
}

function renderUnsupported(result) {
  if (elements.querySupport) elements.querySupport.open = true;
  const outsideArchive = result.action === "unsupported";
  const reason = outsideArchive ? unsupportedMessage(result.reason) : (result.reason || "That wording is not supported yet.");
  setTableSchema("player");
  setSummaryCards("--", "--", "--", result.status === "ambiguous" ? "Ambiguous" : "Unsupported");
  if (elements.queryPulseSection) {
    elements.queryPulseSection.hidden = false;
  }
  elements.answerHeadline.textContent = reason;
  elements.answerMeta.textContent = outsideArchive
    ? "Try a question about recorded matches or statistics."
    : "Try one of the working shapes below, or open the builder to assemble it piece by piece.";
  clearInterpretation();
  if (elements.queryHelpSummary) {
    elements.queryHelpSummary.textContent = result.status === "ambiguous"
      ? "Need a clearer version?"
      : "Try one of these shapes";
  }
  renderQueryState({
    title: result.status === "ambiguous" ? "Tighten the question" : "Use one working question shape",
    description: reason,
    extraParagraphs: Array.isArray(result.candidates) && result.candidates.length
      ? [`Closest matches: ${result.candidates.join(", ")}`]
      : [],
    items: Array.isArray(result.examples) && result.examples.length ? result.examples : FALLBACK_EXAMPLES
  });
  if (elements.queryHelp) {
    elements.queryHelp.hidden = false;
    elements.queryHelp.open = true;
  }

  elements.tableMeta.textContent = "";
  clearTable(outsideArchive ? "No archive results for this question." : "Rewrite the question, or open the builder to load matching rows.");
  hideQueryCitation();
}

function renderParserGuidance({ message, confidence = "LOW", examples = FALLBACK_EXAMPLES, builderPrefill = null } = {}) {
  if (elements.querySupport) elements.querySupport.open = true;
  const guidance = message || "That wording does not give the parser a clear subject, stat, and question shape yet.";
  hideErrorBanner();
  showErrorBanner(guidance);
  if (hasBuilderPrefill(builderPrefill)) {
    showBuilderButton(builderPrefill);
    openBuilderModal(builderPrefill);
  }
  setTableSchema("player");
  setSummaryCards("--", "--", "--", PARSER_CONFIDENCE_COPY[confidence] || "Need help");
  if (elements.queryPulseSection) {
    elements.queryPulseSection.hidden = false;
  }
  elements.answerHeadline.textContent = "The parser needs a clearer question.";
  elements.answerMeta.textContent = "Start with the subject, then the stat, then the kind of answer you want. You can also open the builder.";
  clearInterpretation();
  renderQueryState({
    title: confidence === "LOW" ? "Try one of these working questions" : "Tighten the question",
    description: guidance,
    items: Array.isArray(examples) && examples.length ? examples : FALLBACK_EXAMPLES
  });
  if (elements.queryHelp) {
    elements.queryHelp.hidden = false;
    elements.queryHelp.open = true;
  }
  elements.tableMeta.textContent = "";
  clearTable("Pick a working example, or open the builder to keep going.");
  hideQueryCitation();
}

function renderResult(result) {
  hideErrorBanner();

  if (!result) {
    renderUnsupported({});
    return;
  }

  if (result.status === "parse_help_needed") {
    const message = result.error_message || "I couldn't match all the parts of that question. Try rephrasing it, or open the builder to fill in the missing pieces.";
    showErrorBanner(message);

    const actions = elements.errorBannerActions;
    if (actions) {
      actions.replaceChildren();
    }

    if (result.suggestion) {
      if (actions) {
        const suggestionLink = document.createElement("button");
        suggestionLink.type = "button";
        suggestionLink.className = "button button--ghost";
        suggestionLink.textContent = `Try: "${result.suggestion}"`;
        suggestionLink.addEventListener("click", () => {
          rephraseSuggestion(result.suggestion);
        });

        actions.appendChild(suggestionLink);
      }
    }

    if (result.builder_prefill) {
      showBuilderButton(result.builder_prefill);
      openBuilderModal(result.builder_prefill);
    }

    setTableSchema("player");
    setSummaryCards("--", "--", "--", "Help needed");
    if (elements.queryPulseSection) {
      elements.queryPulseSection.hidden = false;
    }
    if (elements.queryHelp) {
      elements.queryHelp.hidden = false;
      elements.queryHelp.open = true;
    }
    elements.answerHeadline.textContent = result.error_message || "The parser needs a clearer version of that question.";
    elements.answerMeta.textContent = result.original_question
      ? `Question: ${result.original_question} · Answer the follow-up above, or edit your original question.`
      : "Try the suggested rewrite, or open the builder if you want to build it piece by piece.";
    if (result.original_question && pendingClarification) showClarificationForm(result.followup || "", result.target || "", result.candidates || []);
    clearInterpretation();
    elements.tableMeta.textContent = "";
    clearTable("No rows yet. Try the rewrite, or open the builder to continue.");
    hideQueryCitation();
    return;
  }

  if (result.status !== "supported") {
    renderUnsupported(result || {});
    return;
  }

  const normalized = normalizeSupportedResult(result);
  const parsed = normalized?.parsed || {};
  const tableKind = normalized?.tableKind || normalizeQuerySubjectType(parsed.subject_type);

  setSummaryCards(
    normalized?.summary?.questionType || "--",
    normalized?.summary?.matchCount || "--",
    normalized?.summary?.stat || "--",
    normalized?.summary?.status || "Supported"
  );
  if (elements.queryPulseSection) {
    elements.queryPulseSection.hidden = false;
  }
  elements.answerHeadline.textContent = normalized?.answer || "No answer.";
  elements.answerMeta.textContent = normalized?.answerMeta || "Transparent answer with the matching evidence table below.";
  if (elements.queryHelp) {
    elements.queryHelp.hidden = false;
    elements.queryHelp.open = false;
  }
  const askEvidence = result.action === "answer" || !!result.parsed;
  setTableSchema(tableKind, askEvidence ? result : null);
  const matchLabel = elements.summaryMatchCount?.parentElement?.querySelector(".query-pulse__label");
  if (matchLabel && Array.isArray(result.seasonal_results)) matchLabel.textContent = "Subject-match records";
  else if (matchLabel && parsed.intent_type === "record" && normalizeQuerySubjectType(parsed.subject_type) === "player") matchLabel.textContent = "Performances found";
  renderInterpretation(parsed);
  renderRows(normalized?.rows || [], tableKind, askEvidence ? result : null);
  if (askEvidence) renderAggregateResults(result);
  if (!normalized?.rows?.length && result.summary?.match_count > 0) {
    clearTable("Matching performances found, but evidence rows are unavailable.");
  }
  elements.tableMeta.textContent = normalized?.tableMeta || "No matching records.";
  if ((result.summary?.performance_count ?? result.summary?.match_count) === 0) {
    if (elements.querySupport) elements.querySupport.open = true;
    elements.tableMeta.textContent += " Try a different season, team or stat, or choose an example above.";
  }
  renderQueryCitation({
    question: elements.questionInput.value.trim().slice(0, 120),
    segments: [
      normalized?.summary?.questionType ? `Shape: ${normalized.summary.questionType}` : "",
      normalized?.summary?.stat ? `Stat: ${normalized.summary.stat}` : "",
      normalized?.tableMeta || ""
    ].filter(Boolean),
    visible: true
  });
}

function updateUrl() {
  const url = new URL(window.location.href);
  url.searchParams.delete("q");
  window.history.replaceState({}, "", url);
}

let questionRunning = false;
let pendingClarification = null;
let lastBuilderQuestion = "";
const askContinuation = createAskContinuation(postJson);

async function tryParseQuestion(question, clarificationUsed) {
  if (typeof postJson !== "function") {
    return { success: false, error: "The query service is unavailable. Try again later or choose an example above.", confidence: "LOW" };
  }
  try {
    const result = await askContinuation.send({
      domain: "domestic",
      question,
      clarification_used: clarificationUsed
    }, clarificationUsed);
    if (result.action === "answer") {
      return { success: true, confidence: "HIGH", askResult: result };
    }
    if (result.action === "clarify" || result.action === "builder") {
      return {
        success: false,
        status: "parse_help_needed",
        action: result.action,
        missing: Array.isArray(result.missing) ? result.missing : [],
        candidates: Array.isArray(result.candidates) ? result.candidates : [],
        error_message: result.clarification || (result.reason === "request_exceeds_supported_scope"
          ? "This request is outside the currently supported query shapes. Try a simpler question."
          : result.reason) || "I need one more detail before I can query the archive.",
        builder_prefill: result.action === "builder" ? {
          ...result.builder_prefill,
          question: result.builder_prefill?.question || question,
          missing: result.missing || [],
          unresolved: result.unresolved || [],
          candidates: result.candidates || result.builder_prefill?.candidates || []
        } : null
      };
    }
    if (result.action === "unsupported") {
      return { success: true, confidence: "HIGH", askResult: { ...result, status: "unsupported" } };
    }
    return { success: false, status: "unsupported", error_message: result.reason || "That question is outside the archive." };
  } catch {
    return { success: false, error: "The query could not be completed. Try again or choose an example above.", confidence: "LOW" };
  }
}

async function runQuestion(question, source = "manual", followup = false, target = "") {
  if (questionRunning) return;

  const trimmed = question.trim();
  if (!trimmed) {
    showStatus("Enter a question first.", "error");
    setIdleState();
    return;
  }

  if (!followup && trimmed === lastBuilderQuestion) {
    showStatus("This question still needs a change before it can run. Edit it in the builder or above.", "error");
    return;
  }

  if (containsTemplatePlaceholders(trimmed)) {
    showStatus("Replace the bracketed placeholders before running the question.", "error", { kicker: "Template incomplete" });
    updateQuestionComposerState(trimmed);
    return;
  }

  if (followup && (!pendingClarification || elements.questionInput.value.trim() !== pendingClarification.question)) {
    showStatus("Edit the original question and submit it, or start a new question.", "error");
    return;
  }
  const editedClarification = source === "manual" && !followup && pendingClarification;
  if (editedClarification && trimmed === pendingClarification.question) {
    showStatus("Answer the follow-up or edit the original question before continuing.", "error");
    return;
  }
  let request = { question: trimmed, used: Boolean(editedClarification) };
  if (followup && pendingClarification) {
    const entityCorrection = isEntityCorrection(pendingClarification.missing);
    const revised = entityCorrection
      ? correctedEntityQuestion(pendingClarification.question, target, trimmed)
      : pendingClarification.missing.includes("season_not_in_archive")
        ? correctedSeasonQuestion(pendingClarification.question, trimmed)
        : `${pendingClarification.question} ${trimmed}`;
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
  const expectedInput = followup ? pendingClarification.question : trimmed;
  if (!request.used) pendingClarification = null;
  hideErrorBanner();

  inputGeneration += 1;
  const inputAtRequest = inputGeneration;
  questionRunning = true;
  updateQuestionComposerState(elements.questionInput.value);
  const submitBtn = elements.submitButton;
  if (submitBtn) {
    submitBtn.disabled = true;
    submitBtn.setAttribute("aria-busy", "true");
    submitBtn.textContent = "Running…";
  }

  showLoadingStatus(QUERY_LOADING_MESSAGES, "Reading archive");
  if (elements.queryPulseSection) {
    elements.queryPulseSection.hidden = false;
  }
  setSummaryCards("…", "…", "…", "Running");
  trackEvent("ask_stats_submitted", {
    source,
    question_length_bucket: bucketCount(trimmed.length, [0, 20, 40, 80, 120, 180])
  });

  try {
    const parseResult = await tryParseQuestion(request.question, request.used || source === "builder");
    const inputUnchanged = inputAtRequest === inputGeneration && elements.questionInput.value.trim() === expectedInput;
    if (!inputUnchanged) return;
    if (!parseResult.error) {
      lastBuilderQuestion = parseResult.action === "builder" ? request.question : "";
      pendingClarification = parseResult.action === "clarify" && inputUnchanged
        ? { question: request.question, missing: parseResult.missing } : null;
      if (pendingClarification) {
        parseResult.original_question = request.question;
      } else if (request.used && inputUnchanged) {
        applyQuestionText(request.question, { focus: false });
      }
    }

    if (!parseResult.success) {
      if (parseResult.error && (request.used || source === "builder") && inputUnchanged) {
        pendingClarification = null;
        hideErrorBanner();
        showStatus("This query can no longer continue. Start a new question in the main form.", "error");
        return;
      }
      if (parseResult.status === "parse_help_needed") {
        renderResult(parseResult);
        updateUrl(trimmed);
        trackEvent("ask_stats_completed", {
          source,
          outcome: "parse_help_needed",
          parser_confidence: parseResult.confidence || "LOW"
        });
        showStatus(askContinuation.ready() ? (parseResult.error_message || "Use the builder or tighten the wording.")
          : "This query can no longer continue. Start a new question in the main form.", askContinuation.ready() ? "neutral" : "error", {
          kicker: parseResult.action === "clarify" ? "Need one detail" : "Need help"
        });
        return;
      }

      renderParserGuidance({
        message: parseResult.error_message || parseResult.error || "We couldn't match that wording.",
        confidence: parseResult.confidence || "LOW",
        builderPrefill: hasBuilderPrefill(parseResult.builder_prefill) ? parseResult.builder_prefill : null
      });
      updateUrl(trimmed);
      trackEvent("ask_stats_completed", {
        source,
        outcome: "parse_failed",
        parser_confidence: parseResult.confidence || "LOW"
      });
      showStatus("Use a prompt or tighten the wording.", "error", { kicker: "Need help" });
      return;
    }

    if (parseResult.confidence === "LOW") {
      renderParserGuidance({
        message: "We found some of it, but not enough to run that question safely yet.",
        confidence: "LOW",
        builderPrefill: hasBuilderPrefill(parseResult.builder_prefill) ? parseResult.builder_prefill : null
      });
      updateUrl(trimmed);
      trackEvent("ask_stats_completed", {
        source,
        outcome: "parse_low_confidence",
        parser_confidence: "LOW"
      });
      showStatus("Use a prompt or tighten the wording.", "error", { kicker: "Prompt suggested" });
      return;
    }

    const result = parseResult.askResult;
    renderResult(result);
    updateUrl(trimmed);
    trackEvent("ask_stats_completed", {
      source,
      outcome: result.status === "supported" ? "supported" : (result.status || "unsupported"),
      question_type: result.summary?.question_type || result.parsed?.intent_type || "unknown",
      stat: result.parsed?.stat || result.summary?.stat_label || "unknown",
      subject_type: result.parsed?.subject_type || "unknown",
      parser_confidence: parseResult.confidence || "unknown",
      has_opponent_filter: Boolean(result.parsed?.opponent_name),
      season_count_bucket: Array.isArray(result.parsed?.seasons)
        ? bucketCount(result.parsed.seasons.length, [0, 1, 2, 3, 5])
        : "all_or_unspecified",
      match_count_bucket: bucketCount(result.summary?.match_count, [0, 1, 2, 5, 10, 25, 50, 100])
    });
    showStatus(
      result.status === "supported"
        ? (parseResult.confidence === "MEDIUM"
          ? "Answer ready. Double-check the wording if the match set looks off."
          : "Answer ready.")
        : (result.action === "unsupported" ? unsupportedMessage(result.reason) : (result.status === "parse_help_needed" ? "I need clarification." : "That wording is not supported yet.")),
      result.status === "supported" ? "success" : "error",
      result.status === "supported"
        ? {
          kicker: parseResult.confidence === "MEDIUM" ? "Medium confidence" : "Ready",
          autoHideMs: parseResult.confidence === "MEDIUM" ? 3200 : 2200
        }
        : { kicker: result.status === "parse_help_needed" ? "Need help" : "Not supported yet" }
    );
  } catch {
    renderUnsupported({
      status: "unsupported",
      reason: "The query could not be completed. Try again or choose an example above."
    });
    trackEvent("ask_stats_completed", {
      source,
      outcome: "error"
    });
    showStatus("The query could not be completed. Try again or choose an example above.", "error", { kicker: "Question interrupted" });
  } finally {
    questionRunning = false;
    if (submitBtn) {
      submitBtn.removeAttribute("aria-busy");
      submitBtn.textContent = submitButtonDefaultLabel;
    }
    updateQuestionComposerState(elements.questionInput.value);
  }
}

// ============================================================================
// Builder Modal Functions
// ============================================================================

function resetBuilderState() {
  const existingSeasons = Array.isArray(builderState.availableSeasons) ? [...builderState.availableSeasons] : [];
  const existingSubjects = Array.isArray(builderState.availableSubjects) ? [...builderState.availableSubjects] : [];
  const existingTeams = Array.isArray(builderState.availableTeams) ? [...builderState.availableTeams] : [];
  const existingPlayers = [...builderState.availablePlayers];
  const existingPlayerStats = [...builderState.availablePlayerStats];
  builderState = {
    currentStep: 1,
    shape: null,
    subjects: [],
    stat: null,
    filters: [],
    logicalOperator: "AND",
    timeframe: null,
    seasonSingle: null,
    seasonRange: null,
    availableSeasons: existingSeasons,
    availableSubjects: existingSubjects,
    availablePlayers: existingPlayers,
    availablePlayerStats: existingPlayerStats,
    availableTeams: existingTeams
  };
}

function showBuilderStep(stepNum, focus = false) {
  const steps = [
    builderElements.stepShape,
    builderElements.stepSubjects,
    builderElements.stepStat,
    builderElements.stepTimeframe
  ];

  steps.forEach((step, idx) => {
    if (step) {
      step.hidden = idx !== stepNum - 1;
    }
  });

  builderState.currentStep = stepNum;
  if (stepNum === 2) {
    updateBuilderSubjectHint();
    renderBuilderSubjectChips();
    renderBuilderSubjectOptions();
  }
  if (stepNum === 3) {
    renderBuilderStatOptions();
  }
  updateBuilderFooter();
  updateBuilderPreview();
  if (focus) {
    const target = stepNum === 1
      ? builderElements.stepShape?.querySelector('input[name="shape"]:checked') || builderElements.stepShape?.querySelector('input[name="shape"]')
      : stepNum === 2 ? builderElements.subjectSearch
        : stepNum === 3 ? builderElements.statSearch
          : builderElements.stepTimeframe?.querySelector('input[name="timeframe"]:checked') || builderElements.stepTimeframe?.querySelector('input[name="timeframe"]');
    target?.focus();
  }
}

function updateBuilderSubjectHint() {
  if (!builderElements.subjectHint) return;
  builderElements.subjectHint.textContent = builderState.shape === "comparison"
    ? "Pick two different players or two different teams to compare."
    : builderState.shape === "record" || builderState.shape === "combination"
      ? "Subjects are optional for this question shape."
      : "Search for a player or team name.";
}

function updateBuilderFooter() {
  const isFirstStep = builderState.currentStep === 1;
  const isLastStep = builderState.currentStep === BUILDER_STEP_COUNT;

  if (builderElements.stepProgress) {
    builderElements.stepProgress.textContent = `Step ${builderState.currentStep} of ${BUILDER_STEP_COUNT}`;
  }
  if (builderElements.prevBtn) {
    builderElements.prevBtn.hidden = isFirstStep;
  }
  if (builderElements.nextBtn) {
    builderElements.nextBtn.hidden = isLastStep;
  }
  if (builderElements.submitBtn) {
    builderElements.submitBtn.hidden = !isLastStep;
  }
  // The shared button display rule overrides the hidden attribute.
  [builderElements.prevBtn, builderElements.nextBtn, builderElements.submitBtn].forEach((button) => {
    if (button) button.style.display = button.hidden ? "none" : "";
  });
}

function formatBuilderTimeframePhrase() {
  if (!builderState.timeframe) {
    return "";
  }
  if (builderState.timeframe === "alltime") {
    return "all-time";
  }
  if (builderState.timeframe === "single" && builderState.seasonSingle) {
    return `in ${builderState.seasonSingle}`;
  }
  if (builderState.timeframe === "range" && builderState.seasonRange?.from && builderState.seasonRange?.to) {
    return `from ${builderState.seasonRange.from} to ${builderState.seasonRange.to}`;
  }
  return "";
}

function buildBuilderPreviewText() {
  const shape = builderState.shape;
  if (!shape) {
    return "Your question will appear here as you build it.";
  }

  const subjects = builderState.subjects || [];
  const subjectPhrase = subjects.length
    ? (subjects.length === 2 ? `${subjects[0]} and ${subjects[1]}` : subjects[0])
    : "[subject]";
  const statPhrase = builderState.stat ? formatStatLabel(builderState.stat) : "[stat]";
  const timeframePhrase = formatBuilderTimeframePhrase();
  const timeframeSuffix = timeframePhrase ? ` ${timeframePhrase}` : "";

  switch (shape) {
    case "count": {
      const operator = document.getElementById("builder-threshold-operator")?.value || "[comparator]";
      const threshold = document.getElementById("builder-threshold-value")?.value || "[threshold]";
      return `How many times has ${subjectPhrase} recorded ${operator} ${threshold} ${statPhrase} in a match${timeframeSuffix}?`;
    }
    case "highest":
      return `What is ${subjectPhrase}'s highest ${statPhrase} in a single match${timeframeSuffix}?`;
    case "lowest":
      return `What is ${subjectPhrase}'s lowest ${statPhrase} in a single match${timeframeSuffix}?`;
    case "comparison":
      return `Compare ${subjectPhrase} on ${builderElements.aggregation?.value === "average" ? "average" : "total"} ${statPhrase}${timeframeSuffix}.`;
    case "trend":
      return `${subjectPhrase} ${statPhrase} across seasons${timeframeSuffix}.`;
    case "list":
      return `Which players or teams had ${statPhrase}${timeframeSuffix}?`;
    case "record":
      return `What is the all-time record for ${statPhrase}?`;
    case "combination":
      return `Combine conditions on ${statPhrase}${timeframeSuffix}.`;
    default:
      return BUILDER_SHAPE_PREVIEW[shape] || "Your question will appear here as you build it.";
  }
}

function updateBuilderPreview() {
  if (builderElements.aggregationFields) {
    builderElements.aggregationFields.hidden = builderState.shape !== "comparison";
    builderElements.aggregationFields.style.display = builderElements.aggregationFields.hidden ? "none" : "";
  }
  const threshold = document.getElementById("builder-threshold-fields");
  if (threshold) {
    threshold.hidden = builderState.shape !== "count";
    threshold.style.display = threshold.hidden ? "none" : "";
  }
  if (!builderElements.questionPreview) return;
  builderElements.questionPreview.textContent = buildBuilderPreviewText();
}

function validateBuilderStep(stepNum) {
  switch (stepNum) {
    case 1:
      return !!builderState.shape;
    case 2:
      if (builderState.shape === "combination" || builderState.shape === "record") {
        return true;
      }
      if (builderState.subjects?.length && builderElements.subjectSearch?.value.trim()) return false;
      if ((!builderState.subjects || !builderState.subjects.length) && builderElements.subjectSearch?.value.trim()) {
        builderState.subjects = builderState.shape === "comparison"
          ? builderElements.subjectSearch.value.split(",").map((value) => value.trim()).filter(Boolean).slice(0, 2)
          : [builderElements.subjectSearch.value.trim()];
        builderElements.subjectSearch.value = "";
        renderBuilderSubjectChips();
        updateBuilderPreview();
      }
      if (builderState.shape === "comparison") {
        return builderState.subjects && builderState.subjects.length === 2;
      }
      return builderState.subjects && builderState.subjects.length > 0;
    case 3:
      if (builderState.shape === "combination") {
        return true;
      }
      return !!builderState.stat;
    case 4:
      if (!builderState.timeframe) return false;
      if (builderState.timeframe === "single") {
        return !!builderState.seasonSingle;
      }
      if (builderState.timeframe === "range") {
        return !!(builderState.seasonRange && builderState.seasonRange.from && builderState.seasonRange.to);
      }
      return true;
    default:
      return false;
  }
}

function getValidationErrorMessage(step) {
  switch (step) {
    case 1: return "Pick a question shape to continue.";
    case 2: return builderState.subjects?.length && builderElements.subjectSearch?.value.trim()
      ? "Select the searched subject or clear the search before continuing."
      : builderState.shape === "comparison" ? "Pick two subjects to compare." : "Pick at least one subject to continue.";
    case 3: return "Pick a stat to continue.";
    case 4: return "Pick a timeframe to continue.";
    default: return "Complete this step to continue.";
  }
}

function showBuilderValidationError(message) {
  const errorRegion = document.getElementById("builder-validation-errors");
  if (!errorRegion || !message) return;
  errorRegion.textContent = message;
  errorRegion.hidden = false;
  setTimeout(() => {
    if (errorRegion.textContent === message) {
      errorRegion.textContent = "";
      errorRegion.hidden = true;
    }
  }, 5000);
}

function nextBuilderStep() {
  if (!validateBuilderStep(builderState.currentStep)) {
    showBuilderValidationError(getValidationErrorMessage(builderState.currentStep));
    return;
  }
  if (builderState.currentStep < BUILDER_STEP_COUNT) {
    showBuilderStep(builderState.currentStep + 1, true);
  }
}

function prevBuilderStep() {
  if (builderState.currentStep > 1) {
    showBuilderStep(builderState.currentStep - 1, true);
  }
}

function builderSubjectsAreTeams() {
  const subjects = (builderState.subjects || []).map((s) => String(s || "").trim().toLowerCase()).filter(Boolean);
  if (!subjects.length) {
    return false;
  }
  const teamNames = new Set(
    (builderState.availableTeams || [])
      .map((team) => String(team?.squad_name || team || "").trim().toLowerCase())
      .filter(Boolean)
  );
  if (!teamNames.size) {
    return false;
  }
  return subjects.every((subject) => teamNames.has(subject));
}

function getStatsList() {
  if (builderSubjectsAreTeams()) return ["points"];
  return BUILDER_PLAYER_STATS.filter((key) => builderState.availablePlayerStats.includes(key));
}

function getSuggestedSubjects() {
  const teamNames = (builderState.availableTeams || [])
    .map((team) => String(team?.squad_name || team || "").trim())
    .filter(Boolean);
  const playerNames = (builderState.availableSubjects || [])
    .filter((name) => !teamNames.includes(name));
  const suggestedPlayers = BUILDER_SUGGESTED_PLAYERS.filter((name) => playerNames.includes(name));
  const extraPlayers = playerNames.filter((name) => !suggestedPlayers.includes(name)).slice(0, 4);
  return [...new Set([...teamNames.slice(0, 6), ...suggestedPlayers, ...extraPlayers])];
}

function getSuggestedStats() {
  const stats = getStatsList();
  const common = BUILDER_COMMON_STATS.filter((key) => stats.includes(key));
  const remainder = stats.filter((key) => !common.includes(key));
  return [...common, ...remainder.slice(0, 6)];
}

function renderBuilderShapeOptions() {
  const radios = builderElements.stepShape.querySelectorAll('input[name="shape"]');

  radios.forEach((radio) => {
    const description = radio.closest("label")?.querySelector(".builder-shape-option__desc");
    if (description && ["highest", "lowest"].includes(radio.value)) {
      description.textContent = "Single-match performance for one player or team";
    } else if (description && !["highest", "lowest", "count", "trend", "comparison"].includes(radio.value)) {
      description.textContent = "Not available in the bounded builder yet";
    }
    radio.addEventListener("change", () => {
      builderState.shape = radio.value;
      updateBuilderSubjectHint();
      updateBuilderPreview();
    });
  });
}

function renderBuilderSubjectChips() {
  if (!builderElements.subjectChips) return;
  builderElements.subjectChips.replaceChildren();

  (builderState.subjects || []).forEach((subject) => {
    const chip = document.createElement("button");
    chip.type = "button";
    chip.className = "builder-subject-chip";
    chip.textContent = subject;
    chip.setAttribute("aria-label", `Remove ${subject}`);
    chip.addEventListener("click", () => {
      builderGeneration += 1;
      builderState.subjects = builderState.subjects.filter((entry) => entry !== subject);
      renderBuilderSubjectChips();
      renderBuilderSubjectOptions();
      updateBuilderPreview();
    });
    builderElements.subjectChips.appendChild(chip);
  });
}

function selectBuilderSubject(subject) {
  builderGeneration += 1;
  const isComparison = builderState.shape === "comparison";
  if (isComparison) {
    if (!builderState.subjects.includes(subject)) {
      if (builderState.subjects.length >= 2) {
        builderState.subjects = [builderState.subjects[1], subject];
      } else {
        builderState.subjects.push(subject);
      }
    }
  } else {
    builderState.subjects = [subject];
  }
  if (builderElements.subjectSearch) {
    builderElements.subjectSearch.value = "";
  }
  if (builderState.stat && !getStatsList().includes(builderState.stat)) {
    builderState.stat = null;
    if (builderElements.statSearch) builderElements.statSearch.value = "";
  }
  renderBuilderSubjectChips();
  renderBuilderSubjectOptions();
  updateBuilderPreview();
}

function renderBuilderSubjectOptions() {
  if (!builderElements.subjectList) return;

  const query = (builderElements.subjectSearch?.value || "").trim().toLowerCase();
  const allSubjects = builderState.availableSubjects || [];
  const pool = query
    ? allSubjects.filter((subject) => subject.toLowerCase().includes(query))
    : getSuggestedSubjects();
  const matched = pool.slice(0, query ? 12 : 10);

  builderElements.subjectList.replaceChildren();

  if (!matched.length) {
    const empty = document.createElement("p");
    empty.className = "builder-picker-empty";
    empty.textContent = query ? "No matching players or teams." : "Start typing to search the archive.";
    builderElements.subjectList.appendChild(empty);
    return;
  }

  matched.forEach((subject) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "builder-picker-row";
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", builderState.subjects.includes(subject) ? "true" : "false");
    button.textContent = subject;
    if (builderState.subjects.includes(subject)) {
      button.classList.add("is-selected");
    }
    button.addEventListener("click", () => selectBuilderSubject(subject));
    builderElements.subjectList.appendChild(button);
  });
}

function selectBuilderStat(stat) {
  builderGeneration += 1;
  builderState.stat = stat;
  if (builderElements.statSearch) {
    builderElements.statSearch.value = formatStatLabel(stat);
  }
  renderBuilderStatOptions();
  updateBuilderPreview();
}

function renderBuilderStatOptions() {
  if (!builderElements.statList) return;

  const stats = getStatsList();
  const query = (builderElements.statSearch?.value || "").trim().toLowerCase();
  const pool = query
    ? stats.filter((stat) => stat.toLowerCase().includes(query) || formatStatLabel(stat).toLowerCase().includes(query))
    : getSuggestedStats();
  const matched = pool.slice(0, query ? 12 : 10);

  builderElements.statList.replaceChildren();

  if (!matched.length) {
    const empty = document.createElement("p");
    empty.className = "builder-picker-empty";
    empty.textContent = !stats.length ? "Player stats are unavailable until archive metadata refreshes."
      : query ? "No matching stats." : "Start typing to search stats.";
    builderElements.statList.appendChild(empty);
    return;
  }

  matched.forEach((stat) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "builder-picker-row";
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", builderState.stat === stat ? "true" : "false");
    button.textContent = formatStatLabel(stat);
    if (builderState.stat === stat) {
      button.classList.add("is-selected");
    }
    button.addEventListener("click", () => selectBuilderStat(stat));
    builderElements.statList.appendChild(button);
  });
}

function setupBuilderFilterListeners() {
  const filterCheckboxes = builderElements.form.querySelectorAll('[name^="filter-"]');
  
  filterCheckboxes.forEach((checkbox) => {
    checkbox.addEventListener("change", () => {
      const filterType = checkbox.value;
      
      if (checkbox.checked) {
        const filterInput = document.getElementById(`builder-filter-${filterType}`);
        if (filterInput) filterInput.hidden = false;
      } else {
        const filterInput = document.getElementById(`builder-filter-${filterType}`);
        if (filterInput) {
          filterInput.hidden = true;
          // Clear value
          const input = filterInput.querySelector("input, select");
          if (input) input.value = "";
        }
        delete builderState.filters[filterType];
      }
    });
  });
}

function setupBuilderTimeframeListeners() {
  const timeframeRadios = builderElements.form.querySelectorAll('[name="timeframe"]');

  timeframeRadios.forEach((radio) => {
    radio.addEventListener("change", () => {
      builderState.timeframe = radio.value;

      if (builderElements.timeframeSingle) {
        builderElements.timeframeSingle.hidden = radio.value !== "single";
      }
      if (builderElements.timeframeRange) {
        builderElements.timeframeRange.hidden = radio.value !== "range";
      }
      updateBuilderPreview();
    });
  });

  if (builderElements.seasonSingle) {
    builderElements.seasonSingle.addEventListener("change", () => {
      builderState.seasonSingle = builderElements.seasonSingle.value ? parseInt(builderElements.seasonSingle.value, 10) : null;
      updateBuilderPreview();
    });
  }

  if (builderElements.seasonFrom) {
    builderElements.seasonFrom.addEventListener("change", () => {
      if (!builderState.seasonRange) builderState.seasonRange = {};
      builderState.seasonRange.from = builderElements.seasonFrom.value ? parseInt(builderElements.seasonFrom.value, 10) : null;
      updateBuilderPreview();
    });
  }
  if (builderElements.seasonTo) {
    builderElements.seasonTo.addEventListener("change", () => {
      if (!builderState.seasonRange) builderState.seasonRange = {};
      builderState.seasonRange.to = builderElements.seasonTo.value ? parseInt(builderElements.seasonTo.value, 10) : null;
      updateBuilderPreview();
    });
  }
}

function populateBuilderSeasonSelects() {
  const seasons = builderState.availableSeasons.sort((a, b) => b - a); // Descending

  [builderElements.seasonSingle, builderElements.seasonFrom, builderElements.seasonTo].forEach((select) => {
    if (!select) return;
    const currentValue = select.value;
    select.replaceChildren();

    if (select === builderElements.seasonSingle) {
      const option = document.createElement("option");
      option.value = "";
      option.textContent = "Select season…";
      select.appendChild(option);
    } else {
      const option = document.createElement("option");
      option.value = "";
      option.textContent = select.id.includes("from") ? "From season…" : "To season…";
      select.appendChild(option);
    }

    seasons.forEach((season) => {
      const option = document.createElement("option");
      option.value = season;
      option.textContent = season;
      select.appendChild(option);
    });

    if (currentValue) select.value = currentValue;
  });
}

async function submitBuilderQuery() {
  if (builderRunning) return;
  if (questionRunning) {
    showBuilderValidationError("Wait for the current question to finish before running this query.");
    return;
  }
  for (let step = 1; step <= BUILDER_STEP_COUNT; step++) {
    if (!validateBuilderStep(step)) {
      showBuilderStep(step, true);
      showBuilderValidationError(getValidationErrorMessage(step));
      return;
    }
  }
  const { shape, subjects, stat, timeframe, seasonRange } = builderState;
  if (builderState.unrepresentablePrefill) {
    showBuilderValidationError("This handoff includes details the wizard cannot preserve. Close it and edit the original question instead.");
    return;
  }
  const seasonal = ["trend", "comparison"].includes(shape);
  if (!["highest", "lowest", "count", "trend", "comparison"].includes(shape) || subjects.length !== (shape === "comparison" ? 2 : 1)) {
    showBuilderValidationError("Only single-subject match records and threshold counts, or season trends and comparisons, are available here.");
    return;
  }
  const sameName = (a, b) => String(a || "").trim().toLowerCase() === String(b || "").trim().toLowerCase();
  const teams = builderState.availableTeams.map((team) => team?.squad_name || team).filter((name) => typeof name === "string");
  const entities = [];
  for (const subject of subjects) {
    const matchingTeams = teams.filter((name) => sameName(name, subject));
    const matchingPlayers = builderState.availablePlayers.filter((name) => sameName(name, subject));
    if (matchingTeams.length + matchingPlayers.length !== 1) {
      showBuilderValidationError("Select an exact player or team name from the archive. Unknown or ambiguous names cannot be used.");
      return;
    }
    entities.push(matchingTeams.length ? { type: "team", name: matchingTeams[0] } : { type: "player", name: matchingPlayers[0] });
  }
  const entity = entities[0];
  if (shape === "comparison" && (entities[0].type !== entities[1].type || sameName(entities[0].name, entities[1].name))) {
    showBuilderValidationError("Pick two distinct subjects of the same type: two players or two teams.");
    return;
  }
  if (entity.type === "team" && shape === "count") {
    showBuilderValidationError("Threshold counts are available for named players only.");
    return;
  }
  if (entity.type === "team" && stat !== "points") {
    showBuilderValidationError("Team queries only support points, not team stats.");
    return;
  }
  if (entity.type === "player" && (!BUILDER_PLAYER_STATS.includes(stat) || !builderState.availablePlayerStats.includes(stat))) {
    showBuilderValidationError(BUILDER_UNAVAILABLE_STAT);
    return;
  }
  if (timeframe === "range" && seasonRange.from > seasonRange.to) {
    showBuilderValidationError("The first season must not be after the last season.");
    return;
  }
  if (seasonal && timeframe === "alltime") {
    showBuilderValidationError("Choose explicit seasons for a trend or comparison; all-time is not supported.");
    return;
  }
  let seasons = { kind: "all_available" };
  if (!builderState.availableSeasons.length) {
    showBuilderValidationError(BUILDER_UNAVAILABLE_SEASON);
    return;
  }
  if (timeframe !== "alltime") {
    const from = timeframe === "single" ? builderState.seasonSingle : seasonRange?.from;
    const to = timeframe === "single" ? from : seasonRange?.to;
    const maxSeasons = seasonal ? 10 : 20;
    if (!["single", "range"].includes(timeframe) || !Number.isInteger(from) || !Number.isInteger(to) || to - from >= maxSeasons) {
      showBuilderValidationError(`Choose a valid season or range of up to ${maxSeasons} seasons.`);
      return;
    }
    seasons = Array.from({ length: to - from + 1 }, (_, index) => from + index);
    if (seasons.some((year) => !builderState.availableSeasons.includes(year))) {
      showBuilderValidationError(BUILDER_UNAVAILABLE_SEASON);
      return;
    }
  }
  const selectedFilter = (name) => builderElements.form.querySelector(`[name="filter-${name}"]`)?.checked;
  if (selectedFilter("location") || selectedFilter("games") || Array.from(builderElements.form.querySelectorAll('[name^="filter-"]')).some((field) => field.checked && !["opponent", "location", "games"].includes(field.value))) {
    showBuilderValidationError("Location, minimum games and other filters are not supported by this query. Remove them or edit your question.");
    return;
  }
  let opponent;
  if (seasonal && selectedFilter("opponent")) {
    showBuilderValidationError("The opponent filter is not supported for season trends or comparisons. Remove it to continue.");
    return;
  }
  if (selectedFilter("opponent")) {
    const value = builderElements.filterOpponent?.querySelector("input")?.value.trim() || "";
    if (!value) {
      showBuilderValidationError("Enter an opponent or remove the opponent filter.");
      return;
    }
    const matches = teams.filter((name) => sameName(name, value));
    if (matches.length !== 1) {
      showBuilderValidationError("Enter the exact name of an available opponent team.");
      return;
    }
    opponent = { type: "team", name: matches[0] };
    if (entity.type === "team" && sameName(entity.name, opponent.name)) {
      showBuilderValidationError("Choose a different opponent team.");
      return;
    }
  }
  const measure = entity.type === "team" ? "team_match_score" : stat;
  const draft = seasonal
    ? { shape, ...(shape === "comparison" ? { entities } : { entity }), measure, seasons, grain: "season" }
    : { shape: shape === "count" ? "threshold_count" : "match_record", entity, measure };
  if (shape === "comparison") {
    const aggregation = builderElements.aggregation?.value;
    if (!["total", "average"].includes(aggregation)) {
      showBuilderStep(3, true);
      builderElements.aggregation?.focus();
      showBuilderValidationError("Choose total or average for the comparison.");
      return;
    }
    draft.aggregation = aggregation;
  } else if (shape === "count") {
    const comparator = document.getElementById("builder-threshold-operator")?.value;
    const threshold = document.getElementById("builder-threshold-value")?.value.trim();
    const validComparator = [">", ">=", "<", "<=", "="].includes(comparator);
    if (!validComparator || !/^\d{1,3}$/.test(threshold || "")) {
      showBuilderStep(3, true);
      document.getElementById(validComparator ? "builder-threshold-value" : "builder-threshold-operator")?.focus();
      showBuilderValidationError("Choose a comparator and enter a whole-number threshold from 0 to 999.");
      return;
    }
    Object.assign(draft, { comparator, threshold: Number(threshold), grain: "match" });
  } else if (!seasonal) draft.ranking = shape;
  draft.seasons = seasons;
  if (opponent) draft.opponent = opponent;

  const snapshot = () => JSON.stringify({ shape: builderState.shape, subjects: builderState.subjects, stat: builderState.stat,
    timeframe: builderState.timeframe, seasonSingle: builderState.seasonSingle, seasonRange: builderState.seasonRange,
    search: builderElements.subjectSearch?.value, statSearch: builderElements.statSearch?.value,
    filters: Array.from(builderElements.form.querySelectorAll('[name^="filter-"]')).map((field) => [field.value, field.checked]),
    opponent: builderElements.filterOpponent?.querySelector("input")?.value,
    comparator: document.getElementById("builder-threshold-operator")?.value, threshold: document.getElementById("builder-threshold-value")?.value,
    aggregation: builderElements.aggregation?.value });
  const fieldsAtRequest = snapshot();
  const generation = builderGeneration;
  const session = builderSession;
  const inputAtRequest = inputGeneration;
  const stale = () => generation !== builderGeneration || inputAtRequest !== inputGeneration || !builderElements.modal.open || fieldsAtRequest !== snapshot();
  builderRunning = true;
  if (builderElements.submitBtn) builderElements.submitBtn.disabled = true;
  showBuilderValidationError("Checking the query…");
  trackEvent("ask_stats_submitted", { source: "builder" });
  try {
    if (typeof postJson !== "function") throw new Error("Query service unavailable");
    const result = await askContinuation.send({ domain: "domestic", draft });
    if (stale()) {
      if (session === builderSession && builderElements.modal.open) showBuilderValidationError("The query changed while checking. Run it again.");
      return;
    }
    const parsed = result.parsed || {};
    const sameSeasons = (actual, expected) => Array.isArray(actual) && actual.length === expected.length &&
      [...actual].sort((a, b) => a - b).every((year, index) => year === [...expected].sort((a, b) => a - b)[index]);
    const expectedSeasons = Array.isArray(seasons) ? seasons : parsed.seasons;
    const validSeasons = Array.isArray(parsed.seasons) && parsed.seasons.length > 0 &&
      parsed.seasons.every((year) => Number.isInteger(year) && year > 0) && new Set(parsed.seasons).size === parsed.seasons.length;
    const plan = result.plan;
    const step = Array.isArray(plan) && plan.length === 1 ? plan[0] : null;
    const sameEntity = (actual, expected) => actual && actual.type === expected.type && sameName(actual.name, expected.name) &&
      Object.keys(actual).every((key) => ["type", "name"].includes(key));
    const seasonalPlanMatches = seasonal && step &&
      Object.keys(step).every((key) => ["shape", shape === "comparison" ? "entities" : "entity", "measure", "seasons", "grain", ...(shape === "comparison" ? ["aggregation"] : [])].includes(key)) &&
      step.shape === shape && step.measure === measure && step.grain === "season" && sameSeasons(step.seasons, seasons) &&
      (shape === "trend" ? sameEntity(step.entity, entity) : Array.isArray(step.entities) && step.entities.length === 2 &&
        step.entities.every((item, index) => sameEntity(item, entities[index])) && step.aggregation === draft.aggregation);
    const planMatches = step && Object.keys(step).every((key) => ["shape", "entity", "measure", "ranking", "seasons", "comparator", "threshold", "grain", "opponent"].includes(key)) &&
      step.shape === draft.shape && step.entity?.type === entity.type && sameName(step.entity?.name, entity.name) &&
      Object.keys(step.entity || {}).every((key) => ["type", "name"].includes(key)) && step.measure === draft.measure &&
      (shape === "count" ? step.comparator === draft.comparator && step.threshold === draft.threshold && step.grain === "match" && !step.ranking
        : step.ranking === draft.ranking && (step.grain == null || step.grain === "match") && step.comparator == null && step.threshold == null) &&
      (Array.isArray(seasons) ? sameSeasons(step.seasons, seasons) : step.seasons?.kind === "all_available" && Object.keys(step.seasons).length === 1) &&
      (!step.opponent ? !opponent : step.opponent.type === "team" && sameName(step.opponent.name, opponent?.name) && Object.keys(step.opponent).every((key) => ["type", "name"].includes(key)));
    const seasonalParsedMatches = seasonal && seasonalPlanMatches && parsed.intent_type === shape && parsed.subject_type === entity.type &&
      parsed.stat === stat && sameName(parsed.subject_label, entities.map((item) => item.name).join(" vs ")) &&
      (!parsed.player_name || (entity.type === "player" && sameName(parsed.player_name, entity.name))) &&
      (!parsed.team_name || (entity.type === "team" && sameName(parsed.team_name, entity.name))) &&
      parsed.ranking == null && parsed.comparison == null && parsed.threshold == null && !parsed.location &&
      (parsed.grain == null || parsed.grain === "season") &&
      (parsed.aggregation == null || (shape === "comparison" && parsed.aggregation === draft.aggregation)) &&
      result.scope?.domain === "domestic" && sameSeasons(result.scope?.seasons, seasons);
    const recordParsedMatches = !seasonal && planMatches &&
      parsed.intent_type === (shape === "count" ? "count" : "record") && parsed.subject_type === entity.type &&
      sameName(parsed[entity.type === "team" ? "team_name" : "player_name"], entity.name) && parsed.stat === stat &&
      (shape === "count" ? parsed.comparison === draft.comparator && parsed.threshold === draft.threshold : parsed.ranking === draft.ranking && parsed.comparison == null && parsed.threshold == null) && !parsed.aggregation;
    if (result.action !== "answer" || result.status !== "supported" || !(seasonalParsedMatches || recordParsedMatches) ||
        !validSeasons || !sameSeasons(parsed.seasons, expectedSeasons) || !sameName(parsed.opponent_name, opponent?.name) || parsed.team_filter || parsed.competition ||
        parsed.conditions?.length || parsed.season_window ||
        (result.scope?.domain && result.scope.domain !== "domestic") || result.scope?.team || result.scope?.competition || result.scope?.location ||
        (result.scope?.opponent && !sameName(result.scope.opponent, opponent?.name)) ||
        (result.scope?.seasons && !sameSeasons(result.scope.seasons, expectedSeasons))) {
      showBuilderValidationError("The archive could not confirm the selected fields. No answer is shown; check the fields and try again.");
      return;
    }
    pendingClarification = null;
    lastBuilderQuestion = "";
    closeBuilderModal();
    applyQuestionText("", { focus: false });
    hideErrorBanner();
    updateUrl();
    renderResult(shape === "comparison" ? { ...result, parsed: { ...parsed, aggregation: draft.aggregation } } : result);
    trackEvent("ask_stats_completed", { source: "builder", outcome: "supported", question_type: draft.shape, subject_type: entity.type, stat });
    showStatus("Answer ready.", "success", { kicker: "Ready" });
  } catch (error) {
    if (!stale()) showBuilderValidationError([BUILDER_UNAVAILABLE_SEASON, BUILDER_UNAVAILABLE_STAT].includes(error.message)
      ? error.message : "The query could not be completed. Check your selections or try again.");
  } finally {
    builderRunning = false;
    if (builderElements.submitBtn) builderElements.submitBtn.disabled = false;
  }
}

function renderBuilderHandoff(prefill) {
  const container = document.createElement("div");
  container.className = "builder-step__content";
  container.dataset.builderHandoff = "true";
  const note = document.createElement("p");
  note.textContent = askContinuation.ready()
    ? "This query could not run as asked. Edit the original question or, where available, rebuild it using the fields below."
    : "This query can no longer continue. Start a new query with the fields below or start a new question in the main form.";
  container.appendChild(note);
  const list = document.createElement("dl");
  list.className = "hero-profile-list";
  const labels = {
    domain: "Archive", shape: "Shape", subject_type: "Subject type", subjects: "Subjects", subject: "Subject",
    stat: "Stat", seasons: "Seasons", season_window: "Season window", scope: "Scope", ranking: "Ranking",
    team_filter: "Team", opponent: "Opponent", competition: "Competition", filters: "Thresholds",
    logical_operator: "Filter logic", interpreted: "Full interpretation", interpreted_plan: "Full plan", candidates: "Possible matches"
  };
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
  container.appendChild(list);
  const form = document.createElement("form");
  form.className = "query-form";
  const label = document.createElement("label");
  label.htmlFor = "domestic-builder-question";
  label.textContent = "Edit your question";
  const input = document.createElement("textarea");
  input.id = label.htmlFor;
  input.maxLength = 500;
  input.rows = 3;
  input.className = "builder-search-input";
  input.value = prefill.question;
  form.append(label, input);
  const unresolved = Array.isArray(prefill.unresolved) ? prefill.unresolved
    : prefill.unresolved && typeof prefill.unresolved === "object" ? Object.entries(prefill.unresolved).map(([key, value]) => `${key}: ${typeof value === "string" ? value : JSON.stringify(value)}`) : [];
  const missing = [...(Array.isArray(prefill.missing) ? prefill.missing : []), ...unresolved];
  const additions = missing.map((item, index) => {
    const key = typeof item === "string" ? item.split(":")[0] : "";
    if ((isEntityCorrection([key]) && (key !== "opponent" || /\b(?:against|beat|beats|beating)\b/i.test(prefill.question))) || key === "season_not_in_archive") {
      const instruction = document.createElement("p");
      instruction.textContent = `Edit the question directly to resolve ${key.replaceAll("_", " ")}.`;
      form.appendChild(instruction);
      return null;
    }
    const detailLabel = document.createElement("label");
    detailLabel.htmlFor = `domestic-builder-missing-${index}`;
    detailLabel.textContent = `Add detail: ${typeof item === "string" ? item.replaceAll("_", " ") : JSON.stringify(item)}`;
    const detail = document.createElement("input");
    detail.id = detailLabel.htmlFor;
    detail.type = "text";
    detail.className = "builder-search-input";
    form.append(detailLabel, detail);
    return detail;
  }).filter(Boolean);
  addEditableHandoff(form, prefill, "domestic", (question, result) => {
    closeBuilderModal();
    applyQuestionText(question, { focus: false });
    lastBuilderQuestion = result.action === "builder" ? question : "";
    if (result.action === "builder") {
      renderResult({ status: "parse_help_needed", action: "builder", error_message: result.reason, builder_prefill: { ...result.builder_prefill, question, missing: result.missing || [], unresolved: result.unresolved || [], candidates: result.candidates || [] } });
      if (!askContinuation.ready()) showStatus("This query can no longer continue. Start a new question in the main form.", "error");
      return;
    }
    if (result.action === "clarify") {
      pendingClarification = { question, missing: result.missing || [] };
      renderResult({ status: "parse_help_needed", action: "clarify", error_message: result.clarification, original_question: question, candidates: Array.isArray(result.candidates) ? result.candidates : [] });
      if (!askContinuation.ready()) showStatus("This query can no longer continue. Start a new question in the main form.", "error");
      return;
    }
    renderResult(result);
    showStatus("Answer ready.", "success", { kicker: "Ready" });
  }, () => !questionRunning && activeBuilderHandoff === form && builderElements.modal.open && form.parentElement === container && container.parentElement === (builderElements.form?.parentElement || builderElements.modal) && elements.questionInput.value.trim() === prefill.question.trim(), { sendDraft: (body, continuing) => askContinuation.send(body, continuing), canContinue: () => askContinuation.ready(), formatStatLabel, getInputGeneration: () => inputGeneration });
  const status = document.createElement("p");
  status.setAttribute("role", "status");
  const button = document.createElement("button");
  button.type = "submit";
  button.className = "button button--primary";
  button.textContent = "Run revised question";
  form.append(status, button);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    const revised = [input.value.trim(), ...additions.map((field) => field.value.trim()).filter(Boolean)].filter(Boolean).join(" ");
    if (!revised || revised === prefill.question.trim()) {
      status.textContent = "Edit the question or add a missing detail before trying again.";
      return;
    }
    if (revised.length > 500) {
      status.textContent = "The combined question must be 500 characters or fewer.";
      return;
    }
    if (!askContinuation.ready()) {
      status.textContent = "This query is busy or can no longer continue. Wait or start a new question in the main form.";
      return;
    }
    closeBuilderModal();
    applyQuestionText(revised, { focus: false });
    await runQuestion(revised, "builder");
  });
  container.appendChild(form);
  activeBuilderHandoff = form;
  return container;
}

function closeBuilderModal() {
  builderGeneration += 1;
  builderSession += 1;
  activeBuilderHandoff = null;
  if (builderElements.modal) {
    builderElements.modal.close();
  }
}

function openBuilderModalUI(prefill = {}) {
  if (!builderElements.modal) return;

  builderGeneration += 1;
  builderSession += 1;
  activeBuilderHandoff = null;
  builderElements.modal.querySelector('[data-builder-handoff="true"]')?.remove();
  if (builderElements.form) {
    // The form's display rule otherwise overrides the hidden attribute.
    builderElements.form.hidden = Boolean(prefill.question);
    builderElements.form.style.display = builderElements.form.hidden ? "none" : "";
  }
  if (builderElements.questionPreview) builderElements.questionPreview.hidden = Boolean(prefill.question);
  if (builderElements.stepProgress) builderElements.stepProgress.hidden = Boolean(prefill.question);
  if (prefill.question) {
    const handoff = renderBuilderHandoff(prefill);
    (builderElements.form?.parentElement || builderElements.modal).appendChild(handoff);
    if (!builderElements.modal.open) builderElements.modal.showModal();
    handoff.querySelector("textarea")?.focus();
    return;
  }

  resetBuilderState();
  builderElements.form?.reset?.();
  [builderElements.filterOpponent, builderElements.filterLocation, builderElements.filterGames].forEach((filter) => {
    if (filter) filter.hidden = true;
  });
  const prefillSubjects = Array.isArray(prefill.subjects)
    ? prefill.subjects
    : (prefill.subject ? [prefill.subject] : []);
  const prefillSeasons = Array.isArray(prefill.seasons)
    ? prefill.seasons
    : (prefill.seasons ? [prefill.seasons] : []);
  const sortedSeasons = [...prefillSeasons].sort((a, b) => a - b);
  builderState.unrepresentablePrefill = Boolean(
    prefill.season_window || prefill.opponent || prefill.team_filter || prefill.competition || prefill.location ||
    prefill.interpreted || prefill.interpreted_plan || prefill.filters?.length ||
    (prefill.logical_operator && prefill.logical_operator !== "AND") ||
    sortedSeasons.some((season, index) => index > 0 && season - sortedSeasons[index - 1] !== 1)
  );

  // Prefill if provided
  if (prefill.shape) {
    builderState.shape = prefill.shape;
    const shapeRadio = builderElements.stepShape.querySelector(`input[value="${prefill.shape}"]`);
    if (shapeRadio) shapeRadio.checked = true;
  }

  if (prefillSubjects.length) {
    builderState.subjects = [...prefillSubjects];
  }

  if (prefill.stat) {
    builderState.stat = prefill.stat;
  }
  if (prefill.aggregation && builderElements.aggregation) {
    builderElements.aggregation.value = prefill.aggregation;
  }

  if (prefill.filters && Array.isArray(prefill.filters)) {
    builderState.filters = [...prefill.filters];
  }

  if (prefill.logical_operator) {
    builderState.logicalOperator = prefill.logical_operator;
  }

  if (prefill.scope === "all_time" || prefill.scope === "alltime") {
    builderState.timeframe = "alltime";
  }

  if (prefillSeasons.length) {
    if (prefillSeasons.length === 1) {
      builderState.timeframe = "single";
      builderState.seasonSingle = prefillSeasons[0];
    } else {
      builderState.timeframe = "range";
      builderState.seasonRange = {
        from: Math.min(...prefillSeasons),
        to: Math.max(...prefillSeasons)
      };
    }
  }

  if (builderElements.subjectSearch) {
    builderElements.subjectSearch.value = "";
  }
  if (builderElements.statSearch) {
    builderElements.statSearch.value = builderState.stat ? formatStatLabel(builderState.stat) : "";
  }

  populateBuilderSeasonSelects();
  updateBuilderSubjectHint();
  renderBuilderSubjectChips();
  renderBuilderSubjectOptions();
  renderBuilderStatOptions();

  if (builderElements.seasonSingle && builderState.seasonSingle) {
    builderElements.seasonSingle.value = String(builderState.seasonSingle);
  }
  if (builderElements.seasonFrom && builderState.seasonRange?.from) {
    builderElements.seasonFrom.value = String(builderState.seasonRange.from);
  }
  if (builderElements.seasonTo && builderState.seasonRange?.to) {
    builderElements.seasonTo.value = String(builderState.seasonRange.to);
  }
  if (builderElements.timeframeSingle) {
    builderElements.timeframeSingle.hidden = builderState.timeframe !== "single";
  }
  if (builderElements.timeframeRange) {
    builderElements.timeframeRange.hidden = builderState.timeframe !== "range";
  }
  if (builderElements.form) {
    const timeframeRadio = builderElements.form.querySelector(`[name="timeframe"][value="${builderState.timeframe}"]`);
    if (timeframeRadio) {
      timeframeRadio.checked = true;
    }
  }

  const initialStep = !builderState.shape
    ? 1
    : (!validateBuilderStep(2) ? 2
      : (!validateBuilderStep(3) ? 3
        : (!validateBuilderStep(4) ? 4 : 4)));
  showBuilderStep(initialStep);
  updateBuilderPreview();
  builderElements.modal.showModal();
}

function setupBuilderEventListeners() {
  if (!builderElements.modal) return;

  // Close button
  if (builderElements.closeBtn) {
    builderElements.closeBtn.addEventListener("click", closeBuilderModal);
  }

  // Navigation buttons
  if (builderElements.nextBtn) {
    builderElements.nextBtn.addEventListener("click", nextBuilderStep);
  }
  if (builderElements.prevBtn) {
    builderElements.prevBtn.addEventListener("click", prevBuilderStep);
  }

  // Form submission
  if (builderElements.form) {
    builderElements.form.addEventListener("input", () => { builderGeneration += 1; });
    builderElements.form.addEventListener("change", () => { builderGeneration += 1; });
    builderElements.form.addEventListener("submit", (e) => {
      e.preventDefault();
      void submitBuilderQuery();
    });
  }

  // Subject search
  if (builderElements.subjectSearch) {
    builderElements.subjectSearch.addEventListener("input", renderBuilderSubjectOptions);
  }

  // Stat search
  if (builderElements.statSearch) {
    builderElements.statSearch.addEventListener("input", () => {
      const query = builderElements.statSearch.value.trim().toLowerCase();
      const stats = getStatsList();
      const exact = stats.find((stat) => formatStatLabel(stat).toLowerCase() === query);
      builderState.stat = exact || null;
      renderBuilderStatOptions();
      updateBuilderPreview();
    });
  }

  // A threshold is required for the supported count shape.
  const threshold = document.createElement("div");
  threshold.id = "builder-threshold-fields";
  threshold.className = "field";
  threshold.hidden = builderState.shape !== "count";
  threshold.style.display = threshold.hidden ? "none" : "";
  const operatorLabel = document.createElement("label");
  operatorLabel.htmlFor = "builder-threshold-operator";
  operatorLabel.textContent = "Count comparator";
  const operator = document.createElement("select");
  operator.id = operatorLabel.htmlFor;
  operator.className = "builder-search-input";
  [["", "Select comparator…"], [">=", "At least"], [">", "More than"], ["<=", "At most"], ["<", "Less than"], ["=", "Exactly"]].forEach(([value, text]) => {
    const option = document.createElement("option");
    option.value = value;
    option.textContent = text;
    operator.appendChild(option);
  });
  const valueLabel = document.createElement("label");
  valueLabel.htmlFor = "builder-threshold-value";
  valueLabel.textContent = "Count threshold";
  const value = document.createElement("input");
  value.id = valueLabel.htmlFor;
  value.type = "number";
  value.className = "builder-search-input";
  value.min = "0";
  value.max = "999";
  operator.addEventListener("change", updateBuilderPreview);
  value.addEventListener("input", updateBuilderPreview);
  threshold.append(operatorLabel, operator, valueLabel, value);
  builderElements.stepStat?.appendChild(threshold);

  builderElements.aggregation?.addEventListener("change", updateBuilderPreview);

  // Shape options
  renderBuilderShapeOptions();

  // Filters
  setupBuilderFilterListeners();

  // Timeframe
  setupBuilderTimeframeListeners();

  // Listen for custom event from error banner
  window.addEventListener("open-builder-modal", (event) => {
    const prefill = event.detail?.prefill || {};
    openBuilderModalUI(prefill);
  });

  builderElements.modal.addEventListener("cancel", () => { builderGeneration += 1; builderSession += 1; activeBuilderHandoff = null; });

  // Close modal on Escape
  builderElements.modal.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      closeBuilderModal();
    }
  });
}

async function loadBuilderMetadata(meta) {
  const seasons = Object.prototype.hasOwnProperty.call(meta, "completed_seasons") ? meta.completed_seasons : meta.seasons;
  builderState.availableSeasons = Array.isArray(seasons) ? [...seasons] : [];
  populateBuilderSeasonSelects();
  if (Array.isArray(meta.teams)) {
    builderState.availableTeams = meta.teams;
  }
  builderState.availablePlayerStats = Array.isArray(meta.builder_player_stats) ? [...meta.builder_player_stats] : [];
  const teamNames = (meta.teams || []).map((team) => team.squad_name || team).filter((name) => typeof name === "string");
  const setPlayers = (players) => {
    builderState.availablePlayers = players.map((player) => player?.player_name || player).filter((name) => typeof name === "string");
    builderState.availableSubjects = [...new Set([...teamNames, ...builderState.availablePlayers])];
    renderBuilderSubjectOptions();
  };
  if (Array.isArray(meta.players)) setPlayers(meta.players);
  else {
    builderState.availableSubjects = teamNames;
    if (typeof fetchJson === "function") {
      void fetchJson("/players").then((payload) => {
        if (Array.isArray(payload.data)) setPlayers(payload.data);
      }).catch((error) => {
        console.error("Failed to load builder players:", error);
      });
    }
  }
}

async function init() {
  const params = new URLSearchParams(window.location.search);
  const initialQuestion = params.get("q");
  const initialGeneration = inputGeneration;
  if (params.has("q")) updateUrl();

  setIdleState();
  setupBuilderEventListeners();

  try {
    const meta = await getMeta({ retries: 1 });
    applyMetaConfig(meta);
    renderMeta(meta);
    await loadBuilderMetadata(meta);
  } catch (error) {
    elements.querySeasonSummary.textContent = "Archive metadata is unavailable right now. Questions may still work.";
    if (elements.queryHeroAside) {
      elements.queryHeroAside.hidden = false;
    }
    try {
      await loadBuilderMetadata({});
    } catch (builderError) {
      console.error("Failed to load builder metadata:", builderError);
    }
  }

  if (initialQuestion && inputGeneration === initialGeneration) {
    applyQuestionText(initialQuestion, { focus: false });
    await runQuestion(initialQuestion, "url");
    return;
  }

  updateQuestionComposerState(elements.questionInput.value);
}

elements.queryForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!questionRunning && !elements.questionInput.value.trim()) inputGeneration += 1;
  await runQuestion(elements.questionInput.value, "manual");
});

elements.questionInput.addEventListener("input", () => {
  inputGeneration += 1;
  if (!pendingClarification || questionRunning) askContinuation.reset();
  if (questionRunning) {
    setIdleState();
    showStatus("");
  }
  if (pendingClarification) {
    showStatus(!askContinuation.ready()
      ? "This query can no longer continue. Clear it to start a new question."
      : elements.questionInput.value.trim() === pendingClarification.question
        ? "Answer the follow-up, or edit the original question."
        : "Submit the edited question to continue, or clear it to start a new question.");
  }
  updateQuestionComposerState(elements.questionInput.value);
});

elements.clearQuestion.addEventListener("click", () => {
  askContinuation.reset();
  pendingClarification = null;
  lastBuilderQuestion = "";
  const previousQuestion = elements.questionInput.value || "";
  showStatus("");
  updateUrl("");
  applyQuestionText("", { focus: true });
  setIdleState();
  trackEvent("ask_stats_cleared", {
    previous_question_length_bucket: bucketCount(previousQuestion.length, [0, 20, 40, 80, 120, 180])
  });
});

if (elements.openBuilderTrigger) {
  elements.openBuilderTrigger.addEventListener("click", () => {
    const clearDisplay = questionRunning || pendingClarification || lastBuilderQuestion;
    inputGeneration += 1;
    askContinuation.reset();
    pendingClarification = null;
    if (clearDisplay) setIdleState();
    showStatus("");
    openBuilderModal({});
  });
}

if (elements.queryTemplateStrip) {
  elements.queryTemplateStrip.addEventListener("click", (event) => {
    const button = event.target.closest("[data-template]");
    if (!button) {
      return;
    }

    const template = button.getAttribute("data-template") || "";
    askContinuation.reset();
    pendingClarification = null;
    hideErrorBanner();
    showStatus("");
    applyQuestionText(template);
    trackEvent("ask_stats_template_selected", {
      template: button.querySelector(".query-template-button__label")?.textContent || "template"
    });
  });
}

elements.exampleStrip.addEventListener("click", async (event) => {
  const button = event.target.closest("[data-example]");
  if (!button) {
    return;
  }

  const example = button.getAttribute("data-example") || "";
  askContinuation.reset();
  pendingClarification = null;
  lastBuilderQuestion = "";
  applyQuestionText(example, { focus: false });
  await runQuestion(example, "example");
});

bindSurfaceCitationCopy(
  elements.queryCitationCopy,
  buildQueryCitationText,
  {
    onSuccess: () => showStatus("Citation copied.", "success", { autoHideMs: 2200 }),
    onError: () => showStatus("Couldn't copy citation.", "error", { kicker: "Copy failed" })
  }
);

void init();
