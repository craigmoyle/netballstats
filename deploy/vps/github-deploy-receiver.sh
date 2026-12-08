#!/usr/bin/env bash
# Forced-command receiver for GitHub's separate Stats production deploy key.
set -euo pipefail
umask 077

work=$(mktemp -d /tmp/netball-stats-github.XXXXXX)
trap 'rm -rf "$work"' EXIT
tar -xz --no-same-owner -C "$work"

for required in deploy-mode commit source/package.json source/deploy/vps/deploy.sh source/deploy/vps/compose.yaml stats.env; do
  [[ -e "$work/$required" ]] || { echo 'Invalid deployment bundle.' >&2; exit 1; }
done

# Restore normal readability so Docker can COPY the source into images.
chmod -R u=rwX,go=rX "$work/source"
mode=$(tr -d '\r\n' < "$work/deploy-mode")
commit=$(tr -d '\r\n' < "$work/commit")
[[ "$mode" == check || "$mode" == deploy ]] || { echo 'Invalid deployment mode.' >&2; exit 1; }
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid deployment commit.' >&2; exit 1; }
chmod 0600 "$work/stats.env"
sudo chown root:root "$work/stats.env"

run_deploy() {
  sudo env \
    NETBALL_STATS_ENV_FILE="$work/stats.env" \
    NETBALL_STATS_DEPLOY_COMMIT="$commit" \
    "$work/source/deploy/vps/deploy.sh" "$1"
}

if [[ "$mode" == check ]]; then
  run_deploy check
  exit 0
fi

backup="/opt/netball/netballstats-pre-${commit:0:7}"
if [[ -e "$backup" ]]; then
  backup+="-$(date -u +%Y%m%dT%H%M%SZ)"
fi
sudo mv /opt/netball/netballstats "$backup"
if ! sudo cp -a "$work/source" /opt/netball/netballstats; then
  sudo mv "$backup" /opt/netball/netballstats
  exit 1
fi
sudo install -o root -g root -m 0600 "$work/stats.env" /opt/netball/stats.env

if ! sudo env NETBALL_STATS_DEPLOY_COMMIT="$commit" \
  /opt/netball/netballstats/deploy/vps/deploy.sh deploy; then
  echo "Deployment failed. Previous source retained at $backup." >&2
  exit 1
fi

echo "Deployed commit $commit; previous source retained at $backup."
