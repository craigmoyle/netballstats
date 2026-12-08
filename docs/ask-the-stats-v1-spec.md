# Ask the Stats v1: archive research, bounded and evidence-first

**Status:** Partially implemented; v1 is complete only when the [finish line](#finish-line) acceptance criteria are met.

**Audience:** Curious netball fans.

**Archives:** Domestic Super Netball/ANZ and the separately routed international archive.

## Product promise

Ask a netball question in everyday language. Statsball will either answer from the archive and show the evidence, ask one focused clarification, open the relevant query builder with understood fields carried forward, or clearly say that the archive cannot answer it. It must never invent a result or present an unverified interpretation as fact.

## Confirmed decisions

1. “Past N years” means the latest N seasons available in the selected archive (and competition slice, if specified), not a calendar-date window. Show the exact seasons used.
2. A response may use **at most three SQL statements total**, including entity resolution. Cached, versioned metadata may be reused; hidden query fan-out does not count as one operation.
3. “Team score” means the final score on that match record. Use `matches.home_score` / `away_score` domestically and the corresponding columns in `international_matches` internationally. Do not reconstruct a team score by summing player rows. Super Netball scores already include two-point shots; international scores in the selected catalogues use one-point shots.
4. A player’s `netPoints` is a distinct Champion Data stat. “Player points” means the archive’s scoring measure, not `netPoints`.
5. If one clarification does not make the question executable within the supported shapes and three-statement budget, open the domain-appropriate builder. Carry forward every understood field and keep the original text editable in the UI.
6. Interpretation is welcome only when tied to returned data. No causal claims, predictions or freeform statistical claims without evidence.
7. Question text stays on the Stats VPS. Never send it to an external model, telemetry, normal logs or persisted storage.

## Request lifecycle

```text
question + route-selected archive
  -> local interpretation into a typed query plan
  -> validate names, stat, scope, seasons, bounds and operation budget
  -> answer directly, or ask one clarification
  -> if still out of scope: open builder with known fields prefilled
  -> run allow-listed, parameterized read queries
  -> render a concise answer, scope, evidence and qualified interpretation
```

### Outcomes

- **Answer:** All required fields are understood and the plan is within budget. The answer includes its structured interpretation and evidence rows.
- **Clarify:** Exactly one material ambiguity blocks a bounded query (for example, missing stat or which of two matching players). Ask one short, choice-oriented follow-up; do not run a broad query first.
- **Builder:** The user’s request is archiveable but still exceeds supported query shapes or the three-SQL-statement budget after clarification. Prefill recognized domain, entity, stat, seasons, comparator, threshold and ranking; show which fields remain unresolved. Never throw away the original question.
- **Unsupported:** The request is not answerable from these archives (prediction, causation, opinion, untracked data). Say why briefly and offer a nearby evidence-backed question where possible. Do not imply the builder can answer facts the database does not contain.

A clarification is a separate user turn, but the eventual answer remains capped at three SQL statements. The parser/compiler must not use a fourth query to resolve an ambiguity.

## Query plan and safety contract

The plan is an allow-listed typed structure, not SQL and not model-generated instructions. Initial operation families:

- `match_record`: highest/lowest team match score or player match stat, with entity, measure, seasons and optional competition/opponent filters.
- `threshold_count`: count distinct matches where one player/team match stat passes a strict comparator (`>`, `>=`, `<`, `<=`, `=`).
- `leaderboard`: top/bottom players or teams on one stat and stated scope.
- `comparison`: compare identified players/teams, retaining per-season or per-match supporting rows.
- `trend`: one entity/stat across requested seasons.
- `combination`: at most three explicitly named threshold conditions over the same match grain.
- `team_wins`: completed match records against an identified opponent.

The plan contains between one and three operations. Each operation is a parameterized, bounded read. Aggregate counts are computed in SQL before presentation limits; never count a truncated evidence list. Return at most 20 evidence rows per operation and label truncation. Enforce the existing request/body caps and database statement timeout. Public archive reads remain read-only.

Resolve entities and stats from the selected archive’s metadata/reference tables, preferring exact canonical names and explicit aliases. If multiple entities remain plausible, clarify; do not select whichever fuzzy match sorts first. Do not treat `goals`, player `points`, `netPoints`, and team match score as interchangeable.

## Answer contract

Every completed answer includes:

- a short templated headline grounded in the returned values;
- an interpretation summary (entity, measure, operation, comparator and ranking);
- exact seasons, competition and other filters used;
- denominator/sample size where relevant;
- source match rows or the top bounded evidence rows, linked to archive pages when available;
- an archive-coverage caveat for partial/selected international catalogues;
- an explicit no-results state distinct from unsupported, unavailable database, or missing coverage.

For example, the Diamonds high-score response says “highest recorded team match score,” gives the opponent/date/competition and exact season window, and notes that the result covers international fixtures present in Statsball’s selected catalogues. It does not claim an all-time world record.

Qualified interpretation may describe a directly computed comparison (“higher in 4 of 5 selected seasons”). It may not say why a team improved, infer causation, or describe a tiny sample as a trend. If the evidence does not establish the claim, return the facts and state that limitation.

## Builder handoff

The builder must display the original question and the interpreted chips/fields. It should preserve recognized entities, archive mode, stat, season window, threshold/comparator, ranking and competition filters. Each field remains editable. Unknown fields stay visibly unresolved; the builder must not silently substitute “all seasons,” “points,” or a different entity. Submission uses the same validated plan/executor and operation budget as natural language.

International currently has a simpler query screen than the domestic multi-step builder. V1 therefore needs an archive-aware builder surface (shared interaction, domain-specific options), not a link that loses the interpretation or routes to a domestic-only query.

## Privacy and model policy

V1 runs interpretation, name matching, planning, SQL and answer templating on the VPS. Raw questions are request input only: do not log/store them and do not send them to telemetry or a third-party model. Telemetry may retain approved low-cardinality outcome/shape labels and question length only. A future local model is a separate capacity/security decision; it must output the typed plan, pass the same validator and never execute its own SQL.

## Finish line

- Every corpus case in `scripts/fixtures/ask-stats-v1.jsonl` matches its expected outcome and canonical plan on the disposable PostgreSQL/browser CI fixture.
- The complete suite contains distinct question strings, not loop repetitions; reports exact counts by archive, outcome and query shape.
- All answer cases assert independently known fixture results plus evidence links/scope. Clarify cases assert that no query runs before clarification. Builder cases assert recognized fields survive handoff. Unsupported cases assert no archive answer is fabricated.
- Generated/external model suggestions, if ever evaluated, are compared against this same reviewed corpus; they do not weaken the contract.

## Open implementation detail

The product owner approved the three-statement cap. The exact client presentation of a multi-step plan is not fixed; proposed default: concise answer first, with an expandable “How we found this” showing the interpreted plan and evidence.