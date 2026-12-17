(function registerPlayerShared(global) {
  const SUPER_SHOT_START_SEASON = 2020;
  const PLAYER_STAT_ORDER = [
    "points",
    "netPoints",
    "intercepts",
    "obstructionPenalties",
    "contactPenalties",
    "generalPlayTurnovers",
    "unforcedTurnovers",
    "pickups",
    "gain",
    "centrePassReceives",
    "deflections",
    "rebounds",
    "goal1",
    "attempts1",
    "goal2",
    "attempts2",
    "feeds",
    "goalAssists"
  ];

  function roundStatValue(value) {
    return Math.round((Number(value) + Number.EPSILON) * 100) / 100;
  }

  function normaliseStatRows(rows, {
    totalKey = "total",
    averageKey = "average",
    gamesKey = "games",
    season = null,
    legacyGoalAliases = false
  } = {}) {
    const values = new Map((rows || []).map((entry) => [entry.stat, entry]));

    if (legacyGoalAliases && Number(season || 0) < SUPER_SHOT_START_SEASON) {
      if (!values.has("goal1") && values.has("goals")) {
        values.set("goal1", { ...values.get("goals"), stat: "goal1" });
      }
      if (!values.has("attempts1") && values.has("goalAttempts")) {
        values.set("attempts1", { ...values.get("goalAttempts"), stat: "attempts1" });
      }
    }

    return new Map([...values].map(([stat, entry]) => [stat, {
      stat,
      total: roundStatValue(entry[totalKey] || 0),
      average: entry[averageKey] == null ? null : roundStatValue(entry[averageKey]),
      games: Number(entry[gamesKey] || 0)
    }]));
  }

  function aggregateCareerStats(seasons) {
    const totals = new Map();

    for (const season of seasons || []) {
      for (const [stat, entry] of season.stats || []) {
        const current = totals.get(stat) || { stat, total: 0, games: 0 };
        current.total += Number(entry.total || 0);
        current.games += Number(entry.games || 0);
        totals.set(stat, current);
      }
    }

    return PLAYER_STAT_ORDER
      .map((stat) => totals.get(stat))
      .filter(Boolean)
      .map((entry) => ({
        stat: entry.stat,
        total: roundStatValue(entry.total),
        average: entry.games > 0 ? roundStatValue(entry.total / entry.games) : null,
        games: entry.games
      }));
  }

  function selectedSeasonStats(profile) {
    const available = new Set(profile.availableStats || []);
    for (const season of profile.seasons || []) {
      for (const stat of season.stats.keys()) available.add(stat);
    }
    return (profile.statOrder || PLAYER_STAT_ORDER).filter((stat) => available.has(stat));
  }

  function parsePlayerId(locationLike = global.location) {
    const url = new URL(locationLike.href || String(locationLike));
    const fromQuery = url.searchParams.get("player_id");
    if (fromQuery && /^\d+$/.test(fromQuery)) return Number(fromQuery);

    const segments = url.pathname.split("/").filter(Boolean);
    const playerIndex = segments.indexOf("player");
    const match = playerIndex >= 0 ? (segments[playerIndex + 1] || "").match(/^(\d+)/) : null;
    return match ? Number(match[1]) : NaN;
  }

  function mountPlayerDossier(config) {
    const ui = global.NetballStatsUI || {};
    const telemetry = global.NetballStatsTelemetry || {};
    const {
      buildSurfaceCitationText = () => "",
      bindSurfaceCitationCopy = () => {},
      fetchJson,
      formatNumber = (value) => `${value ?? "-"}`,
      formatStatAbbrev = (stat) => stat,
      formatStatLabel = (stat) => stat,
      formatPageTitle = (title) => title,
      showElementLoadingStatus = () => {},
      showElementStatus = () => {},
      syncResponsiveTable = () => {},
      updateSurfaceCitation = () => {}
    } = ui;
    const { bucketCount = () => "unknown", trackEvent = () => {} } = telemetry;
    const state = { metric: "total", profile: null, rawProfile: null };
    const elements = {
      playerStatus: document.getElementById("player-status"),
      playerHero: document.getElementById("player-hero"),
      playerName: document.getElementById("player-name"),
      playerSubtitle: document.getElementById("player-subtitle"),
      playerIntro: document.getElementById("player-intro"),
      playerSquads: document.getElementById("player-squads"),
      heroProfileBirthday: document.getElementById("hero-profile-birthday"),
      heroProfileBirthdayRow: document.getElementById("hero-profile-birthday-row"),
      heroProfileNationality: document.getElementById("hero-profile-nationality"),
      heroProfileNationalityRow: document.getElementById("hero-profile-nationality-row"),
      heroProfileDebutSeason: document.getElementById("hero-profile-debut-season"),
      heroProfileDebutRow: document.getElementById("hero-profile-debut-row"),
      summaryGames: document.getElementById("summary-games"),
      summarySeasons: document.getElementById("summary-seasons"),
      summaryTeams: document.getElementById("summary-teams"),
      summaryStats: document.getElementById("summary-stats"),
      summaryPrimary: document.getElementById("summary-primary"),
      playerSummaryBand: document.getElementById("player-summary-band"),
      playerDossierBody: document.getElementById("player-dossier-body"),
      careerStatsBody: document.getElementById("career-stats-body"),
      seasonTableCaption: document.getElementById("season-table-caption"),
      seasonStatsHead: document.getElementById("season-stats-head"),
      seasonStatsBody: document.getElementById("season-stats-body"),
      playerPillars: document.getElementById("player-pillars"),
      playerMarginalia: document.getElementById("player-marginalia"),
      seasonLedgerNotes: document.getElementById("season-ledger-notes"),
      metricButtons: Array.from(document.querySelectorAll("[data-metric]")),
      playerCitation: document.getElementById("player-citation"),
      playerCitationText: document.getElementById("player-citation-text"),
      playerCitationCopy: document.getElementById("player-citation-copy")
    };

    function seasonSpan(overview) {
      if (!overview.firstSeason || !overview.lastSeason) return "Season span unavailable";
      return String(overview.firstSeason) === String(overview.lastSeason)
        ? `${overview.firstSeason}`
        : `${overview.firstSeason}–${overview.lastSeason}`;
    }

    function countLabel(value, noun, plural = `${noun}s`) {
      return value == null ? `${noun} count unavailable` : `${formatNumber(value)} ${Number(value) === 1 ? noun : plural}`;
    }

    function showStatus(message, tone = "neutral", options = {}) {
      showElementStatus(elements.playerStatus, message, tone, options);
    }

    function createCell(text, label) {
      const cell = document.createElement("td");
      cell.textContent = text;
      if (label) cell.dataset.label = label;
      return cell;
    }

    function renderSquads(squadNames) {
      elements.playerSquads.replaceChildren();
      for (const squadName of squadNames || []) {
        const tag = document.createElement("span");
        tag.className = "tag";
        tag.textContent = squadName;
        elements.playerSquads.appendChild(tag);
      }
    }

    function renderCareerStats(careerStats) {
      elements.careerStatsBody.replaceChildren();
      if (!careerStats.length) {
        const row = document.createElement("tr");
        const cell = document.createElement("td");
        cell.colSpan = 4;
        cell.textContent = "No career stats for this player.";
        row.appendChild(cell);
        elements.careerStatsBody.appendChild(row);
      } else {
        for (const entry of careerStats) {
          const label = formatStatLabel(entry.stat);
          const row = document.createElement("tr");
          row.append(
            createCell(label, "Stat"),
            createCell(formatNumber(entry.total), "Total"),
            createCell(formatNumber(entry.average), "Avg/game"),
            createCell(formatNumber(entry.games), "Games")
          );
          elements.careerStatsBody.appendChild(row);
        }
      }
      syncResponsiveTable(elements.careerStatsBody.closest("table"));
    }

    function metricValue(entry) {
      if (!entry) return "-";
      return state.metric === "average" ? entry.average : entry.total;
    }

    function renderSeasonTable(profile) {
      const stats = selectedSeasonStats(profile);
      elements.seasonTableCaption.textContent = state.metric === "average"
        ? "Per-game averages for key stats."
        : "Season totals for key stats.";

      elements.seasonStatsHead.replaceChildren();
      for (const label of ["Season", config.groupLabel || "Clubs"]) {
        const cell = document.createElement("th");
        cell.scope = "col";
        cell.textContent = label;
        elements.seasonStatsHead.appendChild(cell);
      }
      for (const stat of [null, ...stats]) {
        const cell = document.createElement("th");
        cell.scope = "col";
        cell.className = "season-table__stat-head";
        cell.textContent = stat ? formatStatAbbrev(stat) : "Gms";
        cell.title = stat ? formatStatLabel(stat) : "Games";
        cell.setAttribute("aria-label", cell.title);
        elements.seasonStatsHead.appendChild(cell);
      }

      elements.seasonStatsBody.replaceChildren();
      if (!profile.seasons.length) {
        const row = document.createElement("tr");
        const cell = document.createElement("td");
        cell.colSpan = 3 + stats.length;
        cell.textContent = "No season summaries for this player.";
        row.appendChild(cell);
        elements.seasonStatsBody.appendChild(row);
        syncResponsiveTable(elements.seasonStatsBody.closest("table"));
        return;
      }

      for (const season of profile.seasons) {
        const row = document.createElement("tr");
        row.className = "season-table__row";
        row.append(
          createCell(`${season.season}`, "Season"),
          createCell((season.squadNames || []).join(" / ") || "-", config.groupLabel || "Clubs"),
          createCell(formatNumber(season.games), "Games")
        );
        for (const stat of stats) {
          row.appendChild(createCell(formatNumber(metricValue(season.stats.get(stat))), formatStatLabel(stat)));
        }
        elements.seasonStatsBody.appendChild(row);
      }
      syncResponsiveTable(elements.seasonStatsBody.closest("table"));
    }

    function renderHeroProfile(identity) {
      const fields = [
        { row: elements.heroProfileBirthdayRow, el: elements.heroProfileBirthday, value: identity.date_of_birth || null },
        { row: elements.heroProfileNationalityRow, el: elements.heroProfileNationality, value: identity.nationality || null },
        { row: elements.heroProfileDebutRow, el: elements.heroProfileDebutSeason, value: identity.debut_season != null ? String(identity.debut_season) : null }
      ];
      let visible = 0;
      for (const { row, el, value } of fields) {
        if (value && row && el) {
          el.textContent = value;
          row.hidden = false;
          visible += 1;
        } else if (row) {
          row.hidden = true;
        }
      }
      const aside = elements.heroProfileBirthday?.closest(".hero-aside");
      if (aside) aside.hidden = visible === 0;
    }

    function buildPillars(profile, topCareerStat) {
      const { overview } = profile;
      return [
        {
          label: "Career span",
          value: seasonSpan(overview),
          note: countLabel(overview.seasons, "season")
        },
        { label: "Games", value: formatNumber(overview.games), note: countLabel(overview.teams, config.groupNoun || "club") },
        {
          label: "Primary record",
          value: topCareerStat ? formatNumber(topCareerStat.total) : "Unavailable",
          note: topCareerStat ? formatStatLabel(topCareerStat.stat) : "No career stats available"
        },
        { label: "Latest season", value: overview.lastSeason ? `${overview.lastSeason}` : "Unavailable", note: overview.lastSeason ? "Archive dossier" : "No season data" }
      ];
    }

    function renderListItems(container, values, render) {
      container.replaceChildren();
      for (const value of values) container.appendChild(render(value));
    }

    function renderDossierPillars(profile, topCareerStat) {
      renderListItems(elements.playerPillars, buildPillars(profile, topCareerStat), (pillar) => {
        const article = document.createElement("article");
        article.className = "dossier-pillar";
        const label = document.createElement("span");
        label.className = "summary-card__label";
        label.textContent = pillar.label;
        const value = document.createElement("strong");
        value.className = "summary-card__value";
        value.textContent = pillar.value;
        const note = document.createElement("p");
        note.className = "muted";
        note.textContent = pillar.note;
        article.append(label, value, note);
        return article;
      });
    }

    function renderDossierNotes(profile, topCareerStat) {
      const notes = config.buildNotes(profile, topCareerStat, { countLabel, formatNumber, formatStatLabel });
      renderListItems(elements.playerMarginalia, notes, (noteText) => {
        const item = document.createElement("li");
        item.textContent = noteText;
        return item;
      });
    }

    function metricLabel() {
      return state.metric === "average" ? "Avg/game season ledger" : "Total season ledger";
    }

    function buildCitationText(profile = state.profile) {
      if (!profile) return "";
      const { overview } = profile;
      return buildSurfaceCitationText({
        scope: config.scope,
        segments: [
          `Player dossier: ${profile.name}`,
          `${seasonSpan(overview)} · ${countLabel(overview.games, "game")} · ${countLabel(overview.teams, config.groupNoun || "club")}`,
          overview.squadNames.length ? `${config.groupLabel || "Clubs"}: ${overview.squadNames.join(", ")}` : "",
          metricLabel()
        ]
      });
    }

    function renderCitation() {
      updateSurfaceCitation(
        elements.playerCitation,
        elements.playerCitationText,
        state.profile ? buildCitationText() : "",
        { visible: Boolean(state.profile) }
      );
    }

    function updateLedgerNotes() {
      elements.seasonLedgerNotes.textContent = state.metric === "average"
        ? "Per-game view keeps season shifts readable while the ledger preserves the full table."
        : `Use the ledger to scan peaks, ${config.groupNoun || "club"} changes, and long-run consistency.`;
    }

    function setMetric(nextMetric) {
      state.metric = nextMetric === "average" ? "average" : "total";
      for (const button of elements.metricButtons) {
        const active = button.dataset.metric === state.metric;
        button.classList.toggle("is-active", active);
        button.classList.toggle("button--ghost", !active);
        button.setAttribute("aria-pressed", `${active}`);
      }
      if (state.profile) {
        renderSeasonTable(state.profile);
        updateLedgerNotes();
        renderCitation();
      }
    }

    function renderProfile(profile) {
      state.profile = profile;
      const topCareerStat = profile.careerStats.slice().sort((left, right) => Number(right.total || 0) - Number(left.total || 0))[0];
      document.title = formatPageTitle(profile.name, config.scope);
      elements.playerHero.hidden = false;
      elements.playerName.textContent = profile.name;
      elements.playerSubtitle.textContent = `${config.recordLabel} ${profile.playerId ?? ""}`.trim();
      const { overview } = profile;
      const span = seasonSpan(overview);
      const counts = [countLabel(overview.games, "game"), countLabel(overview.seasons, "season"), countLabel(overview.teams, config.groupNoun || "club")];
      elements.playerIntro.textContent = overview.games == null || overview.seasons == null || overview.teams == null
        ? `${span} · ${counts.join(" · ")}.`
        : `${span === "Season span unavailable" ? span : `${span} dossier`} · ${counts[0]} across ${counts[1]} and ${counts[2]}.`;
      elements.summaryGames.textContent = formatNumber(profile.overview.games);
      elements.summarySeasons.textContent = formatNumber(profile.overview.seasons);
      elements.summaryTeams.textContent = formatNumber(profile.overview.teams);
      elements.summaryStats.textContent = formatNumber(profile.careerStats.length);
      elements.summaryPrimary.textContent = topCareerStat
        ? `${formatStatLabel(topCareerStat.stat)} · ${formatNumber(topCareerStat.total)}`
        : "No career stats available";
      elements.playerSummaryBand.hidden = false;
      elements.playerDossierBody.hidden = false;
      renderSquads(profile.overview.squadNames);
      renderHeroProfile(profile.identity || {});
      renderCareerStats(profile.careerStats);
      renderDossierPillars(profile, topCareerStat);
      renderDossierNotes(profile, topCareerStat);
      updateLedgerNotes();
      renderSeasonTable(profile);
      renderCitation();
    }

    async function initialise() {
      const playerId = parsePlayerId(global.location);
      if (!Number.isFinite(playerId)) {
        showStatus("No player ID was found in the page URL.", "error");
        return;
      }
      showElementLoadingStatus(elements.playerStatus, config.loadingMessages, "Loading profile");
      try {
        const rawProfile = await fetchJson(config.endpoint, { player_id: playerId });
        const profile = config.normaliseProfile(rawProfile, {
          aggregateCareerStats,
          normaliseStatRows,
          PLAYER_STAT_ORDER
        });
        state.rawProfile = rawProfile;
        renderProfile(profile);
        trackEvent(config.loadedEvent, {
          metric: state.metric,
          ...config.telemetryProperties(profile, rawProfile, bucketCount)
        });
        showStatus(config.readyMessage, "success", { kicker: "Ready", autoHideMs: 2200 });
      } catch (error) {
        showStatus(error.message || config.errorMessage, "error", { kicker: "Profile unavailable" });
      }
    }

    for (const button of elements.metricButtons) {
      button.addEventListener("click", () => setMetric(button.dataset.metric || "total"));
    }
    bindSurfaceCitationCopy(elements.playerCitationCopy, () => buildCitationText(), {
      onSuccess: () => showStatus("Citation copied.", "success", { autoHideMs: 2000 }),
      onError: () => showStatus("Couldn't copy citation.", "error", { kicker: "Copy failed" })
    });
    initialise();
  }

  global.NetballPlayerShared = Object.freeze({
    PLAYER_STAT_ORDER,
    aggregateCareerStats,
    mountPlayerDossier,
    normaliseStatRows,
    parsePlayerId,
    selectedSeasonStats
  });
})(window);
