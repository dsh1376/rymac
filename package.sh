#!/bin/bash
# Build the universal, ad-hoc signed Release app and DMG in build/.
set -euo pipefail
cd -P "$(dirname "$0")"

out=build
dd="$out/DerivedData"
product="$dd/Build/Products/Release/RyMac.app"
app="$out/RyMac.app"
stage="$out/dmg-stage"
staged_app="$stage/RyMac.app"
mkdir -p "$out"

# Xcode registers the product with Launch Services. Unregister each build
# path before removing it so System Settings can drop its extension row.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
unregister() {
  local result
  if ! result=$("$lsregister" -u "$PWD/$1" 2>&1); then
    # An app that is not registered, or not there, returns kLSApplicationNotFoundErr.
    if [[ "$result" != *": -10814"* ]]; then
      echo "$result" >&2
      return 1
    fi
  fi
}

# A bundle left in DerivedData can be discovered again after unregistration.
# Keep the build cache, but retire both temporary apps even on failure.
cleanup() {
  local status=$?
  unregister "$product" || status=1
  unregister "$staged_app" || status=1
  rm -rf "$product" "$stage" || status=1
  exit "$status"
}
trap cleanup EXIT

# Discard bundles from older builds before Xcode can register them again.
unregister "$product"
unregister "$staged_app"
rm -rf "$product" "$stage"
xcodebuild build -project Ryken.xcodeproj -scheme Ryken -configuration Release \
  -derivedDataPath "$dd" -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO \
  > "$out/xcodebuild.log" 2>&1 || { tail -30 "$out/xcodebuild.log"; exit 1; }

ditto "$product" "$staged_app"
codesign --verify --deep --strict "$staged_app"

version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$staged_app/Contents/Info.plist")
dmg="$out/RyMac-$version-macOS.dmg"
ln -s /Applications "$stage/Applications"
# hdiutil fails intermittently on hosted runners; retry before giving up.
for attempt in 1 2 3; do
  hdiutil create -volname "RyMac" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null && break
  if [ "$attempt" -eq 3 ]; then exit 1; fi
  echo "hdiutil create failed (attempt $attempt); retrying" >&2
  sleep $((attempt * 5))
done
# Replace the previous output only after the new package has passed verification.
unregister "$app"
rm -rf "$app"
mv "$staged_app" "$app"
unregister "$app"
echo "built $app"
echo "built $dmg"
