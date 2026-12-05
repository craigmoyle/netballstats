const PlayerShared = window.NetballPlayerShared;

function normaliseDomesticProfile(profile, helpers) {
  const seasons = (profile.season_summaries || []).map((summary) => ({
    season: Number(summary.season || 0),
    squadNames: summary.squad_names || [],
    games: Number(summary.matches_played || 0),
    stats: helpers.normaliseStatRows(summary.stats, {
      totalKey: "total_value",
      averageKey: "average_value",
      gamesKey: "matches_played",
      season: summary.season,
      legacyGoalAliases: true
    })
  }));
  const overview = profile.overview || {};
  return {
    playerId: profile.player?.player_id,
    name: profile.player?.canonical_name || profile.player?.player_name || "Unknown player",
    identity: profile.identity || {},
    overview: {
      firstSeason: overview.first_season,
      lastSeason: overview.last_season,
      seasons: overview.seasons_played || 0,
      teams: overview.teams_played || 0,
      games: overview.games_played || 0,
      squadNames: overview.squad_names || []
    },
    availableStats: profile.available_stats || [],
    careerStats: helpers.aggregateCareerStats(seasons),
    seasons
  };
}

PlayerShared.mountPlayerDossier({
  scope: "domestic",
  endpoint: "/player-profile",
  recordLabel: "Archive record",
  groupNoun: "clubs",
  groupLabel: "Clubs",
  loadingMessages: [
    "Loading player record…",
    "Loading career totals…",
    "Loading season splits…"
  ],
  loadedEvent: "player_profile_loaded",
  readyMessage: "Player profile ready.",
  errorMessage: "Unable to load the player profile.",
  normaliseProfile: normaliseDomesticProfile,
  buildNotes(profile, topCareerStat, { formatNumber, formatStatLabel }) {
    const peakSeason = profile.seasons.slice().sort((left, right) => Number(right.games) - Number(left.games))[0];
    return [
      peakSeason ? `Peak workload: ${formatNumber(peakSeason.games)} games in ${peakSeason.season}.` : "Peak workload unavailable.",
      topCareerStat ? `Signature total: ${formatNumber(topCareerStat.total)} ${formatStatLabel(topCareerStat.stat).toLowerCase()}.` : "Signature total unavailable.",
      profile.overview.squadNames.length ? `Club trail: ${profile.overview.squadNames.join(" / ")}.` : "Club trail unavailable."
    ];
  },
  telemetryProperties(profile, _rawProfile, bucketCount) {
    return {
      season_count_bucket: bucketCount(profile.overview.seasons, [0, 1, 2, 3, 5, 8, 12]),
      team_count_bucket: bucketCount(profile.overview.teams, [0, 1, 2, 3, 5]),
      stat_count_bucket: bucketCount(profile.availableStats.length, [0, 1, 3, 5, 10, 15, 20])
    };
  }
});
