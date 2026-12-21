#!/bin/bash
# Run N single-threaded plumber workers in one container (ports PORT .. PORT+N-1).
# The web proxy spreads clients across them by IP hash, so one slow request only
# stalls the clients on its worker. Per-process state (rate limits, Ask the Stats
# continuations) stays correct because a client always lands on the same worker.
set -euo pipefail

workers=${NETBALL_STATS_API_WORKERS:-1}
[[ $workers =~ ^[1-8]$ ]] || { echo "NETBALL_STATS_API_WORKERS must be 1-8, got '$workers'" >&2; exit 1; }
base=${PORT:-${NETBALL_STATS_PORT:-8000}}

pids=()
stop_workers() { kill "${pids[@]}" 2>/dev/null || true; }
trap stop_workers EXIT
trap 'exit 143' TERM INT

for ((i = 0; i < workers; i++)); do
  PORT=$((base + i)) Rscript --no-restore --no-save --no-site-file -e \
    "Sys.setenv(R_PROFILE=''); pr <- plumber::plumb('api/plumber.R'); pr\$run(host = Sys.getenv('NETBALL_STATS_HOST', '0.0.0.0'), port = as.integer(Sys.getenv('PORT')))" &
  pids+=("$!")
done

# If any worker dies, stop the container so the restart policy replaces them all.
wait -n
exit 1
