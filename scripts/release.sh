#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Tests and packs the version in AppInfo.swift as the .zip that people and "Check for Updates" download. The app installs itself (docs/installer.md).
# Add --publish to put it on GitHub, where every copy of the app can find it. See docs/updates.md.
# GitHub Actions runs it with --publish when a merge to main changes the version (.github/workflows/release.yml).
# To get rid of the macOS warnings, sign and notarize: SIGN_ID="Developer ID Application: ..." and either NOTARY_PROFILE=<keychain profile>,
# or an App Store Connect API key as NOTARY_KEY=<path to .p8> NOTARY_KEY_ID=<id> NOTARY_ISSUER=<issuer id>.
# Without a Developer ID, SELF_SIGN_ID=<SHA-1 of the project's own certificate> signs with it and doesn't notarize. macOS still warns
# about the first download, but the app keeps the same identity from one version to the next, so its privacy grants (Full Disk Access,
# folders) carry over updates, and installed copies only take updates signed with that certificate.
set -euo pipefail
cd "${0:A:h}/.."
sign_id="${SIGN_ID:-}"; notary=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then notary=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_KEY:-}" ]]; then notary=(--key "$NOTARY_KEY" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}"); fi
[[ -z "$sign_id" && -z "$notary" ]] || [[ -n "$sign_id" && -n "$notary" ]] || { echo "Set SIGN_ID and a way to notarize, or neither."; exit 1; }
self_id="${SELF_SIGN_ID:-}"
[[ -z "$self_id" || -z "$sign_id" ]] || { echo "Set SIGN_ID or SELF_SIGN_ID, not both."; exit 1; }
publish=0; [[ "${1:-}" == "--publish" ]] && publish=1
# Once AppInfo.swift names the developer team, installed copies only take updates signed by it.
team=$(sed -n 's/.*static let developerTeam: String? = "\([A-Z0-9]*\)".*/\1/p' Sources/FilesApp/AppInfo.swift)
(( ! publish )) || [[ -z "$team" || -n "$sign_id" ]] || { echo "AppInfo.developerTeam is $team, so installed copies would refuse an unsigned release. Set up signing (docs/updates.md)."; exit 1; }
if (( publish )); then
  # What is published must be what is on GitHub.
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
  git fetch --quiet origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Push to main first. This commit is not the one on GitHub."; exit 1; }
  # Every copy compares version numbers, so each release must be higher than the last.
  version=$(sed -n 's/.*static let version = "\([0-9.]*\)".*/\1/p' Sources/FilesApp/AppInfo.swift)
  git fetch --quiet --tags origin
  ! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || { echo "v$version is already released. Raise the version in AppInfo.swift."; exit 1; }
  last=$(git tag --list 'v*' --sort=-v:refname | head -1)
  [[ -z "$last" || "$(printf '%s\n' "${last#v}" "$version" | sort -V | tail -1)" == "$version" ]] || { echo "$version is lower than the last release, $last."; exit 1; }
fi
swift test
scripts/build-app.sh --universal
app="build/Apple Finder Sucks.app"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
if [[ -n "$sign_id" ]]; then
  # Hardened runtime, required for notarizing. The app needs none of its exceptions, so there is no entitlements file.
  codesign --force --options runtime --timestamp --sign "$sign_id" "$app"
  signed_team=$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  [[ -z "$team" || "$signed_team" == "$team" ]] || { echo "Signed by team $signed_team, but AppInfo.developerTeam is $team. Installed copies would refuse this."; exit 1; }
elif [[ -n "$self_id" ]]; then
  # No timestamp: that service is only for Apple certificates. The designated requirement becomes this bundle ID and this certificate.
  codesign --force --timestamp=none --sign "$self_id" "$app"
  codesign -dr - "$app" 2>&1 | grep -q 'certificate [a-z]* = H"' || { echo "The app isn't signed with the certificate."; exit 1; }
fi
codesign --verify --deep --strict "$app"
# The app looks for exactly this name. See Release.fileName.
zip="build/Apple-Finder-Sucks-$version.zip"
rm -f "$zip"
if [[ -n "$sign_id" ]]; then
  ditto -c -k --keepParent "$app" "$zip"
  result=$(xcrun notarytool submit "$zip" $notary --wait --output-format json) || true
  echo "$result"
  sub=$(plutil -extract id raw -o - - <<< "$result" 2>/dev/null || true)
  if [[ "$(plutil -extract status raw -o - - <<< "$result" 2>/dev/null)" != Accepted ]]; then
    # Apple's reasons, file by file.
    [[ -z "$sub" ]] || xcrun notarytool log "$sub" $notary || true
    echo "Apple didn't notarize the app."; exit 1
  fi
  xcrun stapler staple "$app"; xcrun stapler validate "$app"
  spctl --assess --type execute --verbose "$app"
  rm -f "$zip"
fi
ditto -c -k --keepParent "$app" "$zip"
echo "Packed $zip"
(( publish )) || { echo "Not published. Run scripts/release.sh --publish to do that."; exit 0; }
gh release create "v$version" "$zip" --target "$(git rev-parse HEAD)" --title "$version" --generate-notes
