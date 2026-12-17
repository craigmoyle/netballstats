const PlayerShared = window.NetballPlayerShared;

function normaliseInternationalProfile(profile, helpers) {
  const statOrder = ["goals", "goalAttempts", ...helpers.PLAYER_STAT_ORDER];
  const seasonData = profile.stats?.seasons || {};
  const teamRows = profile.stats?.season_teams || [];
  const seasons = [...new Set([...Object.keys(seasonData), ...teamRows.map((entry) => entry.season)].map(Number))]
    .filter((season) => Number.isInteger(season) && season > 0)
    .sort((left, right) => right - left)
    .map((season) => {
      const rows = seasonData[season] || [];
      const teams = teamRows.filter((entry) => Number(entry.season) === season);
      const stats = helpers.normaliseStatRows(rows.filter((entry) => entry.total != null), {
        totalKey: "total",
        averageKey: "average",
        gamesKey: "games"
      });
      return {
        season,
        squadNames: [...new Set([...teams, ...rows].map((entry) => entry.squad_name).filter(Boolean))],
        games: teams.length ? (teams[0].season_games == null
          ? teams.reduce((sum, entry) => sum + Number(entry.games || 0), 0)
          : Number(teams[0].season_games)) :
          rows.length ? Math.max(...rows.map((entry) => Number(entry.games || 0))) : 0,
        stats
      };
    });
  const squadNames = [...new Set(seasons.flatMap((season) => season.squadNames))];
  const teamCount = teamRows.length && teamRows.every((entry) => entry.squad_id != null)
    ? new Set(teamRows.map((entry) => Number(entry.squad_id))).size : squadNames.length;
  const careerStats = statOrder
    .map((stat) => (profile.stats?.career || []).find((entry) => entry.stat === stat && entry.total != null))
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
      teams: teamCount,
      games: profile.stats?.games_played ?? null,
      squadNames
    },
    availableStats: profile.stats?.available || [],
    statOrder,
    careerStats,
    seasons
  };
}

PlayerShared.mountPlayerDossier({
  scope: "international",
  endpoint: "/international/player-profile",
  recordLabel: "International record",
  groupNoun: "team",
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
  buildNotes(profile, topCareerStat, { countLabel, formatNumber, formatStatLabel }) {
    return [
      profile.overview.games == null ? "Verified match count unavailable." : `${countLabel(profile.overview.games, "verified match", "verified matches")} in the international archive.`,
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
