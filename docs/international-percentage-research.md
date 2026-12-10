# International team conversion percentages: source research

Checked 9 December 2026. **No complete official formula was found** for any of the three feed fields. The names and examples below are evidence, not proof of a numerator, denominator or event-coding rule. Do not reconstruct these rates or treat an observed correlation as their definition.

## What Champion Data publishes

Champion Data's [netball statistic dictionary](https://mc.championdata.com/global/settings/netball_statistic_definitions.json) gives these names and types, but no `compoundStats` formula for these three conversion rates:

| Feed field | Official dictionary name | Related count label | Unresolved |
| --- | --- | --- | --- |
| `centrePassToGoalPerc` | Centre Pass to Goal Rate % (`float`) | `goalsFromCentrePass`: Goals Converted from Centre Pass | Exact numerator and which centre passes count in the denominator; treatment of unfinished possessions and turnovers. |
| `gainToGoalPerc` | Gain to Goal Rate % (`float`) | `goalsFromGain`: Goals Converted from Gain; `gain`: Gain | Exact numerator and denominator, including which events qualify as a gain and when a goal is attributed to it. |
| `turnoverToGoalPerc` | Turnover to Goal Rate % (`int`) | `goalsFromTurnovers`: Goals Converted from Turnovers; its short name is **Goals from Unforced Turnovers** | Whether the numerator is that count and whether the denominator is all turnovers, unforced turnovers, the opponent's turnovers, or another opportunity count. The short label alone does not establish the rate's formula. |

Separately, the dictionary defines `goalShootingPercentage` (Goal Shooting %) as a calculated compound statistic, with the exact `compoundStats` formula `([goals]/[goalAttempts])*100` (100 × goals ÷ goal attempts). This is goal shooting, a different metric from the three conversion fields above. The formula does not specify rounding or zero-denominator and missing-value handling.

The same dictionary labels `timeInPossession` **Time in Possession %** and `missedShotConversion` **Missed Shot Conversion %**. Neither is an additive count; their field names alone do not disclose the required pooling denominators.

The related count labels suggest possible inputs, but the dictionary does not explicitly connect them to the rate calculations. In particular, `centrePassReceives` is labelled Centre Pass Receives, not total centre passes; it must not be assumed to be the denominator. The dictionary also does not specify how multiple changes of possession, restarts, period boundaries or subsequent goals affect attribution. Its type declarations are not a precision or missing-value contract.

## Unofficial proposals and consensus evidence

The user supplied these **unofficial proposals**, not verified Champion Data definitions:

- Centre-pass conversion: 100 × goals from own centre passes ÷ own centre passes taken.
- Gain conversion: 100 × goals from defensive gains ÷ total gains.

The [netball video analysis consensus paper](https://doi.org/10.1136/bjsports-2022-106187) says Champion Data supplied commercially used descriptors and definitions for the framework developed through a Delphi consensus (p. 6). Its technical definitions (p. 12) distinguish a centre pass, a restart, from the player receiving it; they also distinguish an unforced turnover, an error or infringement causing a restart, from a general-play turnover, where play continues. The paper does **not** state either proposed conversion formula or define the feed's `gain` key. Consensus terminology is not proof of feed attribution or denominators.

`centrePassReceives` is not a verified count of centre passes taken. The two sampled full feeds linked below contain no direct team centre-pass count in their match or period team stats, so they do not establish the proposed denominator.

A live read-only archive audit on 10 December 2026 (UTC) found 52 of 2,032 paired, verified completed team-match rows had `goalsFromGain > gain`; two of the 2,032 had `gain = 0`. Pairs require both counts to be recorded. An absent field and a recorded zero are distinct observations; neither establishes that a statistic was unavailable or uncollected. A zero denominator makes the proposed ratio undefined.

For an independently checked source example, the [2015 Uganda–Zambia fixture](https://mc.championdata.com/data/9623/fixture.json) records a complete match, and its [official match feed](https://mc.championdata.com/data/9623/96230103.json) gives Uganda `goalsFromGain: 12`, `gain: 10` and no `gainToGoalPerc` field. The naïve feed-key ratio is 120%; it is not a probability, nor proof that those feed keys implement the proposal. Do not silently clamp or drop such values. The absent percentage does not establish why it is absent.

## Public match stream and centre passes

**Observed:** The completed [2015](https://mc.championdata.com/data/9623/96230103.json), [2017](https://mc.championdata.com/data/10200/102000101.json), [2023](https://mc.championdata.com/data/12117/121170102.json), [2025](https://mc.championdata.com/data/12908/129080101.json) and [2026 SSN](https://mc.championdata.com/data/12949/129490101.json) match JSONs have only `goal`, `miss`, `2pt Goal` or `2pt Miss` event names in `matchStats.scoreFlow.score`, not centre-pass events. Their `matchInfo` fields do not identify the first or next centre-pass team. They contain team aggregates `centrePassReceives` and `goalsFromCentrePass`; the 2025 and 2026 examples also contain one `lastCentrePass` string per team. Its exact semantics are not documented here, and it is not a centre-pass event history.

Champion Data's [application code](https://mc.championdata.com/global/scripts/com.istats.application.js) loads `/data/{competition}/{match}.json`, and its [netball data model](https://mc.championdata.com/global/scripts/com.champion.dataModel.netball.js) reads `matchStats.scoreFlow.score` in `getScoreFlow`. A read-only Playwright capture on 10 December 2026 of the completed [2026 public match centre](https://mc.championdata.com/netball_aus/?competitionid=12949&matchid=129490101) loaded the fixture, match JSON, settings, definitions and competition catalogue, with no additional XHR/fetch or WebSocket observed. This does not establish what in-progress matches or licensed/private feeds provide, or rule out other feeds.

**Implication:** These observations do not provide a reliable centre-pass sequence or denominator. In the 2017 feed, Australia has `goalsFromCentrePass: 41`, `centrePassReceives: 51` and `centrePassToGoalPerc: 75`; 41/51 is 80.39%, so receives cannot safely substitute for passes taken or explain the reported rate. The [domestic refresh](../scripts/build_database.R) stores score-flow events in `score_flow_events`, not a separate centre-pass history; the [international refresh](../scripts/build_international_database.R) does not publish `scoreFlow`, although raw payload caches may exist.

### What `lastCentrePass` can tell us

Champion Data's [dictionary](https://mc.championdata.com/global/settings/netball_statistic_definitions.json) names `lastCentrePass` **Last Centre Pass**, code `LCP`, type `string`, without a prose definition. Its [UI settings](https://mc.championdata.com/netball_aus/settings/application_settings.json) list it under TEAM STATS, and the [team-stat builder](https://mc.championdata.com/global/scripts/builders/com.istats.objectBuilders.base.js) displays the team string without time conversion.

In a fresh read-only check of the [2026 match feed](https://mc.championdata.com/data/12949/129490101.json), GIANTS Netball's value was `Q4 14:19` and Melbourne Mavericks' was `Q4 14:56`; the numerically preceding recorded goals were at `Q4 14:15` and `Q4 14:53`, respectively. Across the first 15 completed matches in the [fixture](https://mc.championdata.com/data/12949/fixture.json), all 30 team snapshot strings had a numerically preceding same-quarter goal 2–9 seconds earlier. This supports, but does not prove, that the string is the latest centre-pass time for that team. The exact event, clock convention, correction/update semantics and period handling are not officially documented by these sources.

It is one last-value snapshot, not a count or historical event stream; the 2017 and 2023 sample feeds above lack it. The [public match-centre app](https://mc.championdata.com/global/scripts/com.istats.application.js) refreshes match JSON every 2500 ms when incomplete. Polling snapshots could support exploratory future collection, but may miss events, corrections or availability gaps and cannot backfill past passes without another source; it is not a reliable source of exact counts. Statsball does not persist this string in its numeric international team stat table, though raw caches may hold it.

## Archive checks

A read-only check on 9 December 2026 found 2,186 verified team-match rows across 1,093 completed matches with both `goals` and `goalAttempts`, a positive denominator and `0 ≤ goals ≤ goalAttempts`; none of those rows had missing or zero attempts. This is coverage at that time, not a guarantee about future refreshes. The [2025 National Netball League final feed](https://mc.championdata.com/data/12908/129080101.json) records 41 goals from 45 attempts for Central Manawa and 41 from 48 for Mainland: their pooled two-team rate is 82/93, or 88.17%. The match scores were 44 and 48 points, respectively; goals and points are not interchangeable.

For `gainToGoalPerc`, 234 of 1,412 verified team-match rows disagreed with the candidate `round(100 × goalsFromGain / gain)`; all 234 reported zero. This does not establish whether zero means missing or whether the candidate formula is wrong.

The [2017 Quad Series match feed, Australia–New Zealand](https://mc.championdata.com/data/10200/102000101.json) and [2023 Quad Series final feed, Australia–New Zealand](https://mc.championdata.com/data/12117/121170102.json) contain the three fields in both `matchStats.teamStats.team` and `matchStats.teamPeriodStats.team`, alongside the related counts. The [competition catalogue](https://mc.championdata.com/data/competitions.json) identifies the competitions and seasons. Champion Data's [data model](https://mc.championdata.com/global/scripts/com.champion.dataModel.base.js), `getTeamData`, selects match or period team data according to the filter; this is not a specification for aggregating rates across matches or seasons.

## Rounding, zero and missing values

- The two example feeds report integer-valued rates. This does **not** establish the feed's calculation precision, rounding method, tie rule, or whether the underlying rate was rounded before publication. Champion Data's [team-stat display builder](https://mc.championdata.com/global/scripts/builders/com.istats.objectBuilders.base.js), `Builder_TeamStats.build`, reads non-compound fields from team data and applies JavaScript `Math.round` to fields declared `float`; the dictionary declares `turnoverToGoalPerc` as `int`. This is a particular UI's display behaviour, not proof of how the feed produced its values or how every display rounds.
- In the [2017 Australia–New Zealand feed](https://mc.championdata.com/data/10200/102000101.json), New Zealand's second-period `gain`, `goalsFromGain`, and `gainToGoalPerc` are all `0`. In [South Africa–Australia, 2017](https://mc.championdata.com/data/10200/102000102.json), South Africa's fourth period has `gain: 1`, `goalsFromGain: 0`, and `gainToGoalPerc: 0`. These are observations, not a general rule for zero denominators or missing data.
- In the first 2017 match, Australia's match-level `turnoverToGoalPerc` is `0` while `goalsFromTurnovers` is `9`; in the 2023 final they are `80` and `8`, respectively. The feed alone does not explain the 2017 zero, establish whether a value was unavailable, or prove a formula for either season.
- No official rule was found distinguishing an absent field, `null`, an unavailable or uncollected statistic, a zero denominator, and a genuine 0% conversion. Preserve those distinctions where present; do not assume every zero means a measured failure or that missing means zero.

## Remaining evidence needed

Obtain Champion Data's international collection specification or confirmation from the provider for each numerator and denominator, attribution boundaries, historical/version differences, full-precision and rounding rules, and zero/missing-value encoding. Until then, retain source match-level percentages as reported; do not sum them or infer a season rate from them without an independently specified aggregation rule and its inputs. These public feeds and client code can change, so the examples describe the responses checked above.
