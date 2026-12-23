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

The deployment key must use a forced command that runs the separately installed, root-owned receiver as root, without a shell or arbitrary sudo access. The receiver accepts only the bundle's mode, commit and env file; it discards bundle source. The env file may hold only the Stats settings in `stats.env.example`, once each, unquoted, using letters, digits and `_./:@%+=,-`. With a clean Git environment it fetches `refs/heads/main` over HTTPS from the fixed `https://github.com/craigmoyle/netballstats.git` and requires its tip to equal the requested commit. It reconstructs source using `git archive` and rejects archive links, special files and unsafe paths. Staging and live source must remain root-owned and inaccessible for modification by the deployment user; `stats.env` is root-only. `check` does not replace live source or change services.

The Linux VPS needs Git, Python 3, `flock` (util-linux), `/proc`, CA certificates and outbound TLS access to GitHub. The receiver and manual `deploy.sh` use the root-owned `/run/netball-stats-deploy.lock`, held from before main verification through deployment or rollback; a waiter fails after 120 seconds. `/` and `/run` must be root-owned and not group/other writable, and the lock must be a root-owned regular file with mode `0600` and no links. Do not remove or replace it while a deploy is running. This lock does not coordinate older scripts, refresh jobs, database migrations, restores or manual writers. During the receiver upgrade, suspend workflows and manual deployments, wait for all in-flight deployments, and install the reviewed receiver out of band before resuming; never run an old deploy script concurrently.

The receiver fetches and checks main again after constructing the archive; network, certificate, rate-limit and commit mismatch failures stop before preflight or deployment. Retry from current `main`. A main advance observed by either fetch rejects the in-flight workflow. The comparison is a snapshot at the last fetch, not an atomic lock on GitHub: main can advance afterward. Protect and review main, and freeze merges during a cutover requiring one exact revision. An old workflow with an old SHA cannot deploy once the advance is observed; even a forged bundle claiming the current SHA can execute only the independently fetched source. The deployment key can still choose mode and supply environment values: protect the key and GitHub production environment.

### First senior-national-scope rollout

This is an operator-controlled maintenance window, not an automatic deployment. The existing installed receiver trusts the bundle's script: **do not migrate first**, and do not rely on a bundle to upgrade the receiver. Follow the backup, independent mapping review, privilege checks and migration instructions in [International senior women's national scope](../../docs/international-senior-scope.md). Before migration:

1. Suspend production workflow runs, wait for in-flight deployments, and freeze merges. Independently verify the merged `main` commit and review its complete source, receiver, deploy script, migration and mapping. Stage that exact commit read-only as `$REVIEWED_SOURCE` on the VPS using an independent administrative channel, not the deployment bundle. Record the commit and verify it is still GitHub main.
2. Before migration, install the reviewed receiver **out of band**, as root, at a path the deployment user cannot alter:

   ```sh
   sudo install -o root -g root -m 0755 "$REVIEWED_SOURCE/deploy/vps/github-deploy-receiver.sh" /usr/local/sbin/netball-stats-github-deploy-receiver
   sudo stat -c '%U:%G %a %n' / /usr /usr/local /usr/local/sbin /usr/local/sbin/netball-stats-github-deploy-receiver /opt /opt/netball /opt/netball/netballstats
   sudo sha256sum /usr/local/sbin/netball-stats-github-deploy-receiver "$REVIEWED_SOURCE/deploy/vps/github-deploy-receiver.sh"
   ```

   Verify matching hashes, root ownership, no symlinks or deploy-user/group/other write access (including ACLs) on these paths. Configure the key's `restrict,command="/usr/bin/sudo -n -- /usr/local/sbin/netball-stats-github-deploy-receiver"` authorized-key entry. For a dedicated account named `stats-deploy`, an example sudoers rule is:

   ```sudoers
   Defaults:stats-deploy env_reset
   stats-deploy ALL=(root) NOPASSWD: NOSETENV: /usr/local/sbin/netball-stats-github-deploy-receiver ""
   ```

   The `""` limits sudo to no arguments. Audit all applicable sudoers rules and environment-keep settings: no caller-controlled environment, additional commands or SETENV may reach the root receiver. Validate with `visudo -c`. Store authorized keys and their parent directories root-owned and non-writable by the account, or use an equivalent root-controlled SSH key source; otherwise the account could add an unrestricted key. Disable SSH user environment overrides, remove older deploy keys, and deny other shell, sudo and write paths. Confirm the key cannot run arbitrary commands, change the receiver, bypass its forced command or write the staging/live source. Keep a separate administrative recovery path. The old script pin is not a security boundary and is no longer used.
3. With the new receiver installed, verify a stale-SHA bundle is rejected and a current-main `check` reaches the staged scope preflight. Before migration that preflight may fail because the policy state does not yet exist; do not treat that expected failure as permission to skip the post-migration check. Do not use an old workflow or old receiver, even for rollback. Mask and stop both refresh timers and prohibit manual writers. Wait for in-flight jobs under the refresh lock, stop and mask both refresh job services, and stop **both** `stats-web` and `stats-api`. Take and verify the database backup, then perform the reviewed owner migration from the same staged source as described in the scope guide. Keep services and writers stopped on failure.
4. Allow the protected current-main workflow and run `check`, then `deploy`, on the same reviewed commit. If main changes or GitHub cannot be reached, keep services and writers stopped, review the new main and its policy fingerprint, and repeat the appropriate migration and checks before retrying. Smoke-test the scoped release, then unmask jobs and resume timers only after the scope guide's checks pass.

For rollback, coordinate and mask both refresh timers and job services, wait for in-flight jobs, and prohibit manual writers. Keep writers and public services stopped until the scope guide's recovery checks pass. The deploy script may roll containers back only when the database scope preflight passes independently and the previous API image has the scope label and the same international scope policy fingerprint as the staged source. That policy fingerprint covers paths and bytes of `R/international_scope.R` and the senior-national CSV; missing files, links or policy differences fail closed. Unrelated backend changes no longer block rollback to a previously healthy scope-aware image. The built candidate image must still match the full runtime fingerprint of the staged source. On refusal the script stops both services for manual recovery. A restored release must use the same policy fingerprint as its reviewed source and pass the database scope and readiness checks. Do not reinstate an old receiver, workflow, unscoped runtime or script-only pin. Restore a verified database backup only under the guide's operator-approved procedure, including a fresh generation, or review and deploy a corrected scoped release from main. A failed deployment can leave **new source and env in `/opt/netball/netballstats` while containers run previous images or are stopped**; the previous source remains in the reported `netballstats-pre-*` directory. Inspect and reconcile source, env, image IDs and systemd units manually before restarting jobs or retrying. Manual `deploy.sh` invocations bypass the receiver and remain operator-only.

Required GitHub production variables: `STATS_PRIMARY_DOMAIN`, `VPS_HOST`, `VPS_SSH_USER`.

Required GitHub production secrets: `VPS_HOST_KEY`, `VPS_SSH_PRIVATE_KEY`, `POSTGRES_ADMIN_PASSWORD`, `STATS_DB_OWNER_PASSWORD`, `STATS_API_DB_PASSWORD`, `STATS_TELEMETRY_WRITER_PASSWORD`, `STATS_TELEMETRY_REPORT_PASSWORD`.

Deploy only from merged `main`:

```sh
cd /opt/netball/netballstats/deploy/vps
sudo ./deploy.sh
```

`deploy.sh` refuses dirty or unmerged working trees, validates the env file, Compose config, Docker daemon and external networks, then builds `stats-api` and `stats-web` under a unique commit-based image tag. It checks the candidate runtime fingerprint, recreates the API first (the old `stats-web` keeps serving and retries API requests), waits for its Docker health check and checks API `/ready`, then recreates the web service. If the release fails, it attempts rollback to the exact previous image IDs only when the independent database and runtime compatibility checks pass. Failed builds do not touch the running containers. After a healthy rollout it keeps the newest three release images per service (`NETBALL_STATS_KEEP_RELEASES`), removes older ones, prunes dangling images and trims the build cache to 3 GB; each API release image is about 1.2 GB and unpruned releases filled the disk from 78% to 94% in a day. A failed release prunes nothing. After a healthy rollout, the `:vps` aliases are updated for compatibility with the scheduled job services, and the systemd units are installed.

From the repository root, run the mocked deployment shell tests without contacting the VPS or Docker daemon:

```sh
./scripts/test_vps_deploy.sh
./scripts/test_github_deploy_receiver.sh
```

The CI receiver keeps the previous source in a dated `/opt/netball/netballstats-pre-…` directory and copies the previous root-only `stats.env` beside it as `stats.env.previous`, restoring that environment on a failed deployment. It prunes old `netballstats-pre-*` backups after successful releases. The deployment script attempts to restore the exact previous image IDs on health or readiness failure only if they pass the compatibility checks above, and restores systemd unit changes if post-build installation fails. A deploy is near-zero-downtime, not blue/green. The API swap takes about 10 seconds; the old `stats-web` retries API requests for up to 25 seconds (`lb_try_duration` in the Stats Caddyfile), so visitors see a slow request, not an error. The `stats-web` swap takes a few seconds; the shared edge retries `stats-web` for 10 seconds (`lb_try_duration`/`lb_try_interval` in `netball-vps/Caddyfile`), so that gap is covered too. Both settings are needed: without the edge setting, the web swap returns a few 502s. `stats-api` and `stats-web` still use fixed IPs on shared platform networks, so old and new copies cannot run side by side; true blue/green would need release-aware routing in the edge and was judged not worth the complexity for this site.

## Request path

Client → edge (TLS, `netball-vps`) → `stats-web` (static files, headers, API proxy) → `stats-api`. `stats-web` trusts only the edge subnet (`172.30.50.0/24`) and forwards the real client IP to the API, which trusts only `stats-web` (`172.30.10.2`). The `stats-api` container runs `NETBALL_STATS_API_WORKERS` single-threaded R workers on ports 8000 upward; `stats-web` hashes each client IP to one worker, so a slow request only stalls the clients on that worker. If a worker exits, the container exits and restarts as a whole.

## Jobs and timers

- `netball-stats-full` (weekly) and `netball-stats-international` rebuild the archive with `stats-full-refresh` and `stats-international-refresh`. They share a lock.
- Historical domestic payloads are read from the private cache; the current season is always fetched again. International cache files for the current season are reused only after an interrupted job and removed after a completed run. Set `NETBALL_STATS_REFRESH_FORCE=true` on a manual job to discard both caches and fetch every source row.
- A completed international fixture whose match payload is still `postmatch` keeps its existing legacy stats without provenance markers. Ask the Stats excludes those stats; the snapshot is not cached, and a previously verified match cannot be downgraded. The refresh defaults to a five-minute per-statement database timeout unless explicitly configured otherwise.
- `netball-stats-telemetry-report` writes the weekly usage report.

Run a job manually with `sudo docker compose --env-file /opt/netball/stats.env -f compose.yaml --profile jobs run --rm --no-deps <service>`.

## Operations runbook

### Run a domestic refresh now

```sh
sudo systemctl start --no-block netball-stats-full.service
sudo journalctl -u netball-stats-full.service -f      # ends with "Database written ... matches" and "Deactivated successfully"
```

A full rebuild takes about five minutes. It builds in the `build_stage` schema and swaps in at the end, so the API keeps serving the previous archive meanwhile. Requirements: `netballstats_owner` can `CREATE` in the database, and there is about one extra archive of free disk (the database is about 2 GB). If the build fails it rolls back, including `build_stage`, and the live tables are untouched.

### After any refresh

```sh
curl -s https://statsball.net/api/health            # status ok, refreshed_at updated
sudo docker logs --since 10m netball-stats-stats-api-1 2>&1 | grep -c 'level=ERROR'     # expect 0
sudo docker exec netball-db-1 psql -U netball_host_admin -d netballstats -tA -c \
  "select c.relname from pg_class c where c.relnamespace='public'::regnamespace and c.relkind='r'
   and not has_table_privilege('netballstats_api', c.oid, 'SELECT')"                   # expect no rows
```

If any table is listed or the API logs `permission denied` (`RPostgres_error_42501`), the swap lost the API role's grants. Restore them as the table owner or admin, then fix the cause:

```sql
GRANT SELECT ON ALL TABLES IN SCHEMA public TO netballstats_api;
```

### API workers

`stats-api` runs two workers (`NETBALL_STATS_API_WORKERS`). Check with `sudo docker exec netball-stats-stats-api-1 ps -eo args | grep -c '[p]lumb'` (expect 2) and `sudo docker stats --no-stream`. About 150 MB per worker on small data; the container limit is 1280 MB. If one worker exits, the container exits and Docker restarts both. Changing the count means changing the compose value and the Caddyfile upstream list together.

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

## Database transport security

The shared platform PostgreSQL has `ssl = off`, so Stats connects with `sslmode=disable` over the private `netball_stats_db` network (no published port). To enable TLS, the platform must serve a certificate first; then set `NETBALL_STATS_DB_SSLMODE` and `NETBALL_STATS_TELEMETRY_DB_SSLMODE` to `verify-full`, mount the CA and set `NETBALL_STATS_DB_SSLROOTCERT` for the API and job services in `compose.yaml`. Do not switch the mode before the server supports it: the API cannot connect.

## Rules

- PostgreSQL is private; Stats uses its own roles. The API role is read-only for archive tables.
- Never run `docker compose down -v` in this project.
- Keep provider and analytics credentials out of the repo and out of this file.
