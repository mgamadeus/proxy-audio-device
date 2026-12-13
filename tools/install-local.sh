#!/bin/bash
# Installs the locally built driver and restarts the audio service.
#   sudo tools/install-local.sh            install and restart
#   sudo tools/install-local.sh --verify   also check that the volume survives a restart
# Sound stops for a few seconds on each restart.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "Run with sudo." >&2
    exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
built="$root/build/Build/Products/Release/ProxyAudioDevice.driver"
target="/Library/Audio/Plug-Ins/HAL/ProxyAudioDevice.driver"
user="${SUDO_USER:-}"

[ -d "$built" ] || { echo "Not built yet: run ./build-local.sh first." >&2; exit 1; }
codesign --verify --strict "$built"

as_user() { sudo -u "$user" "$@"; }
volume() { as_user osascript -e 'output volume of (get volume settings)'; }
restart_audio() {
    killall coreaudiod
    # The driver connects to its target about a second after it is loaded.
    sleep 8
}

before=""
if [ -n "$user" ]; then before="$(volume || true)"; fi

rm -rf "$target"
cp -R "$built" "$target"
chown -R root:wheel "$target"
restart_audio
echo "Installed: $target"

if [ "${1:-}" = "--verify" ] && [ -n "$user" ]; then
    # Pegel puts the last level back by itself after a restart, which would hide a driver that forgot it.
    pegel_was_running=0
    if pgrep -x Pegel >/dev/null; then pegel_was_running=1; pkill -x Pegel; fi
    echo "Volume before install: ${before:-unknown}, after first restart: $(volume)"
    as_user osascript -e 'set volume output volume 23'
    sleep 2
    restart_audio
    after="$(volume)"
    echo "Set to 23, after second restart: $after"
    if [ "$after" = "23" ]; then echo "PASS: volume survives a restart"; else echo "FAIL: volume was not kept"; fi
    case "$before" in
        ''|*[!0-9]*) ;;
        *) as_user osascript -e "set volume output volume $before"; echo "Volume set back to $before" ;;
    esac
    if [ "$pegel_was_running" = 1 ] && [ -d "$root/Pegel/build/Pegel.app" ]; then
        as_user open "$root/Pegel/build/Pegel.app" || echo "Start Pegel again by hand."
    fi
fi
