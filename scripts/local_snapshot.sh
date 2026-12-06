#!/usr/bin/env bash
# Daily ats-history sweep on this PC (replaces the 32 Apify schedules, disabled 2026-12-06).
# Same Actor code, same 32-shard split, run one shard after another against the local copy of
# the store (scripts/local_history.py pull). No Apify token reaches the runs, so they can only
# touch .local_history/. Cron: 0 12 * * *  (03:00 UTC, the old shard-0 slot).
set -uo pipefail
ops() { "$HOME/.local/bin/ops-event" "$@" 2>/dev/null || true; }
cd "$(dirname "$0")/.."
ROOT=$PWD
LOG=$ROOT/.local_history/runs.log
mkdir -p "$ROOT/.local_history"
[ -d "$ROOT/.local_history/key_value_stores/ats-history" ] || {
  ops ats-history-local fail "no local archive: run scripts/local_history.py pull"; exit 1; }

export CRAWLEE_STORAGE_DIR=$ROOT/.local_history PYTHONPATH=$ROOT
export SNAPSHOT_DEADLINE_SECS=3600   # free locally: let a heavy removal day finish verifying
unset APIFY_TOKEN APIFY_IS_AT_HOME
SHARDS=32
failed=""
for shard in $(seq 0 $((SHARDS - 1))); do
  input=$ROOT/.local_history/key_value_stores/default/INPUT.json
  mkdir -p "$(dirname "$input")"
  # costCeilingUsd is the guard's own estimate of Apify billing; nothing is billed here.
  printf '{"shard": %d, "shardCount": %d, "costCeilingUsd": 5.0}' "$shard" "$SHARDS" > "$input"
  if ! (cd actors/ats-history-snapshot && CRAWLEE_PURGE_ON_START=0 "$ROOT/.venv/bin/python" -m src.main) \
       >> "$LOG" 2>&1; then
    failed="$failed $shard"
  fi
  grep -o "shard=$shard/$SHARDS d=[^ ]* .*" "$LOG" | tail -1 | cut -c1-200
done
if [ -n "$failed" ]; then
  ops ats-history-local fail "shards failed:$failed (see .local_history/runs.log)"
  exit 1
fi
ops ats-history-local ok "$SHARDS shards"
