#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 ../shared/scripts/prepare-private-credentials.py
python3 scripts/keyboard-skins.py
python3 scripts/prepare-rime.py
python3 scripts/compile-rime.py
xcodegen generate
scratch=$(mktemp -d "${TMPDIR:-/tmp}/vvhisper-ios-archive.XXXXXX")
trap 'rm -rf "$scratch"' EXIT INT TERM
archive="build/testflight/vvhisper-cloud-27.xcarchive"
[[ ! -e "$archive" ]] || { echo "Archive already exists: $archive" >&2; exit 1; }
xcodebuild -project vvhisperIOS.xcodeproj -scheme vvhisperIOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch" \
  -archivePath "$archive" -allowProvisioningUpdates archive
codesign --verify --deep --strict "$archive/Products/Applications/vvhisper.app"
echo "Archive ready: $archive"
