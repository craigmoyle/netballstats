# Canonical stat labels and aliases shared by the archive query, parser and Ask interpreters.
STAT_ALIAS_DEFINITIONS <- list(
  points = list(label = "Points", aliases = c("points", "point", "pts")),
  goals = list(label = "Goals", aliases = c("goals", "goal", "scored", "score", "scores", "scoring", "goal total", "goal totals")),
  goalAttempts = list(label = "Goal Attempts", aliases = c("goal attempts", "attempts", "shot attempts", "shots")),
  goalAssists = list(label = "Assists", aliases = c("assists", "assist", "goal assists", "goal assist", "goalassists", "ga")),
  feeds = list(label = "Feeds", aliases = c("feeds", "feed", "feeds into circle")),
  gain = list(label = "Gains", aliases = c("gains", "gain")),
  intercepts = list(label = "Intercepts", aliases = c("intercepts", "intercept", "interceptions", "interception", "int")),
  netPoints = list(label = "NetPoints", aliases = c("net points", "net point", "netpoints")),
  obstructionPenalties = list(label = "Obstructions", aliases = c("obstructions", "obstruction penalties", "obstruction penalty")),
  contactPenalties = list(label = "Contacts", aliases = c("contacts", "contact penalties", "contact penalty")),
  penalties = list(label = "Penalties", aliases = c("penalties", "penalty", "pen")),
  disposals = list(label = "Disposals", aliases = c("disposals", "disposal")),
  generalPlayTurnovers = list(label = "General Play Turnovers", aliases = c("general play turnovers", "general play turnover", "gpt", "turnovers")),
  unforcedTurnovers = list(label = "Unforced Turnovers", aliases = c("unforced turnovers", "unforced turnover", "uto")),
  pickups = list(label = "Pickups", aliases = c("pickups", "pickup")),
  centrePassReceives = list(label = "Centre Pass Receives", aliases = c("centre pass receives", "centre pass receive", "center pass receives")),
  deflections = list(label = "Deflections", aliases = c("deflections", "deflection")),
  rebounds = list(label = "Rebounds", aliases = c("rebounds", "rebound")),
  goal1 = list(label = "1 Point Goals", aliases = c("1 point goals", "one point goals", "1 point goal", "one point goal")),
  attempts1 = list(label = "1 Point Goal Attempts", aliases = c("1 point goal attempts", "one point goal attempts")),
  goal2 = list(label = "2 Point Goals", aliases = c("2 point goals", "two point goals", "2 point goal", "two point goal")),
  attempts2 = list(label = "2 Point Goal Attempts", aliases = c("2 point goal attempts", "two point goal attempts")),
  possessions = list(label = "Possessions", aliases = c("possessions", "possession")),
  wins = list(label = "Wins", aliases = c("wins", "win", "victories", "victory"), team_only = TRUE),
  losses = list(label = "Losses", aliases = c("losses", "loss", "defeats", "defeat"), team_only = TRUE),
  draws = list(label = "Draws", aliases = c("draws", "draw", "ties", "tie"), team_only = TRUE),
  pointsAgainst = list(
    label = "Points Against",
    aliases = c("points against", "points conceded", "conceded", "concede", "points allowed"),
    team_only = TRUE
  ),
  ladderPosition = list(
    label = "Ladder Position",
    aliases = c("ladder position", "ladder", "finish", "finished", "finishing position", "standing", "standings", "table position", "ladder finish"),
    team_only = TRUE
  )
)
