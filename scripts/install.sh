# Shared by interactive deployment and automatic certificate refresh.
. ~/.local/share/swiftly/env.sh
state="${XDG_STATE_HOME:-$HOME/.local/state}/volti"
mkdir -p "$state"
exec 9>"$state/refresh.lock"

build_and_install() (
    log=
    stamp=$(mktemp)
    trap 'rm -f "$stamp" "$log"' EXIT
    log=$(mktemp)
    if ! xtool dev build -c "$1" --ipa >"$log" 2>&1; then
        grep -E 'error:' "$log" || tail -20 "$log"
        echo "deploy: build failed, nothing installed" >&2
        exit 1
    fi
    grep -E 'error:|Build complete' "$log" || true
    if [ ! xtool/Volti.ipa -nt "$stamp" ]; then
        echo "deploy: no fresh IPA was built, nothing installed" >&2
        exit 1
    fi
    scripts/stamp-sdk xtool/Volti.ipa >/dev/null
    scripts/close-app Volti
    timeout 600 xtool install --usb xtool/Volti.ipa 2>&1 | tail -10
)
