#!/bin/bash
# Fetches the AirPlay sender Pegel starts for each speaker: cliairplay from Music Assistant
# (https://github.com/music-assistant/airplay-cli, GPL-3.0). Version and check sum are pinned here.
set -euo pipefail
cd "$(dirname "$0")"

version="v0.5.29"
expected="7157121c94e9a38bcc824b0c8028ff1e87d3420612d3b2910399c20792396a97"
url="https://github.com/music-assistant/airplay-cli/releases/download/$version"

mkdir -p vendor
if [ ! -x vendor/cliairplay ] || [ "$(cat vendor/cliairplay.version 2>/dev/null)" != "$version" ]; then
    curl -fsSL -o vendor/cliairplay.download "$url/cliairplay-macos-arm64"
    curl -fsSL -o vendor/cliairplay-LICENSE "$url/LICENSE"
    curl -fsSL -o vendor/cliairplay-THIRD_PARTY_NOTICES.md "$url/THIRD_PARTY_NOTICES.md"
    actual="$(shasum -a 256 vendor/cliairplay.download | awk '{print $1}')"
    if [ "$expected" != "$actual" ]; then
        echo "cliairplay: check sum mismatch (expected $expected, got $actual)" >&2
        rm -f vendor/cliairplay.download
        exit 1
    fi
    mv vendor/cliairplay.download vendor/cliairplay
    chmod +x vendor/cliairplay
    echo "$version" > vendor/cliairplay.version
fi
echo "cliairplay $(cat vendor/cliairplay.version): $PWD/vendor/cliairplay"
