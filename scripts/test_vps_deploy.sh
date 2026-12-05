#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEPLOY_SCRIPT="$ROOT/deploy/vps/deploy.sh"
TMP=${TMPDIR:-/tmp}

pass=0
fail=0

assert_contains() {
  local file=$1 text=$2
  if ! grep -Fq -- "$text" "$file"; then
    echo "missing '$text' in $file" >&2
    return 1
  fi
}

assert_not_contains() {
  local file=$1 text=$2
  if [[ -f $file ]] && grep -Fq -- "$text" "$file"; then
    echo "unexpected '$text' in $file" >&2
    return 1
  fi
}

run_test() {
  local name=$1 expected=$2 scenario=$3
  local dir="$TMP/netball-vps-deploy-test.$$.$name"
  local bin="$dir/bin" state="$dir/state"
  mkdir -p "$bin" "$state" "$dir/systemd"
  printf 'STATS_PRIMARY_DOMAIN=statsball.net\nSTATS_DB_OWNER_PASSWORD=test\nSTATS_API_DB_PASSWORD=test\nSTATS_TELEMETRY_WRITER_PASSWORD=test\nSTATS_TELEMETRY_REPORT_PASSWORD=test\n' > "$dir/stats.env"
  chmod 0600 "$dir/stats.env"

  cat > "$bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$MOCK_LOG"
case "$*" in
  *"rev-parse --show-toplevel") printf '%s\n' "$MOCK_REPO" ;;
  "fetch --quiet origin main") ;;
  "symbolic-ref --short HEAD") echo main ;;
  "status --porcelain --untracked-files=all")
    if [[ ${MOCK_SCENARIO:-} == dirty ]]; then echo ' M deploy/vps/deploy.sh'; fi
    ;;
  "rev-parse HEAD") echo abcdef123456 ;;
  "rev-parse origin/main") echo abcdef123456 ;;
  *) exit 2 ;;
esac
EOF

  cat > "$bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'docker %s API=%s WEB=%s\n' "$*" "${STATS_API_IMAGE:-}" "${STATS_WEB_IMAGE:-}" >> "$MOCK_LOG"

if [[ $1 == info ]]; then exit 0; fi
if [[ $1 == network && $2 == inspect ]]; then
  [[ ${MOCK_SCENARIO:-} == missing-network ]] && exit 1
  exit 0
fi
if [[ $1 == inspect ]]; then
  cid=${!#}
  if [[ $* == *'{{.Image}}'* ]]; then
    case "$cid" in
      new-api-cid) echo sha256:new-api ;;
      new-web-cid) echo sha256:new-web ;;
      old-api-cid) echo sha256:old-api ;;
      old-web-cid) echo sha256:old-web ;;
      *) exit 1 ;;
    esac
    exit 0
  fi
  if [[ $* == *'.State.Health'* ]]; then
    if [[ $cid == new-* && ( ${MOCK_SCENARIO:-} == failed-health || ${MOCK_SCENARIO:-} == failed-rollback ) ]]; then
      echo unhealthy
    else
      echo healthy
    fi
    exit 0
  fi
  exit 2
fi
if [[ $1 == image && $2 == tag ]]; then
  exit 0
fi
if [[ $1 != compose ]]; then exit 2; fi

case "$*" in
  *" config -q") exit 0 ;;
  *" build stats-api stats-web")
    [[ ${MOCK_SCENARIO:-} == failed-build ]] && exit 1
    exit 0
    ;;
  *" ps -q stats-api")
    if [[ -f "$MOCK_STATE/api-active" ]]; then cat "$MOCK_STATE/api-active"; else echo old-api-cid; fi
    exit 0
    ;;
  *" ps -q stats-web")
    if [[ -f "$MOCK_STATE/web-active" ]]; then cat "$MOCK_STATE/web-active"; else echo old-web-cid; fi
    exit 0
    ;;
  *" up "*)
    if [[ ${STATS_API_IMAGE:-} == sha256:old-api ]]; then
      echo rollback >> "$MOCK_STATE/events"
      [[ ${MOCK_SCENARIO:-} == failed-rollback ]] && exit 1
      echo old-api-cid > "$MOCK_STATE/api-active"
      echo old-web-cid > "$MOCK_STATE/web-active"
      exit 0
    fi
    echo release >> "$MOCK_STATE/events"
    if [[ $* == *" stats-api"* ]]; then echo new-api-cid > "$MOCK_STATE/api-active"; fi
    if [[ $* == *" stats-web"* ]]; then echo new-web-cid > "$MOCK_STATE/web-active"; fi
    exit 0
    ;;
  *) exit 2 ;;
esac
EOF

  cat > "$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$MOCK_LOG"
if [[ "$*" == 'daemon-reload' && ${MOCK_SCENARIO:-} == failed-units && ! -e "$MOCK_STATE/unit-failed" ]]; then
  touch "$MOCK_STATE/unit-failed"
  exit 1
fi
EOF
  chmod +x "$bin/git" "$bin/docker" "$bin/systemctl"

  local status=0
  local deploy_mode=deploy
  [[ $scenario == check || $scenario == archive-check ]] && deploy_mode=check
  PATH="$bin:$PATH" \
    MOCK_REPO="$ROOT" \
    MOCK_LOG="$dir/commands.log" \
    MOCK_STATE="$state" \
    MOCK_SCENARIO="$scenario" \
    NETBALL_STATS_ENV_FILE="$dir/stats.env" \
    NETBALL_STATS_SYSTEMD_DIR="$dir/systemd" \
    NETBALL_STATS_REFRESH_CACHE_DIR="$dir/cache" \
    NETBALL_STATS_INTERNATIONAL_CACHE_DIR="$dir/international-cache" \
    NETBALL_STATS_REFRESH_CACHE_UID="$(id -u)" \
    NETBALL_STATS_REFRESH_CACHE_GID="$(id -g)" \
    NETBALL_STATS_HEALTH_TIMEOUT_SECONDS=1 \
    NETBALL_STATS_HEALTH_INTERVAL_SECONDS=0 \
    NETBALL_STATS_DEPLOY_COMMIT="$(if [[ $scenario == archive-check ]]; then printf '%040d' 0; fi)" \
    "$DEPLOY_SCRIPT" "$deploy_mode" > "$dir/output.log" 2>&1 || status=$?

  if [[ $expected == success && $status -ne 0 ]] || [[ $expected == failure && $status -eq 0 ]]; then
    echo "[$name] expected $expected, got exit $status" >&2
    echo "--- output ---" >&2
    sed -n '1,200p' "$dir/output.log" >&2
    return 1
  fi

  case "$scenario" in
    failed-build)
      assert_not_contains "$dir/commands.log" ' up ' || return 1
      assert_not_contains "$dir/commands.log" ' rollback ' || return 1
      assert_not_contains "$state/events" release || return 1
      ;;
    failed-health)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/commands.log" 'API=sha256:old-api WEB=sha256:old-web' || return 1
      assert_not_contains "$dir/commands.log" 'systemctl daemon-reload' || return 1
      ;;
    failed-rollback)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/output.log" 'Rollback failed' || return 1
      ;;
    dirty)
      assert_contains "$dir/output.log" 'working tree is not clean' || return 1
      assert_not_contains "$dir/commands.log" ' build ' || return 1
      ;;
    check|archive-check)
      assert_contains "$dir/output.log" 'preflight passed; no files or services were changed' || return 1
      assert_not_contains "$dir/commands.log" ' build ' || return 1
      assert_not_contains "$state/events" release || return 1
      if [[ $scenario == archive-check ]]; then
        assert_not_contains "$dir/commands.log" 'git rev-parse HEAD' || return 1
        assert_not_contains "$dir/commands.log" 'git symbolic-ref' || return 1
      fi
      ;;
    failed-units)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/output.log" 'Rollback completed' || return 1
      ;;
    success)
      assert_contains "$state/events" release || return 1
      assert_contains "$dir/commands.log" 'docker image tag netball-stats-api:' || return 1
      assert_contains "$dir/commands.log" 'systemctl daemon-reload' || return 1
      assert_not_contains "$state/events" rollback || return 1
      ;;
    *) return 2 ;;
  esac

  rm -rf "$dir"
}

for spec in \
  'failed-build failure failed-build' \
  'failed-health failure failed-health' \
  'failed-rollback failure failed-rollback' \
  'dirty-tree failure dirty' \
  'check-only success check' \
  'archive-check success archive-check' \
  'failed-units failure failed-units' \
  'successful-deploy success success'; do
  read -r name expected scenario <<< "$spec"
  if (run_test "$name" "$expected" "$scenario"); then
    echo "ok - $name"
    pass=$((pass + 1))
  else
    echo "not ok - $name"
    fail=$((fail + 1))
  fi
done

printf '%s passed, %s failed\n' "$pass" "$fail"
((fail == 0))
