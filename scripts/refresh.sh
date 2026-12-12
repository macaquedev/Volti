#!/usr/bin/env bash
# Rebuild and re-sign Volti onto a connected iPad (free Apple ID certs last 7 days).
# udev starts this on every USB (re)connection, and the iPad's link can reset many times a
# minute, so it runs at most once at a time and only when the last success is older than
# VOLTI_REFRESH_AFTER_HOURS (default 72). Pass --force to refresh regardless.
set -euo pipefail
. "$HOME/.local/share/swiftly/env.sh"
export PATH="$HOME/.local/bin:$PATH"
cd "$(dirname "$0")/.."

state="${XDG_STATE_HOME:-$HOME/.local/state}/volti"
mkdir -p "$state"
exec 9>"$state/refresh.lock"
flock -n 9 || { echo "refresh already running"; exit 0; }

stamp="$state/last-refresh"
max_age=$(( ${VOLTI_REFRESH_AFTER_HOURS:-72} * 3600 ))
if [[ "${1:-}" != --force && -f "$stamp" ]] && (( $(date +%s) - $(stat -c %Y "$stamp") < max_age )); then
  echo "last refresh $(date -r "$stamp"), not due yet"
  exit 0
fi

sleep 5
xtool dev build -c release --ipa
scripts/stamp-sdk xtool/Volti.ipa
scripts/close-app || true
timeout 600 xtool install --usb xtool/Volti.ipa
touch "$stamp"
notify-send "Volti" "Re-signed and installed on iPad" 2>/dev/null || true
