#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export VV_SERVICE_URL="${VV_SERVICE_URL:-}"
[[ "$VV_SERVICE_URL" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?/?$ ]] || { echo "Set VV_SERVICE_URL to the HTTPS service origin" >&2; exit 1; }
python3 scripts/prepare-rime.py
python3 scripts/prepare-grammar.py
python3 scripts/compile-rime.py
VV_VOICE_ORIGIN="$VV_SERVICE_URL" xcodegen generate
scratch=$(mktemp -d "${TMPDIR:-/tmp}/vvhisper-ios-archive.XXXXXX")
trap 'rm -rf "$scratch"' EXIT INT TERM
archive="build/testflight/vvhisper-cloud-33.xcarchive"
[[ ! -e "$archive" ]] || { echo "Archive already exists: $archive" >&2; exit 1; }
xcodebuild -project vvhisperIOS.xcodeproj -scheme vvhisperIOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch" \
  -archivePath "$archive" -allowProvisioningUpdates archive
codesign --verify --deep --strict "$archive/Products/Applications/vvhisper.app"
python3 scripts/verify-voice-bundle.py "$archive/Products/Applications/vvhisper.app" "$VV_SERVICE_URL"
echo "Archive ready: $archive"
