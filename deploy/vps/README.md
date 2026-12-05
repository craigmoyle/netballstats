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
- `netball-stats-telemetry-report` writes the weekly usage report.

Run a job manually with `sudo docker compose --env-file /opt/netball/stats.env -f compose.yaml --profile jobs run --rm --no-deps <service>`.

## Rules

- PostgreSQL is private; Stats uses its own roles. The API role is read-only for archive tables.
- Never run `docker compose down -v` in this project.
- Keep provider and analytics credentials out of the repo and out of this file.
