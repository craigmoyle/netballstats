#!/usr/bin/env bash
# Deploy an immutable Stats release with health checks and best-effort rollback.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
MODE=${1:-deploy}
[[ "$MODE" == deploy || "$MODE" == check ]] || { echo 'Usage: deploy.sh [deploy|check]' >&2; exit 1; }

DEPLOY_COMMIT=${NETBALL_STATS_DEPLOY_COMMIT:-}
if [[ -n $DEPLOY_COMMIT ]]; then
  [[ $DEPLOY_COMMIT =~ ^[0-9a-f]{40}$ ]] || { echo 'Deploy aborted: invalid deployment commit' >&2; exit 1; }
  REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
else
  command -v git >/dev/null || { echo 'Deploy aborted: git is not installed' >&2; exit 1; }
  REPO_ROOT=$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)
fi
ENV_FILE=${NETBALL_STATS_ENV_FILE:-/opt/netball/stats.env}
SYSTEMD_DIR=${NETBALL_STATS_SYSTEMD_DIR:-/etc/systemd/system}
CACHE_DIR=${NETBALL_STATS_REFRESH_CACHE_DIR:-/opt/netball/cache/stats-refresh}
INTERNATIONAL_CACHE_DIR=${NETBALL_STATS_INTERNATIONAL_CACHE_DIR:-/opt/netball/cache/stats-international-refresh}
CACHE_UID=${NETBALL_STATS_REFRESH_CACHE_UID:-1000}
CACHE_GID=${NETBALL_STATS_REFRESH_CACHE_GID:-1000}
HEALTH_TIMEOUT_SECONDS=${NETBALL_STATS_HEALTH_TIMEOUT_SECONDS:-180}
HEALTH_INTERVAL_SECONDS=${NETBALL_STATS_HEALTH_INTERVAL_SECONDS:-2}
COMPOSE_FILE="$SCRIPT_DIR/compose.yaml"

API_ALIAS=netball-stats-api:vps
WEB_ALIAS=netball-stats-web:vps
MUTATION_STARTED=0
ALIASES_PROMOTION_STARTED=0
UNITS_INSTALL_STARTED=0
UNIT_BACKUP=
PREVIOUS_API_IMAGE=
PREVIOUS_WEB_IMAGE=

die() {
  echo "Deploy aborted: $*" >&2
  exit 1
}

compose_with_images() {
  local api_image=$1 web_image=$2
  shift 2
  STATS_API_IMAGE="$api_image" STATS_WEB_IMAGE="$web_image" \
    docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" "$@"
}

compose_default() {
  compose_with_images "$API_ALIAS" "$WEB_ALIAS" "$@"
}

container_health() {
  local container_id=$1 state
  state=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container_id") || return 1
  printf '%s\n' "$state"
}

wait_healthy() {
  local service=$1 api_image=$2 web_image=$3 deadline container_id state
  deadline=$((SECONDS + HEALTH_TIMEOUT_SECONDS))
  while true; do
    container_id=$(compose_with_images "$api_image" "$web_image" ps -q "$service") || return 1
    if [[ -z $container_id ]]; then
      echo "Waiting for $service: no running container" >&2
    else
      state=$(container_health "$container_id") || state=unknown
      echo "Waiting for $service: $state" >&2
      [[ $state == healthy || $state == running ]] && return 0
      [[ $state == dead || $state == exited ]] && return 1
    fi
    if ((SECONDS >= deadline)); then
      echo "$service did not become healthy within ${HEALTH_TIMEOUT_SECONDS}s" >&2
      return 1
    fi
    sleep "$HEALTH_INTERVAL_SECONDS"
  done
}

rollback_units() {
  local unit_path backup_path
  for unit_path in "$SYSTEMD_DIR"/netball-stats-*; do
    [[ -e $unit_path ]] || continue
    backup_path="$UNIT_BACKUP/$(basename "$unit_path")"
    if [[ -e $backup_path ]]; then
      install -m 0644 "$backup_path" "$unit_path" || return 1
    elif [[ -e "$backup_path.missing" ]]; then
      rm -f "$unit_path"
    fi
  done
  systemctl daemon-reload
}

rollback_release() {
  local failed=0
  if [[ -z $PREVIOUS_API_IMAGE || -z $PREVIOUS_WEB_IMAGE ]]; then
    echo "Rollback failed: no complete previous release was running." >&2
    return 1
  fi

  echo "Rolling back Stats to the previous image IDs..." >&2
  if [[ $UNITS_INSTALL_STARTED -eq 1 && -n $UNIT_BACKUP ]]; then
    rollback_units || failed=1
  fi
  if [[ $ALIASES_PROMOTION_STARTED -eq 1 ]]; then
    docker image tag "$PREVIOUS_API_IMAGE" "$API_ALIAS" || failed=1
    docker image tag "$PREVIOUS_WEB_IMAGE" "$WEB_ALIAS" || failed=1
  fi
  compose_with_images "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" \
    up -d --no-deps --force-recreate stats-api stats-web || failed=1
  wait_healthy stats-api "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" || failed=1
  wait_healthy stats-web "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" || failed=1

  if ((failed)); then
    echo "Rollback failed: the VPS needs operator inspection before another deploy." >&2
    return 1
  fi
  echo "Rollback completed." >&2
}

on_exit() {
  local status=$?
  trap - EXIT INT TERM
  if ((status != 0 && MUTATION_STARTED == 1)); then
    rollback_release || true
  fi
  exit "$status"
}
trap on_exit EXIT
trap 'exit 130' INT TERM

[[ $HEALTH_TIMEOUT_SECONDS =~ ^[0-9]+$ ]] || die 'health timeout must be a non-negative integer'
[[ $HEALTH_INTERVAL_SECONDS =~ ^[0-9]+$ ]] || die 'health interval must be a non-negative integer'
((HEALTH_TIMEOUT_SECONDS > 0)) || die 'health timeout must be greater than zero'

command -v docker >/dev/null || die 'docker is not installed'
command -v systemctl >/dev/null || die 'systemctl is not installed'
[[ -f $ENV_FILE ]] || die "env file is missing: $ENV_FILE"
[[ -f $COMPOSE_FILE ]] || die "Compose file is missing: $COMPOSE_FILE"
[[ -d $SYSTEMD_DIR ]] || die "systemd unit directory is missing: $SYSTEMD_DIR"

ENV_MODE=$(stat -c '%a' "$ENV_FILE" 2>/dev/null || stat -f '%Lp' "$ENV_FILE")
(( (8#$ENV_MODE & 077) == 0 )) || die "env file must not be readable by group or others: $ENV_FILE"

cd "$REPO_ROOT"
if [[ -z $DEPLOY_COMMIT ]]; then
  branch=$(git symbolic-ref --short HEAD) || die 'deployment checkout is detached'
  [[ $branch == main ]] || die "deployment must run from main (current branch: $branch)"
  WORKTREE_STATUS=$(git status --porcelain --untracked-files=all) || die 'could not inspect the deployment working tree'
  [[ -z $WORKTREE_STATUS ]] || die 'deployment working tree is not clean'
  git fetch --quiet origin main
  top=$(git rev-parse HEAD)
  remote=$(git rev-parse origin/main)
  [[ $top == "$remote" ]] || die "local main is not merged with origin/main ($top != $remote)"
fi

docker info >/dev/null 2>&1 || die 'Docker daemon is unavailable'
for network in netball_edge netball_stats_proxy netball_stats_db netball_stats_egress; do
  docker network inspect "$network" >/dev/null 2>&1 || die "required external network is missing: $network"
done
compose_default config -q

CURRENT_API_CONTAINER=$(compose_default ps -q stats-api)
CURRENT_WEB_CONTAINER=$(compose_default ps -q stats-web)
if [[ -n $CURRENT_API_CONTAINER || -n $CURRENT_WEB_CONTAINER ]]; then
  [[ -n $CURRENT_API_CONTAINER && -n $CURRENT_WEB_CONTAINER ]] || die 'only one Stats service is currently running; repair it before deploy'
  for container_id in "$CURRENT_API_CONTAINER" "$CURRENT_WEB_CONTAINER"; do
    state=$(container_health "$container_id")
    [[ $state == healthy || $state == running ]] || die "current Stats container is not healthy: $container_id ($state)"
  done
  PREVIOUS_API_IMAGE=$(docker inspect --format '{{.Image}}' "$CURRENT_API_CONTAINER")
  PREVIOUS_WEB_IMAGE=$(docker inspect --format '{{.Image}}' "$CURRENT_WEB_CONTAINER")
else
  echo 'No running Stats release found; this deploy cannot roll back to a previous release.' >&2
fi

if [[ "$MODE" == check ]]; then
  echo 'Stats deployment preflight passed; no files or services were changed.'
  exit 0
fi

HEAD_SHA=${DEPLOY_COMMIT:-$(git rev-parse HEAD)}
RELEASE_ID="${HEAD_SHA:0:12}-$(date -u +%Y%m%d%H%M%S)-$$"
RELEASE_API_IMAGE="netball-stats-api:$RELEASE_ID"
RELEASE_WEB_IMAGE="netball-stats-web:$RELEASE_ID"

echo "Building immutable release $RELEASE_ID..."
compose_with_images "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" build stats-api stats-web

MUTATION_STARTED=1
compose_with_images "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" \
  up -d --no-deps --force-recreate stats-api
wait_healthy stats-api "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" || die 'new stats-api release failed its health check'
compose_with_images "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" \
  up -d --no-deps --force-recreate stats-web
wait_healthy stats-web "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" || die 'new stats-web release failed its health check'

ALIASES_PROMOTION_STARTED=1
docker image tag "$RELEASE_WEB_IMAGE" "$WEB_ALIAS"
docker image tag "$RELEASE_API_IMAGE" "$API_ALIAS"

install -d -m 0750 -o "$CACHE_UID" -g "$CACHE_GID" "$CACHE_DIR" "$INTERNATIONAL_CACHE_DIR"
UNIT_BACKUP=$(mktemp -d)
for unit_source in "$SCRIPT_DIR"/systemd/netball-stats-*; do
  unit_name=$(basename "$unit_source")
  unit_target="$SYSTEMD_DIR/$unit_name"
  if [[ -e $unit_target ]]; then
    cp "$unit_target" "$UNIT_BACKUP/$unit_name"
  else
    touch "$UNIT_BACKUP/$unit_name.missing"
  fi
done
UNITS_INSTALL_STARTED=1
install -m 0644 "$SCRIPT_DIR"/systemd/netball-stats-* "$SYSTEMD_DIR/"
systemctl daemon-reload
UNITS_INSTALL_STARTED=0
rm -rf "$UNIT_BACKUP"
MUTATION_STARTED=0

echo "Stats release $RELEASE_ID is healthy."
echo 'This rollout is not zero-downtime: the fixed service IPs require container recreation; the shared platform edge must support blue/green routing before that gap can close.'
