const {
  fetchJson,
  formatNumber,
  formatStatLabel = (stat) => stat,
  showElementLoadingStatus = () => {},
  showElementStatus = () => {},
  syncResponsiveTable = () => {}
} = window.NetballStatsUI || {};
const { trackEvent = () => {} } = window.NetballStatsTelemetry || {};
const elements = {
  form: document.getElementById("compare-form"),
  playerAInput: document.getElementById("player-a-search"),
  playerBInput: document.getElementById("player-b-search"),
  playerAId: document.getElementById("player-a-id"),
  playerBId: document.getElementById("player-b-id"),
  playerASuggestions: document.getElementById("player-a-suggestions"),
  playerBSuggestions: document.getElementById("player-b-suggestions"),
  submitButton: document.getElementById("compare-submit"),
  clearButton: document.getElementById("compare-clear"),
  status: document.getElementById("compare-status"),
  results: document.getElementById("compare-results"),
  compareTitle: document.getElementById("compare-title"),
  playerAName: document.getElementById("player-a-name"),
  playerBName: document.getElementById("player-b-name"),
  playerAHeader: document.getElementById("player-a-header"),
  playerBHeader: document.getElementById("player-b-header"),
  playerAMeta: document.getElementById("player-a-meta"),
  playerBMeta: document.getElementById("player-b-meta"),
  tableBody: document.getElementById("compare-table-body")
};
const state = {
  playerA: { id: null, name: "", profile: null },
  playerB: { id: null, name: "", profile: null },
  suggestionsA: { results: [], activeIndex: -1 },
  suggestionsB: { results: [], activeIndex: -1 },
  searchSequenceA: 0,
  searchSequenceB: 0,
  isLoading: false
};

function showStatus(message, tone = "neutral", options = {}) {
  showElementStatus(elements.status, message, tone, options);
}

function showLoadingStatus(messages, kicker) {
  showElementLoadingStatus(elements.status, messages, kicker);
}

function pickerState(side) {
  return side === "a" ? state.suggestionsA : state.suggestionsB;
}

function pickerElements(side) {
  return side === "a"
    ? { input: elements.playerAInput, hidden: elements.playerAId, list: elements.playerASuggestions }
    : { input: elements.playerBInput, hidden: elements.playerBId, list: elements.playerBSuggestions };
}

function closeSuggestions(side) {
  const suggestionState = pickerState(side);
  const { input, list } = pickerElements(side);
  suggestionState.results = [];
  suggestionState.activeIndex = -1;
  list.replaceChildren();
  list.hidden = true;
  input.setAttribute("aria-expanded", "false");
  input.removeAttribute("aria-activedescendant");
}

function setActiveSuggestion(side, index) {
  const suggestionState = pickerState(side);
  const { input, list } = pickerElements(side);
  suggestionState.activeIndex = index;
  [...list.querySelectorAll(".suggestions-list__item")].forEach((button, buttonIndex) => {
    const active = buttonIndex === index;
    button.classList.toggle("is-active", active);
    button.setAttribute("aria-selected", `${active}`);
    if (active) {
      button.scrollIntoView({ block: "nearest" });
      input.setAttribute("aria-activedescendant", button.id);
    }
  });
  if (index < 0) input.removeAttribute("aria-activedescendant");
}

function updateSubmitButton() {
  elements.submitButton.disabled = !(state.playerA.id && state.playerB.id && state.playerA.id !== state.playerB.id);
}

function clearSelection(side) {
  const selection = side === "a" ? "playerA" : "playerB";
  const { hidden } = pickerElements(side);
  state[selection] = { id: null, name: "", profile: null };
  hidden.value = "";
  updateSubmitButton();
}

function selectPlayer(side, player) {
  const { input, hidden, list } = pickerElements(side);
  const selection = side === "a" ? "playerA" : "playerB";
  input.value = player.player_name;
  hidden.value = `${player.player_id}`;
  state[selection] = { id: `${player.player_id}`, name: player.player_name, profile: null };
  closeSuggestions(side);
  list.hidden = true;
  updateSubmitButton();
}

function renderSuggestions(side, players) {
  const suggestionState = pickerState(side);
  const { input, list } = pickerElements(side);
  list.replaceChildren();
  suggestionState.results = players;
  const fragment = document.createDocumentFragment();
  players.forEach((player, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "suggestions-list__item";
    button.id = `player-${side}-suggestion-${player.player_id}`;
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", "false");
    button.textContent = player.player_name;
    button.addEventListener("click", () => selectPlayer(side, player));
    button.addEventListener("focus", () => setActiveSuggestion(side, index));
    fragment.appendChild(button);
  });
  list.appendChild(fragment);
  list.hidden = players.length === 0;
  input.setAttribute("aria-expanded", `${players.length > 0}`);
  setActiveSuggestion(side, players.length ? 0 : -1);
}

async function searchPlayers(side, query) {
  const sequence = side === "a" ? ++state.searchSequenceA : ++state.searchSequenceB;
  const { list } = pickerElements(side);
  if (!query.trim()) {
    closeSuggestions(side);
    return;
  }
  try {
    const response = await fetchJson("/international/players", { search: query, limit: "10" });
    if (sequence !== (side === "a" ? state.searchSequenceA : state.searchSequenceB)) return;
    renderSuggestions(side, response.players || []);
  } catch (error) {
    if (sequence !== (side === "a" ? state.searchSequenceA : state.searchSequenceB)) return;
    console.error("Error searching players:", error);
    list.hidden = true;
    closeSuggestions(side);
  }
}

function clearSelections() {
  elements.playerAInput.value = "";
  elements.playerBInput.value = "";
  clearSelection("a");
  clearSelection("b");
  closeSuggestions("a");
  closeSuggestions("b");
  elements.results.hidden = true;
}

async function loadPlayerProfile(playerId) {
  try {
    return await fetchJson("/international/player-profile", { player_id: playerId });
  } catch (error) {
    console.error(`Error loading player profile ${playerId}:`, error);
    throw new Error("Unable to load player profile");
  }
}

function createComparisonRow(stat, playerAValue, playerBValue) {
  const row = document.createElement("tr");
  const diff = playerAValue != null && playerBValue != null ? playerAValue - playerBValue : null;
  const values = [
    { label: "Stat", value: formatStatLabel(stat), className: "" },
    { label: state.playerA.name, value: playerAValue != null ? formatNumber(playerAValue) : "-", className: "num" },
    {
      label: "Difference",
      value: diff != null ? formatNumber(Math.abs(diff)) : "-",
      className: `num ${diff > 0 ? "diff-positive" : diff < 0 ? "diff-negative" : ""}`.trim()
    },
    { label: state.playerB.name, value: playerBValue != null ? formatNumber(playerBValue) : "-", className: "num" }
  ];
  for (const entry of values) {
    const cell = document.createElement("td");
    cell.dataset.label = entry.label;
    cell.className = entry.className;
    cell.textContent = entry.value;
    row.appendChild(cell);
  }
  return row;
}

function getStatValue(profile, stat) {
  const entry = (profile?.stats?.career || []).find((candidate) => candidate.stat === stat);
  return entry ? entry.total : null;
}

function renderComparison() {
  if (!state.playerA.profile || !state.playerB.profile) return;
  elements.compareTitle.textContent = `${state.playerA.name} vs ${state.playerB.name}`;
  elements.playerAName.textContent = state.playerA.name;
  elements.playerBName.textContent = state.playerB.name;
  elements.playerAHeader.textContent = state.playerA.name;
  elements.playerBHeader.textContent = state.playerB.name;
  elements.playerAMeta.textContent = `${formatNumber(state.playerA.profile.stats?.games_played || 0)} verified matches`;
  elements.playerBMeta.textContent = `${formatNumber(state.playerB.profile.stats?.games_played || 0)} verified matches`;
  elements.tableBody.replaceChildren();
  const compareStats = [
    "goals", "goalAttempts", "goalAssists", "feeds", "gain",
    "intercepts", "deflections", "rebounds", "pickups",
    "centrePassReceives", "contactPenalties", "obstructionPenalties",
    "generalPlayTurnovers", "unforcedTurnovers"
  ];
  for (const stat of compareStats) {
    const playerAValue = getStatValue(state.playerA.profile, stat);
    const playerBValue = getStatValue(state.playerB.profile, stat);
    if (playerAValue != null || playerBValue != null) {
      elements.tableBody.appendChild(createComparisonRow(stat, playerAValue, playerBValue));
    }
  }
  syncResponsiveTable(elements.tableBody.closest("table"));
  elements.results.hidden = false;
}

async function submitComparison() {
  if (!state.playerA.id || !state.playerB.id) {
    showStatus("Please select two players to compare.", "error");
    return;
  }
  if (state.playerA.id === state.playerB.id) {
    showStatus("Please select two different players.", "error");
    return;
  }
  if (state.isLoading) return;
  state.isLoading = true;
  showLoadingStatus(["Loading player profiles…", "Comparing careers…", "Preparing results…"], "Comparing");
  try {
    [state.playerA.profile, state.playerB.profile] = await Promise.all([
      loadPlayerProfile(state.playerA.id),
      loadPlayerProfile(state.playerB.id)
    ]);
    renderComparison();
    showStatus("Comparison ready.", "success", { autoHideMs: 2000 });
    trackEvent("international_compare_completed", {
      player_a_id: state.playerA.id,
      player_b_id: state.playerB.id
    });
  } catch (error) {
    showStatus(error.message || "Unable to compare players right now.", "error");
    trackEvent("international_compare_error", { error_type: error.name || "unknown" });
  } finally {
    state.isLoading = false;
  }
}

function bindPicker(side) {
  const { input, list } = pickerElements(side);
  input.setAttribute("role", "combobox");
  input.setAttribute("aria-autocomplete", "list");
  input.setAttribute("aria-expanded", "false");
  input.setAttribute("aria-controls", list.id);
  list.setAttribute("role", "listbox");
  let debounceTimer;
  input.addEventListener("input", () => {
    clearTimeout(debounceTimer);
    if (side === "a") state.searchSequenceA += 1;
    else state.searchSequenceB += 1;
    clearSelection(side);
    debounceTimer = setTimeout(() => searchPlayers(side, input.value), 250);
  });
  input.addEventListener("keydown", (event) => {
    const suggestionState = pickerState(side);
    if (!suggestionState.results.length) return;
    if (event.key === "ArrowDown") {
      event.preventDefault();
      setActiveSuggestion(side, (suggestionState.activeIndex + 1) % suggestionState.results.length);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      const nextIndex = suggestionState.activeIndex <= 0
        ? suggestionState.results.length - 1
        : suggestionState.activeIndex - 1;
      setActiveSuggestion(side, nextIndex);
    } else if (event.key === "Enter") {
      event.preventDefault();
      const player = suggestionState.results[suggestionState.activeIndex];
      if (player) selectPlayer(side, player);
    } else if (event.key === "Escape") {
      closeSuggestions(side);
    }
  });
  input.addEventListener("focus", () => {
    const suggestionState = pickerState(side);
    if (suggestionState.results.length) {
      list.hidden = false;
      input.setAttribute("aria-expanded", "true");
      setActiveSuggestion(side, Math.max(suggestionState.activeIndex, 0));
    }
  });
}

function initialise() {
  elements.form.addEventListener("submit", (event) => {
    event.preventDefault();
    submitComparison();
  });
  elements.clearButton.addEventListener("click", clearSelections);
  bindPicker("a");
  bindPicker("b");
  document.addEventListener("click", (event) => {
    for (const side of ["a", "b"]) {
      const { input, list } = pickerElements(side);
      if (!input.contains(event.target) && !list.contains(event.target)) closeSuggestions(side);
    }
  });
  trackEvent("international_compare_viewed");
}

initialise();
