#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/netball-stats-receiver-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/bundle/source/deploy/vps"
LOG="$TMP/commands.log"
COMMIT=0123456789abcdef0123456789abcdef01234567

cat > "$TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >> "$MOCK_LOG"
if [[ ${1:-} == env ]]; then
  shift
  command env "$@"
fi
exit 0
EOF
chmod +x "$TMP/bin/sudo"

cat > "$TMP/bundle/source/deploy/vps/deploy.sh" <<EOF
#!/usr/bin/env bash
printf 'deploy %s commit=%s env=%s\n' "\$*" "\${NETBALL_STATS_DEPLOY_COMMIT:-}" "\${NETBALL_STATS_ENV_FILE:-}" >> "$LOG"
EOF
chmod +x "$TMP/bundle/source/deploy/vps/deploy.sh"
printf '{}\n' > "$TMP/bundle/source/package.json"
printf ':\n' > "$TMP/bundle/source/deploy/vps/compose.yaml"
printf 'check\n' > "$TMP/bundle/deploy-mode"
printf '%s\n' "$COMMIT" > "$TMP/bundle/commit"
printf 'STATS_PRIMARY_DOMAIN=statsball.net\n' > "$TMP/bundle/stats.env"
tar -cz -C "$TMP/bundle" . > "$TMP/check.tar.gz"

PATH="$TMP/bin:$PATH" MOCK_LOG="$LOG" \
  "$ROOT/deploy/vps/github-deploy-receiver.sh" < "$TMP/check.tar.gz"

grep -Fq "deploy check commit=$COMMIT" "$LOG"
grep -Fq 'sudo chown root:root' "$LOG"
if grep -Fq 'sudo mv /opt/netball/netballstats' "$LOG"; then
  echo 'Check mode must not replace production source.' >&2
  exit 1
fi

echo 'GitHub Stats deploy receiver check-mode tests passed.'
