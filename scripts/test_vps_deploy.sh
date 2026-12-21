#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=${TMPDIR:-/tmp}
TEST_ROOT=$(mktemp -d "$TMP/netball-deploy-script.XXXXXX")
TEST_ROOT=$(cd "$TEST_ROOT" && pwd -P)
trap 'rm -rf "$TEST_ROOT"' EXIT
mkdir -p "$TEST_ROOT/source/deploy" "$TEST_ROOT/lock" "$TEST_ROOT/bin"
cp -R "$ROOT/deploy/vps" "$TEST_ROOT/source/deploy/"
DEPLOY_SCRIPT="$TEST_ROOT/source/deploy/vps/deploy.sh"
python3 - "$DEPLOY_SCRIPT" "$TEST_ROOT/lock" "$(id -u)" <<'PY'
import pathlib, sys
path, lockdir, uid = sys.argv[1:]
s = pathlib.Path(path).read_text()
s = s.replace('[[ $(id -u) -eq 0 ]]', '[[ $(id -u) -eq ' + uid + ' ]]')
s = s.replace('LOCK=/run/netball-stats-deploy.lock', 'LOCK=' + lockdir + '/deploy.lock')
s = s.replace('for dir in / /run; do', 'for dir in ' + lockdir + '; do')
s = s.replace('[[ $owner == 0 &&', '[[ $owner == ' + uid + ' &&')
s = s.replace('flock -w 120 9', 'flock -w 1 9')
if sys.platform == 'darwin':
    s = s.replace("stat -c '%u %a'", "stat -f '%u %Lp'")
    s = s.replace("stat -c '%d:%i %u %a %h'", "stat -f '%d:%i %u %Lp %l'")
    s = s.replace("stat -Lc '%d:%i' /proc/$$/fd/9", "python3 -c 'import os; s=os.fstat(9); print(str(s.st_dev)+\":\"+str(s.st_ino))'")
pathlib.Path(path).write_text(s)
PY
if [[ $(uname -s) == Darwin ]]; then
  cat > "$TEST_ROOT/bin/flock" <<'PY'
#!/usr/bin/python3
import fcntl, sys, time
args = sys.argv[1:]
wait = float(args[1]) if args[0] == '-w' else 0
fd = int(args[-1]); deadline = time.monotonic() + wait
while True:
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        break
    except BlockingIOError:
        if time.monotonic() >= deadline: sys.exit(int(args[args.index('-E') + 1]) if '-E' in args else 1)
        time.sleep(0.01)
PY
  chmod +x "$TEST_ROOT/bin/flock"
fi
export PATH="$TEST_ROOT/bin:$PATH"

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
  local mock_scenario=$scenario
  [[ $scenario == masked-rollback ]] && mock_scenario=failed-units
  mkdir -p "$bin" "$state" "$dir/systemd"
  if [[ $scenario == masked-* ]]; then
    ln -s /dev/null "$dir/systemd/netball-stats-international.timer"
    ln -s /dev/null "$dir/systemd/netball-stats-international.service"
    printf 'old full unit\n' > "$dir/systemd/netball-stats-full.service"
  fi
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
    if [[ $cid == new-* && ${MOCK_SCENARIO:-} == missing-healthcheck ]]; then
      echo no-healthcheck
    elif [[ $cid == new-* && ( ${MOCK_SCENARIO:-} == failed-health || ${MOCK_SCENARIO:-} == failed-rollback || ${MOCK_SCENARIO:-} == missing-label || ${MOCK_SCENARIO:-} == wrong-label || ${MOCK_SCENARIO:-} == wrong-image-fingerprint || ${MOCK_SCENARIO:-} == old-caller || ${MOCK_SCENARIO:-} == missing-runtime || ${MOCK_SCENARIO:-} == rollback-db-changed || ${MOCK_SCENARIO:-} == no-old ) ]]; then
      echo unhealthy
    else
      echo healthy
    fi
    exit 0
  fi
  exit 2
fi
if [[ $1 == image && ( $2 == tag || $2 == prune ) ]] || [[ $1 == builder && $2 == prune ]] || [[ $1 == rmi ]]; then
  exit 0
fi
if [[ $1 == images ]]; then
  # Two old releases beyond the three kept, and the :vps alias which must never be listed for removal.
  printf '%s\n' '2026-12-21 05:00:00 +0000 UTC|new' '2026-12-20 05:00:00 +0000 UTC|prev' '2026-12-19 05:00:00 +0000 UTC|spare' '2026-12-18 05:00:00 +0000 UTC|oldest' '2026-12-21 05:00:01 +0000 UTC|vps'
  exit 0
fi
if [[ $1 == image && $2 == inspect ]]; then
  if [[ ${!#} == sha256:old-api ]]; then
    case ${MOCK_SCENARIO:-} in
      missing-label) echo '<no value>'; exit 0 ;;
      wrong-label) echo wrong; exit 0 ;;
    esac
  fi
  echo senior-womens-national-v1
  exit 0
fi
if [[ $1 == run ]]; then
  if [[ $* == *'sha256:old-api'* && ( ${MOCK_SCENARIO:-} == wrong-image-fingerprint || ${MOCK_SCENARIO:-} == missing-runtime ) ]] ||
     [[ $* == *'netball-stats-api:'* && ${MOCK_SCENARIO:-} == bad-built-image ]]; then exit 1; fi
  exit 0
fi
if [[ $1 != compose ]]; then exit 2; fi

case "$*" in
  *" config -q") exit 0 ;;
  *" stats-full-refresh "*)
    case ${MOCK_SCENARIO:-} in
      missing-fingerprint|wrong-fingerprint|missing-schema|bad-rows|unavailable) echo 'test-secret-do-not-log' >&2; exit 1 ;;
      rollback-db-changed)
        n=0; [[ -f $MOCK_STATE/preflight-count ]] && n=$(<"$MOCK_STATE/preflight-count")
        n=$((n + 1)); echo "$n" > "$MOCK_STATE/preflight-count"
        ((n >= 3)) && exit 1
        ;;
    esac
    exit 0
    ;;
  *" exec -T stats-api "*)
    if [[ ${MOCK_SCENARIO:-} == old-ready-fail ]] ||
       [[ ${MOCK_SCENARIO:-} == failed-ready && ${STATS_API_IMAGE:-} != sha256:old-api ]]; then exit 1; fi
    exit 0
    ;;
  *" stop "*)
    echo stop >> "$MOCK_STATE/events"
    if [[ $* == *" stats-api"* ]]; then : > "$MOCK_STATE/api-active"; fi
    : > "$MOCK_STATE/web-active"
    exit 0
    ;;
  *" build stats-api stats-web")
    [[ ${MOCK_SCENARIO:-} == failed-build ]] && exit 1
    exit 0
    ;;
  *" ps -q stats-api")
    if [[ -f "$MOCK_STATE/api-active" ]]; then cat "$MOCK_STATE/api-active"; elif [[ ${MOCK_SCENARIO:-} != no-old ]]; then echo old-api-cid; fi
    exit 0
    ;;
  *" ps -q stats-web")
    if [[ -f "$MOCK_STATE/web-active" ]]; then cat "$MOCK_STATE/web-active"; elif [[ ${MOCK_SCENARIO:-} != no-old ]]; then echo old-web-cid; fi
    exit 0
    ;;
  *" up "*)
    if [[ ${STATS_API_IMAGE:-} == sha256:old-api ]]; then
      echo rollback >> "$MOCK_STATE/events"
      [[ ${MOCK_SCENARIO:-} == failed-rollback ]] && exit 1
      if [[ $* == *" stats-api"* ]]; then echo old-api-cid > "$MOCK_STATE/api-active"; fi
      if [[ $* == *" stats-web"* ]]; then echo old-web-cid > "$MOCK_STATE/web-active"; fi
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
    MOCK_SCENARIO="$mock_scenario" \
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
    failed-health|failed-ready|missing-healthcheck|old-caller)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/commands.log" 'API=sha256:old-api WEB=sha256:old-web' || return 1
      assert_contains "$dir/commands.log" 'exec -T stats-api Rscript --vanilla' || return 1
      assert_contains "$dir/commands.log" 'scripts/check_international_scope.R --compare-policy' || return 1
      assert_not_contains "$dir/commands.log" 'systemctl daemon-reload' || return 1
      assert_not_contains "$dir/commands.log" 'docker image prune' || return 1  # a failed release keeps every image
      ;;
    failed-rollback|old-ready-fail)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/output.log" 'Rollback failed' || return 1
      assert_contains "$dir/commands.log" 'stop stats-web stats-api' || return 1
      if [[ $scenario == old-ready-fail ]]; then
        assert_not_contains "$dir/commands.log" 'up -d --no-deps --force-recreate stats-web API=sha256:old-api' || return 1
      fi
      ;;
    missing-label|wrong-label|wrong-image-fingerprint|missing-runtime|rollback-db-changed|no-old)
      assert_contains "$dir/output.log" 'Rollback refused' || return 1
      assert_contains "$state/events" stop || return 1
      assert_not_contains "$state/events" rollback || return 1
      assert_contains "$dir/commands.log" 'stop stats-web stats-api' || return 1
      ;;
    bad-built-image)
      assert_contains "$dir/output.log" 'built stats-api image has an incompatible international scope' || return 1
      assert_not_contains "$dir/commands.log" ' up ' || return 1
      assert_not_contains "$dir/commands.log" ' stop ' || return 1
      ;;
    missing-fingerprint|wrong-fingerprint|missing-schema|bad-rows|unavailable)
      assert_contains "$dir/output.log" 'international scope preflight failed' || return 1
      assert_not_contains "$dir/commands.log" ' build ' || return 1
      assert_not_contains "$dir/commands.log" ' up ' || return 1
      assert_not_contains "$dir/commands.log" ' stop ' || return 1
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
    failed-units|masked-rollback)
      assert_contains "$state/events" rollback || return 1
      assert_contains "$dir/output.log" 'Rollback completed' || return 1
      if [[ $scenario == masked-rollback ]]; then
        [[ -L $dir/systemd/netball-stats-international.timer && $(readlink "$dir/systemd/netball-stats-international.timer") == /dev/null ]] || return 1
        [[ -L $dir/systemd/netball-stats-international.service && $(readlink "$dir/systemd/netball-stats-international.service") == /dev/null ]] || return 1
        grep -Fq 'old full unit' "$dir/systemd/netball-stats-full.service" || return 1
      fi
      ;;
    success|masked-deploy)
      assert_contains "$state/events" release || return 1
      assert_contains "$dir/commands.log" 'docker image tag netball-stats-api:' || return 1
      assert_contains "$dir/commands.log" 'systemctl daemon-reload' || return 1
      assert_contains "$dir/commands.log" 'docker image prune -f' || return 1
      assert_contains "$dir/commands.log" 'docker rmi netball-stats-api:oldest' || return 1
      assert_not_contains "$dir/commands.log" 'docker rmi netball-stats-api:vps' || return 1
      assert_not_contains "$dir/commands.log" 'docker rmi netball-stats-api:new' || return 1
      assert_contains "$dir/commands.log" 'docker builder prune -f --keep-storage 3GB' || return 1
      assert_contains "$dir/commands.log" 'exec -T stats-api Rscript --vanilla' || return 1
      assert_contains "$dir/commands.log" '/ready' || return 1
      assert_contains "$dir/commands.log" 'scripts/check_international_scope.R --compare-image' || return 1
      # Web keeps serving (and retrying API requests) during the API swap; it is recreated only after /ready.
      awk '/ stop stats-web / { stop=NR } / exec -T stats-api / { ready=NR } / up .* stats-web / { web=NR } END { exit !(!stop && ready && ready < web) }' "$dir/commands.log" || return 1
      assert_not_contains "$state/events" rollback || return 1
      if [[ $scenario == masked-deploy ]]; then
        [[ -L $dir/systemd/netball-stats-international.timer && $(readlink "$dir/systemd/netball-stats-international.timer") == /dev/null ]] || return 1
        [[ -L $dir/systemd/netball-stats-international.service && $(readlink "$dir/systemd/netball-stats-international.service") == /dev/null ]] || return 1
        [[ ! -L $dir/systemd/netball-stats-full.service && -f $dir/systemd/netball-stats-full.service ]] || return 1
      fi
      ;;
    *) return 2 ;;
  esac

  if [[ $scenario != dirty ]]; then
    local source_root=$ROOT
    [[ $scenario == archive-check ]] && source_root="$TEST_ROOT/source"
    assert_contains "$dir/commands.log" "--volume $source_root:/scope-source:ro stats-full-refresh --vanilla scripts/check_international_scope.R --database" || return 1
  fi
  assert_not_contains "$dir/output.log" 'STATS_DB_OWNER_PASSWORD' || return 1
  assert_not_contains "$dir/output.log" 'test-secret-do-not-log' || return 1
  rm -rf "$dir"
}

for spec in \
  'failed-build failure failed-build' \
  'failed-health failure failed-health' \
  'missing-healthcheck failure missing-healthcheck' \
  'failed-ready failure failed-ready' \
  'old-ready-fail failure old-ready-fail' \
  'failed-rollback failure failed-rollback' \
  'missing-label failure missing-label' \
  'wrong-label failure wrong-label' \
  'wrong-image-fingerprint failure wrong-image-fingerprint' \
  'old-caller failure old-caller' \
  'missing-runtime failure missing-runtime' \
  'rollback-db-changed failure rollback-db-changed' \
  'bad-built-image failure bad-built-image' \
  'no-old failure no-old' \
  'missing-fingerprint failure missing-fingerprint' \
  'wrong-fingerprint failure wrong-fingerprint' \
  'missing-schema failure missing-schema' \
  'bad-rows failure bad-rows' \
  'unavailable failure unavailable' \
  'dirty-tree failure dirty' \
  'check-only success check' \
  'archive-check success archive-check' \
  'failed-units failure failed-units' \
  'masked-deploy success masked-deploy' \
  'masked-rollback failure masked-rollback' \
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
