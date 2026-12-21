#!/usr/bin/env bash
# Deploy an immutable Stats release with health checks and best-effort rollback.
set -Eeuo pipefail
umask 077

[[ $(id -u) -eq 0 ]] || { echo 'Deploy must run as root.' >&2; exit 1; }
LOCK=/run/netball-stats-deploy.lock
for dir in / /run; do
  [[ -d $dir && ! -L $dir ]] || { echo 'Unsafe deploy lock directory.' >&2; exit 1; }
  read -r owner permissions < <(stat -c '%u %a' "$dir")
  [[ $owner == 0 && $permissions =~ ^[0-7]+$ ]] && (( (8#$permissions & 022) == 0 )) || {
    echo 'Unsafe deploy lock directory.' >&2; exit 1;
  }
done
[[ ! -L $LOCK && ( ! -e $LOCK || -f $LOCK ) ]] || { echo 'Unsafe deploy lock.' >&2; exit 1; }
if [[ -z ${NETBALL_STATS_DEPLOY_LOCK_FD:-} ]]; then
  exec 9>>"$LOCK"
else
  [[ $NETBALL_STATS_DEPLOY_LOCK_FD == 9 ]] || { echo 'Invalid inherited deploy lock.' >&2; exit 1; }
fi
[[ -f $LOCK && ! -L $LOCK ]] || { echo 'Unsafe deploy lock.' >&2; exit 1; }
read -r lock_id owner permissions links < <(stat -c '%d:%i %u %a %h' "$LOCK")
[[ $owner == 0 && $permissions == 600 && $links == 1 && $lock_id == "$(stat -Lc '%d:%i' /proc/$$/fd/9)" ]] || {
  echo 'Unsafe deploy lock.' >&2; exit 1;
}
if [[ -n ${NETBALL_STATS_DEPLOY_LOCK_FD:-} ]]; then
  # A separate open must conflict, then the inherited open must own the lock.
  exec 8>>"$LOCK"
  if flock -n -E 42 8; then
    echo 'Inherited deploy lock is not held.' >&2; exit 1
  else
    status=$?
    [[ $status == 42 ]] || { echo 'Could not verify deploy lock.' >&2; exit 1; }
  fi
  exec 8>&-
  flock -n 9 || { echo 'Invalid inherited deploy lock.' >&2; exit 1; }
else
  flock -w 120 9 || { echo 'Timed out acquiring deploy lock.' >&2; exit 1; }
fi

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

# Every release leaves a ~1.2 GB API image and the build cache grows with it; on 21 Dec the host went
# from 78% to 94% disk in a day. After a healthy rollout keep the newest few release images (the
# running one, its predecessor for rollback, and a spare) and drop the rest. Never fatal.
prune_old_releases() {
  local repo keep=${NETBALL_STATS_KEEP_RELEASES:-3} tag
  [[ $keep =~ ^[1-9][0-9]*$ ]] || keep=3
  for repo in netball-stats-api netball-stats-web; do
    docker images "$repo" --format '{{.CreatedAt}}|{{.Tag}}' 2>/dev/null | grep -v '|vps$' | sort -r |
      tail -n +$((keep + 1)) | cut -d'|' -f2 |
      while read -r tag; do docker rmi "$repo:$tag" >/dev/null 2>&1 || true; done || true  # grep exits 1 on an empty list
  done
  docker image prune -f >/dev/null 2>&1 || true
  docker builder prune -f --keep-storage 3GB >/dev/null 2>&1 || true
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
  state=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' "$container_id") || return 1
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
      [[ $state == healthy ]] && return 0
      [[ $state == dead || $state == exited || $state == no-healthcheck ]] && return 1
    fi
    if ((SECONDS >= deadline)); then
      echo "$service did not become healthy within ${HEALTH_TIMEOUT_SECONDS}s" >&2
      return 1
    fi
    sleep "$HEALTH_INTERVAL_SECONDS"
  done
}

rollback_units() {
  local unit_path backup_path target
  for unit_path in "$SYSTEMD_DIR"/netball-stats-*; do
    [[ -e $unit_path || -L $unit_path ]] || continue
    backup_path="$UNIT_BACKUP/$(basename "$unit_path")"
    if [[ -f "$backup_path.link" ]]; then
      target=$(<"$backup_path.link")
      rm -f "$unit_path"
      ln -s "$target" "$unit_path" || return 1
    elif [[ -e $backup_path ]]; then
      rm -f "$unit_path"
      install -m 0644 "$backup_path" "$unit_path" || return 1
    elif [[ -e "$backup_path.missing" ]]; then
      rm -f "$unit_path"
    fi
  done
  systemctl daemon-reload
}

scope_preflight() {
  docker image inspect "$API_ALIAS" >/dev/null 2>&1 || return 1
  compose_default --profile jobs run --rm --no-deps -T \
    --workdir /scope-source --entrypoint Rscript \
    --volume "$REPO_ROOT:/scope-source:ro" stats-full-refresh \
    --vanilla scripts/check_international_scope.R --database >/dev/null 2>&1
}

scope_compatible_image() {
  local image=$1 mode=${2:-candidate} label
  label=$(docker image inspect --format '{{ index .Config.Labels "org.statsball.international-scope" }}' "$image" 2>/dev/null) || return 1
  [[ $label == senior-womens-national-v1 ]] || return 1
  if [[ $mode == previous ]]; then
    docker run --rm --network none --workdir /scope-source --entrypoint Rscript \
      --mount "type=bind,src=$REPO_ROOT,dst=/scope-source,readonly" "$image" \
      --vanilla scripts/check_international_scope.R --compare-policy >/dev/null 2>&1
  else
    docker run --rm --network none --workdir /scope-source --entrypoint Rscript \
      --mount "type=bind,src=$REPO_ROOT,dst=/scope-source,readonly" "$image" \
      --vanilla scripts/check_international_scope.R --compare-image >/dev/null 2>&1
  fi
}

api_ready() {
  local api_image=$1 web_image=$2
  compose_with_images "$api_image" "$web_image" exec -T stats-api \
    Rscript --vanilla -e "for (port in 8000L + seq_len(as.integer(Sys.getenv('NETBALL_STATS_API_WORKERS', '1'))) - 1L) stopifnot(httr::status_code(httr::GET(paste0('http://127.0.0.1:', port, '/ready'), httr::timeout(5))) == 200L)" >/dev/null 2>&1
}

stop_services() {
  compose_with_images "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" stop stats-web stats-api || {
    echo 'CRITICAL: could not stop both Stats services; immediate manual intervention required.' >&2
    return 1
  }
}

rollback_release() {
  local failed=0
  if [[ $UNITS_INSTALL_STARTED -eq 1 && -n $UNIT_BACKUP ]]; then
    rollback_units || { echo 'Could not restore systemd units; manual recovery required.' >&2; failed=1; }
  fi
  # Recheck the database and never start an incompatible previous image.
  if [[ -z $PREVIOUS_API_IMAGE || -z $PREVIOUS_WEB_IMAGE ]] ||
    ! scope_preflight || ! scope_compatible_image "$PREVIOUS_API_IMAGE" previous; then
    echo 'Rollback refused: previous release is unavailable or scope-policy-incompatible; stopping services for manual recovery.' >&2
    stop_services || true
    return 1
  fi

  echo 'Rolling back Stats to the previous image IDs...' >&2
  if ! compose_with_images "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" stop stats-web ||
    ! compose_with_images "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" up -d --no-deps --force-recreate stats-api ||
    ! wait_healthy stats-api "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" ||
    ! api_ready "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" ||
    ! compose_with_images "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" up -d --no-deps --force-recreate stats-web ||
    ! wait_healthy stats-web "$PREVIOUS_API_IMAGE" "$PREVIOUS_WEB_IMAGE" ||
    { [[ $ALIASES_PROMOTION_STARTED -eq 1 ]] &&
      ! { docker image tag "$PREVIOUS_API_IMAGE" "$API_ALIAS" && docker image tag "$PREVIOUS_WEB_IMAGE" "$WEB_ALIAS"; }; } ||
    ((failed)); then
    echo 'Rollback failed: stopping services for manual recovery.' >&2
    stop_services || true
    return 1
  fi
  echo 'Rollback completed.' >&2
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

# The owner-only policy state and classifications must match the staged source.
# Mount that source explicitly: receiver check mode runs from a temporary bundle.
if ! scope_preflight; then
  die 'international scope preflight failed; policy state or classifications unavailable or mismatched'
fi

CURRENT_API_CONTAINER=$(compose_default ps -q stats-api)
CURRENT_WEB_CONTAINER=$(compose_default ps -q stats-web)
if [[ -n $CURRENT_API_CONTAINER || -n $CURRENT_WEB_CONTAINER ]]; then
  [[ -n $CURRENT_API_CONTAINER && -n $CURRENT_WEB_CONTAINER ]] || die 'only one Stats service is currently running; repair it before deploy'
  for container_id in "$CURRENT_API_CONTAINER" "$CURRENT_WEB_CONTAINER"; do
    state=$(container_health "$container_id")
    [[ $state == healthy ]] || die "current Stats container is not healthy: $container_id ($state)"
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
scope_compatible_image "$RELEASE_API_IMAGE" || die 'built stats-api image has an incompatible international scope or runtime'
scope_preflight || die 'international scope changed or became unavailable during build'

MUTATION_STARTED=1
# Keep the old web container serving while the API is replaced: it retries API requests
# (Caddy lb_try_duration) until the new API listens, so visitors see a slower request, not
# an error. Web is replaced only after the new API reports /ready.
compose_with_images "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" \
  up -d --no-deps --force-recreate stats-api
wait_healthy stats-api "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" || die 'new stats-api release failed its health check'
api_ready "$RELEASE_API_IMAGE" "$RELEASE_WEB_IMAGE" || die 'new stats-api release failed its readiness check'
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
  if [[ -L $unit_target ]]; then
    readlink "$unit_target" > "$UNIT_BACKUP/$unit_name.link"
  elif [[ -e $unit_target ]]; then
    cp "$unit_target" "$UNIT_BACKUP/$unit_name"
  else
    touch "$UNIT_BACKUP/$unit_name.missing"
  fi
done
UNITS_INSTALL_STARTED=1
for unit_source in "$SCRIPT_DIR"/systemd/netball-stats-*; do
  unit_name=$(basename "$unit_source")
  unit_target="$SYSTEMD_DIR/$unit_name"
  if [[ -L $unit_target ]]; then
    continue
  fi
  install -m 0644 "$unit_source" "$unit_target"
done
systemctl daemon-reload
UNITS_INSTALL_STARTED=0
rm -rf "$UNIT_BACKUP"
MUTATION_STARTED=0

prune_old_releases

echo "Stats release $RELEASE_ID is healthy."
echo 'This rollout is not zero-downtime: the fixed service IPs require container recreation; the shared platform edge must support blue/green routing before that gap can close.'
