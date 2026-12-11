#!/bin/bash
# Builds the Release app (ad-hoc signed by Xcode, Quick Look extension
# embedded) and a DMG. Output: build/RyMac.app, build/RyMac-<version>-macOS.dmg.
#
# The app is not re-signed here: `codesign --deep` would drop the
# extension's sandbox entitlement.
set -euo pipefail
cd "$(dirname "$0")"

out=build
dd="$out/DerivedData"
mkdir -p "$out"

xcodebuild build -project Ryken.xcodeproj -scheme Ryken -configuration Release \
  -derivedDataPath "$dd" -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO \
  > "$out/xcodebuild.log" 2>&1 || { tail -30 "$out/xcodebuild.log"; exit 1; }

app="$out/RyMac.app"
rm -rf "$app"
ditto "$dd/Build/Products/Release/RyMac.app" "$app"
codesign --verify --deep --strict "$app"

version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg="$out/RyMac-$version-macOS.dmg"
stage="$out/dmg-stage"
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto "$app" "$stage/RyMac.app"
ln -s /Applications "$stage/Applications"
# hdiutil fails intermittently on hosted runners; retry before giving up.
for attempt in 1 2 3; do
  hdiutil create -volname "RyMac" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null && break
  if [ "$attempt" -eq 3 ]; then exit 1; fi
  echo "hdiutil create failed (attempt $attempt); retrying" >&2
  sleep $((attempt * 5))
done
rm -rf "$stage"
echo "built $app"
echo "built $dmg"
