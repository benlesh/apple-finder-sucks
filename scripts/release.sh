#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Tests and packs the version in AppInfo.swift as the .zip that people and "Check for Updates" download. The app installs itself (docs/installer.md).
# Add --publish to put it on GitHub, where every copy of the app can find it. See docs/updates.md.
# To get rid of the macOS warnings: SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=<name> scripts/release.sh
set -euo pipefail
cd "${0:A:h}/.."
sign_id="${SIGN_ID:-}"; notary="${NOTARY_PROFILE:-}"
[[ -z "$sign_id" && -z "$notary" ]] || [[ -n "$sign_id" && -n "$notary" ]] || { echo "Set both SIGN_ID and NOTARY_PROFILE, or neither."; exit 1; }
publish=0; [[ "${1:-}" == "--publish" ]] && publish=1
if (( publish )); then
  # What is published must be what is on GitHub.
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
  git fetch --quiet origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Push to main first. This commit is not the one on GitHub."; exit 1; }
fi
swift test
scripts/build-app.sh --universal
app="build/Apple Finder Sucks.app"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
[[ -z "$sign_id" ]] || codesign --force --options runtime --timestamp --sign "$sign_id" "$app"
codesign --verify --deep --strict "$app"
# The app looks for exactly this name. See Release.fileName.
zip="build/Apple-Finder-Sucks-$version.zip"
rm -f "$zip"
if [[ -n "$sign_id" ]]; then
  ditto -c -k --keepParent "$app" "$zip"
  xcrun notarytool submit "$zip" --keychain-profile "$notary" --wait
  xcrun stapler staple "$app"; spctl --assess --type execute "$app"
  rm -f "$zip"
fi
ditto -c -k --keepParent "$app" "$zip"
echo "Packed $zip"
(( publish )) || { echo "Not published. Run scripts/release.sh --publish to do that."; exit 0; }
gh release create "v$version" "$zip" --target "$(git rev-parse HEAD)" --title "$version" --generate-notes
