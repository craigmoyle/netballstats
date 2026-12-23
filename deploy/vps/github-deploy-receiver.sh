#!/bin/bash
# Installed out of band and invoked as root by the deployment key's forced command.
set -euo pipefail
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
[[ $(id -u) -eq 0 ]] || { echo 'Receiver must run as root.' >&2; exit 1; }

GIT=/usr/bin/git
work=$(mktemp -d /tmp/netball-stats-github.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/home" "$work/template" "$work/source"

# Validate every member, but retain only the three bundle inputs. Never extract bundle source.
# Git archives pass through the same path/type checks before files are created.
cat > "$work/unpack.py" <<'PY'
import os
import shutil
import sys
import tarfile

kind, dest = sys.argv[1:]
seen = set()
total = 0
wanted = {'deploy-mode': 32, 'commit': 64, 'stats.env': 65536}
try:
    with tarfile.open(fileobj=sys.stdin.buffer, mode='r|*') as archive:
        for member in archive:
            name = member.name
            parts = name.split('/')
            if name.startswith('/') or '..' in parts:
                raise ValueError('unsafe path')
            parts = [part for part in parts if part not in ('', '.')]
            if not parts:
                if not member.isdir():
                    raise ValueError('invalid root')
                continue
            name = '/'.join(parts)
            if name in seen or len(seen) >= 100000:
                raise ValueError('duplicate or too many paths')
            seen.add(name)
            if not (member.isdir() or member.isfile()):
                raise ValueError('links and special files are forbidden')
            if member.size < 0 or member.size > 256 * 1024 * 1024:
                raise ValueError('file too large')
            total += member.size
            if total > 1024 * 1024 * 1024:
                raise ValueError('archive too large')
            if kind == 'bundle':
                if name not in wanted:
                    continue
                if not member.isfile() or member.size > wanted[name]:
                    raise ValueError('invalid input')
                with open(os.path.join(dest, name), 'xb') as out:
                    shutil.copyfileobj(archive.extractfile(member), out)
            else:
                target = os.path.join(dest, *parts)
                if member.isdir():
                    os.makedirs(target, exist_ok=True)
                else:
                    os.makedirs(os.path.dirname(target), exist_ok=True)
                    with open(target, 'xb') as out:
                        shutil.copyfileobj(archive.extractfile(member), out)
                    os.chmod(target, 0o755 if member.mode & 0o111 else 0o644)
    if kind == 'bundle' and not wanted.keys() <= seen:
        raise ValueError('missing input')
except (OSError, ValueError, tarfile.TarError, EOFError):
    print('Invalid deployment archive.', file=sys.stderr)
    sys.exit(1)
PY
python3 -I "$work/unpack.py" bundle "$work"
mode=$(tr -d '\r\n' < "$work/deploy-mode")
commit=$(tr -d '\r\n' < "$work/commit")
[[ $mode == check || $mode == deploy ]] || { echo 'Invalid deployment mode.' >&2; exit 1; }
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid deployment commit.' >&2; exit 1; }
chmod 0600 "$work/stats.env"
# Compose reads every line of this file, so take only the settings Stats uses, unquoted and unexpandable.
seen='|'
while IFS= read -r line || [[ -n $line ]]; do
  key=${line%%=*}
  value=${line#*=}
  case $key in
    STATS_PRIMARY_DOMAIN|POSTGRES_ADMIN_PASSWORD|STATS_DB_OWNER_PASSWORD|STATS_API_DB_PASSWORD|STATS_TELEMETRY_WRITER_PASSWORD|STATS_TELEMETRY_REPORT_PASSWORD) ;;
    *) echo 'stats.env has a line that is not a Stats setting.' >&2; exit 1 ;;
  esac
  [[ $line == *=* && $seen != *"|$key|"* && $value != *[!a-zA-Z0-9_./:@%+=,-]* ]] || {
    echo "stats.env has a duplicate or invalid $key. Store it unquoted, using only letters, digits and _./:@%+=,-" >&2; exit 1;
  }
  seen+="$key|"
done < "$work/stats.env"

# /run is root-controlled; never follow a pre-existing lock symlink.
LOCK=/run/netball-stats-deploy.lock
for dir in / /run; do
  [[ -d $dir && ! -L $dir ]] || { echo 'Unsafe deploy lock directory.' >&2; exit 1; }
  read -r owner permissions < <(stat -c '%u %a' "$dir")
  [[ $owner == 0 && $permissions =~ ^[0-7]+$ ]] && (( (8#$permissions & 022) == 0 )) || {
    echo 'Unsafe deploy lock directory.' >&2; exit 1;
  }
done
[[ ! -L $LOCK && ( ! -e $LOCK || -f $LOCK ) ]] || { echo 'Unsafe deploy lock.' >&2; exit 1; }
exec 9>>"$LOCK"
[[ -f $LOCK && ! -L $LOCK ]] || { echo 'Unsafe deploy lock.' >&2; exit 1; }
read -r lock_id owner permissions links < <(stat -c '%d:%i %u %a %h' "$LOCK")
[[ $owner == 0 && $permissions == 600 && $links == 1 && $lock_id == "$(stat -Lc '%d:%i' /proc/$$/fd/9)" ]] || {
  echo 'Unsafe deploy lock.' >&2; exit 1;
}
flock -w 120 9 || { echo 'Timed out acquiring deploy lock.' >&2; exit 1; }

# No inherited Git, TLS, proxy, credential, template or hook settings are trusted.
git_clean() {
  env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$work/home" \
    XDG_CONFIG_HOME="$work/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0 GIT_ATTR_NOSYSTEM=1 \
    "$GIT" -c core.hooksPath=/dev/null -c credential.helper= \
    -c http.followRedirects=false -c protocol.allow=never -c protocol.https.allow=always "$@"
}
git_clean -c init.templateDir="$work/template" init --bare -q "$work/repo.git"
verify_main() {
  git_clean -C "$work/repo.git" fetch -q --no-tags --depth=1 \
    https://github.com/craigmoyle/netballstats.git +refs/heads/main:refs/remotes/origin/main || {
    echo 'Could not fetch trusted main; retry deployment.' >&2; exit 1;
  }
  tip=$(git_clean -C "$work/repo.git" rev-parse --verify refs/remotes/origin/main^{commit})
  [[ $tip == "$commit" ]] || { echo 'Requested commit is not the fetched main tip; retry deployment.' >&2; exit 1; }
}
verify_main
git_clean -C "$work/repo.git" archive --format=tar "$commit" > "$work/source.tar"
python3 -I "$work/unpack.py" source "$work/source" < "$work/source.tar"
for required in package.json deploy/vps/deploy.sh deploy/vps/compose.yaml; do
  [[ -f $work/source/$required && ! -L $work/source/$required ]] || { echo 'Invalid trusted source.' >&2; exit 1; }
done
[[ -x $work/source/deploy/vps/deploy.sh ]] || { echo 'Invalid trusted source.' >&2; exit 1; }
# Root owns the entire staging tree; Docker needs to traverse and read source only.
chmod -R u=rwX,go=rX "$work/source"
chmod 0755 "$work"
# Detect a main move during archive construction before executing or replacing anything.
verify_main

if [[ $mode == check ]]; then
  env -i PATH="$PATH" NETBALL_STATS_ENV_FILE="$work/stats.env" \
    NETBALL_STATS_DEPLOY_COMMIT="$commit" NETBALL_STATS_DEPLOY_LOCK_FD=9 "$work/source/deploy/vps/deploy.sh" check
  exit 0
fi

# The deployment user must not be able to replace live source or its parents.
for path in /opt /opt/netball /opt/netball/netballstats; do
  [[ -d $path && ! -L $path ]] || { echo 'Unsafe deployment path.' >&2; exit 1; }
  read -r owner permissions < <(stat -c '%u %a' "$path")
  [[ $owner == 0 && $permissions =~ ^[0-7]+$ ]] && (( (8#$permissions & 022) == 0 )) || {
    echo 'Unsafe deployment path.' >&2; exit 1;
  }
done
backup="/opt/netball/netballstats-pre-${commit:0:7}"
if [[ -e $backup || -L $backup ]]; then
  backup+="-$(date -u +%Y%m%dT%H%M%SZ)"
fi
[[ ! -e $backup && ! -L $backup ]] || { echo 'Backup path already exists.' >&2; exit 1; }
mv -T /opt/netball/netballstats "$backup"
if ! cp -a "$work/source" /opt/netball/netballstats; then
  rm -rf /opt/netball/netballstats
  mv -T "$backup" /opt/netball/netballstats
  exit 1
fi
backup_env=""
if [[ -e /opt/netball/stats.env || -L /opt/netball/stats.env ]]; then
  if [[ ! -f /opt/netball/stats.env || -L /opt/netball/stats.env ]]; then
    rm -rf /opt/netball/netballstats
    mv -T "$backup" /opt/netball/netballstats
    echo 'Unsafe existing stats.env.' >&2
    exit 1
  fi
  backup_env="$backup/stats.env.previous"
  if ! cp -a /opt/netball/stats.env "$backup_env" || ! chmod 0600 "$backup_env"; then
    rm -rf /opt/netball/netballstats
    mv -T "$backup" /opt/netball/netballstats
    echo 'Could not back up existing stats.env.' >&2
    exit 1
  fi
fi
if ! install -o root -g root -m 0600 "$work/stats.env" /opt/netball/stats.env; then
  echo "Environment installation failed. Previous source retained at $backup; reconcile source and env before retrying." >&2
  exit 1
fi

if ! env -i PATH="$PATH" NETBALL_STATS_DEPLOY_COMMIT="$commit" NETBALL_STATS_DEPLOY_LOCK_FD=9 \
  /opt/netball/netballstats/deploy/vps/deploy.sh deploy; then
  if [[ -n $backup_env && -f $backup_env ]] && ! install -o root -g root -m 0600 "$backup_env" /opt/netball/stats.env; then
    echo "Deployment failed and previous stats.env could not be restored. Previous source retained at $backup." >&2
    exit 1
  fi
  # deploy.sh rolled the images back; put the matching source back too so the
  # refresh timers do not run the new compose file against the old image.
  if rm -rf /opt/netball/netballstats && mv -T "$backup" /opt/netball/netballstats; then
    echo "Deployment failed. Previous source and environment restored." >&2
  else
    echo "Deployment failed and previous source could not be restored. Previous source retained at $backup." >&2
  fi
  exit 1
fi

backup_list=$(ls -1dt /opt/netball/netballstats-pre-* 2>/dev/null || true)
for old_backup in $(printf '%s\n' "$backup_list" | tail -n +6); do
  [[ -n $old_backup ]] && rm -rf -- "$old_backup"
done

echo "Deployed commit $commit; previous source retained at $backup."
