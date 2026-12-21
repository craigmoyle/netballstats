#!/usr/bin/env bash
# The Caddy upstream list and the worker count in compose must describe the same ports.
set -euo pipefail
cd "$(dirname "$0")/.."
workers=$(sed -n 's/^[[:space:]]*NETBALL_STATS_API_WORKERS: "\([0-9]*\)".*/\1/p' deploy/vps/compose.yaml)
[[ -n $workers ]] || { echo 'compose.yaml must set NETBALL_STATS_API_WORKERS' >&2; exit 1; }
upstreams=$(sed -n 's/^[[:space:]]*reverse_proxy \(stats-api:[0-9a-z: -]*\) {$/\1/p' deploy/vps/Caddyfile)
expected=$(for ((i = 0; i < workers; i++)); do printf 'stats-api:%d ' $((8000 + i)); done)
[[ "$upstreams " == "$expected" ]] || { echo "Caddy upstreams '$upstreams' do not match $workers worker(s): '$expected'" >&2; exit 1; }
grep -q 'lb_policy client_ip_hash' deploy/vps/Caddyfile || { echo 'Caddy must hash clients to a worker (rate limits and continuations are per process)' >&2; exit 1; }
echo "API worker configuration is consistent ($workers workers)."
