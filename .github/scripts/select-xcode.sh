#!/bin/bash
# Selects the newest Xcode 27 on a GitHub-hosted runner. The project needs
# the Xcode 27 toolchain (Swift 6.4, macOS 27 SDK).
set -euo pipefail
xcode=$(ls -d /Applications/Xcode_27*.app 2>/dev/null | sort -V | tail -1 || true)
if [ -z "$xcode" ]; then
  echo "No Xcode 27 found in /Applications" >&2
  ls -d /Applications/Xcode*.app >&2 || true
  exit 1
fi
sudo xcode-select -s "$xcode/Contents/Developer"
xcodebuild -version
swift --version
