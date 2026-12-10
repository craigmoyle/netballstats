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
