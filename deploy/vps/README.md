# Netball Stats on the VPS

Stats runs at `https://statsball.net` from this directory. It is deployed separately from Trials: its own Compose project (`netball-stats`), its own images, its own env file and its own systemd timers. The shared PostgreSQL and TLS edge come from the `netball-vps` platform repo, which must be running first.

## Host layout

- `/opt/netball/netballstats` – checkout of `main`
- `/opt/netball/stats.env` – Stats secrets (mode `0600`, root-only); template in `stats.env.example`
- `/opt/netball/reports` – weekly telemetry reports
- `/opt/netball/cache/stats-refresh` – verified historical match-payload cache for incremental full refreshes
- `/opt/netball/cache/stats-international-refresh` – interrupt-resumable international source cache

## Deploy

Use the protected GitHub `production` environment for the recovery-safe path. Run **Deploy Stats Production** from `main`: choose `check` for a non-mutating VPS preflight, then `deploy` to archive the previous checkout, recreate `/opt/netball/stats.env`, and roll the release. GitHub holds the deployment-only SSH key, pinned host key and all Stats role secrets.

The Stats deployment key must use a forced command for `github-deploy-receiver.sh`. It must not permit an interactive shell or arbitrary commands. The receiver validates the archive, stages source under `/tmp`, and performs only a preflight or the Stats deploy path.

Required GitHub production variables: `STATS_PRIMARY_DOMAIN`, `VPS_HOST`, `VPS_SSH_USER`.

Required GitHub production secrets: `VPS_HOST_KEY`, `VPS_SSH_PRIVATE_KEY`, `POSTGRES_ADMIN_PASSWORD`, `STATS_DB_OWNER_PASSWORD`, `STATS_API_DB_PASSWORD`, `STATS_TELEMETRY_WRITER_PASSWORD`, `STATS_TELEMETRY_REPORT_PASSWORD`.

Deploy only from merged `main`:

```sh
cd /opt/netball/netballstats/deploy/vps
sudo ./deploy.sh
```

`deploy.sh` refuses dirty or unmerged working trees, validates the env file, Compose config, Docker daemon and external networks, then builds `stats-api` and `stats-web` under a unique commit-based image tag. It recreates each service, waits for its Docker health check, and rolls back to the exact previous image IDs if the new release fails. Failed builds do not touch the running containers. After a healthy rollout, the `:vps` aliases are updated for compatibility with the scheduled job services, and the systemd units are installed.

From the repository root, run the mocked deployment shell tests without contacting the VPS or Docker daemon:

```sh
./scripts/test_vps_deploy.sh
```

The CI receiver keeps the previous source in a dated `/opt/netball/netballstats-pre-…` directory. The deployment script rolls running containers back to their exact previous image IDs on health failure, and restores systemd unit changes if post-build installation fails. The public release remains restart-gated, not zero-downtime. `stats-api` and `stats-web` use fixed IPs on shared platform networks, so they cannot run old and new copies side by side. The shared platform edge must support release-aware blue/green routing, or equivalent parallel service names and fixed addresses, before zero-downtime deployment is feasible. Do not attempt to simulate that by changing the live edge or network setup.

## Request path

Client → edge (TLS, `netball-vps`) → `stats-web` (static files, headers, API proxy) → `stats-api`. `stats-web` trusts only the edge subnet (`172.30.50.0/24`) and forwards the real client IP to the API, which trusts only `stats-web` (`172.30.10.2`).

## Jobs and timers

- `netball-stats-full` (weekly) and `netball-stats-international` rebuild the archive with `stats-full-refresh` and `stats-international-refresh`. They share a lock.
- Historical domestic payloads are read from the private cache; the current season is always fetched again. International cache files for the current season are reused only after an interrupted job and removed after a completed run. Set `NETBALL_STATS_REFRESH_FORCE=true` on a manual job to discard both caches and fetch every source row.
- A completed international fixture whose match payload is still `postmatch` keeps its existing legacy stats without provenance markers. Ask the Stats excludes those stats; the snapshot is not cached, and a previously verified match cannot be downgraded. The refresh defaults to a five-minute per-statement database timeout unless explicitly configured otherwise.
- `netball-stats-telemetry-report` writes the weekly usage report.

Run a job manually with `sudo docker compose --env-file /opt/netball/stats.env -f compose.yaml --profile jobs run --rm --no-deps <service>`.

## Ask the Stats catalogue generations

The API uses a per-process, version-checked catalogue cache. Single-use clarification and builder continuations also live only in that process; they expire after two minutes or on restart or database reconnection. Keep one API worker: multiple workers require shared atomic continuation state before they can safely handle these flows. Archive writers create `public.ask_stats_versions` and `public.ask_stats_version_history` under their existing database owner; the current row has one opaque 256-bit random token per domain. A domestic rebuild, each fixture insert or conflict update, and an international publication update their own token in the same transaction as the archive write. A failed transaction changes neither. The version tables, cache and continuations store no questions or prompts.

**Before deploying an API that uses this cache**, stop both refresh timers, wait for in-flight jobs, and prevent manual archive writes. Initialize the version rows and grant the API role access before switching the API image. Old writers do not advance these tokens; no old writer may run while the new API is serving. For an existing database, use a DBI transaction at PostgreSQL's `READ COMMITTED` isolation level. The following initializes only missing domains, preserving existing tokens. Run from `deploy/vps`; the mount supplies the new helper to the current job image and does not fetch or rebuild the archive:

```sh
sudo docker compose --env-file /opt/netball/stats.env -f compose.yaml --profile jobs run --rm --no-deps \
  --volume /opt/netball/netballstats/R/ask_stats_versions.R:/tmp/ask_stats_versions.R:ro \
  --entrypoint Rscript stats-full-refresh --vanilla -e '
source("R/database.R"); source("/tmp/ask_stats_versions.R")
conn <- open_database_connection()
DBI::dbWithTransaction(conn, {
  if (!DBI::dbExistsTable(conn, "ask_stats_versions")) advance_ask_stats_version(conn, "domestic")
  existing <- DBI::dbGetQuery(conn, "SELECT domain FROM ask_stats_versions")$domain
  for (domain in setdiff(c("domestic", "international"), existing)) advance_ask_stats_version(conn, domain)
})
DBI::dbDisconnect(conn)'
```

As the same table owner, grant the existing API role only the required access (substitute the actual role if different). VPS jobs do not set `NETBALL_STATS_API_DB_USERNAME`, so do not assume the domestic builder's optional grants cover this migration:

```sql
REVOKE ALL ON public.ask_stats_versions, public.ask_stats_version_history FROM PUBLIC, netballstats_api;
GRANT SELECT ON public.ask_stats_versions TO netballstats_api;
```

Check role memberships and default privileges too: inherited grants can override these revocations. Verify `netballstats_api` can select both current rows, cannot select history, and cannot insert, update or delete either table. The owner must retain write access; do not change table ownership. New installations can run the same migration. Until both rows and the grant exist, Ask the Stats returns unavailable rather than serving a stale catalogue. Older API releases do not read these tables. Deploy the new API and both version-aware writer images while jobs remain stopped, then resume the timers.

If either generation table is missing, updated PostgreSQL writers use transaction-scoped advisory lock `(1853056098, 1937143393)` to serialize creation and recheck the tables under `READ COMMITTED`. The lock is database-wide, held until commit or rollback, and reserved for this initialization; operators and other applications should not use it. A wait for this lock is limited to five seconds or a shorter configured lock/statement timeout. On any initialization or generation error, roll back the whole writer transaction; do not catch the error and commit archive changes. On timeout, investigate the holder (`pg_locks` / `pg_stat_activity`) before retrying. This does not bound other database waits or the entire refresh. Once both tables exist, writers do not take this lock; their domain updates remain independent. Existing job-level shared locks still apply, and this lock does not coordinate older writers, manual DDL, restores, migrations, or other operations that do not use it. Keep writers stopped during migration and restore, and investigate incomplete or manually altered generation tables before resuming.

Before restoring an archive backup, stop the API and all writers. Restore the database, rotate **both** domains in one owner transaction using `advance_ask_stats_version()`, and restart the API before serving requests; this clears process-local catalogues and continuations. Keep the history table with backups; do not truncate it. A restore can lose history committed after the backup, so a token alone cannot guarantee non-reuse across that boundary. Apply the same stop, rotate and restart procedure after manual archive edits. Before rolling back to an older writer, stop the new API; do not run the cached API alongside an old writer.

## Rules

- PostgreSQL is private; Stats uses its own roles. The API role is read-only for archive tables.
- Never run `docker compose down -v` in this project.
- Keep provider and analytics credentials out of the repo and out of this file.
