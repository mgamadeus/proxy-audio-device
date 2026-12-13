#!/bin/bash
# Builds the driver and the settings app for this Mac (arm64) and signs them with the
# local "Developer ID Application" identity. Output: build/Build/Products/Release/
set -euo pipefail
cd "$(dirname "$0")"

team="$(security find-identity -v -p codesigning | grep "Developer ID Application" | sed -E 's/.*\(([A-Z0-9]+)\)".*/\1/' | head -1)"
if [ -z "$team" ]; then
    echo "No 'Developer ID Application' identity found in the keychain" >&2
    exit 1
fi

for scheme in "ProxyAudioDevice" "Proxy Audio Device Settings"; do
    xcodebuild -project proxyAudioDevice.xcodeproj -scheme "$scheme" -configuration Release \
        -derivedDataPath build \
        MACOSX_DEPLOYMENT_TARGET=13.0 ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM="$team" \
        PROVISIONING_PROFILE_SPECIFIER="" OTHER_CODE_SIGN_FLAGS="--timestamp=none" \
        build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
done

products="build/Build/Products/Release"
codesign --verify --strict "$products/ProxyAudioDevice.driver"
codesign --verify --strict "$products/Proxy Audio Device Settings.app"
echo "Built: $PWD/$products"
