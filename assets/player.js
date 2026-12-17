const PlayerShared = window.NetballPlayerShared;

function normaliseDomesticProfile(profile, helpers) {
  const seasons = (profile.season_summaries || []).map((summary) => ({
    season: Number(summary.season || 0),
    squadNames: summary.squad_names || [],
    games: summary.matches_played == null ? null : Number(summary.matches_played),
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
      seasons: overview.seasons_played ?? null,
      teams: overview.teams_played ?? null,
      games: overview.games_played ?? null,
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
  groupNoun: "club",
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
  buildNotes(profile, topCareerStat, { countLabel, formatNumber, formatStatLabel }) {
    const peakSeason = profile.seasons.filter((season) => season.games != null).sort((left, right) => Number(right.games) - Number(left.games))[0];
    return [
      peakSeason ? `Peak workload: ${countLabel(peakSeason.games, "game")} in ${peakSeason.season}.` : "Peak workload unavailable.",
      topCareerStat ? `Signature total: ${formatNumber(topCareerStat.total)} ${formatStatLabel(topCareerStat.stat).toLowerCase()}.` : "Signature total unavailable.",
      profile.overview.squadNames.length ? `Club trail: ${profile.overview.squadNames.join(" / ")}.` : "Club trail unavailable."
    ];
  },
  telemetryProperties(profile, _rawProfile, bucketCount) {
    return {
      season_count_bucket: bucketCount(profile.overview.seasons ?? undefined, [0, 1, 2, 3, 5, 8, 12]),
      team_count_bucket: bucketCount(profile.overview.teams ?? undefined, [0, 1, 2, 3, 5]),
      stat_count_bucket: bucketCount(profile.availableStats.length, [0, 1, 3, 5, 10, 15, 20])
    };
  }
});
