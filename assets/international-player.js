const PlayerShared = window.NetballPlayerShared;

function normaliseInternationalProfile(profile, helpers) {
  const seasonData = profile.stats?.seasons || {};
  const seasons = Object.keys(seasonData)
    .map(Number)
    .filter(Number.isFinite)
    .sort((left, right) => right - left)
    .map((season) => {
      const rows = seasonData[season] || [];
      const stats = helpers.normaliseStatRows(rows, {
        totalKey: "total",
        averageKey: "average",
        gamesKey: "games"
      });
      return {
        season,
        squadNames: [...new Set(rows.map((entry) => entry.squad_name).filter(Boolean))],
        games: rows.length ? Math.max(...rows.map((entry) => Number(entry.games || 0))) : 0,
        stats
      };
    });
  const squadNames = [...new Set(seasons.flatMap((season) => season.squadNames))];
  const careerStats = helpers.PLAYER_STAT_ORDER
    .map((stat) => (profile.stats?.career || []).find((entry) => entry.stat === stat))
    .filter(Boolean)
    .map((entry) => ({
      stat: entry.stat,
      total: Number(entry.total || 0),
      average: entry.average == null ? null : Number(entry.average),
      games: Number(entry.games || 0)
    }));

  return {
    playerId: profile.player?.player_id,
    name: profile.player?.canonical_name || profile.player?.player_name || "Unknown player",
    identity: profile.identity || {},
    overview: {
      firstSeason: seasons.length ? Math.min(...seasons.map((season) => season.season)) : null,
      lastSeason: seasons.length ? Math.max(...seasons.map((season) => season.season)) : null,
      seasons: seasons.length,
      teams: squadNames.length,
      games: profile.stats?.games_played || 0,
      squadNames
    },
    availableStats: profile.stats?.available || [],
    careerStats,
    seasons
  };
}

PlayerShared.mountPlayerDossier({
  scope: "international",
  endpoint: "/international/player-profile",
  recordLabel: "International record",
  groupNoun: "teams",
  groupLabel: "Teams",
  loadingMessages: [
    "Loading international player record…",
    "Loading career totals…",
    "Loading season splits…"
  ],
  loadedEvent: "international_player_profile_loaded",
  readyMessage: "International player profile ready.",
  errorMessage: "Unable to load the international player profile.",
  normaliseProfile: normaliseInternationalProfile,
  buildNotes(profile, topCareerStat, { formatNumber, formatStatLabel }) {
    return [
      `International career with ${formatNumber(profile.overview.games)} matches played.`,
      topCareerStat ? `Signature total: ${formatNumber(topCareerStat.total)} ${formatStatLabel(topCareerStat.stat).toLowerCase()}.` : "Signature total unavailable.",
      profile.overview.squadNames.length ? `Represented: ${profile.overview.squadNames.join(" / ")}.` : "Teams represented unavailable."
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
