#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/release
stage=$(mktemp -d build/release/stage.XXXXXX)
trap 'rm -rf "$stage"' EXIT
xcodebuild -project Stickits.xcodeproj -scheme Stickits -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  STICKITS_GOOGLE_CLIENT_ID="${STICKITS_GOOGLE_CLIENT_ID:-}" \
  STICKITS_GOOGLE_DESKTOP_KEY="${STICKITS_GOOGLE_DESKTOP_KEY:-}" \
  STICKITS_MICROSOFT_CLIENT_ID="${STICKITS_MICROSOFT_CLIENT_ID:-}" build -quiet
app=build/DerivedData/Build/Products/Release/Stickits.app
ditto "$app" "$stage/Stickits.app"
ln -s /Applications "$stage/Applications"
lipo "$stage/Stickits.app/Contents/MacOS/Stickits" -verify_arch arm64 x86_64
codesign --verify --strict --deep "$stage/Stickits.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
name="Stickits-$version-macOS.dmg"
hdiutil create -quiet -ov -format UDZO -volname Stickits -srcfolder "$stage" "build/release/$name"
hdiutil verify -quiet "build/release/$name"
(cd build/release && shasum -a 256 "$name" > "$name.sha256")
echo "Built build/release/$name"

