#!/bin/bash
# Builds Pegel and installs it as /Applications/Pegel.app: ends the running Pegel, replaces the installed
# bundle, starts the new one. The bundle in build/ is removed afterwards, so only one Pegel.app exists.
#   ./install-app.sh               build and install
#   ./install-app.sh --login-item  also switch "start at login" on for the installed app
# No sudo: /Applications is writable for administrators.
set -euo pipefail
cd "$(dirname "$0")"

target="/Applications/Pegel.app"
./make-app.sh

if pgrep -f "Pegel.app/Contents/MacOS/cliairplay" >/dev/null; then
    echo "Pegel is sending to AirPlay speakers right now; installing ends that."
fi
# Only the app itself: test instances carry arguments and do not match.
for pid in $(pgrep -f "Pegel.app/Contents/MacOS/Pegel$" || true); do kill "$pid"; done
sleep 1.5

rm -rf "$target"
ditto build/Pegel.app "$target"
rm -rf build/Pegel.app
codesign --verify --strict --deep "$target"

if [ "${1:-}" = "--login-item" ]; then
    "$target/Contents/MacOS/Pegel" --login-item on
fi
open "$target"
echo "Installed: $target ($(defaults read "$target/Contents/Info" PegelCommit))"
