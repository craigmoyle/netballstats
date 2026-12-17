(function () {
  const localHosts = new Set(["localhost", "127.0.0.1"]);
  const configuredApiBaseUrl = localHosts.has(window.location.hostname)
    ? "http://127.0.0.1:8000"
    : "/api";

  window.NETBALL_STATS_CONFIG = Object.assign(
    {
      apiBaseUrl: configuredApiBaseUrl
    },
    window.NETBALL_STATS_CONFIG || {}
  );

  function cleanLabel(text) {
    return `${text || ""}`.replace(/\s+/g, " ").trim();
  }

  const SITE_BRAND = Object.freeze({
    domestic: "Statsball",
    international: "Statsball International"
  });

  function formatPageTitle(pageTitle, scope = "domestic") {
    const brand = scope === "international" ? SITE_BRAND.international : SITE_BRAND.domestic;
    const clean = cleanLabel(pageTitle);
    return clean ? `${clean} · ${brand}` : brand;
  }

  const STAT_LABEL_OVERRIDES = Object.freeze({
    attempt_from_zone1: "Zone 1 Attempts",
    attempt_from_zone2: "Zone 2 Attempts",
    attempts1: "1 Point Goal Attempts",
    attempts2: "Super Shot Attempts",
    centrePassReceives: "Centre Pass Receives",
    contactPenalties: "Contacts",
    defensiveRebounds: "Defensive Rebounds",
    deflectionPossessionGain: "Deflection Possession Gains",
    deflectionWithGain: "Deflections (with Gain)",
    deflectionWithNoGain: "Deflections (no Gain)",
    disposals: "Disposals",
    feedWithAttempt: "Feeds with Attempt",
    feeds: "Feeds into Circle",
    gain: "Gains",
    gamesPlayed: "Games Played",
    generalPlayTurnovers: "General Play Turnovers",
    goal1: "1 Point Goals",
    goal2: "Super Shots",
    goal_from_zone1: "Zone 1 Goals",
    goal_from_zone2: "Zone 2 Goals",
    goalAssists: "Goal Assists",
    goalAttempts: "Goal Attempts",
    goalShootingPercentage: "Goal Shooting %",
    goals1: "1 Point Goals",
    goals2: "Super Goals",
    goalsFromCentrePass: "Goals from Centre Pass",
    goalsFromGain: "Goals from Gain",
    goalsFromTurnovers: "Goals from Turnovers",
    interceptPassThrown: "Intercept Passes Thrown",
    missedGoalTurnover: "Missed Goal Turnovers",
    netPoints: "Net Points",
    obstructionPenalties: "Obstructions",
    offensiveRebounds: "Offensive Rebounds",
    points: "Points",
    possessionChanges: "Possession Changes",
    possessions: "Possessions",
    secondPhaseReceive: "Second Phase Receives",
    timeInPossession: "Time in Possession",
    tossUpWin: "Toss Up Wins",
    turnoverHeld: "Turnovers Held",
    unforcedTurnovers: "Unforced Turnovers",
    wins: "Wins",
    losses: "Losses",
    draws: "Draws",
    pointsAgainst: "Points Against",
    ladderPosition: "Ladder Position"
  });

  const MATCH_DERIVED_TEAM_STATS = Object.freeze([
    "wins",
    "losses",
    "draws",
    "pointsAgainst",
    "ladderPosition"
  ]);

  const STAT_ABBREV_OVERRIDES = Object.freeze({
    attempt_from_zone1: "Z1 Att",
    attempt_from_zone2: "Z2 Att",
    attempts1: "1Pt Att",
    attempts2: "SS Att",
    centrePassReceives: "CPR",
    contactPenalties: "Contacts",
    defensiveRebounds: "Def Reb",
    deflectionPossessionGain: "DPG",
    deflectionWithGain: "DWG",
    deflectionWithNoGain: "DWNG",
    deflections: "Defl",
    disposals: "Disp",
    feedWithAttempt: "FwA",
    feeds: "Feeds",
    gain: "Gains",
    gamesPlayed: "GP",
    generalPlayTurnovers: "GPT",
    goal1: "1Pt G",
    goal2: "SS",
    goal_from_zone1: "Z1 G",
    goal_from_zone2: "Z2 G",
    goalAssists: "G Ast",
    goalAttempts: "G Att",
    goalShootingPercentage: "Goal %",
    goalMisses: "G Miss",
    goals: "Goals",
    goals1: "1Pt G",
    goals2: "SS",
    goalsFromCentrePass: "GfCP",
    goalsFromGain: "GfG",
    goalsFromTurnovers: "GfTO",
    intercepts: "INT",
    interceptPassThrown: "IPT",
    missedGoalTurnover: "MGT",
    netPoints: "Net Pts",
    obstructionPenalties: "OBS",
    offensiveRebounds: "Off Reb",
    penalties: "Pen",
    pickups: "PKU",
    points: "Pts",
    possessionChanges: "PC",
    possessions: "Poss",
    rebounds: "Reb",
    secondPhaseReceive: "2P Rec",
    timeInPossession: "TiP",
    tossUpWin: "Toss",
    turnoverHeld: "TO Held",
    turnovers: "TO",
    unforcedTurnovers: "UTO",
  });

  const LOW_IS_BETTER_STATS = new Set([
    "contactPenalties",
    "generalPlayTurnovers",
    "interceptPassThrown",
    "obstructionPenalties",
    "unforcedTurnovers",
    "ladderPosition",
    "pointsAgainst",
    "losses"
  ]);

  function formatStatLabel(stat) {
    const normalized = cleanLabel(stat);
    if (!normalized) {
      return "";
    }

    if (STAT_LABEL_OVERRIDES[normalized]) {
      return STAT_LABEL_OVERRIDES[normalized];
    }

    const spaced = normalized
      .replace(/([a-z0-9])([A-Z])/g, "$1 $2")
      .replace(/_/g, " ");

    return cleanLabel(spaced.replace(/\b[a-z]/g, (match) => match.toUpperCase()));
  }

  function formatStatAbbrev(stat) {
    const normalized = cleanLabel(stat);
    if (!normalized) {
      return "";
    }
    return STAT_ABBREV_OVERRIDES[normalized] || formatStatLabel(normalized);
  }

  const STAT_DISCOVERY_GROUPS = {
    Scoring: ["points", "goals", "goal1", "goal2", "goals1", "goals2", "goalAttempts", "goalMisses", "missedGoals", "attempts1", "attempts2", "goal_from_zone1", "goal_from_zone2", "attempt_from_zone1", "attempt_from_zone2", "goalShootingPercentage", "goalsFromCentrePass", "goalsFromGain", "goalsFromTurnovers"],
    Creation: ["feeds", "feedWithAttempt", "goalAssists", "centrePassReceives", "secondPhaseReceive", "disposals", "passes", "possessions", "possessionChanges", "timeInPossession"],
    Defence: ["gain", "intercepts", "deflections", "deflectionWithGain", "deflectionWithNoGain", "deflectionPossessionGain", "rebounds", "offensiveRebounds", "defensiveRebounds", "pickups"],
    Discipline: ["penalties", "contactPenalties", "obstructionPenalties", "generalPlayTurnovers", "turnovers", "unforcedTurnovers", "turnoverHeld", "missedGoalTurnover", "interceptPassThrown", "offsides"]
  };
  const STAT_DISCOVERY_ALIASES = {
    points: "score scoring pts", goals: "shots scored shooting", netPoints: "net points impact rating",
    goal1: "one point shot", goal2: "super shot two point", feeds: "feed circle passes",
    goalAssists: "assist assists pass goal", feedWithAttempt: "feed shot attempt", intercepts: "interception intercept", gain: "gains possession"
  };
  const STAT_DEFINITIONS = {
    goals: "Goals made, counted as shots rather than match points.",
    goal1: "Successful 1-point shots.",
    goal2: "Successful 2-point super shots.",
    goalAttempts: "Shots attempted at goal.",
    goalShootingPercentage: "Goals made as a percentage of attempts.",
    netPoints: "A weighted measure of on-court contribution, not match score.",
    feeds: "Passes into the goal circle to a shooter.",
    goalAssists: "Passes leading directly to a goal.",
    feedWithAttempt: "Feeds followed by a shot attempt.",
    centrePassReceives: "Receives from a centre pass.",
    gain: "Possession gained from the opposition.",
    intercepts: "Opposition passes intercepted.",
    deflections: "Touches that deflect an opposition pass.",
    penalties: "Penalties conceded."
  };

  function createStatPicker({ select, search, note, scope, entity }) {
    let stats = [];
    let result = null;
    let matches = [];

    function updateNote() {
      if (!note || !select) return;
      const stat = select.value;
      const definition = stat === "points"
        ? entity === "team" ? "Match scoring points from final scores."
          : scope === "domestic" ? "Scoring points: 1-point goals plus twice the super shots." : "Recorded scoring points."
        : STAT_DEFINITIONS[stat] || "";
      const searchMessage = search?.value.trim() && !matches.length ? "No matching stats. Current selection retained." : "";
      const resultMessage = result?.empty
        ? result.filtered ? "No results for current filters." : scope === "international" ? "No verified results for this season scope." : "No recorded results for this season scope."
        : "";
      note.textContent = [definition, searchMessage, resultMessage].filter(Boolean).join(" ");
    }

    function refresh() {
      if (!select) return;
      const selected = select.value;
      const query = (search?.value || "").trim().toLowerCase();
      matches = stats.filter((stat) => `${stat} ${formatStatLabel(stat)} ${STAT_DISCOVERY_ALIASES[stat] || ""}`.toLowerCase().includes(query));
      select.replaceChildren();
      if (selected && stats.includes(selected) && !matches.includes(selected)) {
        const group = document.createElement("optgroup");
        group.label = "Current selection";
        const option = document.createElement("option");
        option.value = selected;
        option.textContent = formatStatLabel(selected);
        group.appendChild(option);
        select.appendChild(group);
      }
      const groups = new Map([...Object.keys(STAT_DISCOVERY_GROUPS), "Other"].map((name) => [name, []]));
      matches.forEach((stat) => {
        const group = Object.keys(STAT_DISCOVERY_GROUPS).find((name) => STAT_DISCOVERY_GROUPS[name].includes(stat)) || "Other";
        groups.get(group).push(stat);
      });
      groups.forEach((items, name) => {
        if (!items.length) return;
        const group = document.createElement("optgroup");
        group.label = name;
        items.forEach((stat) => {
          const option = document.createElement("option");
          option.value = stat;
          option.textContent = formatStatLabel(stat);
          group.appendChild(option);
        });
        select.appendChild(group);
      });
      if (stats.includes(selected)) select.value = selected;
      updateNote();
    }

    search?.addEventListener("input", refresh);
    return {
      setStats(values) { stats = [...values]; result = null; refresh(); },
      refresh,
      setResult(value) { result = value; updateNote(); }
    };
  }

  function renderArchiveFilterChips(container, labels) {
    if (!container) return;
    container.replaceChildren(...labels.map((label) => {
      const chip = document.createElement("span");
      chip.className = "archive-filter-chip";
      chip.textContent = label;
      return chip;
    }));
  }

  function statPrefersLowerValue(stat) {
    return LOW_IS_BETTER_STATS.has(cleanLabel(stat));
  }

  function unwrapValue(value) {
    if (Array.isArray(value)) {
      if (!value.length) {
        return null;
      }
      return value.length === 1 ? unwrapValue(value[0]) : value;
    }

    if (value && typeof value === "object" && !Array.isArray(value) && !Object.keys(value).length) {
      return null;
    }

    return value;
  }

  const statusState = new WeakMap();

  function clearStatusTimers(element) {
    const activeState = statusState.get(element);
    if (!activeState) {
      return;
    }
    if (activeState.intervalId) {
      window.clearInterval(activeState.intervalId);
    }
    if (activeState.timeoutId) {
      window.clearTimeout(activeState.timeoutId);
    }
    statusState.delete(element);
  }

  function renderStatusBanner(element, message, tone = "neutral", options = {}) {
    if (!element) {
      return;
    }
    element.textContent = message || "";
    if (message) {
      element.dataset.tone = tone;
      if (options.kicker) {
        element.dataset.kicker = options.kicker;
      } else {
        element.removeAttribute("data-kicker");
      }
      element.role = tone === "error" ? "alert" : "status";
      element.hidden = false;
    } else {
      element.hidden = true;
      element.removeAttribute("data-kicker");
      element.removeAttribute("data-tone");
    }
  }

  function showStatusBanner(element, message, tone = "neutral", options = {}) {
    clearStatusTimers(element);
    renderStatusBanner(element, message, tone, options);

    if (!element || !message || !options.autoHideMs) {
      return;
    }

    const timeoutId = window.setTimeout(() => {
      renderStatusBanner(element, "");
      clearStatusTimers(element);
    }, options.autoHideMs);

    statusState.set(element, { timeoutId });
  }

  function cycleStatusBanner(element, messages, options = {}) {
    if (!element) {
      return;
    }

    const sequence = (messages || []).map((message) => `${message || ""}`.trim()).filter(Boolean);
    if (!sequence.length) {
      showStatusBanner(element, options.fallbackMessage || "", options.tone || "neutral", options);
      return;
    }

    clearStatusTimers(element);

    let index = 0;
    renderStatusBanner(element, sequence[index], options.tone || "loading", options);

    if (sequence.length === 1) {
      return;
    }

    const intervalId = window.setInterval(() => {
      index = (index + 1) % sequence.length;
      renderStatusBanner(element, sequence[index], options.tone || "loading", options);
    }, options.intervalMs || 1800);

    statusState.set(element, { intervalId });
  }

  function showElementStatus(element, message, tone = "neutral", options = {}) {
    showStatusBanner(element, message || "", tone, options);
  }

  function showElementLoadingStatus(element, messages, kicker, options = {}) {
    cycleStatusBanner(element, messages, {
      ...options,
      tone: "loading",
      kicker
    });
  }

  function syncResponsiveTable(table) {
    if (!table) {
      return;
    }

    const labels = Array.from(table.querySelectorAll("thead tr:first-child > th, thead tr:first-child > td"))
      .map((cell) => cleanLabel(cell.textContent));

    ["tbody", "tfoot"].forEach((section) => {
      table.querySelectorAll(`${section} tr`).forEach((row) => {
        const cells = Array.from(row.children).filter((cell) => cell.matches("th, td"));
        const hasManualPrimary = cells.some((cell) => cell.dataset.stackPrimary === "true");

        cells.forEach((cell, index) => {
          const colSpan = Number(cell.getAttribute("colspan") || 1);
          if (colSpan > 1) {
            cell.removeAttribute("data-label");
            cell.removeAttribute("data-stack-primary");
            return;
          }

          const label = labels[index];
          if (label) {
            cell.dataset.label = label;
          } else {
            cell.removeAttribute("data-label");
          }

          if (hasManualPrimary) {
            if (cell.dataset.stackPrimary !== "true") {
              cell.removeAttribute("data-stack-primary");
            }
            return;
          }

          if (index === 0) {
            cell.dataset.stackPrimary = "true";
          } else {
            cell.removeAttribute("data-stack-primary");
          }
        });
      });
    });
  }

  const apiBaseUrl = (window.NETBALL_STATS_CONFIG.apiBaseUrl || "/api").replace(/\/$/, "");
  const defaultTimeoutMs = 30000;
  const fmtInt = new Intl.NumberFormat("en-AU", { maximumFractionDigits: 0 });
  const fmtDecimal = new Intl.NumberFormat("en-AU", { maximumFractionDigits: 2 });
  const dateFormatter = new Intl.DateTimeFormat("en-AU", {
    day: "numeric",
    month: "short",
    year: "numeric"
  });
  const dateTimeFormatter = new Intl.DateTimeFormat("en-AU", {
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit"
  });
  const dateTimeFormatterNoYear = new Intl.DateTimeFormat("en-AU", {
    day: "numeric",
    month: "short",
    hour: "numeric",
    minute: "2-digit"
  });

  function buildUrl(path, params = {}) {
    const url = new URL(`${apiBaseUrl}${path}`, window.location.href);
    Object.entries(params).forEach(([key, value]) => {
      if (Array.isArray(value)) {
        if (value.length) {
          url.searchParams.set(key, value.join(","));
        }
        return;
      }

      if (value !== undefined && value !== null && `${value}`.trim() !== "") {
        url.searchParams.set(key, value);
      }
    });
    return url;
  }

  async function requestJson(path, options = {}) {
    const controller = new AbortController();
    const timeoutId = window.setTimeout(() => controller.abort(), defaultTimeoutMs);

    try {
      const response = await fetch(buildUrl(path, options.params), {
        method: options.method || "GET",
        headers: {
          Accept: "application/json",
          ...(options.body ? { "Content-Type": "application/json" } : {})
        },
        body: options.body ? JSON.stringify(options.body) : undefined,
        signal: controller.signal
      });

      const payload = await response.json().catch(() => ({ error: "Unexpected server response." }));
      if (!response.ok) {
        const message = Array.isArray(payload.error) ? payload.error.join(" ") : payload.error;
        const error = new Error(message || `Request failed with status ${response.status}.`);
        error.status = response.status;
        error.retryAfter = response.headers?.get("Retry-After") ?? null;
        if (typeof payload.continuation === "string") error.continuation = payload.continuation;
        if (typeof payload.code === "string") error.code = payload.code;
        throw error;
      }

      return payload;
    } catch (error) {
      if (error.name === "AbortError") {
        throw new Error("The request timed out.");
      }
      throw error;
    } finally {
      window.clearTimeout(timeoutId);
    }
  }

  async function fetchJson(path, params = {}) {
    return requestJson(path, { params });
  }

  async function postJson(path, body = {}) {
    return requestJson(path, { method: "POST", body });
  }

  let metaPromise = null;

  async function getMeta({ retries = 0 } = {}) {
    if (metaPromise) {
      return metaPromise;
    }

    metaPromise = (async () => {
      let attempt = 0;
      let lastError = null;

      while (attempt <= retries) {
        try {
          return await fetchJson("/meta");
        } catch (error) {
          lastError = error;
          if (attempt >= retries) {
            break;
          }
          await new Promise((resolve) => window.setTimeout(resolve, 1500 * (attempt + 1)));
          attempt += 1;
        }
      }

      metaPromise = null;
      throw lastError;
    })();

    return metaPromise;
  }

  function formatNumber(value) {
    if (value === null || value === undefined || value === "") {
      return "-";
    }

    const numeric = Number(value);
    if (!Number.isFinite(numeric)) {
      return value;
    }

    return (Number.isInteger(numeric) ? fmtInt : fmtDecimal).format(numeric);
  }

  function formatDate(value, { includeTime = false, includeYear = true } = {}) {
    value = unwrapValue(value);

    if (!value) {
      return "--";
    }

    const date = new Date(value);
    if (Number.isNaN(date.getTime())) {
      return `${value}`;
    }

    if (includeTime) {
      return (includeYear ? dateTimeFormatter : dateTimeFormatterNoYear).format(date);
    }

    return dateFormatter.format(date);
  }

  function playerProfileUrl(playerId, scope = "domestic") {
    playerId = unwrapValue(playerId);
    if (!playerId) {
      return scope === "international" ? "/international/players/" : "/players/";
    }
    const id = encodeURIComponent(playerId);
    return scope === "international"
      ? `/international/player/?player_id=${id}`
      : `/player/${id}/`;
  }

  function debounce(fn, delay = 200) {
    let timeoutId = null;
    const debounced = function (...args) {
      window.clearTimeout(timeoutId);
      timeoutId = window.setTimeout(() => {
        timeoutId = null;
        fn.apply(this, args);
      }, delay);
    };
    debounced.cancel = function () {
      window.clearTimeout(timeoutId);
      timeoutId = null;
    };
    return debounced;
  }

  function buildSurfaceCitationText(options = {}) {
    const {
      scope = "domestic",
      segments = [],
      refreshed = "",
      url = typeof window !== "undefined" ? window.location.href : ""
    } = options;
    const brandLead = scope === "international"
      ? "Statsball International archive."
      : "Statsball Super Netball & ANZ Championship archive.";
    const parts = [brandLead];
    const cleanSegments = (segments || []).filter(Boolean);
    if (cleanSegments.length) {
      parts.push(`${cleanSegments.join("; ")}.`);
    }
    const refreshedNote = `${refreshed || ""}`.trim();
    if (refreshedNote && !/^Loading/i.test(refreshedNote)) {
      parts.push(`${refreshedNote}.`);
    }
    if (url) {
      parts.push(url);
    }
    return parts.join(" ");
  }

  function updateSurfaceCitation(container, textElement, text, options = {}) {
    const visible = options.visible !== false && Boolean(text);
    if (textElement) {
      textElement.textContent = text || "";
    }
    if (container) {
      container.hidden = !visible;
    }
  }

  function bindSurfaceCitationCopy(button, getText, options = {}) {
    if (!button || typeof getText !== "function") {
      return;
    }

    button.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(getText());
        if (typeof options.onSuccess === "function") {
          options.onSuccess();
        }
      } catch (_) {
        if (typeof options.onError === "function") {
          options.onError();
        }
      }
    });
  }

  function getCheckedValues(container) {
    if (!container) {
      return [];
    }

    return [...container.querySelectorAll("input[type='checkbox']:checked")]
      .map((input) => input.value);
  }

  function setCheckedValues(container, values) {
    if (!container) {
      return;
    }

    const selected = new Set((values || []).map((value) => `${value}`));
    container.querySelectorAll("input[type='checkbox']").forEach((input) => {
      input.checked = selected.has(input.value);
    });
  }

  function syncArchiveFilterRail(options = {}) {
    const {
      rail,
      summaryElement,
      filterDesk,
      getSummaryText = () => "",
      isReady = () => true
    } = options;

    if (!rail) {
      return;
    }

    if (summaryElement) {
      summaryElement.textContent = getSummaryText();
    }

    rail.hidden = !isReady();
  }

  function bindArchiveFilterRailOpen(openButton, filterDesk) {
    if (!openButton || !filterDesk) {
      return;
    }

    openButton.addEventListener("click", () => {
      filterDesk.open = true;
      const rail = openButton.closest(".archive-filter-rail");
      if (rail) {
        const top = parseFloat(window.getComputedStyle(rail).top) || 0;
        filterDesk.style.scrollMarginTop = `${rail.getBoundingClientRect().height + top + 8}px`;
      }
      const reducedMotion = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
      filterDesk.scrollIntoView({ behavior: reducedMotion ? "instant" : "smooth", block: "start" });
      filterDesk.querySelector("summary")?.focus({ preventScroll: true });
    });
  }

  function bindSeasonChoiceKeyboard(container) {
    if (!container) return;
    if (container.dataset.seasonKeyboardBound === "true") {
      container.querySelectorAll("label.season-choice").forEach((label, index) => { label.tabIndex = index === 0 ? 0 : -1; });
      return;
    }

    container.dataset.seasonKeyboardBound = "true";

    const getLabels = () => [...container.querySelectorAll("label.season-choice")];

    const syncTabIndices = (focusIndex = 0) => {
      const labels = getLabels();
      labels.forEach((label, index) => {
        label.tabIndex = index === focusIndex ? 0 : -1;
      });
    };

    const focusLabel = (index) => {
      const labels = getLabels();
      if (!labels.length) {
        return;
      }
      const nextIndex = ((index % labels.length) + labels.length) % labels.length;
      syncTabIndices(nextIndex);
      labels[nextIndex].focus();
    };

    const toggleLabel = (label) => {
      const input = label?.querySelector("input[type='checkbox']");
      if (!input) {
        return;
      }
      input.checked = !input.checked;
      input.dispatchEvent(new Event("change", { bubbles: true }));
    };

    container.addEventListener("keydown", (event) => {
      const labels = getLabels();
      if (!labels.length) {
        return;
      }

      const currentIndex = labels.findIndex((label) => label === document.activeElement);
      if (currentIndex === -1) {
        return;
      }

      switch (event.key) {
        case "ArrowRight":
        case "ArrowDown":
          event.preventDefault();
          focusLabel(currentIndex + 1);
          break;
        case "ArrowLeft":
        case "ArrowUp":
          event.preventDefault();
          focusLabel(currentIndex - 1);
          break;
        case "Home":
          event.preventDefault();
          focusLabel(0);
          break;
        case "End":
          event.preventDefault();
          focusLabel(labels.length - 1);
          break;
        case " ":
        case "Spacebar":
          event.preventDefault();
          toggleLabel(labels[currentIndex]);
          break;
        default:
          break;
      }
    });

    syncTabIndices(0);
  }

  function renderCheckboxChoices(container, values = [], {
    className = "season-choice",
    inputName = "",
    selectedValues = [],
    onChange = null,
    renderLabel = (value) => `${value}`
  } = {}) {
    if (!container) {
      return;
    }

    const selected = new Set((selectedValues || []).map((value) => `${value}`));
    container.replaceChildren();
    const fragment = document.createDocumentFragment();

    values.forEach((value, index) => {
      const label = document.createElement("label");
      label.className = className;

      const input = document.createElement("input");
      input.type = "checkbox";
      input.tabIndex = -1;
      if (inputName) {
        input.name = inputName;
      }
      input.value = `${value}`;
      input.checked = selected.has(input.value);

      const text = document.createElement("span");
      text.textContent = renderLabel(value, index);

      label.append(input, text);
      fragment.appendChild(label);

      if (onChange) {
        input.addEventListener("change", onChange);
      }
    });

    container.appendChild(fragment);
    bindSeasonChoiceKeyboard(container);
  }

  function renderSeasonCheckboxes(container, seasons = [], options = {}) {
    renderCheckboxChoices(container, seasons, {
      className: "season-choice",
      ...options
    });
  }

  function normalisePathname(pathname = "/") {
    const raw = `${pathname || "/"}`.trim() || "/";
    if (raw === "/") {
      return raw;
    }
    const withLeadingSlash = raw.startsWith("/") ? raw : `/${raw}`;
    return withLeadingSlash.endsWith("/") ? withLeadingSlash : `${withLeadingSlash}/`;
  }

  function navRouteForPath(pathname = "/") {
    const normalized = normalisePathname(pathname);
    if (normalized.startsWith("/player/")) {
      return "/players/";
    }
    if (normalized.startsWith("/international/player/")) {
      return "/international/players/";
    }
    return normalized;
  }

  const SITE_MODE_STORAGE_KEY = "ns-site-mode";

  const INTERNATIONAL_FEATURE_LINKS = Object.freeze([
    { href: "/international/", label: "Archive" },
    { href: "/international/players/", label: "Players" },
    { href: "/international/query/", label: "Ask the stats" },
    { href: "/international/compare/", label: "Compare" },
    { href: "/changelog/", label: "Changelog" },
    { href: "/ideas/", label: "Ideas" }
  ]);

  function getSiteMode(pathname = window.location.pathname) {
    return normalisePathname(pathname).startsWith("/international/")
      ? "international"
      : "domestic";
  }

  function readStoredSiteMode() {
    try {
      const stored = window.localStorage?.getItem(SITE_MODE_STORAGE_KEY);
      if (stored === "international" || stored === "domestic") {
        return stored;
      }
    } catch (_) {}
    return null;
  }

  function persistSiteMode(mode) {
    if (mode !== "domestic" && mode !== "international") {
      return;
    }
    try {
      window.localStorage?.setItem(SITE_MODE_STORAGE_KEY, mode);
    } catch (_) {}
  }

  function mapRouteAcrossModes(pathname = "/", targetMode = "domestic") {
    const normalized = normalisePathname(pathname);
    if (targetMode === "international") {
      if (normalized === "/") {
        return "/international/";
      }
      if (normalized.startsWith("/player/") || normalized === "/players/") {
        return "/international/players/";
      }
      if (normalized.startsWith("/query/")) {
        return "/international/query/";
      }
      if (normalized.startsWith("/compare/")) {
        return "/international/compare/";
      }
      return "/international/";
    }

    if (normalized === "/international/") {
      return "/";
    }
    if (normalized.startsWith("/international/player/") || normalized === "/international/players/") {
      return "/players/";
    }
    if (normalized.startsWith("/international/query/")) {
      return "/query/";
    }
    if (normalized.startsWith("/international/compare/")) {
      return "/compare/";
    }
    return "/";
  }

  function hasDirectCrossModeRoute(pathname = "/", targetMode = "domestic") {
    const normalized = normalisePathname(pathname);
    if (targetMode === "international") {
      if (normalized === "/") {
        return true;
      }
      if (normalized.startsWith("/player/") || normalized === "/players/") {
        return true;
      }
      if (normalized.startsWith("/query/")) {
        return true;
      }
      if (normalized.startsWith("/compare/")) {
        return true;
      }
      return false;
    }

    if (normalized === "/international/") {
      return true;
    }
    if (normalized.startsWith("/international/player/") || normalized === "/international/players/") {
      return true;
    }
    if (normalized.startsWith("/international/query/")) {
      return true;
    }
    if (normalized.startsWith("/international/compare/")) {
      return true;
    }
    return false;
  }

  function ensureModeFallbackNote(nav) {
    if (!nav) {
      return null;
    }

    let note = nav.querySelector(".page-nav__mode-fallback");
    if (!note) {
      note = document.createElement("p");
      note.className = "page-nav__mode-fallback";
      note.hidden = true;
      const modeGroup = nav.querySelector(".page-nav__mode");
      if (modeGroup) {
        modeGroup.insertAdjacentElement("afterend", note);
      } else {
        nav.prepend(note);
      }
    }
    return note;
  }

  function prepareChangelogNav(nav) {
    if (!nav || nav.dataset.siteNavPrepared === "true") {
      return;
    }

    const dividers = nav.querySelectorAll(".page-nav__divider");
    if (dividers.length < 2) {
      return;
    }

    const featureDivider = dividers[0];
    const tailDivider = dividers[1];
    const domesticContainer = document.createElement("div");
    domesticContainer.className = "page-nav__links page-nav__links--domestic";
    domesticContainer.dataset.siteModeLinks = "domestic";

    let node = featureDivider.nextSibling;
    while (node && node !== tailDivider) {
      const next = node.nextSibling;
      if (
        node.nodeType === Node.ELEMENT_NODE
        && (node.classList.contains("page-nav__link") || node.classList.contains("page-nav__more"))
      ) {
        domesticContainer.appendChild(node);
      }
      node = next;
    }

    nav.insertBefore(domesticContainer, tailDivider);

    const internationalContainer = document.createElement("div");
    internationalContainer.className = "page-nav__links page-nav__links--international";
    internationalContainer.dataset.siteModeLinks = "international";
    internationalContainer.hidden = true;

    INTERNATIONAL_FEATURE_LINKS.forEach(({ href, label }) => {
      const link = document.createElement("a");
      link.className = "page-nav__link";
      link.href = href;
      link.textContent = label;
      internationalContainer.appendChild(link);
    });

    nav.insertBefore(internationalContainer, tailDivider);
    nav.dataset.siteNavPrepared = "true";
  }

  function setChangelogNavMode(nav, mode) {
    const domesticLinks = nav.querySelector('[data-site-mode-links="domestic"]');
    const internationalLinks = nav.querySelector('[data-site-mode-links="international"]');
    if (!domesticLinks || !internationalLinks) {
      return;
    }

    const isInternational = mode === "international";
    domesticLinks.hidden = isInternational;
    internationalLinks.hidden = !isInternational;
  }

  function syncSiteModeNav(root = document) {
    const nav = root.querySelector(".page-nav");
    if (!nav) {
      return;
    }

    const currentRoute = navRouteForPath(window.location.pathname);
    const routeMode = getSiteMode(window.location.pathname);
    let activeMode = routeMode;

    if (currentRoute === "/changelog/") {
      activeMode = readStoredSiteMode() || routeMode;
    } else if (currentRoute !== "/ideas/") {
      persistSiteMode(routeMode);
    }

    if (currentRoute === "/changelog/") {
      prepareChangelogNav(nav);
      setChangelogNavMode(nav, activeMode);
    }

    document.documentElement.dataset.siteMode = activeMode;
    nav.dataset.siteMode = activeMode;
    nav.setAttribute(
      "aria-label",
      activeMode === "international" ? "International netball archive" : "Super Netball archive"
    );

    nav.querySelectorAll(".page-nav__mode-link").forEach((link) => {
      const href = link.getAttribute("href") || "";
      if (!link.dataset.siteMode) {
        try {
          link.dataset.siteMode = getSiteMode(new URL(href, window.location.origin).pathname);
        } catch (_) {
          link.dataset.siteMode = "domestic";
        }
      }
      const linkMode = link.dataset.siteMode;
      const isActive = linkMode === activeMode;
      link.classList.toggle("page-nav__mode-link--active", isActive);
      if (isActive) {
        link.setAttribute("aria-current", "true");
      } else {
        link.removeAttribute("aria-current");
      }

      if (currentRoute === "/changelog/") {
        link.href = "/changelog/";
        link.classList.remove("page-nav__mode-link--fallback");
        link.removeAttribute("title");
        if (isActive) {
          link.removeAttribute("data-site-mode-target");
        } else {
          link.dataset.siteModeTarget = linkMode;
        }
        return;
      }

      link.removeAttribute("data-site-mode-target");
      link.href = mapRouteAcrossModes(window.location.pathname, linkMode);

      const hasDirectRoute = hasDirectCrossModeRoute(window.location.pathname, linkMode);
      link.classList.toggle("page-nav__mode-link--fallback", !isActive && !hasDirectRoute);
      if (!isActive && !hasDirectRoute) {
        link.setAttribute(
          "title",
          linkMode === "international"
            ? "This Super Netball page has no International equivalent — opens the International archive home."
            : "This International page has no Super Netball equivalent — opens the Super Netball archive home."
        );
      } else {
        link.removeAttribute("title");
      }
    });

    const fallbackNote = ensureModeFallbackNote(nav);
    if (fallbackNote) {
      if (currentRoute === "/changelog/") {
        fallbackNote.hidden = true;
        fallbackNote.textContent = "";
      } else {
        const otherMode = activeMode === "international" ? "domestic" : "international";
        const canCrossDirectly = hasDirectCrossModeRoute(window.location.pathname, otherMode);
        fallbackNote.hidden = canCrossDirectly;
        fallbackNote.textContent = canCrossDirectly
          ? ""
          : activeMode === "international"
            ? "Switch to Super Netball opens the archive home — this International page has no direct match."
            : "Switch to International opens the archive home — this Super Netball page has no direct match.";
      }
    }
    if (typeof Event === "function") {
      nav.dispatchEvent(new Event("site-mode-change"));
    }
  }

  function initSiteModeNav(root = document) {
    const nav = root.querySelector(".page-nav");
    if (!nav) {
      return;
    }

    if (nav.dataset.siteModeInit !== "true") {
      nav.dataset.siteModeInit = "true";
      nav.addEventListener("click", (event) => {
        const link = event.target.closest(".page-nav__mode-link[data-site-mode-target]");
        if (!link) {
          if (event.target.closest(".page-nav__mode-link") && navRouteForPath(window.location.pathname) === "/changelog/") {
            event.preventDefault();
          }
          return;
        }

        event.preventDefault();
        const targetMode = link.dataset.siteModeTarget;
        if (targetMode !== "domestic" && targetMode !== "international") {
          return;
        }

        persistSiteMode(targetMode);
        syncSiteModeNav(root);
        markCurrentNavLinks(root);
      });
    }

    syncSiteModeNav(root);
  }

  const DOMESTIC_MORE_ROUTES = new Set([
    "/round/",
    "/round-preview/",
    "/league-composition/",
    "/scoreflow/",
    "/home-court-advantage/",
    "/nwar/"
  ]);

  function markCurrentNavLinks(root = document) {
    if (!root?.querySelectorAll || !window.location) {
      return;
    }

    const currentRoute = navRouteForPath(window.location.pathname);
    root.querySelectorAll(".page-nav__link").forEach((link) => {
      const href = link.getAttribute("href");
      if (!href) {
        link.removeAttribute("aria-current");
        return;
      }

      let targetRoute = "";
      try {
        targetRoute = navRouteForPath(new URL(href, window.location.origin).pathname);
      } catch {
        link.removeAttribute("aria-current");
        return;
      }

      if (targetRoute === currentRoute) {
        link.setAttribute("aria-current", "page");
      } else {
        link.removeAttribute("aria-current");
      }
    });

    const mobileMore = Boolean(window.matchMedia?.("(max-width: 640px)").matches);
    root.querySelectorAll(".page-nav__more").forEach((details) => {
      const isMoreRoute = DOMESTIC_MORE_ROUTES.has(currentRoute);
      details.open = isMoreRoute && mobileMore;
      details.classList.toggle("page-nav__more--active", isMoreRoute);
    });
    root.querySelectorAll(".page-nav__pages").forEach(updateMobilePagesLabel);
  }

  function updateMobilePagesLabel(details) {
    const current = details.querySelector('[aria-current="page"]');
    const label = current?.querySelector(".page-nav__link-label") || current;
    const summary = details.querySelector(":scope > summary");
    summary.textContent = label ? `More pages · ${cleanLabel(label.textContent)}` : "More pages";
    if (label) {
      const suffix = document.createElement("span");
      suffix.className = "sr-only";
      suffix.textContent = " (current page)";
      summary.appendChild(suffix);
    }
    details.classList.toggle("page-nav__more--active", Boolean(current));
  }

  function initMobileNavigation(root = document) {
    const nav = root.querySelector(".page-nav");
    if (!nav || nav.dataset.mobileNavInit === "true") return;
    nav.dataset.mobileNavInit = "true";
    const media = window.matchMedia("(max-width: 640px)");
    const secondarySelector = '.page-nav__more, .page-nav__link[href="/round/"], .page-nav__link[href="/round-preview/"], .page-nav__link[href="/changelog/"], .page-nav__link[href="/ideas/"]';
    let state = null;

    const cleanup = () => {
      if (!state) return;
      const { pages, container, moved, promoted, more } = state;
      const moreMenu = more?.querySelector(".page-nav__more-menu");
      [...promoted].reverse().forEach((element) => {
        if (moreMenu) moreMenu.insertBefore(element, moreMenu.firstChild);
      });
      moved.forEach((element) => {
        container.insertBefore(element, pages);
      });
      pages.remove();
      state = null;
    };

    const activeContainer = () => {
      const containers = [...nav.querySelectorAll("[data-site-mode-links]")];
      if (!containers.length) return nav;
      return containers.find((container) => !container.hidden) || containers[0];
    };

    const build = () => {
      const focused = document.activeElement;
      const focusWasSummary = state?.pages?.querySelector(":scope > summary") === focused;
      const focusWasInside = Boolean(state?.pages?.contains(focused));
      cleanup();
      if (!media.matches) return;

      const container = activeContainer();
      const secondary = [...container.children].filter((element) => element.matches(secondarySelector));
      if (!secondary.length) return;

      const pages = document.createElement("details");
      pages.className = "page-nav__pages";
      const summary = document.createElement("summary");
      summary.className = "page-nav__more-summary";
      const menu = document.createElement("div");
      menu.className = "page-nav__pages-menu";
      container.insertBefore(pages, secondary[0]);
      pages.append(summary, menu);
      secondary.forEach((element) => menu.appendChild(element));

      const more = secondary.find((element) => element.matches(".page-nav__more"));
      const promoted = [];
      if (more) {
        const moreMenu = more.querySelector(".page-nav__more-menu");
        if (moreMenu) {
          [...moreMenu.children]
            .filter((element) => element.matches('.page-nav__link[href="/round/"], .page-nav__link[href="/round-preview/"]'))
            .forEach((element) => {
              promoted.push(element);
              menu.insertBefore(element, more);
            });
        }
      }

      state = { pages, container, moved: secondary, promoted, more };
      const focusIsInside = focusWasInside || secondary.some((element) => element.contains(focused));
      if (focusIsInside || (focusWasSummary && document.activeElement === document.body)) {
        pages.open = true;
      }
      updateMobilePagesLabel(pages);
      if (focusWasSummary) {
        summary.focus();
      } else if (focusIsInside && focused?.isConnected) {
        pages.open = true;
        focused.focus();
      }
    };

    build();
    media.addEventListener("change", build);
    nav.addEventListener("site-mode-change", build);
    nav.addEventListener("keydown", (event) => {
      if (event.key !== "Escape") return;
      const details = event.target.closest("details[open]");
      if (!details || !nav.contains(details)) return;
      event.preventDefault();
      details.open = false;
      details.querySelector(":scope > summary")?.focus();
    });
  }

  function clearEmptyTableState(tableBody) {
    if (!tableBody) {
      return;
    }

    const table = tableBody.closest("table");
    const wrapper = tableBody.closest(".table-wrapper");
    table?.classList.remove("is-empty");
    wrapper?.classList.remove("is-empty");
  }

  function renderEmptyTableRow(tableBody, message, {
    colSpan,
    kicker = "",
    rowClassName = ""
  } = {}) {
    if (!tableBody) {
      return;
    }

    const table = tableBody.closest("table");
    const wrapper = tableBody.closest(".table-wrapper");
    table?.classList.add("is-empty");
    wrapper?.classList.add("is-empty");

    const row = document.createElement("tr");
    if (rowClassName) {
      row.className = rowClassName;
    }

    const cell = document.createElement("td");
    cell.colSpan = colSpan || tableBody.parentElement?.querySelectorAll("thead th").length || 1;
    cell.className = "empty-state";
    if (kicker) {
      cell.dataset.kicker = kicker;
    }
    cell.textContent = message;
    row.appendChild(cell);
    tableBody.replaceChildren(row);
    syncResponsiveTable(table || tableBody.closest("table"));
  }

  const BUILD_CHARTS_URL = "__CHARTS_ASSET_URL__";

  // Use the build manifest URL, or derive a source-mode fallback from script URLs.
  // Optional scriptSources array supports verification without a DOM.
  function resolveChartsScriptUrl(scriptSources) {
    // Build URLs are root-relative; the unreplaced source token is not.
    if (BUILD_CHARTS_URL.startsWith("/")) {
      return BUILD_CHARTS_URL;
    }

    const sources = Array.isArray(scriptSources)
      ? scriptSources
      : Array.from(document.querySelectorAll("script[src]")).map((script) => script.src || "");

    for (const src of sources) {
      const pageMatch = src.match(
        /^(.*\/)(?:app|compare|international|home-court-advantage)(\.[a-f0-9]{10})?\.js(\?.*)?$/
      );
      if (pageMatch) {
        return `${pageMatch[1]}charts${pageMatch[2] || ""}.js${pageMatch[3] || ""}`;
      }
    }

    for (const src of sources) {
      const assetMatch = src.match(/^(.*\/assets\/).+(\.[a-f0-9]{10})\.(?:js|css)(\?.*)?$/);
      if (assetMatch) {
        return `${assetMatch[1]}charts${assetMatch[2]}.js${assetMatch[3] || ""}`;
      }
    }

    return "/assets/charts.js";
  }

  let chartsModulePromise = null;

  function ensureChartsModule() {
    if (window.NetballCharts) {
      return Promise.resolve(window.NetballCharts);
    }
    if (!chartsModulePromise) {
      chartsModulePromise = new Promise((resolve, reject) => {
        const script = document.createElement("script");
        script.src = resolveChartsScriptUrl();
        script.async = true;
        script.onload = () => {
          if (window.NetballCharts) {
            resolve(window.NetballCharts);
            return;
          }
          reject(new Error("NetballCharts unavailable"));
        };
        script.onerror = () => reject(new Error("Failed to load charts"));
        document.head.appendChild(script);
      }).catch((error) => {
        chartsModulePromise = null;
        throw error;
      });
    }
    return chartsModulePromise;
  }

  function setChartPlaceholder(container, message) {
    if (!container) {
      return;
    }
    container.replaceChildren();
    container.dataset.state = 'empty';
    container.removeAttribute('role');
    container.removeAttribute('aria-label');
    container.removeAttribute('aria-describedby');
    container.setAttribute('aria-live', 'polite');
    const empty = document.createElement('p');
    empty.className = 'chart-empty';
    empty.textContent = message;
    container.appendChild(empty);
  }

  function getThemePalette(fallback = []) {
    if (!window.getComputedStyle || !document?.documentElement) {
      return Array.isArray(fallback) ? [...fallback] : [];
    }

    const style = window.getComputedStyle(document.documentElement);
    const palette = [];
    for (let index = 1; index <= 8; index += 1) {
      const value = style.getPropertyValue(`--chart-palette-${index}`).trim();
      if (value) {
        palette.push(`var(--chart-palette-${index}, ${value})`);
      }
    }

    if (palette.length) {
      return palette;
    }

    return Array.isArray(fallback) ? [...fallback] : [];
  }

  function createAskContinuation(post) {
    let token = null;
    let generation = 0;
    let busy = false;
    const restartMessage = "This query can no longer continue. Start a new question in the main form.";
    return {
      ready() { return Boolean(token) && !busy; },
      reset() { token = null; generation += 1; busy = false; },
      async send(body, continuing = false) {
        if (continuing && (!token || busy)) throw new Error(restartMessage);
        if (!continuing) this.reset();
        const current = generation;
        const continuation = token;
        token = null;
        busy = true;
        try {
          const result = await post("/ask", continuing ? { ...body, continuation } : body);
          if (current === generation) {
            token = typeof result.continuation === "string" && result.continuation.trim() ? result.continuation : null;
          }
          return result;
        } catch (error) {
          if (continuing) {
            const validationCodes = ["invalid_type", "missing_field", "invalid_value", "unavailable", "ambiguous", "conflicting_fields", "invalid_catalog", "unknown_field", "null_field", "duplicate_field"];
            if (current === generation && body.draft && validationCodes.includes(error.code) && typeof error.continuation === "string" && error.continuation.trim()) {
              token = error.continuation;
              const validationError = new Error("The archive could not validate the edited fields. Check them and try again.");
              validationError.retryable = true;
              throw validationError;
            }
            throw new Error(restartMessage);
          }
          throw error;
        } finally {
          if (current === generation) busy = false;
        }
      }
    };
  }

  const sameCanonicalName = (a, b) => typeof a === "string" && typeof b === "string" && a.toLowerCase() === b.toLowerCase();

  function verifyGenericNamedAnswer(result, domain, draft) {
    const only = (object, keys) => object && typeof object === "object" && !Array.isArray(object) && Object.keys(object).every((key) => keys.includes(key));
    const empty = (value) => value == null;
    const sameYears = (value) => Array.isArray(value) && value.length === draft.seasons.length && value.every(Number.isInteger) &&
      JSON.stringify([...value].sort()) === JSON.stringify([...draft.seasons].sort());
    const idOK = (id) => Number.isSafeInteger(id) && id > 0;
    const comparison = draft.shape === "comparison", wins = draft.shape === "team_wins", international = domain === "international";
    const subjects = comparison ? draft.entities : [draft.entity], type = subjects[0].type;
    const entityOK = (actual, expected) => only(actual, ["type", "name"]) && actual.type === expected.type && sameCanonicalName(actual.name, expected.name);
    const step = Array.isArray(result?.plan) && result.plan.length === 1 ? result.plan[0] : null;
    const planOK = only(step, ["shape", comparison ? "entities" : "entity", "measure", "seasons", ...(wins ? ["opponent"] : ["grain"]), ...(comparison ? ["aggregation"] : []), ...(international ? ["competition"] : [])]) &&
      step.shape === draft.shape && step.measure === draft.measure && sameYears(step.seasons) &&
      (comparison ? Array.isArray(step.entities) && step.entities.length === 2 && step.entities.every((item, i) => entityOK(item, subjects[i])) && step.aggregation === draft.aggregation : entityOK(step.entity, draft.entity)) &&
      (wins ? entityOK(step.opponent, draft.opponent) : step.grain === "season") &&
      (draft.competition ? sameCanonicalName(step.competition, draft.competition) : !Object.hasOwn(step, "competition"));
    const parsed = result?.parsed, scope = result?.scope, summary = result?.summary, rows = result?.rows, budget = result?.query_budget;
    const parsedOK = only(parsed, ["intent_type", "subject_type", "player_name", "team_name", "subject_label", "stat", "stat_label", "measure", "filter_label", "ranking", "seasons", "threshold", "comparison", "opponent_name", "team_filter", "competition", "aggregation", "grain"]) &&
      parsed.intent_type === (wins ? "count" : draft.shape) && parsed.subject_type === type && parsed.stat === (wins || draft.measure === "team_match_score" ? "points" : draft.measure) && sameYears(parsed.seasons) &&
      [parsed.ranking, parsed.threshold, parsed.comparison, parsed.team_filter].every(empty) &&
      (wins ? parsed.measure === "wins" && sameCanonicalName(parsed.team_name, subjects[0].name) && sameCanonicalName(parsed.opponent_name, draft.opponent.name) && sameCanonicalName(parsed.filter_label, `Wins against ${draft.opponent.name}`) && empty(parsed.player_name) && empty(parsed.subject_label) && (draft.competition ? sameCanonicalName(parsed.competition, draft.competition) : empty(parsed.competition)) && empty(parsed.aggregation) && empty(parsed.grain) :
        empty(parsed.measure) && empty(parsed.filter_label) && empty(parsed.opponent_name) && sameCanonicalName(parsed.subject_label, subjects.map((s) => s.name).join(" vs ")) &&
        (type === "player" ? sameCanonicalName(parsed.player_name, subjects[0].name) && empty(parsed.team_name) : (international && comparison ? empty(parsed.team_name) : sameCanonicalName(parsed.team_name, subjects[0].name)) && empty(parsed.player_name)) &&
        (draft.competition ? sameCanonicalName(parsed.competition, draft.competition) : empty(parsed.competition)) && (empty(parsed.grain) || parsed.grain === "season") && (empty(parsed.aggregation) || (comparison && parsed.aggregation === draft.aggregation)));
    const scopeOK = only(scope, ["domain", "seasons", "season_range", "team", "opponent", "competition", "coverage"]) && scope.domain === domain && sameYears(scope.seasons) && empty(scope.team) &&
      (wins ? sameCanonicalName(scope.opponent, draft.opponent.name) : empty(scope.opponent)) && (draft.competition ? sameCanonicalName(scope.competition, draft.competition) : empty(scope.competition)) &&
      (!international || comparison || (typeof scope.coverage === "string" && /international/i.test(scope.coverage) && /catalogues? only|not every|partial|limited/i.test(scope.coverage))) &&
      (empty(scope.season_range) || scope.season_range === `${Math.min(...draft.seasons)}–${Math.max(...draft.seasons)}`);
    if (result?.action !== "answer" || result.status !== "supported" || !planOK || !parsedOK || !scopeOK ||
        !only(summary, ["question_type", "match_count", "recorded_match_count", "evidence_count", "evidence_truncated", "stat_label"]) ||
        budget?.maximum !== 3 || !Number.isInteger(budget.used) || budget.used < 0 || budget.used > 3 ||
        !Array.isArray(rows) || rows.length > 20 || (result.results != null && (!Array.isArray(result.results) || result.results.length)) ||
        !Number.isSafeInteger(summary?.match_count) || summary.match_count < 0 || summary.question_type !== draft.shape || summary.evidence_count !== rows.length ||
        rows.length !== Math.min(20, summary.match_count) || summary.evidence_truncated !== (summary.match_count > rows.length)) return false;
    const seen = new Set();
    const competitionOK = (row) => draft.competition ? sameCanonicalName(row.competition_name, draft.competition) :
      row.competition_name == null || (typeof row.competition_name === "string" && Boolean(row.competition_name.trim()));
    if (wins) {
      let teamId, opponentId;
      return (result.seasonal_results == null || (Array.isArray(result.seasonal_results) && !result.seasonal_results.length)) &&
        Number.isSafeInteger(summary.recorded_match_count) && summary.recorded_match_count >= summary.match_count && rows.every((row) => {
          if (!only(row, ["squad_id", "squad_name", "opponent_id", "opponent", "season", "round_number", "match_id", "local_start_time", ...(international ? ["utc_start_time", "competition_name"] : []), "team_score", "opponent_score", "total_value", "measure", "stat_label"]) || !idOK(row.match_id) || seen.has(row.match_id) || !idOK(row.squad_id) || !idOK(row.opponent_id) || row.squad_id === row.opponent_id ||
              (teamId != null && teamId !== row.squad_id) || (opponentId != null && opponentId !== row.opponent_id) || !sameCanonicalName(row.squad_name, subjects[0].name) ||
              !sameCanonicalName(row.opponent, draft.opponent.name) || !draft.seasons.includes(row.season) || row.measure !== "wins" ||
              (international && !competitionOK(row)) ||
              !Number.isSafeInteger(row.team_score) || !Number.isSafeInteger(row.opponent_score) || row.opponent_score < 0 || row.team_score <= row.opponent_score || row.total_value !== row.team_score) return false;
          seen.add(row.match_id); teamId = row.squad_id; opponentId = row.opponent_id; return true;
        });
    }
    const totals = result.seasonal_results, ids = new Map(), remaining = new Map(), sums = new Map();
    const remember = (name, id) => {
      const index = subjects.findIndex((subject) => sameCanonicalName(subject.name, name));
      if (index < 0 || !idOK(id) || (ids.has(index) && ids.get(index) !== id) || [...ids].some(([other, value]) => other !== index && value === id)) return false;
      ids.set(index, id); return true;
    };
    return Array.isArray(totals) && totals.every((row) => {
      if (!only(row, ["entity_id", "entity_name", "season", "total_value", "matches_played", "average_per_match"]) || !remember(row.entity_name, row.entity_id) || !draft.seasons.includes(row.season) || !Number.isFinite(row.total_value) ||
          !Number.isSafeInteger(row.matches_played) || row.matches_played < 1 || !Number.isFinite(row.average_per_match) || Math.abs(row.average_per_match - row.total_value / row.matches_played) > 0.001 ||
          (type === "team" && (!Number.isSafeInteger(row.total_value) || row.total_value < 0))) return false;
      const key = `${row.entity_id}:${row.season}`;
      if (remaining.has(key)) return false;
      remaining.set(key, row.matches_played); sums.set(key, 0); return true;
    }) && summary.match_count === totals.reduce((sum, row) => sum + row.matches_played, 0) && rows.every((row) => {
      const name = type === "team" ? row?.squad_name : row?.player_name, id = type === "team" ? row?.squad_id : row?.player_id;
      if (!only(row, [type === "team" ? "squad_id" : "player_id", type === "team" ? "squad_name" : "player_name", ...(type === "player" ? ["team_name"] : ["opponent_id"]),
        "opponent", "season", "round_number", "match_id", "local_start_time", ...(international ? ["utc_start_time", "competition_name"] : []), "total_value", "measure", "stat_label"]) ||
          !remember(name, id) || !draft.seasons.includes(row.season) || !idOK(row.match_id) || !Number.isFinite(row.total_value) || row.measure !== draft.measure ||
          (international && (!competitionOK(row) || (!comparison && (!idOK(row.opponent_id) || row.opponent_id === id || typeof row.opponent !== "string" || !row.opponent.trim())))) ||
          (type === "team" && (!Number.isSafeInteger(row.total_value) || row.total_value < 0))) return false;
      const key = `${id}:${row.season}`, match = `${key}:${row.match_id}`;
      if (!remaining.has(key) || remaining.get(key) < 1 || seen.has(match)) return false;
      remaining.set(key, remaining.get(key) - 1); sums.set(key, sums.get(key) + row.total_value); seen.add(match); return true;
    }) && totals.every((row) => {
      const key = `${row.entity_id}:${row.season}`;
      return remaining.get(key) !== 0 || Math.abs(sums.get(key) - row.total_value) < 0.001;
    });
  }

  function verifyGenericEvidence(result, domain, draft) {
    const group = ["leaderboard", "combination"].includes(draft.shape) || (draft.shape === "threshold_count" && draft.entity.type === "players");
    const leaderboard = draft.shape === "leaderboard", combination = draft.shape === "combination", count = draft.shape === "threshold_count";
    const summary = result.summary, rows = result.rows, results = result.results;
    const natural = (n) => Number.isSafeInteger(n) && n >= 0;
    const idOK = (id) => Number.isSafeInteger(id) && id > 0;
    const allowedSummary = ["question_type", "match_count", "recorded_match_count", "evidence_count", "evidence_truncated", "stat_label",
      ...(group ? ["performance_count", "recorded_performance_count", "result_count", "results_truncated"] : [])];
    if (!summary || typeof summary !== "object" || Array.isArray(summary) || Object.keys(summary).some((key) => !allowedSummary.includes(key)) ||
        (!leaderboard && (summary.result_count != null || summary.results_truncated != null)) ||
        !Array.isArray(rows) || rows.length > 20 || !natural(summary.match_count) ||
        (result.seasonal_results != null && (!Array.isArray(result.seasonal_results) || result.seasonal_results.length)) ||
        (leaderboard ? !Array.isArray(results) || results.length > 20 : results != null && (!Array.isArray(results) || results.length))) return false;
    const total = group ? summary.performance_count : summary.match_count;
    if (!natural(total) || rows.length !== Math.min(20, total) || summary.evidence_count !== rows.length || summary.evidence_truncated !== (total > rows.length) ||
        (group && (!natural(summary.recorded_performance_count) || summary.recorded_performance_count < total || summary.match_count > total || summary.recorded_match_count > summary.recorded_performance_count)) ||
        ((count || group) && (!natural(summary.recorded_match_count) || summary.recorded_match_count < summary.match_count)) ||
        (leaderboard && (!natural(summary.result_count) || summary.result_count > total || results.length !== Math.min(20, summary.result_count) || summary.results_truncated !== (summary.result_count > results.length)))) return false;
    const team = draft.entity.type === "team" || draft.entity.type === "teams";
    const only = (row, keys) => row && typeof row === "object" && !Array.isArray(row) && Object.keys(row).every((key) => keys.includes(key));
    const ids = new Map(), names = new Map(), seen = new Set();
    const identity = (row) => {
      const id = team ? row?.squad_id : row?.player_id, name = team ? row?.squad_name : row?.player_name;
      if (!idOK(id) || typeof name !== "string" || !name.trim() || (draft.entity.name && !sameCanonicalName(name, draft.entity.name))) return false;
      const folded = name.toLowerCase();
      if ((ids.has(id) && ids.get(id) !== folded) || (names.has(folded) && names.get(folded) !== id)) return false;
      ids.set(id, folded); names.set(folded, id); return true;
    };
    const compare = (value, comparator, threshold) => ({ ">": () => value > threshold, ">=": () => value >= threshold, "<": () => value < threshold, "<=": () => value <= threshold, "=": () => value === threshold })[comparator]?.();
    if (!rows.every((row) => {
      if (!only(row, [team ? "squad_id" : "player_id", team ? "squad_name" : "player_name", ...(!team || group ? ["team_name"] : ["opponent_id"]),
        "opponent", "season", "round_number", "match_id", "local_start_time", ...(domain === "international" ? ["utc_start_time", "competition_name"] : []),
        "total_value", "measure", "stat_label", ...(leaderboard ? ["result_rank"] : []), ...(group ? (combination ? draft.conditions.map((c) => c.measure) : [draft.measure]) : [])]) ||
          !identity(row) || !idOK(row.match_id) || !draft.seasons.includes(row.season) || row.measure !== (combination ? draft.conditions[0].measure : draft.measure) ||
          !Number.isFinite(row.total_value) || (draft.team_filter && !sameCanonicalName(row.team_name, draft.team_filter.name))) return false;
      const id = team ? row.squad_id : row.player_id, key = `${id}:${row.season}:${row.match_id}`;
      if (seen.has(key)) return false;
      seen.add(key);
      if (combination && (!draft.conditions.every((condition) => Number.isFinite(row[condition.measure]) && compare(row[condition.measure], condition.comparator, condition.threshold)) || row.total_value !== row[draft.conditions[0].measure])) return false;
      if (group && !combination && row[draft.measure] !== row.total_value) return false;
      if (count && !compare(row.total_value, draft.comparator, draft.threshold)) return false;
      return true;
    })) return false;
    if (draft.shape === "match_record" && rows.some((row) => row.total_value !== rows[0].total_value &&
        (draft.ranking === "highest" ? row.total_value > rows[0].total_value : row.total_value < rows[0].total_value))) return false;
    if (!leaderboard) return true;
    const resultIds = new Map();
    if (!results.every((row, index) => {
      if (!only(row, [team ? "squad_id" : "player_id", team ? "squad_name" : "player_name", "total_value", "matches_played", "result_rank"]) || !identity(row) || !Number.isFinite(row.total_value) || !idOK(row.matches_played) || !idOK(row.result_rank)) return false;
      const previous = results[index - 1];
      if (previous && (draft.ranking === "highest" ? row.total_value > previous.total_value : row.total_value < previous.total_value)) return false;
      if (row.result_rank !== (previous && row.total_value === previous.total_value ? previous.result_rank : index + 1)) return false;
      const id = team ? row.squad_id : row.player_id;
      if (resultIds.has(id)) return false;
      resultIds.set(id, row); return true;
    })) return false;
    const rankedPerformances = results.reduce((sum, row) => sum + row.matches_played, 0);
    if (rankedPerformances > total || (results.length === summary.result_count && rankedPerformances !== total)) return false;
    const evidence = new Map();
    for (const row of rows) {
      const id = team ? row.squad_id : row.player_id, aggregate = resultIds.get(id);
      if (!aggregate || (row.result_rank != null && row.result_rank !== aggregate.result_rank)) return false;
      const values = evidence.get(id) || []; values.push(row.total_value); evidence.set(id, values);
      if (values.length > aggregate.matches_played) return false;
    }
    return [...evidence].every(([id, values]) => values.length !== resultIds.get(id).matches_played ||
      Math.abs(values.reduce((sum, value) => sum + value, 0) - resultIds.get(id).total_value) < 0.001);
  }

  function addGenericHandoff(form, prefill, domain, onAnswer, isCurrent, { sendDraft, canContinue, formatStatLabel, getInputGeneration }) {
    const note = document.createElement("p");
    note.textContent = "The original interpretation is reference only; you can edit the original question or make an explicitly acknowledged replacement below.";
    form.appendChild(note);
    const entries = [], emptyFields = Object.create(null);
    const addEntry = (key, value) => {
      if (value === undefined) return;
      if (value === null || value === "" || (Array.isArray(value) && !value.length)) { emptyFields[key] = value; return; }
      entries.push([key, typeof value === "string" ? value : JSON.stringify(value)]);
    };
    for (const [key, value] of Object.entries(prefill)) {
      if (key === "question") continue;
      if (key === "interpreted" && value && typeof value === "object" && !Array.isArray(value)) {
        for (const [name, detail] of Object.entries(value)) addEntry(`interpreted.${name}`, detail);
      } else if (key === "unresolved" && Array.isArray(value)) {
        value.forEach((detail, index) => addEntry(`unresolved ${index + 1}`, detail));
      } else addEntry(key, value);
    }
    if (Object.keys(emptyFields).length) entries.push(["empty fields", JSON.stringify(emptyFields)]);
    if (typeof prefill.question !== "string" || !prefill.question.trim()) {
      for (const [key, value] of entries) {
        const detail = document.createElement("p"); detail.textContent = `${key}: ${value}`; form.appendChild(detail);
      }
      return;
    }
    const intro = document.createElement("p");
    intro.textContent = `Or replace the request with the fields below, within the ${domain} archive. To change archive, start a new question. International team leaderboards, team goals or points leaderboards, cross-archive queries, splits, venue, quarter and extra evidence filters are excluded. Opponent is only available for team wins; competition is only available for international comparisons and team wins. International trends support team intercepts only. Check every item and the original request to consent to removing or replacing them. Fill only fields applicable to the chosen shape; clear the others.`;
    form.appendChild(intro);
    const acknowledgements = entries.map(([key, value], index) => {
      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.id = `${domain}-generic-ack-${index}`;
      const label = document.createElement("label");
      label.htmlFor = checkbox.id;
      label.textContent = `Remove or replace ${key}: ${value}`;
      label.style.overflowWrap = "anywhere";
      form.append(checkbox, label);
      return checkbox;
    });
    const questionAck = document.createElement("input");
    questionAck.type = "checkbox";
    questionAck.id = `${domain}-generic-ack-question`;
    const questionLabel = document.createElement("label");
    questionLabel.htmlFor = questionAck.id;
    questionLabel.textContent = "Replace the original request with only the fields below, removing any other wording or constraints.";
    form.append(questionAck, questionLabel);
    acknowledgements.push(questionAck);
    const fields = {};
    const add = (name, labelText, options) => {
      const label = document.createElement("label");
      label.htmlFor = `${domain}-generic-${name}`;
      label.textContent = labelText;
      const field = document.createElement(options ? "select" : "input");
      field.id = label.htmlFor;
      field.className = "builder-search-input";
      if (options) options.forEach(([value, text]) => {
        const option = document.createElement("option"); option.value = value; option.textContent = text; field.appendChild(option);
      });
      else field.type = "text";
      field.value = "";
      form.append(label, field);
      fields[name] = field;
    };
    const stats = ["gain", "feeds", "goalAssists", "intercepts", "netPoints", "generalPlayTurnovers", "goals", ...(domain === "domestic" ? ["points"] : [])];
    const recordStats = [...stats, "deflections", "penalties"];
    const comparators = [">", ">=", "<", "<=", "="];
    const statOptions = [["", "Choose a measure"], ...recordStats.map((key) => [key, formatStatLabel(key)]), ["team_match_score", "Team match score"], ["wins", "Wins"]];
    const comparatorOptions = [["", "Choose a comparator"], ...comparators.map((value) => [value, value])];
    add("shape", "Replacement query shape", [["", "Choose a shape"], ["leaderboard", "Season total leaderboard"], ["combination", "Player match conditions (AND)"], ["threshold_count", "Player match threshold"], ["match_record", "Named subject match record"], ["trend", "Season trend"], ["team_wins", "Team wins against opponent"], ["comparison", "Season comparison"]]);
    add("subject", "Replacement subject type", [["", "Choose a subject type"], ["players", "All players"], ["teams", "All teams"], ["player", "Named player"], ["team", "Named team"]]);
    add("subject-name", "Named subject (exact archive name; named player or team only)");
    add("second-subject", "Second named subject (comparison only; same type)");
    add("measure", "Measure (except combination)", statOptions);
    add("ranking", "Ranking (leaderboard or record)", [["", "Choose a ranking"], ["highest", "Highest"], ["lowest", "Lowest"]]);
    add("aggregation", "Aggregation (comparison only)", [["", "Choose total or average"], ["total", "Total"], ["average", "Average per match"]]);
    add("seasons", "Explicit seasons (required; comma-separated years; leaderboard: one year)");
    add("team-filter", "Team filter (optional exact archive name; player leaderboard or conditions only)");
    add("opponent", "Opponent (team wins only; exact archive name)");
    add("competition", "Competition (international comparison required; international team wins optional; exact canonical name)");
    add("comparator", "Comparator (threshold only)", comparatorOptions);
    add("threshold", "Threshold (threshold only; whole number 0–1,000,000)");
    for (let i = 1; i <= 3; i += 1) {
      add(`condition-${i}-measure`, `Condition ${i} measure (combination; ${i === 3 ? "optional" : "required"})`, statOptions);
      add(`condition-${i}-comparator`, `Condition ${i} comparator`, comparatorOptions);
      add(`condition-${i}-threshold`, `Condition ${i} threshold (whole number)`);
    }
    fields.shape.required = fields.subject.required = fields.seasons.required = true;
    const plan = prefill.interpreted;
    const unresolvedValues = Array.isArray(prefill.unresolved) ? prefill.unresolved :
      prefill.unresolved && typeof prefill.unresolved === "object" ? Object.keys(prefill.unresolved) : [];
    const unresolved = [...unresolvedValues, ...(Array.isArray(prefill.missing) ? prefill.missing : [])].join(" ").toLowerCase();
    const agreed = (...values) => {
      const available = values.filter((value) => value != null && value !== "");
      return available.length && available.every((value) => JSON.stringify(value) === JSON.stringify(available[0])) ? available[0] : null;
    };
    if (prefill.domain === domain && plan && typeof plan === "object" && !Array.isArray(plan) && (!plan.domain || plan.domain === domain)) {
      const measure = agreed(prefill.stat === "points" && plan.measure === "team_match_score" ? "team_match_score" : prefill.stat, plan.measure);
      if (!/measure|stat/.test(unresolved) && [...recordStats, "team_match_score", "wins"].includes(measure) && plan.shape !== "combination") fields.measure.value = measure;
      const shapeSafe = plan.shape === "combination" ? (plan.logic === "AND" || prefill.logical_operator === "AND") &&
        (!plan.logic || plan.logic === "AND") && (!prefill.logical_operator || prefill.logical_operator === "AND") && (!plan.grain || plan.grain === "match") :
        plan.shape === "leaderboard" ? (!plan.aggregation || plan.aggregation === "total") && (!plan.grain || plan.grain === "season") :
          ["trend", "comparison"].includes(plan.shape) ? plan.grain === "season" :
          plan.shape === "team_wins" ? !plan.grain :
          ["match_record", "threshold_count"].includes(plan.shape) && (!plan.grain || plan.grain === "match");
      if (shapeSafe && !/shape/.test(unresolved) && (!prefill.shape || prefill.shape === plan.shape || (prefill.shape === "wins" && plan.shape === "team_wins"))) fields.shape.value = plan.shape;
      const entities = plan.shape === "comparison" && Array.isArray(plan.entities) && plan.entities.length === 2 ? plan.entities : null;
      const subject = agreed(prefill.subject_type, plan.entity?.type, plan.group_type, entities?.[0]?.type, entities?.[1]?.type);
      if (["player", "players", "team", "teams"].includes(subject) && !/entity|subject/.test(unresolved)) fields.subject.value = subject;
      const expectedSubjects = entities ? entities.map((item) => item?.name) : plan.entity?.name ? [plan.entity.name] : null;
      const subjectsAgree = (prefill.subjects == null || !expectedSubjects || (Array.isArray(prefill.subjects) && prefill.subjects.length === expectedSubjects.length && prefill.subjects.every((name, i) => name === expectedSubjects[i]))) &&
        (!entities || ((!plan.entity || (plan.entity.type === entities[0]?.type && plan.entity.name === entities[0]?.name)) && (prefill.subject == null || prefill.subject === entities[0]?.name)));
      const name = agreed(prefill.subject, plan.entity?.name, entities?.[0]?.name);
      if (subjectsAgree && typeof name === "string" && fields.subject.value && ["player", "team"].includes(fields.subject.value) && !/entity|subject/.test(unresolved)) fields["subject-name"].value = name;
      if (fields.shape.value === "comparison" && entities && subjectsAgree && fields.subject.value && !/entity|subject/.test(unresolved) && typeof entities[1]?.name === "string") fields["second-subject"].value = entities[1].name;
      const aggregation = plan.aggregation == null ? null : agreed(prefill.aggregation, plan.aggregation);
      if (fields.shape.value === "comparison" && !/aggregation/.test(unresolved) && ["total", "average"].includes(aggregation)) fields.aggregation.value = aggregation;
      const opponent = agreed(prefill.opponent, plan.opponent);
      if (fields.shape.value === "team_wins" && !/opponent/.test(unresolved) && opponent?.type === "team" && typeof opponent.name === "string") fields.opponent.value = opponent.name;
      const competition = agreed(prefill.competition, plan.competition);
      if (domain === "international" && ["comparison", "team_wins"].includes(fields.shape.value) && !/competition/.test(unresolved) && typeof competition === "string") fields.competition.value = competition;
      const ranking = agreed(prefill.ranking, plan.ranking);
      if (["leaderboard", "match_record"].includes(fields.shape.value) && ["highest", "lowest"].includes(ranking) && !/ranking/.test(unresolved)) fields.ranking.value = ranking;
      const seasons = agreed(prefill.seasons, plan.seasons);
      if (Array.isArray(seasons) && seasons.length && seasons.length <= 20 && seasons.every((year) => Number.isInteger(year) && year >= 1000 && year <= 2999) && new Set(seasons).size === seasons.length && !/season/.test(unresolved)) fields.seasons.value = seasons.join(", ");
      const filter = agreed(prefill.team_filter, plan.team_filter);
      if (["leaderboard", "combination"].includes(fields.shape.value) && filter?.type === "team" && typeof filter.name === "string" && !/team|entity|cross_archive/.test(unresolved)) fields["team-filter"].value = filter.name;
      if (fields.shape.value === "threshold_count" && !/threshold|comparator|conditions/.test(unresolved)) {
        const filter = Array.isArray(prefill.filters) && prefill.filters.length === 1 ? prefill.filters[0] : null;
        if ((prefill.filters == null || (Array.isArray(prefill.filters) && !prefill.filters.length) || filter) && (!filter || (filter.stat === plan.measure && filter.operator === plan.comparator && filter.threshold === plan.threshold))) {
          if (comparators.includes(plan.comparator)) fields.comparator.value = plan.comparator;
          if (Number.isSafeInteger(plan.threshold) && plan.threshold >= 0 && plan.threshold <= 1000000) fields.threshold.value = String(plan.threshold);
        }
      }
      if (fields.shape.value === "combination" && !/conditions|measure|stat|threshold|comparator/.test(unresolved) && (prefill.filters == null || (Array.isArray(prefill.filters) && !prefill.filters.length)) &&
          Array.isArray(plan.conditions) && plan.conditions.length >= 2 && plan.conditions.length <= 3 &&
          plan.conditions.every((c) => c && Object.keys(c).every((key) => ["measure", "comparator", "threshold"].includes(key)) && stats.includes(c.measure) && comparators.includes(c.comparator) && Number.isSafeInteger(c.threshold) && c.threshold >= 0) &&
          new Set(plan.conditions.map((c) => c.measure)).size === plan.conditions.length) {
        plan.conditions.forEach((c, i) => { for (const part of ["measure", "comparator", "threshold"]) fields[`condition-${i + 1}-${part}`].value = String(c[part]); });
      }
    }
    const status = document.createElement("p"); status.setAttribute("role", "status");
    const button = document.createElement("button"); button.type = "button"; button.className = "button button--primary";
    button.id = `${domain}-generic-run`; button.textContent = "Run replacement fields";
    const freshButton = document.createElement("button"); freshButton.type = "button"; freshButton.className = "button";
    freshButton.id = `${domain}-generic-new`; freshButton.textContent = "Start new query with these fields";
    form.append(status, button, freshButton);
    const question = Array.from(form.children).find((child) => child.id === `${domain}-builder-question`);
    const additions = () => Array.from(form.children).filter((child) => child.id?.startsWith(`${domain}-builder-missing-`));
    const snapshot = () => JSON.stringify([Object.values(fields).map((field) => field.value), acknowledgements.map((box) => box.checked), question?.value, additions().map((field) => field.value)]);
    let fieldGeneration = 0;
    form.addEventListener("input", () => { fieldGeneration += 1; });
    form.addEventListener("change", () => { fieldGeneration += 1; });
    let running = false;
    const run = async (continuing) => {
      if (running) return;
      if (!isCurrent()) return;
      if (continuing && !canContinue()) { status.textContent = "This query can no longer continue. Start a new question in the main form or start a new query with these fields."; return; }
      if (!question || question.value !== prefill.question || additions().some((field) => field.value.trim())) {
        status.textContent = "The original question or its added details were edited. Run the revised question separately or restore them first."; return;
      }
      if (acknowledgements.some((box) => !box.checked)) { status.textContent = "Acknowledge every item and the replacement of the original request first."; return; }
      const v = Object.fromEntries(Object.entries(fields).map(([key, field]) => [key, field.value.trim()]));
      const years = v.seasons.split(",").map((year) => year.trim());
      const leaderboard = v.shape === "leaderboard", combination = v.shape === "combination", count = v.shape === "threshold_count", record = v.shape === "match_record";
      const trend = v.shape === "trend", comparison = v.shape === "comparison", wins = v.shape === "team_wins", seasonal = trend || comparison;
      const named = ["player", "team"].includes(v.subject);
      const nameOK = (name) => /^[\p{L}\p{M}\p{N} .’'\-]+$/u.test(name) && name.length <= 120 && !/\b[12]\d{3}\b/.test(name);
      const competitionNameOK = (name) => name.length > 0 && name.length <= 120 && !/[\p{Cc}]/u.test(name);
      const numberOK = (value, max) => /^\d+$/.test(value) && Number.isSafeInteger(Number(value)) && Number(value) <= max;
      const conditions = [1, 2, 3].map((i) => ({ measure: v[`condition-${i}-measure`], comparator: v[`condition-${i}-comparator`], threshold: v[`condition-${i}-threshold`] }));
      const activeConditions = conditions.filter((c) => c.measure || c.comparator || c.threshold);
      const validConditions = activeConditions.length >= 2 && activeConditions.length <= 3 &&
        conditions.slice(0, activeConditions.length).every((c) => stats.includes(c.measure) && comparators.includes(c.comparator) && numberOK(c.threshold, Number.MAX_SAFE_INTEGER)) &&
        new Set(activeConditions.map((c) => c.measure)).size === activeConditions.length;
      const measureOK = wins ? v.measure === "wins" : domain === "international" && trend ? v.subject === "team" && v.measure === "intercepts" : v.subject === "team" ? v.measure === "team_match_score" :
        (record || seasonal || (count && named) ? recordStats : stats).includes(v.measure) && !(leaderboard && v.subject === "teams" && ["points", "goals"].includes(v.measure));
      if (!(leaderboard || combination || count || record || seasonal || wins) ||
          (seasonal && (!named || (domain === "international" && v.subject !== "team"))) ||
          (wins && v.subject !== "team") ||
          (comparison ? !nameOK(v["second-subject"]) || v["subject-name"].toLowerCase() === v["second-subject"].toLowerCase() || !["total", "average"].includes(v.aggregation) : Boolean(v["second-subject"] || v.aggregation)) ||
          (wins ? !nameOK(v.opponent) || v.opponent.toLowerCase() === v["subject-name"].toLowerCase() : Boolean(v.opponent)) ||
          (domain === "international" && comparison ? !nameOK(v.competition) : domain === "international" && wins ? Boolean(v.competition && !competitionNameOK(v.competition)) : Boolean(v.competition)) ||
          (leaderboard && (!(["players", "teams"].includes(v.subject)) || (domain === "international" && v.subject === "teams"))) ||
          (combination && v.subject !== "players") || (count && !["player", "players"].includes(v.subject)) || (record && !named) ||
          (named ? !nameOK(v["subject-name"]) : Boolean(v["subject-name"])) ||
          (v["team-filter"] && (!(leaderboard || combination) || v.subject !== "players" || !nameOK(v["team-filter"]))) ||
          (combination ? (v.measure || v.ranking || v.comparator || v.threshold || !validConditions) :
            (!measureOK || activeConditions.length || ((leaderboard || record) ? !["highest", "lowest"].includes(v.ranking) || v.comparator || v.threshold :
              count ? v.ranking || !comparators.includes(v.comparator) || !numberOK(v.threshold, 1000000) : v.ranking || v.comparator || v.threshold))) ||
          years.length > (leaderboard || (comparison && domain === "international") ? 1 : seasonal ? 10 : 20) || years.some((year) => !/^[12]\d{3}$/.test(year)) || new Set(years).size !== years.length) {
        status.textContent = "Check the shape, applicable fields, subject and explicit distinct seasons. Clear fields that do not apply; combinations need two or three different complete conditions."; return;
      }
      const entity = named ? { type: v.subject, name: v["subject-name"] } : { type: v.subject };
      const draft = { shape: v.shape, ...(comparison ? { entities: [entity, { type: v.subject, name: v["second-subject"] }] } : { entity }), seasons: years.map(Number) };
      if (combination) Object.assign(draft, { conditions: activeConditions.map((c) => ({ ...c, threshold: Number(c.threshold) })), logic: "AND", grain: "match" });
      else {
        draft.measure = v.measure;
        if (count) Object.assign(draft, { comparator: v.comparator, threshold: Number(v.threshold), grain: "match" });
        else if (leaderboard || record) draft.ranking = v.ranking;
        else if (seasonal) { draft.grain = "season"; if (comparison) draft.aggregation = v.aggregation; }
        else if (wins) draft.opponent = { type: "team", name: v.opponent };
      }
      if (v["team-filter"]) draft.team_filter = { type: "team", name: v["team-filter"] };
      if (v.competition) draft.competition = v.competition;
      const saved = snapshot(), fieldsAtRequest = fieldGeneration, inputAtRequest = getInputGeneration();
      const stale = () => !isCurrent() || inputAtRequest !== getInputGeneration() || fieldsAtRequest !== fieldGeneration || saved !== snapshot();
      running = true; button.disabled = freshButton.disabled = true; status.textContent = "Checking the replacement query…";
      try {
        const result = await sendDraft({ domain, draft }, continuing);
        if (stale()) { status.textContent = "Fields changed while checking. Start a new query with these fields."; return; }
        const only = (object, keys) => object && typeof object === "object" && !Array.isArray(object) && Object.keys(object).every((key) => keys.includes(key));
        const empty = (value) => value == null;
        const sameYears = (value) => Array.isArray(value) && value.length === draft.seasons.length && value.every(Number.isInteger) &&
          JSON.stringify([...value].sort()) === JSON.stringify([...draft.seasons].sort());
        const step = Array.isArray(result?.plan) && result.plan.length === 1 ? result.plan[0] : null;
        const parsed = result?.parsed, scope = result?.scope, budget = result?.query_budget;
        if (seasonal || wins) {
          if (!verifyGenericNamedAnswer(result, domain, draft)) {
            status.textContent = canContinue() ? "The archive could not confirm all replacement fields. No answer is shown." : "The archive could not confirm all replacement fields. Start a new query with these fields or a new question in the main form.";
            return;
          }
          const description = `Replacement query: ${v.shape.replaceAll("_", " ")}, ${entity.name}${comparison ? ` vs ${v["second-subject"]}` : wins ? ` against ${v.opponent}` : ""}, ${v.aggregation ? `${v.aggregation} ` : ""}${formatStatLabel(v.measure === "team_match_score" ? "points" : v.measure)}, seasons ${years.join(", ")}${v.competition ? `, ${v.competition}` : ""}.`;
          onAnswer(prefill.question, { ...result, ...(comparison ? { parsed: { ...parsed, aggregation: draft.aggregation } } : {}), answer: `${description} ${result.answer || ""}` });
          return;
        }
        const sameCondition = (a, b) => only(a, ["measure", "comparator", "threshold"]) && a.measure === b.measure && a.comparator === b.comparator && a.threshold === b.threshold;
        const sameConditions = (actual) => Array.isArray(actual) && actual.length === draft.conditions.length && actual.every((c, i) => sameCondition(c, draft.conditions[i]));
        const team = draft.team_filter?.name;
        const planOK = only(step, ["shape", "entity", "measure", "ranking", "comparator", "threshold", "grain", "conditions", "logic", "seasons"]) &&
          step.shape === draft.shape && only(step.entity, ["type", "name", "team"]) && step.entity.type === entity.type &&
          (named ? sameCanonicalName(step.entity.name, entity.name) : !Object.hasOwn(step.entity, "name")) &&
          (team ? only(step.entity.team, ["type", "name"]) && step.entity.team.type === "team" && sameCanonicalName(step.entity.team.name, team) : !Object.hasOwn(step.entity, "team")) &&
          sameYears(step.seasons) && (combination ? !Object.hasOwn(step, "measure") && !Object.hasOwn(step, "ranking") && !Object.hasOwn(step, "comparator") && !Object.hasOwn(step, "threshold") && step.grain === "player_match" && step.logic === "AND" && sameConditions(step.conditions) :
            step.measure === draft.measure && !Object.hasOwn(step, "conditions") && !Object.hasOwn(step, "logic") && (count ? !Object.hasOwn(step, "ranking") && step.comparator === draft.comparator && step.threshold === draft.threshold && step.grain === (named ? "match" : "player_match") :
              step.ranking === draft.ranking && !Object.hasOwn(step, "grain") && !Object.hasOwn(step, "comparator") && !Object.hasOwn(step, "threshold")));
        const parsedOK = only(parsed, ["intent_type", "subject_type", "stat", "stat_label", "ranking", "seasons", "threshold", "comparison", "conditions", "logic", "player_name", "team_name", "team_filter", "opponent_name", "competition"]) &&
          parsed.intent_type === (count ? "count" : record ? "record" : draft.shape) && parsed.subject_type === (["team", "teams"].includes(v.subject) ? "team" : "player") &&
          parsed.stat === (combination ? draft.conditions[0].measure : draft.measure === "team_match_score" ? "points" : draft.measure) && sameYears(parsed.seasons) &&
          (team ? sameCanonicalName(parsed.team_filter, team) : empty(parsed.team_filter)) && [parsed.opponent_name, parsed.competition].every(empty) &&
          (v.subject === "player" ? sameCanonicalName(parsed.player_name, entity.name) : empty(parsed.player_name)) && (v.subject === "team" ? sameCanonicalName(parsed.team_name, entity.name) : empty(parsed.team_name)) &&
          (combination ? sameConditions(parsed.conditions) && parsed.logic === "AND" && [parsed.ranking, parsed.comparison, parsed.threshold].every(empty) :
            [parsed.conditions, parsed.logic].every(empty) && (count ? empty(parsed.ranking) && parsed.comparison === draft.comparator && parsed.threshold === draft.threshold :
              parsed.ranking === draft.ranking && [parsed.comparison, parsed.threshold].every(empty)));
        const scopeOK = only(scope, ["domain", "seasons", "season_range", "team", "opponent", "competition", "coverage"]) && scope.domain === domain && sameYears(scope.seasons) &&
          (team ? sameCanonicalName(scope.team, team) : empty(scope.team)) && [scope.opponent, scope.competition].every(empty) && (scope.season_range == null || scope.season_range === `${Math.min(...draft.seasons)}–${Math.max(...draft.seasons)}`);
        if (result?.action !== "answer" || result.status !== "supported" || !planOK || !parsedOK || !scopeOK || result.summary?.question_type !== draft.shape ||
            !verifyGenericEvidence(result, domain, draft) || budget?.maximum !== 3 || !Number.isInteger(budget.used) || budget.used < 0 || budget.used > 3) {
          status.textContent = canContinue() ? "The archive could not confirm all replacement fields. No answer is shown." : "The archive could not confirm all replacement fields. Start a new query with these fields or a new question in the main form."; return;
        }
        const details = combination ? draft.conditions.map((c) => `${formatStatLabel(c.measure)} ${c.comparator} ${c.threshold}`).join(" AND ") :
          `${draft.ranking || ""} ${formatStatLabel(draft.measure === "team_match_score" ? "points" : draft.measure)}${count ? ` ${draft.comparator} ${draft.threshold} per match` : ""}`;
        const description = `Replacement query: ${draft.shape.replaceAll("_", " ")}, ${entity.name || entity.type}, ${details}, seasons ${years.join(", ")}${team ? `, team ${team}` : ""}.`;
        onAnswer(prefill.question, { ...result, answer: `${description} ${result.answer || ""}` });
      } catch (error) {
        status.textContent = stale() ? "Fields changed while checking. Start a new query with these fields." : error.retryable ? error.message : continuing
          ? "This query can no longer continue. Start a new question in the main form or start a new query with these fields."
          : "The new query could not be completed. Check the fields and start a new query with these fields again.";
      } finally { running = false; button.disabled = freshButton.disabled = false; }
    };
    button.addEventListener("click", () => run(true));
    freshButton.addEventListener("click", () => run(false));
  }

  // shortcut: only recognized complete wording can be rebuilt; expand when the API supplies validated plans or source spans.
  function addEditableHandoff(form, prefill, domain, onAnswer, isCurrent, { sendDraft, canContinue, formatStatLabel, getInputGeneration }) {
    const expiry = document.createElement("p");
    expiry.textContent = "A continuation lasts at most 2 minutes after the initial request is answered; retries do not extend it and it may become unavailable sooner. Start a new query with these fields to use a fresh 3-SQL budget without the old continuation.";
    form.appendChild(expiry);
    const stats = { points: "points", goals: "goals", goalAssists: "goal assists", feeds: "feeds", gain: "gains", intercepts: "intercepts", generalPlayTurnovers: "general play turnovers", netPoints: "net points",
      ...(domain === "domestic" && prefill.shape === "comparison" ? { deflections: "deflections", penalties: "penalties" } : {}) };
    const present = (value) => value != null && value !== "" && (!Array.isArray(value) || value.length > 0);
    const only = (object, keys) => object && typeof object === "object" && !Array.isArray(object) && Object.keys(object).every((key) => keys.includes(key) || !present(object[key]));
    const strictlyOnly = (object, keys) => object && typeof object === "object" && !Array.isArray(object) && Object.keys(object).every((key) => keys.includes(key));
    const vacant = (value) => value == null || (Array.isArray(value) && value.length === 0);
    // An unavailable-season clarification omits the shape and year from its plan.
    // Recover them only from a complete, anchored question with no other qualifiers.
    const partial = prefill.interpreted;
    if (Array.isArray(prefill.missing) && prefill.missing.length === 1 && prefill.missing[0] === "season_not_in_archive" &&
        only(partial, ["domain", "entity", "measure"]) && !present(prefill.shape) && !present(prefill.seasons) &&
        !present(prefill.filters) && !present(prefill.ranking) && !present(prefill.opponent) && !present(prefill.competition) &&
        typeof prefill.question === "string" && typeof prefill.subject === "string" && Object.hasOwn(stats, prefill.stat) &&
        partial.entity?.name === prefill.subject && partial.measure === (partial.entity.type === "team" ? "team_match_score" : prefill.stat)) {
      const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const subject = escape(prefill.subject);
      const measure = escape(stats[prefill.stat]);
      const years = "([12]\\d{3}(?:\\s*,\\s*[12]\\d{3})*)";
      const question = prefill.question.trim().replace(/’/g, "'");
      const record = question.match(new RegExp(`^What (?:is|was) ${subject}'s (highest|lowest) ${measure} in a (?:single )?match in ${years}[?!.]?$`, "i"));
      const count = question.match(new RegExp(`^How many times did ${subject} record (>=|<=|>|<|=|at least|at most|more than|fewer than|exactly) (\\d{1,3}) ${measure} in a match in ${years}[?!.]?$`, "i"));
      if (record || count) {
        const comparators = { "at least": ">=", "at most": "<=", "more than": ">", "fewer than": "<", exactly: "=" };
        const ranking = record ? record[1].toLowerCase() : "highest";
        const comparator = count ? (comparators[count[1].toLowerCase()] || count[1]) : null;
        const seasons = (record ? record[2] : count[3]).split(",").map((year) => Number(year.trim()));
        const threshold = count ? Number(count[2]) : null;
        prefill = { ...prefill, shape: count ? "count" : ranking, seasons, ranking, missing: [],
          filters: count ? [{ stat: prefill.stat, operator: comparator, threshold }] : [],
          interpreted: { ...partial, shape: count ? "threshold_count" : "match_record", ranking, seasons, comparator, threshold, grain: count ? "match" : null } };
      }
    }
    const plan = prefill.interpreted;
    const entityOK = (entity) => only(entity, ["type", "id", "name"]) && typeof entity.name === "string";
    const nameOK = (text) => typeof text === "string" && /^[\p{L}\p{M}\p{N} .’'\-]+$/u.test(text) && text.length <= 120 && !/\b[12]\d{3}\b/.test(text);
    const subjectType = prefill.subject_type === "players" ? "player" : prefill.subject_type === "teams" ? "team" : prefill.subject_type;
    const subjects = prefill.subjects;
    const filters = Array.isArray(prefill.filters) ? prefill.filters : [];
    const shape = prefill.shape;
    const group = shape === "list" && prefill.subject_type === "players";
    const teamWins = domain === "domestic" && shape === "wins";
    const internationalComparison = shape === "comparison" && domain === "international";
    const comparison = shape === "comparison" && (domain === "domestic" || internationalComparison);
    const count = shape === "count" || group;
    const initial = {
      subject: prefill.subject, "subject-1": subjects?.[0], "subject-2": subjects?.[1], aggregation: plan?.aggregation || "",
      measure: prefill.stat, seasons: Array.isArray(prefill.seasons) ? prefill.seasons.join(", ") : "", ranking: shape === "count" ? "" : shape,
      comparator: filters[0]?.operator || "", threshold: filters[0]?.threshold == null ? "" : String(filters[0].threshold),
      opponent: prefill.opponent?.name || "", competition: prefill.competition || ""
    };
    const makeQuestion = (v) => {
      if (teamWins) return `How many times did ${v.subject} beat ${v.opponent} in ${v.seasons}?`;
      if (internationalComparison) return `Compare ${v["subject-1"]} and ${v["subject-2"]} on ${v.aggregation} match scores in the ${v.seasons} ${v.competition}?`;
      const season = v.seasons ? ` in ${v.seasons}` : " all time";
      const base = comparison ? `Compare ${v["subject-1"]} and ${v["subject-2"]} on ${v.aggregation} ${stats[v.measure]}${season}` : group ? `Which players had ${v.comparator} ${v.threshold} ${stats[v.measure]}${season}` : shape === "count"
        ? `How many times did ${v.subject} record ${v.comparator} ${v.threshold} ${stats[v.measure]} in a match${season}`
        : `What is ${v.subject}'s ${v.ranking} ${stats[v.measure]} in a single match${season}`;
      return `${base}${v.opponent ? ` against ${v.opponent}` : ""}${v.competition ? ` in ${v.competition}` : ""}?`;
    };
    const matchesOriginal = () => {
      let original = prefill.question.trim().replace(/’/g, "'").replace(/\s+/g, " ").replace(/[.!?]$/, "").toLowerCase();
      const comparators = { ">": "more than", ">=": "at least", "<": "fewer than", "<=": "at most", "=": "exactly" };
      if (shape === "count" && comparators[initial.comparator]) {
        original = original.replace(` record ${comparators[initial.comparator]} `, ` record ${initial.comparator} `);
      }
      original = original.replace(/^what was /, "what is ").replace(" in a match", " in a single match");
      if (shape === "count") original = original.replace(" in a single match", " in a match");
      if (!initial.seasons && !original.includes(" all time")) {
        const suffix = `${initial.opponent ? ` against ${initial.opponent}` : ""}${initial.competition ? ` in ${initial.competition}` : ""}`.toLowerCase();
        if (!suffix) original += " all time";
        else if (original.endsWith(suffix)) original = `${original.slice(0, -suffix.length)} all time${suffix}`;
      }
      return original === makeQuestion(initial).replace(/[.!?]$/, "").toLowerCase();
    };
    const knownPrefill = ["domain", "shape", "subject_type", "subjects", "subject", "stat", "seasons", "season_window", "ranking", "scope", "team_filter", "opponent", "competition", "filters", "logical_operator", "question", "interpreted", "interpreted_plan", "missing", "unresolved", "candidates"];
    const knownPlan = ["domain", "shape", "entity", "entities", "group_type", "measure", "ranking", "seasons", "season_window", "comparator", "threshold", "conditions", "team_filter", "competition", "grain", "opponent"];
    const groupQuestionMatches = () => {
      if (typeof prefill.question !== "string" || !Object.hasOwn(stats, prefill.stat)) return false;
      const comparators = { ">": "(?:>|more than)", ">=": "(?:>=|at least)", "<": "(?:<|fewer than)", "<=": "(?:<=|at most)", "=": "(?:=|exactly)" };
      const comparator = comparators[plan?.comparator];
      return Boolean(comparator) && new RegExp(`^Which players had ${comparator} ${plan.threshold} ${stats[prefill.stat]} in [12]\\d{3}[?!.]?$`, "i").test(prefill.question.trim());
    };
    const groupSupported = group && strictlyOnly(prefill, knownPrefill) && strictlyOnly(plan, knownPlan) && prefill.domain === domain &&
      strictlyOnly(plan.entity, ["type"]) && plan.entity.type === "players" && plan.domain === domain &&
      plan.shape === "threshold_count" && plan.grain === "match" && plan.ranking === "highest" &&
      Object.hasOwn(stats, prefill.stat) && !(domain === "international" && prefill.stat === "points") && plan.measure === prefill.stat &&
      Array.isArray(plan.seasons) && !plan.seasons.length && (!present(prefill.seasons) && (prefill.seasons == null || Array.isArray(prefill.seasons))) &&
      !present(prefill.subject) && !present(prefill.subjects) && (prefill.subjects == null || Array.isArray(prefill.subjects)) &&
      (!present(prefill.ranking) || prefill.ranking === "highest") &&
      Array.isArray(prefill.missing) && prefill.missing.length === 1 && prefill.missing[0] === "season_not_in_archive" &&
      !present(prefill.unresolved) && !present(prefill.candidates) && !present(prefill.interpreted_plan) &&
      !present(prefill.season_window) && !present(prefill.scope) && !present(prefill.team_filter) && !present(prefill.opponent) &&
      !present(prefill.competition) && !present(prefill.logical_operator) && !present(plan.season_window) && !present(plan.entities) &&
      !present(plan.group_type) && !present(plan.conditions) && !present(plan.team_filter) && !present(plan.opponent) && !present(plan.competition) &&
      filters.length === 1 && strictlyOnly(filters[0], ["stat", "operator", "threshold"]) && filters[0].stat === prefill.stat &&
      filters[0].operator === plan.comparator && [">", ">=", "<", "<=", "="].includes(plan.comparator) &&
      filters[0].threshold === plan.threshold && Number.isInteger(plan.threshold) && plan.threshold >= 0 && plan.threshold <= 999 && groupQuestionMatches();
    const comparisonEntities = Array.isArray(plan?.entities) ? plan.entities : [];
    const comparisonQuestionMatches = () => {
      if (typeof prefill.question !== "string" || !Array.isArray(subjects) || subjects.length !== 2 || !subjects.every(nameOK) || !Object.hasOwn(stats, prefill.stat)) return false;
      const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const match = prefill.question.trim().match(new RegExp(`^Compare ${escape(subjects[0])} and ${escape(subjects[1])} on (?:(total|average) )?${escape(stats[prefill.stat])} in [12]\\d{3}[?!.]?$`, "i"));
      return Boolean(match) && (match[1]?.toLowerCase() || "") === (plan.aggregation || "");
    };
    const internationalComparisonQuestionMatches = () => {
      if (typeof prefill.question !== "string" || !Array.isArray(subjects) || subjects.length !== 2 || !subjects.every(nameOK) || !nameOK(prefill.competition)) return false;
      const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const match = prefill.question.trim().match(new RegExp(`^Compare ${escape(subjects[0])} and ${escape(subjects[1])} (?:(total|average) )?match scores in the [12]\\d{3} ${escape(prefill.competition)}[?!.]?$`, "i"));
      return Boolean(match) && (match[1]?.toLowerCase() || "") === (plan.aggregation || "");
    };
    const internationalComparisonSupported = internationalComparison && strictlyOnly(prefill, knownPrefill) && strictlyOnly(plan, [...knownPlan, "aggregation"]) &&
      prefill.domain === domain && prefill.subject_type === "team" && Array.isArray(subjects) && subjects.length === 2 &&
      subjects.every(nameOK) && subjects[0].toLowerCase() !== subjects[1].toLowerCase() && prefill.subject === subjects[0] &&
      comparisonEntities.length === 2 && comparisonEntities.every((entity, index) => strictlyOnly(entity, ["type", "id", "name"]) &&
        entity.type === "team" && entity.name === subjects[index] && (entity.id == null || (Number.isSafeInteger(entity.id) && entity.id > 0))) &&
      (comparisonEntities[0].id == null || comparisonEntities[1].id == null || comparisonEntities[0].id !== comparisonEntities[1].id) &&
      strictlyOnly(plan.entity, ["type", "id", "name"]) && plan.entity.type === "team" && plan.entity.name === subjects[0] && plan.entity.id === comparisonEntities[0].id &&
      plan.domain === domain && plan.shape === "comparison" && prefill.stat === "points" && plan.measure === "team_match_score" &&
      plan.ranking === "highest" && plan.grain === "season" && (plan.aggregation == null || ["total", "average"].includes(plan.aggregation)) &&
      Array.isArray(plan.seasons) && !plan.seasons.length && (prefill.seasons == null || (Array.isArray(prefill.seasons) && !prefill.seasons.length)) &&
      (prefill.ranking == null || prefill.ranking === "highest") && Array.isArray(prefill.missing) && prefill.missing.length === 1 && prefill.missing[0] === "season_not_in_archive" &&
      (prefill.filters == null || (Array.isArray(prefill.filters) && !prefill.filters.length)) &&
      [prefill.unresolved, prefill.candidates, prefill.interpreted_plan, prefill.season_window, prefill.scope, prefill.team_filter, prefill.opponent, prefill.logical_operator,
        plan.season_window, plan.group_type, plan.comparator, plan.threshold, plan.conditions, plan.team_filter, plan.opponent].every(vacant) &&
      nameOK(prefill.competition) && plan.competition === prefill.competition && internationalComparisonQuestionMatches();
    const comparisonSupported = comparison && domain === "domestic" && strictlyOnly(prefill, knownPrefill) && strictlyOnly(plan, [...knownPlan, "aggregation"]) &&
      prefill.domain === domain && prefill.subject_type === "player" && Array.isArray(subjects) && subjects.length === 2 &&
      subjects.every(nameOK) && subjects[0].toLowerCase() !== subjects[1].toLowerCase() && prefill.subject === subjects[0] &&
      comparisonEntities.length === 2 && comparisonEntities.every((entity, index) => strictlyOnly(entity, ["type", "id", "name"]) &&
        entity.type === "player" && entity.name === subjects[index] && (entity.id == null || (Number.isSafeInteger(entity.id) && entity.id > 0))) &&
      (comparisonEntities[0].id == null || comparisonEntities[1].id == null || comparisonEntities[0].id !== comparisonEntities[1].id) && strictlyOnly(plan.entity, ["type", "id", "name"]) &&
      plan.entity.type === "player" && plan.entity.name === subjects[0] && plan.entity.id === comparisonEntities[0].id &&
      plan.domain === domain && plan.shape === "comparison" && plan.measure === prefill.stat && plan.ranking === "highest" && plan.grain === "season" &&
      (!present(plan.aggregation) || ["total", "average"].includes(plan.aggregation)) &&
      Array.isArray(plan.seasons) && !plan.seasons.length && (!present(prefill.seasons) && (prefill.seasons == null || Array.isArray(prefill.seasons))) &&
      (!present(prefill.ranking) || prefill.ranking === "highest") && Array.isArray(prefill.missing) && prefill.missing.length === 1 && prefill.missing[0] === "season_not_in_archive" &&
      (!present(prefill.filters) && (prefill.filters == null || Array.isArray(prefill.filters))) &&
      !present(prefill.unresolved) && !present(prefill.candidates) && !present(prefill.interpreted_plan) && !present(prefill.season_window) &&
      !present(prefill.scope) && !present(prefill.team_filter) && !present(prefill.opponent) && !present(prefill.competition) && !present(prefill.logical_operator) &&
      !present(plan.season_window) && !present(plan.group_type) && !present(plan.comparator) && !present(plan.threshold) && !present(plan.conditions) &&
      !present(plan.team_filter) && !present(plan.opponent) && !present(plan.competition) && comparisonQuestionMatches();
    const teamWinsSupported = teamWins && strictlyOnly(prefill, knownPrefill) && strictlyOnly(plan, knownPlan) &&
      prefill.domain === domain && prefill.subject_type === "team" && prefill.stat === "wins" &&
      Array.isArray(subjects) && subjects.length === 1 && subjects[0] === prefill.subject && nameOK(prefill.subject) &&
      strictlyOnly(plan.entity, ["type", "id", "name"]) && plan.entity.type === "team" && plan.entity.name === prefill.subject &&
      strictlyOnly(prefill.opponent, ["type", "id", "name"]) && strictlyOnly(plan.opponent, ["type", "id", "name"]) &&
      prefill.opponent.type === "team" && plan.opponent.type === "team" && nameOK(prefill.opponent.name) &&
      prefill.opponent.name === plan.opponent.name && prefill.opponent.id === plan.opponent.id &&
      Number.isSafeInteger(plan.entity.id) && plan.entity.id > 0 && Number.isSafeInteger(plan.opponent.id) && plan.opponent.id > 0 &&
      plan.entity.id !== plan.opponent.id && prefill.subject.trim().toLowerCase() !== prefill.opponent.name.trim().toLowerCase() &&
      plan.domain === domain && plan.shape === "team_wins" && plan.measure === "wins" && plan.ranking === "highest" &&
      Array.isArray(plan.seasons) && !plan.seasons.length && (prefill.seasons == null || (Array.isArray(prefill.seasons) && !prefill.seasons.length)) &&
      (prefill.ranking == null || prefill.ranking === "highest") && Array.isArray(prefill.missing) && prefill.missing.length === 1 && prefill.missing[0] === "season_not_in_archive" &&
      (prefill.filters == null || (Array.isArray(prefill.filters) && !prefill.filters.length)) &&
      [prefill.unresolved, prefill.candidates, prefill.interpreted_plan, prefill.season_window, prefill.scope, prefill.team_filter, prefill.competition, prefill.logical_operator,
        plan.entities, plan.group_type, plan.season_window, plan.comparator, plan.threshold, plan.conditions, plan.team_filter, plan.competition, plan.grain].every(vacant) &&
      typeof prefill.question === "string" && (() => {
        const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
        return new RegExp(`^How many times did (?:the )?${escape(prefill.subject)} beat (?:the )?${escape(prefill.opponent.name)} in (?:the )?[12]\\d{3}[?!.]?$`, "i").test(prefill.question.trim());
      })();
    const supported = teamWinsSupported || internationalComparisonSupported || comparisonSupported || groupSupported || (only(prefill, knownPrefill) && only(plan, knownPlan) && prefill.domain === domain &&
      ["highest", "lowest", "count"].includes(shape) && ["player", "team"].includes(subjectType) &&
      Array.isArray(subjects) && subjects.length === 1 && subjects[0] === prefill.subject && nameOK(prefill.subject) && entityOK(plan.entity) &&
      plan.entity.name === prefill.subject && plan.entity.type === subjectType &&
      plan.shape === (shape === "count" ? "threshold_count" : "match_record") &&
      (shape === "count" ? subjectType === "player" && plan.ranking === "highest" : plan.ranking === shape) &&
      (subjectType !== "team" || prefill.stat === "points") &&
      !(subjectType === "player" && domain === "international" && prefill.stat === "points") &&
      Object.hasOwn(stats, prefill.stat) && plan.measure === (subjectType === "team" ? "team_match_score" : prefill.stat) &&
      Array.isArray(prefill.seasons || []) && (prefill.seasons || []).length <= 20 &&
      (prefill.seasons || []).every((year) => Number.isInteger(year) && year >= 1000 && year <= 2999) &&
      new Set(prefill.seasons || []).size === (prefill.seasons || []).length && JSON.stringify(plan.seasons || []) === JSON.stringify(prefill.seasons || []) &&
      !present(prefill.season_window) && !present(plan.season_window) && !present(prefill.team_filter) && !present(plan.team_filter) &&
      !present(prefill.interpreted_plan) && !present(plan.entities) && !present(plan.conditions) && !present(plan.group_type) &&
      !present(prefill.missing) && !present(prefill.unresolved) && !present(prefill.candidates) &&
      (!present(prefill.scope) || (prefill.scope === "all_time" && !present(prefill.seasons))) && (!present(prefill.logical_operator) || prefill.logical_operator === "AND") &&
      (!present(plan.grain) || plan.grain === "match") &&
      (!present(prefill.ranking) || prefill.ranking === plan.ranking) &&
      (!present(prefill.opponent) ? !present(plan.opponent) : entityOK(prefill.opponent) && entityOK(plan.opponent) && nameOK(prefill.opponent.name) && prefill.opponent.name === plan.opponent.name && prefill.opponent.id === plan.opponent.id && prefill.opponent.type === "team" && plan.opponent.type === "team") &&
      (!present(prefill.competition) || nameOK(prefill.competition)) && (prefill.competition || "") === (plan.competition || "") && (domain === "international" || !present(prefill.competition)) &&
      (!present(plan.domain) || plan.domain === domain) && (!present(prefill.filters) || Array.isArray(prefill.filters)) && (shape === "count"
        ? filters.length === 1 && only(filters[0], ["stat", "operator", "threshold"]) && filters[0].stat === prefill.stat && filters[0].operator === plan.comparator && [">", ">=", "<", "<=", "="].includes(plan.comparator) && filters[0].threshold === plan.threshold && Number.isInteger(plan.threshold) && plan.threshold >= 0 && plan.threshold <= 999
        : !filters.length && !present(plan.comparator) && !present(plan.threshold)) &&
      typeof prefill.question === "string" && matchesOriginal());
    if (!supported) {
      addGenericHandoff(form, prefill, domain, onAnswer, isCurrent, { sendDraft, canContinue, formatStatLabel, getInputGeneration });
      return;
    }
    const intro = document.createElement("p");
    intro.textContent = "Edit the fields to rebuild this query. The original question remains above; changes to it are submitted separately.";
    form.appendChild(intro);
    const fields = {};
    const add = (name, labelText, options) => {
      const label = document.createElement("label");
      label.htmlFor = `${domain}-handoff-${name}`;
      label.textContent = labelText;
      const field = document.createElement(options ? "select" : "input");
      field.id = label.htmlFor;
      field.className = "builder-search-input";
      if (options) options.forEach(([value, text]) => {
        const option = document.createElement("option");
        option.value = value;
        option.textContent = text;
        field.appendChild(option);
      });
      else field.type = "text";
      field.value = initial[name];
      form.append(label, field);
      fields[name] = field;
    };
    if (comparison) {
      add("subject-1", internationalComparison ? "Team 1" : "Player 1");
      add("subject-2", internationalComparison ? "Team 2" : "Player 2");
      fields["subject-1"].required = true;
      fields["subject-2"].required = true;
    } else if (!group) {
      add("subject", teamWins ? "Team" : "Subject");
      if (teamWins) fields.subject.required = true;
    }
    if (!teamWins) add("measure", "Measure", Object.entries(stats).filter(([key]) => (subjectType !== "team" || key === "points") && !(domain === "international" && subjectType === "player" && key === "points")).map(([key]) => [key, formatStatLabel(key)]));
    if (comparison) {
      add("aggregation", "Compare by (required)", [["", "Choose total or average"], ["total", "Total"], ["average", "Average per match"]]);
      fields.aggregation.required = true;
    } else if (!count && !teamWins) add("ranking", "Ranking", [["highest", "Highest"], ["lowest", "Lowest"]]);
    add("seasons", internationalComparison ? "Season (required; single year)" : group || comparison || teamWins ? "Seasons (required; comma-separated years)" : "Seasons (comma-separated years; blank for all)");
    if (group || comparison || teamWins) fields.seasons.required = true;
    if (count) {
      add("comparator", "Comparator", [">", ">=", "<", "<=", "="].map((value) => [value, value]));
      add("threshold", "Threshold");
    }
    if (!group && !comparison) {
      add("opponent", teamWins ? "Opponent (required)" : "Opponent (optional)");
      if (teamWins) fields.opponent.required = true;
    }
    if (!group && domain === "international") {
      add("competition", internationalComparison ? "Competition (required; exact name)" : "Competition (optional)");
      if (internationalComparison) fields.competition.required = true;
    }
    const status = document.createElement("p");
    status.setAttribute("role", "status");
    const button = document.createElement("button");
    button.id = `${domain}-handoff-run`;
    button.type = "button";
    button.className = "button button--primary";
    button.textContent = "Run edited fields";
    const freshButton = document.createElement("button");
    freshButton.id = `${domain}-handoff-new`;
    freshButton.type = "button";
    freshButton.className = "button";
    freshButton.textContent = "Start new query with these fields";
    form.append(status, button, freshButton);
    const values = () => Object.fromEntries(Object.entries(initial).map(([key, value]) => [key, fields[key] ? fields[key].value.trim() : value]));
    let fieldGeneration = 0;
    form.addEventListener("input", () => { fieldGeneration += 1; });
    form.addEventListener("change", () => { fieldGeneration += 1; });
    let running = false;
    const run = async (continuing) => {
      if (running || !isCurrent()) return;
      if (continuing && !canContinue()) { status.textContent = "This query can no longer continue. Start a new question in the main form or start a new query with these fields."; return; }
      const v = values();
      const original = form.children.namedItem ? form.children.namedItem(`${domain}-builder-question`) : null;
      // Do not mix edits to the question with independently edited fields.
      const questionField = original || Array.from(form.children).find((child) => child.id === `${domain}-builder-question`);
      const questionUnchanged = () => (comparison || teamWins ? questionField.value === prefill.question : questionField.value.trim() === prefill.question.trim()) &&
        !Array.from(form.children).some((child) => child.id?.startsWith(`${domain}-builder-missing-`) && child.value.trim());
      if (!questionUnchanged()) {
        status.textContent = "The original question was edited. Run that question separately or restore it before running the fields.";
        return;
      }
      const years = v.seasons ? v.seasons.split(",").map((year) => year.trim()) : [];
      if ((comparison ? !nameOK(v["subject-1"]) || !nameOK(v["subject-2"]) || v["subject-1"].toLowerCase() === v["subject-2"].toLowerCase() || !["total", "average"].includes(v.aggregation) : !group && !nameOK(v.subject)) || (v.opponent && !nameOK(v.opponent)) || (v.competition && !nameOK(v.competition)) ||
          (teamWins && (!nameOK(v.opponent) || v.subject.toLowerCase() === v.opponent.toLowerCase())) ||
          (!count && !comparison && !teamWins && !["highest", "lowest"].includes(v.ranking)) || ((group || comparison || teamWins) && !years.length) ||
          (!teamWins && (!Object.hasOwn(stats, v.measure) || (subjectType === "team" && v.measure !== "points"))) ||
          (domain === "international" && subjectType === "player" && v.measure === "points") ||
          years.some((year) => !/^[12]\d{3}$/.test(year)) || new Set(years).size !== years.length || years.length > (comparison ? 10 : 20) ||
          (internationalComparison && (years.length !== 1 || !nameOK(v.competition))) ||
          (count && (![">", ">=", "<", "<=", "="].includes(v.comparator) || !/^\d{1,3}$/.test(v.threshold)))) {
        status.textContent = teamWins ? "Choose two different teams and explicit seasons." : internationalComparison ? "Choose two different teams, an exact competition, one season and total or average." : comparison ? "Choose two different players, a measure, seasons and total or average." : group ? "Choose seasons and check the measure, comparator and whole-number threshold (0–999)."
          : "Check the subject, measure, seasons, comparator and whole-number threshold (0–999).";
        return;
      }
      v.seasons = years.join(", ");
      const question = makeQuestion(v);
      if (question.length > 500) { status.textContent = "The question must be 500 characters or fewer."; return; }
      const draft = teamWins ? { shape: "team_wins", entity: { type: "team", name: v.subject }, opponent: { type: "team", name: v.opponent }, measure: "wins", seasons: years.map(Number) }
        : comparison ? { shape: "comparison", entities: [v["subject-1"], v["subject-2"]].map((name) => ({ type: subjectType, name })),
        measure: internationalComparison ? "team_match_score" : v.measure, seasons: years.map(Number), grain: "season", aggregation: v.aggregation }
        : { shape: count ? "threshold_count" : "match_record",
          entity: group ? { type: "players" } : { type: subjectType, name: v.subject }, measure: subjectType === "team" ? "team_match_score" : v.measure,
          seasons: years.length ? years.map(Number) : { kind: "all_available" } };
      if (count) Object.assign(draft, { comparator: v.comparator, threshold: Number(v.threshold), grain: "match" });
      else if (!comparison && !teamWins) draft.ranking = v.ranking;
      if (v.opponent) draft.opponent = { type: "team", name: v.opponent };
      if (v.competition) draft.competition = v.competition;
      const snapshot = JSON.stringify(values());
      const fieldsAtRequest = fieldGeneration;
      const inputAtRequest = getInputGeneration();
      const isStale = () => !isCurrent() || inputAtRequest !== getInputGeneration() || fieldsAtRequest !== fieldGeneration ||
        snapshot !== JSON.stringify(values()) || !questionUnchanged();
      running = true;
      button.disabled = freshButton.disabled = true;
      status.textContent = "Checking the edited query…";
      try {
        const result = await sendDraft({ domain, draft }, continuing);
        if (isStale()) {
          status.textContent = "Fields changed while checking. Start a new query with these fields.";
          return;
        }
        if (result.action === "builder" || result.action === "clarify") {
          onAnswer(continuing ? question : prefill.question, result);
          return;
        }
        const parsed = result.parsed || {};
        const sameName = (a, b) => String(a || "").trim().toLowerCase() === String(b || "").trim().toLowerCase();
        const actualSeasons = Array.isArray(parsed.seasons) ? parsed.seasons.map(String).sort() : [];
        const step = Array.isArray(result.plan) && result.plan.length === 1 ? result.plan[0] : null;
        if (teamWins) {
          const sameYears = (actual) => Array.isArray(actual) && actual.length === draft.seasons.length && actual.every(Number.isInteger) &&
            JSON.stringify([...actual].sort()) === JSON.stringify([...draft.seasons].sort());
          const entityMatches = (entity, name) => strictlyOnly(entity, ["type", "name"]) && entity.type === "team" && sameName(entity.name, name);
          const planMatches = strictlyOnly(step, ["shape", "entity", "opponent", "measure", "seasons"]) && step.shape === "team_wins" && step.measure === "wins" &&
            entityMatches(step.entity, v.subject) && entityMatches(step.opponent, v.opponent) && sameYears(step.seasons);
          const parsedMatches = strictlyOnly(parsed, ["intent_type", "subject_type", "team_name", "stat", "stat_label", "measure", "filter_label", "ranking", "seasons", "threshold", "comparison", "opponent_name", "team_filter", "competition"]) &&
            parsed.intent_type === "count" && parsed.subject_type === "team" && parsed.stat === "points" && parsed.measure === "wins" &&
            sameName(parsed.team_name, v.subject) && sameName(parsed.opponent_name, v.opponent) && sameName(parsed.filter_label, `Wins against ${v.opponent}`) && sameYears(parsed.seasons) &&
            [parsed.ranking, parsed.threshold, parsed.comparison, parsed.team_filter, parsed.competition].every(vacant);
          const scope = result.scope, summary = result.summary, rows = result.rows, budget = result.query_budget;
          const scopeMatches = strictlyOnly(scope, ["domain", "seasons", "season_range", "team", "opponent", "competition", "coverage"]) &&
            scope.domain === domain && sameYears(scope.seasons) && sameName(scope.opponent, v.opponent) && !present(scope.team) && !present(scope.competition) &&
            (scope.season_range == null || scope.season_range === `${Math.min(...draft.seasons)}–${Math.max(...draft.seasons)}`);
          const validId = (id) => Number.isSafeInteger(id) && id > 0;
          const seen = new Set();
          let teamId, opponentId;
          const evidenceOK = Array.isArray(rows) && rows.length <= 20 && rows.every((row) => {
            if (!row || !validId(row.match_id) || seen.has(row.match_id) || !validId(row.squad_id) || !validId(row.opponent_id) || row.squad_id === row.opponent_id ||
                (teamId != null && teamId !== row.squad_id) || (opponentId != null && opponentId !== row.opponent_id) ||
                !sameName(row.squad_name, v.subject) || !sameName(row.opponent, v.opponent) || !draft.seasons.includes(row.season) || row.measure !== "wins" ||
                !Number.isSafeInteger(row.team_score) || !Number.isSafeInteger(row.opponent_score) || row.opponent_score < 0 || row.team_score <= row.opponent_score || row.total_value !== row.team_score) return false;
            teamId = row.squad_id; opponentId = row.opponent_id; seen.add(row.match_id); return true;
          }) && summary?.question_type === "team_wins" && Number.isSafeInteger(summary.match_count) && summary.match_count >= 0 &&
            Number.isSafeInteger(summary.recorded_match_count) && summary.recorded_match_count >= summary.match_count &&
            summary.evidence_count === rows.length && rows.length === Math.min(20, summary.match_count) && summary.evidence_truncated === (summary.match_count > rows.length);
          if (result.action !== "answer" || result.status !== "supported" || !planMatches || !parsedMatches || !scopeMatches || !evidenceOK ||
              budget?.maximum !== 3 || !Number.isInteger(budget.used) || budget.used < 0 || budget.used > 3) {
            status.textContent = canContinue() ? "The archive could not confirm all edited fields. No answer is shown; check the fields or edit the original question."
              : "The archive could not confirm all edited fields. No answer is shown; start a new query with these fields or a new question in the main form.";
            return;
          }
          onAnswer(continuing ? question : prefill.question, result);
          return;
        }
        if (comparison) {
          const sameYears = (actual) => Array.isArray(actual) && actual.length === draft.seasons.length &&
            actual.every(Number.isInteger) && JSON.stringify([...actual].sort()) === JSON.stringify([...draft.seasons].sort());
          const names = draft.entities.map((entity) => entity.name);
          const subjectIndex = (name) => names.findIndex((expected) => sameName(name, expected));
          const scope = result.scope;
          const summary = result.summary;
          const totals = result.seasonal_results;
          const rows = result.rows;
          const validId = (id) => Number.isSafeInteger(id) && id > 0;
          const ids = new Map();
          const remember = (name, id) => {
            const index = subjectIndex(name);
            if (index < 0 || !validId(id) || (ids.has(index) && ids.get(index) !== id) || [...ids].some(([other, value]) => other !== index && value === id)) return false;
            ids.set(index, id);
            return true;
          };
          const totalKeys = new Map(), matchKeys = new Set(), evidenceSums = new Map();
          const evidenceOK = Array.isArray(totals) && Array.isArray(rows) && rows.length <= 20 &&
            totals.every((row) => {
              if (!row || !remember(row.entity_name, row.entity_id) || !draft.seasons.includes(row.season) ||
                  !Number.isFinite(row.total_value) || !Number.isSafeInteger(row.matches_played) || row.matches_played < 1 || !Number.isFinite(row.average_per_match) ||
                  Math.abs(row.average_per_match - row.total_value / row.matches_played) > 0.001) return false;
              const key = `${row.entity_id}:${row.season}`;
              if (totalKeys.has(key)) return false;
              if (internationalComparison && (!Number.isSafeInteger(row.total_value) || row.total_value < 0)) return false;
              totalKeys.set(key, row.matches_played);
              evidenceSums.set(key, 0);
              return true;
            }) && rows.every((row) => {
              const name = internationalComparison ? row?.squad_name : row?.player_name;
              const id = internationalComparison ? row?.squad_id : row?.player_id;
              if (!row || !remember(name, id) || !draft.seasons.includes(row.season) ||
                  !validId(row.match_id) || !Number.isFinite(row.total_value) || row.measure !== draft.measure ||
                  (internationalComparison && (!sameName(row.competition_name, draft.competition) || !Number.isSafeInteger(row.total_value) || row.total_value < 0))) return false;
              const totalKey = `${id}:${row.season}`, matchKey = `${totalKey}:${row.match_id}`;
              if (!totalKeys.has(totalKey) || totalKeys.get(totalKey) < 1 || matchKeys.has(matchKey)) return false;
              totalKeys.set(totalKey, totalKeys.get(totalKey) - 1);
              evidenceSums.set(totalKey, evidenceSums.get(totalKey) + row.total_value);
              matchKeys.add(matchKey);
              return true;
            }) &&
            (!internationalComparison || totals.every((row) => {
              const key = `${row.entity_id}:${row.season}`, sum = evidenceSums.get(key);
              return sum <= row.total_value && (totalKeys.get(key) !== 0 || sum === row.total_value);
            })) && summary?.question_type === "comparison" && Number.isSafeInteger(summary.match_count) && summary.match_count === totals.reduce((sum, row) => sum + row.matches_played, 0) &&
            summary.evidence_count === rows.length && summary.evidence_truncated === (summary.match_count > rows.length) && rows.length <= summary.match_count;
          const planMatches = strictlyOnly(step, ["shape", "entities", "measure", "seasons", "grain", "aggregation", ...(internationalComparison ? ["competition"] : [])]) &&
            step.shape === draft.shape && step.measure === draft.measure && step.grain === "season" && step.aggregation === draft.aggregation && sameYears(step.seasons) &&
            Array.isArray(step.entities) && step.entities.length === 2 && step.entities.every((entity, index) => strictlyOnly(entity, ["type", "name"]) && entity.type === subjectType && sameName(entity.name, names[index])) &&
            (!internationalComparison || sameName(step.competition, draft.competition));
          const parsedMatches = strictlyOnly(parsed, ["intent_type", "subject_type", "player_name", ...(internationalComparison ? ["team_name"] : []), "subject_label", "stat", "stat_label", "ranking", "seasons", "threshold", "comparison", "opponent_name", "team_filter", "competition", "aggregation", "grain"]) &&
            parsed.intent_type === "comparison" && parsed.subject_type === subjectType && parsed.stat === (internationalComparison ? "points" : draft.measure) && sameYears(parsed.seasons) &&
            sameName(parsed.subject_label, names.join(" vs ")) && (!present(parsed.player_name) || sameName(parsed.player_name, names[0])) &&
            !present(parsed.ranking) && !present(parsed.threshold) && !present(parsed.comparison) && !present(parsed.opponent_name) && !present(parsed.team_filter) &&
            (!internationalComparison ? !present(parsed.competition) : sameName(parsed.competition, draft.competition) && !present(parsed.team_name) && !present(parsed.player_name)) &&
            (!present(parsed.grain) || parsed.grain === "season") && (!present(parsed.aggregation) || parsed.aggregation === draft.aggregation);
          const scopeMatches = strictlyOnly(scope, ["domain", "seasons", "season_range", "team", "opponent", "competition", "coverage"]) && scope.domain === domain && sameYears(scope.seasons) &&
            !present(scope.team) && !present(scope.opponent) && (internationalComparison ? sameName(scope.competition, draft.competition) &&
              (scope.season_range == null || scope.season_range === `${draft.seasons[0]}–${draft.seasons[0]}`) : !present(scope.competition));
          const budget = result.query_budget;
          if (result.action !== "answer" || result.status !== "supported" || !planMatches || !parsedMatches || !scopeMatches || !evidenceOK ||
              budget?.maximum !== 3 || !Number.isInteger(budget.used) || budget.used < 0 || budget.used > 3) {
            status.textContent = canContinue() ? "The archive could not confirm all edited fields. No answer is shown; check the fields or edit the original question."
              : "The archive could not confirm all edited fields. No answer is shown; start a new query with these fields or a new question in the main form.";
            return;
          }
          onAnswer(continuing ? question : prefill.question, { ...result, parsed: { ...parsed, aggregation: draft.aggregation } });
          return;
        }
        const planSeasons = Array.isArray(draft.seasons)
          ? Array.isArray(step?.seasons) && JSON.stringify(step.seasons.map(String).sort()) === JSON.stringify([...years].sort())
          : step?.seasons?.kind === "all_available" && Object.keys(step.seasons).length === 1;
        const planMatches = step && (group ? strictlyOnly(step, ["shape", "entity", "measure", "seasons", "comparator", "threshold", "grain"]) : only(step, ["shape", "entity", "measure", "ranking", "seasons", "comparator", "threshold", "grain", "opponent", "competition"])) &&
          (group ? strictlyOnly(step.entity, ["type"]) && step.entity.type === "players" : only(step.entity, ["type", "name"]) && step.entity.type === subjectType && sameName(step.entity.name, v.subject)) &&
          step.shape === draft.shape && step.measure === draft.measure && planSeasons &&
          (count ? step.comparator === draft.comparator && step.threshold === draft.threshold && step.grain === (group ? "player_match" : "match") && !present(step.ranking)
            : step.ranking === draft.ranking && !present(step.comparator) && !present(step.threshold) && (!present(step.grain) || step.grain === "match")) &&
          (draft.opponent ? only(step.opponent, ["type", "name"]) && step.opponent.type === "team" && sameName(step.opponent.name, v.opponent) : !present(step.opponent)) &&
          sameName(step.competition, v.competition);
        const scope = result.scope;
        const groupScopeMatches = !group || (strictlyOnly(scope, ["domain", "seasons", "season_range", "team", "opponent", "competition", "coverage"]) &&
          scope.domain === domain && Array.isArray(scope.seasons) && JSON.stringify(scope.seasons.map(String).sort()) === JSON.stringify([...years].sort()) &&
          !present(scope.team) && !present(scope.opponent) && !present(scope.competition));
        if (result.action !== "answer" || result.status !== "supported" || !planMatches || !groupScopeMatches || parsed.intent_type !== (count ? "count" : "record") ||
            parsed.subject_type !== subjectType || (group ? present(parsed.player_name) || present(parsed.team_name) || present(parsed.ranking) || present(parsed.logic) : !sameName(parsed[subjectType === "player" ? "player_name" : "team_name"], v.subject)) ||
            parsed.stat !== v.measure || (!count && parsed.ranking !== v.ranking) ||
            (count && (parsed.comparison !== v.comparator || Number(parsed.threshold) !== Number(v.threshold) || parsed.threshold == null)) ||
            !actualSeasons.length || (years.length && JSON.stringify(actualSeasons) !== JSON.stringify([...years].sort())) ||
            !sameName(parsed.opponent_name, v.opponent) || !sameName(parsed.competition, v.competition) || present(parsed.team_filter) ||
            present(parsed.conditions) || present(parsed.aggregation) || present(parsed.season_window)) {
          status.textContent = canContinue() ? "The archive could not confirm all edited fields. No answer is shown; check the fields or edit the original question."
            : "The archive could not confirm all edited fields. No answer is shown; start a new query with these fields or a new question in the main form.";
          return;
        }
        onAnswer(continuing ? question : prefill.question, result);
      } catch (error) {
        status.textContent = isStale()
          ? "Fields changed while checking. Start a new query with these fields."
          : error.retryable ? error.message : continuing
            ? "This query can no longer continue. Start a new question in the main form or start a new query with these fields."
            : "The new query could not be completed. Check the fields and start a new query with these fields again.";
      } finally {
        running = false;
        button.disabled = freshButton.disabled = false;
      }
    };
    button.addEventListener("click", () => run(true));
    freshButton.addEventListener("click", () => run(false));
  }

  document.addEventListener("DOMContentLoaded", () => {
    initSiteModeNav();
    markCurrentNavLinks();
    initMobileNavigation();
    document.querySelectorAll(".stack-table").forEach((table) => {
      syncResponsiveTable(table);
    });
  });

  window.NetballStatsUI = Object.assign(
    {},
    window.NetballStatsUI || {},
    {
      addEditableHandoff,
      createAskContinuation,
      buildUrl,
      buildSurfaceCitationText,
      bindSurfaceCitationCopy,
      bindArchiveFilterRailOpen,
      clearEmptyTableState,
      clearStatusTimers,
      createStatPicker,
      cycleStatusBanner,
      debounce,
      fetchJson,
      postJson,
      formatPageTitle,
      getMeta,
      formatDate,
      formatNumber,
      formatStatAbbrev,
      formatStatLabel,
      STAT_LABEL_OVERRIDES,
      MATCH_DERIVED_TEAM_STATS,
      resolveChartsScriptUrl,
      getSiteMode,
      initSiteModeNav,
      unwrapValue,
      getThemePalette,
      getCheckedValues,
      markCurrentNavLinks,
      mapRouteAcrossModes,
      hasDirectCrossModeRoute,
      showStatusBanner,
      showElementLoadingStatus,
      showElementStatus,
      playerProfileUrl,
      renderCheckboxChoices,
      renderEmptyTableRow,
      renderArchiveFilterChips,
      renderSeasonCheckboxes,
      setCheckedValues,
      ensureChartsModule,
      setChartPlaceholder,
      statPrefersLowerValue,
      syncArchiveFilterRail,
      syncResponsiveTable,
      syncSiteModeNav,
      updateSurfaceCitation,
      SITE_BRAND
    }
  );
})();
