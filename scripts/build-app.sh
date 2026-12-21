#!/bin/bash
# Builds dist/Tandem.app. Set SIGN_IDENTITY to choose a certificate; with a stable one,
# macOS keeps your permissions between builds. "-" signs without a certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
# Staged outside the project, because synced folders add attributes that break signing.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app=$stage/Tandem.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Tandem "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
icons=$stage/AppIcon.iconset
cat Sources/TandemCore/Emblem.swift scripts/icon.swift > "$stage/icon.swift"
swift "$stage/icon.swift" "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/{print $2; exit}')}
codesign --force --options runtime --entitlements Resources/Tandem.entitlements --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
mkdir -p dist
rm -rf dist/Tandem.app
ditto --noextattr "$app" dist/Tandem.app
echo "Built dist/Tandem.app"
