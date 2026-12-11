#!/bin/bash
# Builds the Release app (ad-hoc signed by Xcode, Quick Look extension
# embedded) and a DMG. Output: build/RYKEN Native.app, build/RYKEN-Native-<version>-macOS.dmg.
#
# The app is copied as "RYKEN Native.app" so it does not replace the Tauri
# port's RYKEN.app in /Applications. It is not re-signed here: `codesign
# --deep` would drop the extension's sandbox entitlement.
set -euo pipefail
cd "$(dirname "$0")"

out=build
dd="$out/DerivedData"
mkdir -p "$out"

xcodebuild build -project Ryken.xcodeproj -scheme Ryken -configuration Release \
  -derivedDataPath "$dd" -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO \
  > "$out/xcodebuild.log" 2>&1 || { tail -30 "$out/xcodebuild.log"; exit 1; }

app="$out/RYKEN Native.app"
rm -rf "$app"
ditto "$dd/Build/Products/Release/RYKEN.app" "$app"
codesign --verify --deep --strict "$app"

version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg="$out/RYKEN-Native-$version-macOS.dmg"
stage="$out/dmg-stage"
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto "$app" "$stage/RYKEN Native.app"
ln -s /Applications "$stage/Applications"
# hdiutil fails intermittently on hosted runners; retry before giving up.
for attempt in 1 2 3; do
  hdiutil create -volname "RYKEN Native" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null && break
  if [ "$attempt" -eq 3 ]; then exit 1; fi
  echo "hdiutil create failed (attempt $attempt); retrying" >&2
  sleep $((attempt * 5))
done
rm -rf "$stage"
echo "built $app"
echo "built $dmg"
