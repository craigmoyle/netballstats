const {
  debounce = (fn) => fn,
  fetchJson,
  formatNumber,
  playerProfileUrl = (playerId) => `/player/${encodeURIComponent(playerId)}/`,
  showElementLoadingStatus = () => {},
  showElementStatus = () => {}
} = window.NetballStatsUI || {};
const DIRECTORY_LOADING_MESSAGES = [
  "Loading player directory…",
  "Indexing profile pages…"
];
const {
  bucketCount = () => "unknown",
  trackEvent = () => {}
} = window.NetballStatsTelemetry || {};

const state = {
  players: null,
  loading: false
};

const elements = {
  directoryStatus: document.getElementById("directory-status"),
  directoryRetry: document.getElementById("directory-retry"),
  directoryTotal: document.getElementById("directory-total"),
  directorySummary: document.getElementById("directory-summary"),
  directoryResultsMeta: document.getElementById("directory-results-meta"),
  directorySearchInput: document.getElementById("directory-search-input"),
  directoryGrid: document.getElementById("directory-grid")
};
elements.retryButton = elements.directoryRetry.querySelector("button");

function showStatus(message, tone = "neutral", options = {}) {
  elements.directoryStatus.className = tone === "error" ? "error-banner" : "";
  showElementStatus(elements.directoryStatus, message, tone, options);
}

function showLoadingStatus(messages, kicker) {
  elements.directoryStatus.className = "";
  showElementLoadingStatus(elements.directoryStatus, messages, kicker);
}

function normalizeSearch(value) {
  return value.toLowerCase().normalize("NFKD")
    .replace(/[ßæœøłđðþ]/g, (letter) => ({ ß: "ss", æ: "ae", œ: "oe", ø: "o", ł: "l", đ: "d", ð: "d", þ: "th" })[letter])
    .replace(/[^a-z0-9]/g, "");
}

function renderPlayers() {
  const focused = elements.directoryGrid.contains(document.activeElement) ? document.activeElement : null;
  let focusTarget = null;
  const query = elements.directorySearchInput.value.trim();
  const normalized = normalizeSearch(query);
  const players = state.players.filter((player) => {
    if (!query) return true;
    if (!normalized) return false;
    return [player.search_name || normalizeSearch(player.player_name), ...(player.alias_search_names || "").split(" ")]
      .some((name) => name.includes(normalized));
  });
  elements.directoryResultsMeta.textContent = query
    ? `${formatNumber(players.length)} players match "${query}".`
    : state.players.length === 2000
      ? `Showing the first ${formatNumber(players.length)} player profiles.`
      : `${formatNumber(players.length)} player profiles available.`;

  if (!players.length) {
    const empty = document.createElement("div");
    empty.className = "empty-state";
    empty.dataset.kicker = "Search the archive";
    empty.textContent = "No players matched that search. Try a shorter surname or a different spelling.";
    elements.directoryGrid.replaceChildren(empty);
    if (focused) elements.directorySearchInput.focus();
    return;
  }

  const fragment = document.createDocumentFragment();
  players.forEach((player) => {
    const card = document.createElement("a");
    card.href = playerProfileUrl(player.player_id);
    card.className = "directory-card";
    if (focused && focused.href === card.href) focusTarget = card;

    const eyebrow = document.createElement("span");
    eyebrow.className = "directory-card__eyebrow";
    eyebrow.textContent = `Player ${player.player_id}`;

    const title = document.createElement("h2");
    title.className = "directory-card__title";
    title.textContent = player.player_name;

    const meta = document.createElement("p");
    meta.className = "directory-card__meta";
    const spanText = player.first_season && player.last_season
      ? (player.first_season === player.last_season ? `${player.first_season}` : `${player.first_season} to ${player.last_season}`)
      : "";
    const matchesText = player.games_played != null && Number.isFinite(Number(player.games_played))
      ? `${formatNumber(player.games_played)} recorded ${Number(player.games_played) === 1 ? "match" : "matches"}`
      : "";
    meta.textContent = [matchesText, spanText].filter(Boolean).join(" · ");

    const footer = document.createElement("div");
    footer.className = "directory-card__footer";

    const profileTag = document.createElement("span");
    profileTag.className = "tag";
    profileTag.textContent = "Open profile";

    footer.append(profileTag);

    card.append(eyebrow, title, meta, footer);
    fragment.appendChild(card);
  });
  elements.directoryGrid.replaceChildren(fragment);
  if (focused) (focusTarget || elements.directorySearchInput).focus();
}

async function initialise() {
  if (state.loading) return;
  state.loading = true;
  elements.retryButton.disabled = true;
  elements.directoryTotal.textContent = "Loading";
  elements.directorySummary.textContent = "Loading player records.";
  elements.directoryResultsMeta.textContent = "Loading players…";
  elements.directoryGrid.replaceChildren();
  showLoadingStatus(DIRECTORY_LOADING_MESSAGES, "Loading directory");

  try {
    const payload = await fetchJson("/players");
    state.players = payload.data || [];
    elements.directoryTotal.textContent = formatNumber(state.players.length);
    elements.directorySummary.textContent = state.players.length === 2000
      ? "Showing the first 2,000 profiles. Search filters this selection."
      : "Profiles for players recorded in the archive.";
    trackEvent("player_directory_loaded", {
      player_count_bucket: bucketCount(state.players.length, [0, 10, 25, 50, 100, 250, 500])
    });
    renderPlayers();
    elements.directoryRetry.hidden = true;
    showStatus("Player directory ready.", "success", { kicker: "Profiles indexed", autoHideMs: 2200 });
  } catch (error) {
    elements.directoryTotal.textContent = "Unavailable";
    elements.directorySummary.textContent = "Directory size unavailable.";
    showDirectoryError(error);
  } finally {
    state.loading = false;
    elements.retryButton.disabled = false;
  }
}

function showDirectoryError(error) {
  let message = "Unable to load players. Try again shortly.";
  if (error.status === 429) {
    const retryAfter = String(error.retryAfter ?? "").trim();
    const seconds = /^\d+$/.test(retryAfter) ? Number(retryAfter) : Math.ceil((Date.parse(retryAfter) - Date.now()) / 1000);
    message = Number.isSafeInteger(seconds) && seconds > 0 && seconds <= 86400
      ? `Too many requests. Wait ${seconds} second${seconds === 1 ? "" : "s"}, then retry.`
      : "Too many requests. Wait a little, then retry.";
  }
  showStatus(message, "error", { kicker: "Directory unavailable" });
  elements.directoryRetry.hidden = false;
  elements.directoryResultsMeta.textContent = "Player directory unavailable.";
  const empty = document.createElement("div");
  empty.className = "empty-state";
  empty.dataset.kicker = "Archive note";
  empty.textContent = "The player directory is unavailable. Try again shortly.";
  elements.directoryGrid.replaceChildren(empty);
}

elements.retryButton.addEventListener("click", () => {
  if (state.loading) return;
  if (document.activeElement === elements.retryButton) elements.directorySearchInput.focus();
  void initialise();
});

elements.directorySearchInput.addEventListener("input", debounce(() => {
  if (state.players) renderPlayers();
}, 150));

initialise();
