#!/bin/bash
# Builds Pegel.app (arm64) into build/ and signs it with the local "Developer ID Application" identity.
# This is the bundle for checks; install-app.sh puts it into /Applications.
set -euo pipefail
cd "$(dirname "$0")"

./fetch-cliairplay.sh
swift build -c release --arch arm64
binary="$(swift build -c release --arch arm64 --show-bin-path)/Pegel"

app="build/Pegel.app"
# The bundle says which commit it was built from: the build number counts the commits, PegelCommit names
# the commit ("+" marks uncommitted changes in Pegel/).
commit="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
[ -z "$(git status --porcelain -- . 2>/dev/null)" ] || commit="$commit+"
build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Pegel"
# The AirPlay sender, one process per speaker (a separate program under its own licence, GPL-3.0).
cp vendor/cliairplay "$app/Contents/MacOS/cliairplay"
cp vendor/cliairplay-LICENSE "$app/Contents/Resources/cliairplay-LICENSE"
cp vendor/cliairplay-THIRD_PARTY_NOTICES.md "$app/Contents/Resources/cliairplay-THIRD_PARTY_NOTICES.md"
# The app icon: design/logo/Pegel.icon (Icon Composer format: layers without a plate; the system draws the
# shape, glass and shadow). actool makes Assets.car from it, and Pegel.icns for systems before macOS 26.
icon_out="build/icon"
rm -rf "$icon_out"; mkdir -p "$icon_out"
xcrun actool design/logo/Pegel.icon --compile "$icon_out" --app-icon Pegel --platform macosx \
    --minimum-deployment-target 14.4 --output-partial-info-plist "$icon_out/partial.plist" >/dev/null
cp "$icon_out/Assets.car" "$icon_out/Pegel.icns" "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Pegel</string>
    <key>CFBundleIconFile</key><string>Pegel</string>
    <key>CFBundleIconName</key><string>Pegel</string>
    <key>CFBundleIdentifier</key><string>net.gerdan.Pegel</string>
    <key>CFBundleName</key><string>Pegel</string>
    <key>CFBundleDisplayName</key><string>Pegel</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>$build</string>
    <key>PegelCommit</key><string>$commit</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSUIElement</key><true/>
    <key>NSAudioCaptureUsageDescription</key><string>Pegel sendet den Ton des Mac an AirPlay-Lautsprecher.</string>
    <key>NSLocalNetworkUsageDescription</key><string>Pegel findet AirPlay-Lautsprecher im Netzwerk und sendet den Ton des Mac an sie.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_airplay._tcp</string>
        <string>_raop._tcp</string>
    </array>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

identity="$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | awk '{print $2}')"
codesign --force --sign "${identity:--}" --timestamp=none --identifier net.gerdan.Pegel.cliairplay "$app/Contents/MacOS/cliairplay"
codesign --force --sign "${identity:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built: $PWD/$app"
