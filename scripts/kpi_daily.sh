#!/usr/bin/env bash
# Daily KPI snapshot -> ../spec/kpi_log.md  (cron: 0 9 * * *)
# One block per public Actor (ats-jobs + apify-utils); KPI_ACTOR selects the Actor in kpi.py.
set -euo pipefail
ops() { "$HOME/.local/bin/ops-event" "$@" 2>/dev/null || true; }
trap 'ops apify-kpi fail "line $LINENO: $BASH_COMMAND"' ERR
cd "$(dirname "$0")/.."
# cron gets a bare PATH and no session D-Bus; without both every actor failed silently
# from at least 2026-09-09 ("no APIFY_TOKEN and no `apify` CLI on PATH").
export PATH="$HOME/.npm-global/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
# `apify auth token` reads the OS keyring over the session D-Bus, which cron does not export.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
# Plain assignment, not `export X=$(...)`: export would mask a failed substitution from set -e.
APIFY_TOKEN="${APIFY_TOKEN:-$(apify auth token)}"
export APIFY_TOKEN
ACTORS="aZfd1nEuYfHNDz2mt RB7nRHgOZUt8vfQ0J YF4WQE3mjgmvH4VKf 9bO5UGoeYbVqNjlNg IvKrXhrYi0ssivDOu j2Hhchj8IFP2gszxa kspHEgiVbbygCTYgm 5yuG1HwxAE6evpjMW"
FAILED_ACTORS=""
{ echo; echo "## $(date -u +%F)"; for a in $ACTORS; do echo '```'; KPI_ACTOR="$a" .venv/bin/python scripts/kpi.py || { echo "kpi.py failed for $a"; FAILED_ACTORS="$FAILED_ACTORS $a"; }; echo '```'; done; } >> ../spec/kpi_log.md
total=$(wc -w <<<"$ACTORS"); failed=$(wc -w <<<"$FAILED_ACTORS")
if [ "$failed" -gt 0 ]; then
  ops apify-kpi fail "$failed/$total actors failed:$FAILED_ACTORS" count=$((total - failed))
  exit 1
fi
ops apify-kpi ok "" count=$total
