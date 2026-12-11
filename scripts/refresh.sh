#!/usr/bin/env bash
# Rebuild and re-sign Volti onto a connected iPad (free Apple ID certs last 7 days).
set -euo pipefail
. "$HOME/.local/share/swiftly/env.sh"
export PATH="$HOME/.local/bin:$PATH"
cd "$(dirname "$0")/.."
sleep 5
xtool dev build -c release --ipa
scripts/stamp-sdk xtool/Volti.ipa
pymobiledevice3 developer dvt kill-by-name Volti --tunnel "" >/dev/null 2>&1 || true
xtool install --usb xtool/Volti.ipa
notify-send "Volti" "Re-signed and installed on iPad" 2>/dev/null || true
