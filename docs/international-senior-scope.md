# International senior women's national scope

## Contract

`source("R/international_scope.R")` defines:

- `international_public_matches_sql(alias = "m")`
- `international_public_nations_sql(alias = "n")`
- `international_public_teams_sql(alias = "t")`
- `international_public_players_sql(alias = "p")`

Each returns a SQLite/PostgreSQL `(<select>) alias` relation. Matches retain all raw columns and add `scope_home_id`, `scope_home_nation`, `scope_away_id` and `scope_away_nation`; these identify the exact mapped fixture sides. Players retain their raw columns. Teams expose canonical `squad_id`, `squad_name`, `squad_nickname` and `squad_code` only. Aliases must be simple unquoted SQL identifiers. These fragments do not add an Ask database round trip. Missing schema raises an error, not an unrestricted fallback.

A fixture is eligible only when **both** `(application_source, squad_id, squad_name)` identities match the curated mapping exactly and the mapped nations differ. Neither match status nor statistics provenance is inferred by this relation: callers must still require completed matches where appropriate and apply all existing statistics-source and positive-participation checks. Fixture visibility is not statistics verification.

Metadata counts observed mapped nations. Team identities use the permanently pinned canonical ID and display name for each observed nation, even when only a different source ID is observed. Consumers must use the scoped IDs to aggregate national results while joining raw statistics and participation using the original fixture IDs.

The 13 December 2026 archive snapshot contained 184 eligible World Cup fixtures without a recorded competition name: `nwc2015` (64 matches), `nwc2019` (60) and `nwc2023` (60), each with 16 teams. World Netball's [Netball World Cup page](https://netball.sport/events-and-results/netball-world-cup/) lists 16-team editions in Sydney 2015, Liverpool 2019 and Cape Town 2023, and each source's last fixture matches its recorded final (2015 Australia 58-55 New Zealand, 2019 New Zealand 52-51 Australia, 2023 Australia 61-45 England). They are named from `config/international-source-competition-names.csv` ("Netball World Cup 2015", "Netball World Cup 2019", "Netball World Cup 2023"), a reviewed mapping keyed by `application_source` with an evidence URL and review date. The build applies it only where the source supplied no name; a name from Champion Data always wins, and an unmapped source stays unnamed. Add a row only after reconciling the source against an independent record; never infer a name from season, team or date.

Match `129690101` is excluded from Test results and statistics but retained in the raw archive: Netball New Zealand describes the [2025 series decider](https://www.silverferns.co.nz/silver-ferns/news/latest-news/gallant-silver-ferns-pipped-at-the-post-in-series-decider.html) as two seven-minute halves played after the fourth Test, and [Netball Australia](https://netball.com.au/news/diamonds-claim-constellation-cup) distinguishes that Test from the subsequent decider. Their reports and Champion Data identify the fourth Test as 62–57 and the separate decider as 11–12. The sources do not establish how decider events should affect official player career totals; do not merge them into the Test.

Teams contain one row per observed nation, independent of the raw team directory. Nicknames and codes are explicitly safe aliases for Australia (Diamonds/AUS), New Zealand (Silver Ferns/NZL) and England (Vitality Roses/ENG); other nations have null aliases. Unreviewed directory names cannot leak through this relation. Raw fixture names remain available from the match relation.

Players must have a participation/roster row for an eligible completed match, matching player, match, season and one of its sides, with `player_stats_source = 'playerStats'`. Zero-minute listed reserves are included in the directory. This is **not** evidence of an appearance: every actual appearance/statistic query must separately require positive minutes or quarters and the existing statistic provenance checks. The player's current directory squad is not evidence of historical membership. Null, unverified, wrong-source and mismatched participation never qualify. IDs are assumed unique within the existing raw archive; these relations cannot repair source collisions in that archive.

These relations restrict application queries, not database access controls: raw archive tables remain available to the existing read-only API role. Every public API, Ask catalogue, evidence, continuation and metadata path must consistently use the scope relations and retain the existing three-query Ask budget. Integration, missing-table failure behavior and caching are owned by the runtime changes; this migration alone does not make an older API scoped.

## Curated identities and review

`config/international-senior-national-sides.csv` contains the exact observed national identities from the read-only `/tmp/netball-int-sides.tsv` audit (SHA-256 `7757b3318a82a4a831836532f9369f9d1df2e9748a7a15a1021b27ed3e676c24`), with nations explicitly assigned. The file is pipe-separated source, ID, fixture name and occurrence count; the count is not a classification. It includes the World Cup sources and the observed national aliases for Australia, England, New Zealand, South Africa and Uganda. Schools, clubs, men's, underage, A, First Nations, mixed and invitational sides are not mapped. Names and IDs are not normalized, inferred across sources, or promoted from player/team statistics. The CSV deliberately has no fixture/test IDs.

**Release gate:** the audit is an identity inventory, not independent proof of age/sex or identity uniqueness in every competition. Before cutover, the operator must review the source competition/fixture context for every mapped tuple, especially any reused ID/name, and confirm each always denotes a senior women's national side. If the provider reuses an identical source/ID/name for another category, this mapping cannot distinguish it: do not publish those fixtures until a separately audited match-level discriminator is implemented. Unknown or renamed national aliases are omitted until explicitly reviewed and added. The same-nation rule intentionally excludes national sides playing each other under different aliases. Dataset coverage will therefore be incomplete.

For every addition, check the exact tuple against read-only source fixtures and official competition/team context; review the nation, canonical ID and display name and update the tracked CSV through review. The initial 74 rows pin the lowest existing mapped raw ID for each nation; these IDs are permanent and must not change when a lower ID is later discovered. Australia displays as `Australian Diamonds`, New Zealand as `New Zealand`, England as `England`, and the others use the nation name. Each nation has exactly one positive canonical ID and display name, its ID must occur among its mapped squads, and no raw ID may represent different nations across sources. Never copy unknown identities wholesale or infer a nation from an ID or name. The migration validates those invariants, rejects duplicate identities, invalid IDs and unreviewed existing rows, and never silently overwrites or removes a classification or changes its pinned identity.

## Migration and operational cutover

The legacy four-column mapping has not been deployed and is **not** upgraded or backfilled. A legacy table fails closed with an explicit error and the transaction leaves it untouched. Bootstrap only into a clean database without that table; do not drop or rewrite a database to force a migration. Any unexpected existing legacy table requires operator investigation and a separately reviewed plan.

The migration is not run by a refresh or by importing the file. From the repository root, an authorized database owner may run:

```sh
Rscript scripts/test_international_scope.R
# After independent review and backup, using the normal owner NETBALL_STATS_DB_* settings:
NETBALL_STATS_API_DB_USERNAME=netballstats_api Rscript scripts/migrate_international_scope.R --apply
```

The CLI uses `R/database.R` connection settings and PostgreSQL only. It needs DBI, RPostgres, openssl, permission to create tables, update Ask generations, lock and manage grants. The test uses an in-memory SQLite database and RSQLite. There is no automatic production write in this repository change.

The transaction serializes concurrent migrations, creates `public_senior_womens_national_sides` and `international_scope_policy_state`, validates all existing classifications, inserts only reviewed missing tuples, and fingerprints the exact policy source and CSV. On a first publication, mapping addition or fingerprint change, it advances the international Ask generation in the **same transaction** using `advance_ask_stats_version()`. An identical rerun does not advance it. The fingerprint includes comments/formatting, so non-semantic file changes may conservatively advance it too. Deploy the exact fingerprinted files together; rerun the migration for **every** policy file or mapping change before exposing the new API. Other semantic changes outside these two files must independently advance the international generation in their own atomic publication. Never modify mapping or state out of band: doing so bypasses invalidation. The migration leaves raw archive and provenance rows untouched.

On PostgreSQL it revokes PUBLIC and direct API privileges on the mapping and policy state, grants the API SELECT only on the mapping, and verifies effective API permissions. It also protects Ask version history and grants only SELECT on current Ask versions, including when those tables are newly created. Inherited role privileges or API ownership cause an abort. Audit other roles, memberships, default privileges and ownership separately; this script does not revoke grants to unrelated roles. The refresh owner must retain the necessary permissions. The policy state is private to the owner.

1. Take and verify a restorable PostgreSQL backup, including raw archive, mapping, state and Ask generation/history, and record the deployed application revision and grants. Audit the CSV and run the test suite against a disposable database; test effective privileges with the real role memberships.
2. Stage the reviewed merged source read-only on the VPS. Mask and stop both refresh timers, wait for in-flight jobs under the refresh lock, and prohibit manual writers. Stop **both** `stats-web` and `stats-api` before migration: the old API is unscoped and must not serve during cutover. Confirm neither container is running.
3. Run the migration under the owner role using the exact staged source. For example, with `REVIEWED_SOURCE` set to the absolute staged checkout, and from `deploy/vps`:

   ```sh
   sudo docker compose --env-file /opt/netball/stats.env -f compose.yaml --profile jobs run --rm --no-deps -T \
     --workdir /scope-source --entrypoint Rscript --volume "$REVIEWED_SOURCE:/scope-source:ro" \
     stats-full-refresh --vanilla scripts/migrate_international_scope.R --apply
   ```

   Verify the API role can select the mapping but cannot write it or read state/history. The migration advances the international generation atomically with the policy, invalidating saved continuations. If the client loses its connection during commit, leave services stopped and inspect the database before retrying.
4. Run the protected production workflow `check`, then `deploy`, on the same reviewed commit. Both now require the exact staged policy and mapping to match the owner-only database state; the API must pass `/ready` before the web is started. On failure, rollback is allowed only to a scope-aware image with the same international scope policy fingerprint. An incompatible or unavailable rollback leaves both services stopped for manual recovery. Smoke-test metadata, match results, profiles, Ask evidence and exclusions, and confirm the scoped API and writer image are healthy before unmasking and restarting both timers.
5. For rollback, stop public traffic and coordinate writers. Prefer deploying a corrected scoped policy and rerunning migration, retaining the generation history. If restoring a database backup, restore it only under an operator-approved recovery plan, verify its grants and data, then publish a **fresh** international generation transactionally before reopening traffic; never restore an old continuation token as current. Do not roll back to an unscoped runtime while claiming this policy is active.

A classification or pinned canonical identity that must be removed or changed needs a separately reviewed, operator-controlled transaction that archives the prior mapping, makes the correction and advances the generation atomically; this append-only migration deliberately refuses to perform that destructive change. Reconcile the tracked CSV and policy fingerprint in the same controlled cutover. Keep the raw archive and its provenance unchanged. Review backups and rollback permissions rather than deleting or rewriting raw fixtures.
