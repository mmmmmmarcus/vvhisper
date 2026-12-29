#!/bin/bash
# Builds the signed Google Play bundle. The upload key stays outside the repository
# and its password stays in the login Keychain.
set -euo pipefail
cd "$(dirname "$0")"
[[ "${VV_SERVICE_URL:-}" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?$ ]] || { echo "Set VV_SERVICE_URL to the HTTPS service origin" >&2; exit 1; }
export VV_UPLOAD_STORE="${VV_UPLOAD_STORE:-$HOME/Library/Application Support/vvhisper-release/android-upload.p12}"
[[ -f "$VV_UPLOAD_STORE" ]] || { echo "Upload key not found" >&2; exit 1; }
VV_UPLOAD_PASSWORD="$(security find-generic-password -a upload -s vvhisper-android-upload -w)"
export VV_UPLOAD_PASSWORD
./gradlew bundleRelease
echo "Bundle: $PWD/app/build/outputs/bundle/release/app-release.aab"
