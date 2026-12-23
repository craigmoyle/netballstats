#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/netball-stats-receiver-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
REAL_GIT=$(command -v git)
LOG="$TMP/actions.log"
SECRET='receiver-test-secret-never-print'
mkdir -p "$TMP/bin" "$TMP/lock" "$TMP/remote/deploy/vps" "$TMP/bundle/source/deploy/vps" "$TMP/opt/netball/netballstats"
if [[ $(uname -s) == Darwin ]]; then
  cat > "$TMP/bin/flock" <<'PY'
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
  chmod +x "$TMP/bin/flock"
fi
printf 'previous source\n' > "$TMP/opt/netball/netballstats/previous"

# Only the disposable test copy changes the executable, privilege check and live paths.
python3 - "$ROOT/deploy/vps/github-deploy-receiver.sh" "$TMP" "$(id -u)" <<'PY'
import pathlib, sys
source, tmp, uid = sys.argv[1:]
s = pathlib.Path(source).read_text()
s = s.replace('[[ $(id -u) -eq 0 ]]', '[[ $(id -u) -eq ' + uid + ' ]]')
s = s.replace('GIT=/usr/bin/git', 'GIT=' + tmp + '/bin/git')
s = s.replace('LOCK=/run/netball-stats-deploy.lock', 'LOCK=' + tmp + '/lock/deploy.lock')
s = s.replace('for dir in / /run; do', 'for dir in ' + tmp + '/lock; do')
s = s.replace('flock -w 120 9', 'flock -w 3 9')
s = s.replace('PATH=/usr/sbin:/usr/bin:/sbin:/bin\nexport PATH', 'PATH=' + tmp + '/bin:/usr/sbin:/usr/bin:/sbin:/bin\nexport PATH')
s = s.replace('NETBALL_STATS_ENV_FILE="$work/stats.env"', 'NETBALL_STATS_SYSTEMD_DIR=' + tmp + '/systemd NETBALL_STATS_ENV_FILE="$work/stats.env"')
s = s.replace('NETBALL_STATS_DEPLOY_COMMIT="$commit" NETBALL_STATS_DEPLOY_LOCK_FD=9',
              'NETBALL_STATS_SYSTEMD_DIR=' + tmp + '/systemd NETBALL_STATS_REFRESH_CACHE_DIR=' + tmp + '/cache NETBALL_STATS_INTERNATIONAL_CACHE_DIR=' + tmp + '/international-cache NETBALL_STATS_REFRESH_CACHE_UID=' + uid + ' NETBALL_STATS_REFRESH_CACHE_GID=' + str(__import__('os').getgid()) + ' NETBALL_STATS_DEPLOY_COMMIT="$commit" NETBALL_STATS_DEPLOY_LOCK_FD=9')
s = s.replace('/opt/netball', tmp + '/opt/netball').replace('in /opt ', 'in ' + tmp + '/opt ')
s = s.replace('[[ $owner == 0 &&', '[[ $owner == ' + uid + ' &&')
s = s.replace('install -o root -g root -m 0600', 'install -m 0600')
if sys.platform == 'darwin':
    s = s.replace("stat -c '%u %a'", "stat -f '%u %Lp'").replace('mv -T ', 'mv ')
    s = s.replace("stat -c '%d:%i %u %a %h'", "stat -f '%d:%i %u %Lp %l'")
    s = s.replace("stat -Lc '%d:%i' /proc/$$/fd/9", "python3 -c 'import os; s=os.fstat(9); print(str(s.st_dev)+\":\"+str(s.st_ino))'")
pathlib.Path(tmp + '/receiver').write_text(s)
PY
chmod +x "$TMP/receiver"

# The mock checks the fixed HTTPS/ref and clean environment, then fetches from a local Git fixture.
cat > "$TMP/bin/git" <<EOF
#!/bin/bash
set -euo pipefail
[[ \${GIT_CONFIG_NOSYSTEM:-} == 1 && \${GIT_CONFIG_GLOBAL:-} == /dev/null ]]
[[ \${GIT_TERMINAL_PROMPT:-} == 0 && \${GIT_ATTR_NOSYSTEM:-} == 1 ]]
[[ -z \${GIT_CONFIG_COUNT:-} && -z \${GIT_SSH_COMMAND:-} && -z \${HTTPS_PROXY:-} && -z \${SECRET_INPUT:-} ]]
args=("\$@")
[[ " \${args[*]} " == *' core.hooksPath=/dev/null '* && " \${args[*]} " == *' http.followRedirects=false '* ]]
for i in "\${!args[@]}"; do
  if [[ \${args[i]} == archive && -e '$TMP/bad-archive.tar' ]]; then
    /bin/cat '$TMP/bad-archive.tar'
    exit 0
  fi
  if [[ \${args[i]} == fetch ]]; then
    if [[ -e '$TMP/hold-fetch' ]]; then
      echo entered > '$TMP/fetch-entered'
      while [[ -e '$TMP/hold-fetch' ]]; do sleep 0.02; done
    fi
    if grep -qx fetch '$LOG'; then
      [[ ! -e '$TMP/network-late' ]] || exit 1
      if [[ -e '$TMP/move-main' ]]; then
        '$REAL_GIT' -C '$TMP/remote' update-ref refs/heads/main "\$(<'$TMP/move-main')"
      fi
    fi
    printf 'fetch\n' >> '$LOG'
    [[ ! -e '$TMP/network-fail' ]] || exit 1
    [[ " \${args[*]} " == *' https://github.com/craigmoyle/netballstats.git +refs/heads/main:refs/remotes/origin/main '* ]]
    for j in "\${!args[@]}"; do
      [[ \${args[j]} != https://github.com/craigmoyle/netballstats.git ]] || args[j]='$TMP/remote'
    done
  fi
done
exec '$REAL_GIT' -c protocol.file.allow=always "\${args[@]}"
EOF
chmod +x "$TMP/bin/git"

cat > "$TMP/remote/deploy/vps/deploy.sh" <<EOF
#!/bin/bash
set -eu
if [[ \$1 == check ]]; then env_file=\$NETBALL_STATS_ENV_FILE; else env_file='$TMP/opt/netball/stats.env'; fi
[[ \$(<"\$env_file") == 'POSTGRES_ADMIN_PASSWORD=$SECRET' ]]
env_mode=\$(stat -c '%a' "\$env_file" 2>/dev/null || stat -f '%Lp' "\$env_file")
[[ \$env_mode == 600 ]]
[[ \$NETBALL_STATS_DEPLOY_COMMIT =~ ^[0-9a-f]{40}\$ ]]
[[ \$(<"\$(dirname "\$0")/../../marker") == trusted ]]
printf 'trusted %s %s\n' "\$1" "\$NETBALL_STATS_DEPLOY_COMMIT" >> '$LOG'
EOF
chmod +x "$TMP/remote/deploy/vps/deploy.sh"
printf '{}\n' > "$TMP/remote/package.json"
printf ':\n' > "$TMP/remote/deploy/vps/compose.yaml"
printf 'trusted\n' > "$TMP/remote/marker"
"$REAL_GIT" -C "$TMP/remote" init -q -b main
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com add .
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm old
OLD=$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)
printf 'new\n' > "$TMP/remote/new"
"$REAL_GIT" -C "$TMP/remote" add .
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm current
COMMIT=$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)

printf 'check\n' > "$TMP/bundle/deploy-mode"
printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"
printf 'POSTGRES_ADMIN_PASSWORD=%s\n' "$SECRET" > "$TMP/bundle/stats.env"
printf '#!/bin/bash\necho forged >> %s\n' "$LOG" > "$TMP/bundle/source/deploy/vps/deploy.sh"
printf 'forged\n' > "$TMP/bundle/source/marker"
make_bundle() { tar -cz -C "$TMP/bundle" . > "$TMP/input.tar.gz"; }
run_receiver() {
  # None of these caller-controlled settings may reach Git or override its fixed remote.
  SECRET_INPUT="$SECRET" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.file:///tmp/.insteadOf \
    GIT_CONFIG_VALUE_0=https://github.com/ HTTPS_PROXY=http://invalid \
    NETBALL_STATS_GIT_URL=file:///tmp/evil NETBALL_STATS_DEPLOY_LOCK_FD=999 "$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/output" 2>&1
}
assert_no_actions() {
  if grep -Eq '^trusted |^forged' "$LOG"; then echo 'Rejected input ran source.' >&2; exit 1; fi
  [[ -f $TMP/opt/netball/netballstats/previous ]] || { echo 'Rejected input changed live source.' >&2; exit 1; }
  [[ ! -e $TMP/opt/netball/stats.env ]] || { echo 'Rejected input installed env.' >&2; exit 1; }
}
reject() {
  : > "$LOG"
  if run_receiver; then echo "Accepted invalid input: $1" >&2; command cat "$TMP/output" >&2; exit 1; fi
  assert_no_actions
  if grep -Fq "$SECRET" "$TMP/output" "$LOG"; then echo 'Secret leaked.' >&2; exit 1; fi
}

# A normal workflow bundle succeeds; its source is still not trusted.
"$REAL_GIT" -C "$TMP/remote" archive "$COMMIT" | tar -x -C "$TMP/bundle/source"
make_bundle
: > "$LOG"
run_receiver || { echo 'Valid workflow bundle failed:' >&2; command cat "$TMP/output" >&2; exit 1; }
grep -Fxq "trusted check $COMMIT" "$LOG"

rm "$TMP/lock/deploy.lock"
ln -s "$TMP/forged-lock" "$TMP/lock/deploy.lock"
reject 'symlinked lock'
rm "$TMP/lock/deploy.lock"
chmod 777 "$TMP/lock"
reject 'writable lock directory'
chmod 700 "$TMP/lock"

# A forged current-SHA bundle must run only Git's archived source, never its sibling files.
printf '#!/bin/bash\necho forged >> %s\n' "$LOG" > "$TMP/bundle/source/deploy/vps/deploy.sh"
printf 'forged\n' > "$TMP/bundle/source/marker"
make_bundle
: > "$LOG"
run_receiver || { echo 'Forged-bundle check failed:' >&2; command cat "$TMP/output" >&2; exit 1; }
grep -Fxq "trusted check $COMMIT" "$LOG"
! grep -q '^forged' "$LOG"
[[ -f $TMP/opt/netball/netballstats/previous && ! -e $TMP/opt/netball/stats.env ]]
! grep -Fq "$SECRET" "$TMP/output" "$LOG"

for mode in check deploy; do
  printf '%s\n' "$mode" > "$TMP/bundle/deploy-mode"
  printf '%s\n' "$OLD" > "$TMP/bundle/commit"
  make_bundle; reject "$mode stale SHA"
  grep -q 'not the fetched main tip' "$TMP/output"
  printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"
  touch "$TMP/network-fail"
  make_bundle; reject "$mode network failure"
  rm "$TMP/network-fail"
  touch "$TMP/network-late"
  make_bundle; reject "$mode second fetch failure"
  rm "$TMP/network-late"
  printf '%s\n' "$OLD" > "$TMP/move-main"
  make_bundle; reject "$mode main moved during archive"
  grep -q 'not the fetched main tip' "$TMP/output"
  rm "$TMP/move-main"
  "$REAL_GIT" -C "$TMP/remote" update-ref refs/heads/main "$COMMIT"
done

printf 'invalid\n' > "$TMP/bundle/deploy-mode"
make_bundle; reject 'invalid mode'
printf 'check\n' > "$TMP/bundle/deploy-mode"
printf 'not-a-commit\n' > "$TMP/bundle/commit"
make_bundle; reject 'invalid commit'
printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"

# Only the Stats settings, once each, with nothing Compose or a shell would expand.
for bad in 'COMPOSE_PROJECT_NAME=other' 'DOCKER_HOST=tcp://example' 'STATS_API_DB_PASSWORD="quoted"' \
  'STATS_API_DB_PASSWORD=$HOME' 'STATS_API_DB_PASSWORD=a b' $'STATS_PRIMARY_DOMAIN=a\nSTATS_PRIMARY_DOMAIN=b' 'STATS_PRIMARY_DOMAIN'; do
  printf '%s\n' "$bad" > "$TMP/bundle/stats.env"
  make_bundle; reject "stats.env: $bad"
  grep -q 'stats.env has' "$TMP/output"
done
printf 'POSTGRES_ADMIN_PASSWORD=%s\n' "$SECRET" > "$TMP/bundle/stats.env"

# Reject traversal, absolute paths, duplicate control files, symlinks and hardlinks anywhere in the bundle.
for bad in traversal absolute symlink hardlink duplicate env-symlink; do
  make_bundle
  python3 - "$TMP/input.tar.gz" "$bad" <<'PY'
import io, sys, tarfile
path, bad = sys.argv[1:]
with tarfile.open(path, 'r:gz') as f:
    entries = [(m, f.extractfile(m).read() if m.isfile() else None) for m in f]
with tarfile.open(path, 'w:gz') as f:
    for member, data in entries:
        if bad == 'env-symlink' and member.name.lstrip('./') == 'stats.env': continue
        f.addfile(member, io.BytesIO(data) if data is not None else None)
    name = {'traversal': 'source/../../escape', 'absolute': '/tmp/escape',
            'symlink': 'source/link', 'hardlink': 'source/link', 'duplicate': 'commit',
            'env-symlink': 'stats.env'}[bad]
    member = tarfile.TarInfo(name)
    if bad in ('symlink', 'env-symlink'): member.type, member.linkname = tarfile.SYMTYPE, '/tmp'
    if bad == 'hardlink': member.type, member.linkname = tarfile.LNKTYPE, 'commit'
    f.addfile(member)
PY
  reject "$bad bundle"
done

# Even independently fetched source may not contain links.
ln -s /tmp "$TMP/remote/bad-link"
"$REAL_GIT" -C "$TMP/remote" add bad-link
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm symlink
LINK_COMMIT=$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)
printf '%s\n' "$LINK_COMMIT" > "$TMP/bundle/commit"
make_bundle; reject 'trusted archive symlink'
"$REAL_GIT" -C "$TMP/remote" reset -q --hard "$COMMIT"
printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"
python3 - "$TMP/bad-archive.tar" <<'PY'
import tarfile, sys
with tarfile.open(sys.argv[1], 'w') as archive:
    archive.addfile(tarfile.TarInfo('../escape'))
PY
make_bundle; reject 'trusted archive traversal'
rm "$TMP/bad-archive.tar"

# Exercise the real deploy preflight with the independently archived scope files.
mkdir -p "$TMP/remote/scripts" "$TMP/remote/R" "$TMP/remote/config" "$TMP/systemd"
cp "$ROOT/deploy/vps/deploy.sh" "$TMP/remote/deploy/vps/deploy.sh"
python3 - "$TMP/remote/deploy/vps/deploy.sh" "$TMP" "$(id -u)" <<'PY'
import pathlib, sys
path, tmp, uid = sys.argv[1:]
s = pathlib.Path(path).read_text()
s = s.replace('[[ $(id -u) -eq 0 ]]', '[[ $(id -u) -eq ' + uid + ' ]]')
s = s.replace('LOCK=/run/netball-stats-deploy.lock', 'LOCK=' + tmp + '/lock/deploy.lock')
s = s.replace('for dir in / /run; do', 'for dir in ' + tmp + '/lock; do')
s = s.replace('/opt/netball/stats.env', tmp + '/opt/netball/stats.env')
s = s.replace('[[ $owner == 0 &&', '[[ $owner == ' + uid + ' &&')
s = s.replace('flock -w 120 9', 'flock -w 3 9')
if sys.platform == 'darwin':
    s = s.replace("stat -c '%u %a'", "stat -f '%u %Lp'")
    s = s.replace("stat -c '%d:%i %u %a %h'", "stat -f '%d:%i %u %Lp %l'")
    s = s.replace("stat -Lc '%d:%i' /proc/$$/fd/9", "python3 -c 'import os; s=os.fstat(9); print(str(s.st_dev)+\":\"+str(s.st_ino))'")
pathlib.Path(path).write_text(s)
PY
cp "$TMP/remote/deploy/vps/deploy.sh" "$TMP/deploy-test"
cp "$ROOT/scripts/check_international_scope.R" "$TMP/remote/scripts/"
printf 'staged policy\n' > "$TMP/remote/R/international_scope.R"
printf 'staged mapping\n' > "$TMP/remote/config/international-senior-national-sides.csv"
cat > "$TMP/bin/docker" <<EOF
#!/bin/bash
set -eu
case "\$*" in
  'info'|'network inspect '*|'image inspect netball-stats-api:vps'|*' config -q') exit 0 ;;
  *' stats-full-refresh '*)
    while ((\$#)); do
      if [[ \$1 == --volume ]]; then volume=\$2; break; fi
      shift
    done
    source_dir=\${volume%:/scope-source:ro}
    [[ -f \$source_dir/config/international-senior-national-sides.csv ]] || exit 1
    [[ \$(<"\$source_dir/R/international_scope.R") == 'staged policy' ]] || exit 1
    [[ \$(<"\$source_dir/config/international-senior-national-sides.csv") == 'staged mapping' ]] || exit 1
    [[ -f \$source_dir/scripts/check_international_scope.R ]] || exit 1
    if [[ -e '$TMP/monitor' ]]; then
      mkdir '$TMP/active' || { echo overlap >> '$LOG'; exit 1; }
      sleep 0.15
      rmdir '$TMP/active'
    fi
    echo 'checked archived scope' >> '$LOG' ;;
  *' ps -q stats-api'|*' ps -q stats-web') exit 0 ;;
  *) exit 2 ;;
esac
EOF
printf '#!/bin/bash\nexit 0\n' > "$TMP/bin/systemctl"
chmod +x "$TMP/bin/docker" "$TMP/bin/systemctl"
"$REAL_GIT" -C "$TMP/remote" add .
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm preflight
printf '%s\n' "$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)" > "$TMP/bundle/commit"
make_bundle
: > "$LOG"
run_receiver || { echo 'Real preflight failed:' >&2; command cat "$TMP/output" >&2; exit 1; }
grep -Fxq 'checked archived scope' "$LOG"
[[ -f $TMP/opt/netball/netballstats/previous && ! -e $TMP/opt/netball/stats.env ]]

# Both waiters must remain outside verification/preflight until the first exits.
printf 'POSTGRES_ADMIN_PASSWORD=%s\n' "$SECRET" > "$TMP/operator.env"
chmod 600 "$TMP/operator.env"
operator_check() {
  PATH="$TMP/bin:$PATH" NETBALL_STATS_ENV_FILE="$TMP/operator.env" \
    NETBALL_STATS_SYSTEMD_DIR="$TMP/systemd" NETBALL_STATS_DEPLOY_COMMIT="$COMMIT" \
    "$TMP/remote/deploy/vps/deploy.sh" check
}
: > "$LOG"; touch "$TMP/monitor" "$TMP/hold-fetch"
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/first.out" 2>&1 & first=$!
for ((i=0; i<300; i++)); do [[ -e $TMP/fetch-entered ]] && break; sleep 0.01; done
[[ -e $TMP/fetch-entered ]] || { echo 'First receiver never reached fetch.' >&2; exit 1; }
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/second.out" 2>&1 & second=$!
operator_check > "$TMP/operator.out" 2>&1 & operator=$!
sleep 0.2
kill -0 "$first"; kill -0 "$second"; kill -0 "$operator"
! grep -Eq '^(fetch|checked archived scope|overlap)$' "$LOG"
rm "$TMP/hold-fetch"
wait "$first" || { command cat "$TMP/first.out" >&2; exit 1; }
wait "$second" || { command cat "$TMP/second.out" >&2; exit 1; }
wait "$operator" || { command cat "$TMP/operator.out" >&2; exit 1; }
[[ $(grep -c '^checked archived scope$' "$LOG") == 3 ]]
! grep -q '^overlap$' "$LOG"
rm "$TMP/monitor" "$TMP/fetch-entered"

# Waiters time out before fetching or mutation, and a forged descriptor fails.
: > "$LOG"; touch "$TMP/hold-fetch"
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/first.out" 2>&1 & first=$!
for ((i=0; i<300; i++)); do [[ -e $TMP/fetch-entered ]] && break; sleep 0.01; done
[[ -e $TMP/fetch-entered ]]
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/timeout-receiver.out" 2>&1 & second=$!
operator_check > "$TMP/timeout-operator.out" 2>&1 & operator=$!
if wait "$second"; then echo 'Receiver did not time out.' >&2; exit 1; fi
if wait "$operator"; then echo 'Operator did not time out.' >&2; exit 1; fi
grep -q 'Timed out acquiring deploy lock' "$TMP/timeout-receiver.out"
grep -q 'Timed out acquiring deploy lock' "$TMP/timeout-operator.out"
! grep -Eq '^(fetch|checked archived scope)$' "$LOG"
if NETBALL_STATS_DEPLOY_LOCK_FD=9 operator_check 9>"$TMP/forged-lock" > "$TMP/forged.out" 2>&1; then
  echo 'Accepted forged lock descriptor.' >&2; exit 1
fi
grep -q 'Unsafe deploy lock' "$TMP/forged.out"
if NETBALL_STATS_DEPLOY_LOCK_FD=9 operator_check 9>>"$TMP/lock/deploy.lock" > "$TMP/forged.out" 2>&1; then
  echo 'Accepted another process’s lock.' >&2; exit 1
fi
grep -q 'Invalid inherited deploy lock' "$TMP/forged.out"
rm "$TMP/hold-fetch"
wait "$first" || { command cat "$TMP/first.out" >&2; exit 1; }
if NETBALL_STATS_DEPLOY_LOCK_FD=9 operator_check 9>>"$TMP/lock/deploy.lock" > "$TMP/forged.out" 2>&1; then
  echo 'Accepted an unlocked descriptor.' >&2; exit 1
fi
grep -q 'Inherited deploy lock is not held' "$TMP/forged.out"
rm "$TMP/fetch-entered"

"$REAL_GIT" -C "$TMP/remote" rm -q config/international-senior-national-sides.csv
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm missing-mapping
printf '%s\n' "$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)" > "$TMP/bundle/commit"
make_bundle; reject 'missing archived mapping'
grep -q 'international scope preflight failed' "$TMP/output"
"$REAL_GIT" -C "$TMP/remote" reset -q --hard "$COMMIT"
printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"

# Successful deployment archives the previous source and installs a private env file.
printf 'POSTGRES_ADMIN_PASSWORD=old-secret\n' > "$TMP/opt/netball/stats.env"
chmod 600 "$TMP/opt/netball/stats.env"
printf 'deploy\n' > "$TMP/bundle/deploy-mode"
make_bundle
: > "$LOG"
run_receiver || { echo 'Valid deployment failed:' >&2; command cat "$TMP/output" >&2; exit 1; }
grep -Fxq "trusted deploy $COMMIT" "$LOG"
[[ -f $TMP/opt/netball/netballstats-pre-${COMMIT:0:7}/previous ]]
[[ $(<"$TMP/opt/netball/netballstats/marker") == trusted ]]
[[ $(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$TMP/opt/netball/stats.env") == 0o600 ]]
[[ $(<"$TMP/opt/netball/netballstats-pre-${COMMIT:0:7}/stats.env.previous") == 'POSTGRES_ADMIN_PASSWORD=old-secret' ]]
[[ $(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$TMP/opt/netball/netballstats-pre-${COMMIT:0:7}/stats.env.previous") == 0o600 ]]
! grep -Fq "$SECRET" "$TMP/output" "$LOG"

# Repeat with real deploy-mode scripts: hold one build while the other receiver
# and an operator deployment queue behind it, then check all three complete.
cp "$TMP/deploy-test" "$TMP/remote/deploy/vps/deploy.sh"
mkdir -p "$TMP/remote/deploy/vps/systemd" "$TMP/remote/scripts" "$TMP/remote/R" "$TMP/remote/config"
printf 'unit\n' > "$TMP/remote/deploy/vps/systemd/netball-stats-test.service"
cp "$ROOT/scripts/check_international_scope.R" "$TMP/remote/scripts/"
printf 'staged policy\n' > "$TMP/remote/R/international_scope.R"
printf 'staged mapping\n' > "$TMP/remote/config/international-senior-national-sides.csv"
cat > "$TMP/bin/docker" <<EOF
#!/bin/bash
set -eu
case "\$*" in
  'info'|'network inspect '*|*' config -q'|*' stop '*|*' up '*|*' exec -T stats-api '*|*' stats-full-refresh '*|'run '*|'image tag '*) exit 0 ;;
  'image inspect --format '*) echo senior-womens-national-v1 ;;
  'image inspect '*) exit 0 ;;
  'inspect --format '*'.State.Health'*) echo healthy ;;
  'inspect --format '*'.Image'*) echo sha256:old ;;
  *' ps -q stats-api') echo api-cid ;;
  *' ps -q stats-web') echo web-cid ;;
  *' build stats-api stats-web')
    mkdir '$TMP/deploy-active' || { echo overlap >> '$LOG'; exit 1; }
    echo build >> '$LOG'
    if [[ ! -e '$TMP/build-entered' ]]; then
      touch '$TMP/build-entered'
      while [[ -e '$TMP/hold-build' ]]; do sleep 0.02; done
    fi ;;
  *) echo "unexpected docker: \$*" >&2; exit 2 ;;
esac
EOF
cat > "$TMP/bin/systemctl" <<EOF
#!/bin/bash
set -eu
rmdir '$TMP/deploy-active'
echo finished >> '$LOG'
EOF
chmod +x "$TMP/bin/docker" "$TMP/bin/systemctl"
"$REAL_GIT" -C "$TMP/remote" add .
"$REAL_GIT" -C "$TMP/remote" -c user.name=Test -c user.email=test@example.com commit -qm concurrent-deploy
DEPLOY_COMMIT=$("$REAL_GIT" -C "$TMP/remote" rev-parse HEAD)
printf '%s\n' "$DEPLOY_COMMIT" > "$TMP/bundle/commit"
make_bundle
: > "$LOG"; touch "$TMP/hold-build"
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/first-deploy.out" 2>&1 & first=$!
for ((i=0; i<500; i++)); do [[ -e $TMP/build-entered ]] && break; sleep 0.01; done
[[ -e $TMP/build-entered ]] || { command cat "$TMP/first-deploy.out" >&2; exit 1; }
"$TMP/receiver" < "$TMP/input.tar.gz" > "$TMP/second-deploy.out" 2>&1 & second=$!
PATH="$TMP/bin:$PATH" NETBALL_STATS_ENV_FILE="$TMP/operator.env" \
  NETBALL_STATS_SYSTEMD_DIR="$TMP/systemd" NETBALL_STATS_DEPLOY_COMMIT="$DEPLOY_COMMIT" \
  NETBALL_STATS_REFRESH_CACHE_DIR="$TMP/cache" NETBALL_STATS_INTERNATIONAL_CACHE_DIR="$TMP/international-cache" \
  NETBALL_STATS_REFRESH_CACHE_UID="$(id -u)" NETBALL_STATS_REFRESH_CACHE_GID="$(id -g)" \
  "$TMP/remote/deploy/vps/deploy.sh" deploy > "$TMP/operator-deploy.out" 2>&1 & operator=$!
sleep 0.2
kill -0 "$first"; kill -0 "$second"; kill -0 "$operator"
[[ $(grep -c '^fetch$' "$LOG") == 2 && $(grep -c '^build$' "$LOG") == 1 ]]
rm "$TMP/hold-build"
wait "$first" || { command cat "$TMP/first-deploy.out" >&2; exit 1; }
wait "$second" || { command cat "$TMP/second-deploy.out" >&2; exit 1; }
wait "$operator" || { command cat "$TMP/operator-deploy.out" >&2; exit 1; }
[[ $(grep -c '^build$' "$LOG") == 3 && $(grep -c '^finished$' "$LOG") == 3 ]]
! grep -q '^overlap$' "$LOG"

echo 'GitHub Stats deploy receiver tests passed.'
