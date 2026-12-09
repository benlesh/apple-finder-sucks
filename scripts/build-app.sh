#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Builds "build/Apple Finder Sucks.app". Add --open to start it, or --universal to make it run on Intel Macs too.
# The icon is assets/AppIcon.icns. The version is set in Sources/FilesApp/AppInfo.swift.
set -euo pipefail
cd "${0:A:h}/.."
# Universal builds are two builds joined with lipo. "swift build --arch arm64 --arch x86_64" goes through Xcode's build system,
# which on some Xcode versions rejects the Swift 5 language mode in Package.swift.
triples=(); [[ " $* " == *" --universal "* ]] && triples=(arm64-apple-macosx x86_64-apple-macosx)
version=$(sed -n 's/.*static let version = "\([0-9.]*\)".*/\1/p' Sources/FilesApp/AppInfo.swift)
[[ -n "$version" ]] || { echo "No version found in AppInfo.swift"; exit 1; }
if (( ${#triples} )); then
  for t in $triples; do swift build -c release --triple $t --product FilesApp; done
  mkdir -p build; bin="build/FilesApp-universal"
  lipo -create -output "$bin" $(for t in $triples; do echo "$(swift build -c release --triple $t --show-bin-path)/FilesApp"; done)
else
  swift build -c release --product FilesApp
  bin="$(swift build -c release --show-bin-path)/FilesApp"
fi
name="Apple Finder Sucks"
app="build/$name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns assets/installer/jobs-*.png "$app/Contents/Resources/"
cp scripts/open.sh "$app/Contents/Resources/"
# The finder-sucks command. Install Terminal Integration links to it (TerminalCommand.swift).
install -m 755 scripts/finder-sucks.sh "$app/Contents/Resources/finder-sucks"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cp "$bin" "$app/Contents/MacOS/$name"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>com.benlesh.apple-finder-sucks</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Copyright (c) 2026 Ben Lesh &lt;ben@benlesh.com&gt;</string>
<key>NSDesktopFolderUsageDescription</key><string>To show the files on your desktop.</string>
<key>NSDocumentsFolderUsageDescription</key><string>To show the files in your Documents folder.</string>
<key>NSDownloadsFolderUsageDescription</key><string>To show the files in your Downloads folder.</string>
<key>NSRemovableVolumesUsageDescription</key><string>To show the files on drives you connect.</string>
<key>NSNetworkVolumesUsageDescription</key><string>To show the files on network drives.</string>
<key>NSFileProviderDomainUsageDescription</key><string>To show the files in your cloud drives.</string>
<key>NSAppleEventsUsageDescription</key><string>To quit Finder, only if you turn on Quit Finder in Settings.</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>CFBundleDocumentTypes</key><array>
<dict><key>CFBundleTypeName</key><string>Folder</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.folder</string><string>public.volume</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Saved Search</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Owner</string><key>CFBundleTypeIconSystemGenerated</key><true/><key>LSItemContentTypes</key><array><string>com.benlesh.apple-finder-sucks.search</string></array></dict>
</array>
<key>CFBundleURLTypes</key><array>
<dict><key>CFBundleURLName</key><string>com.benlesh.apple-finder-sucks.search-link</string><key>CFBundleTypeRole</key><string>Viewer</string><key>CFBundleURLSchemes</key><array><string>afs</string></array></dict>
</array>
<key>UTExportedTypeDeclarations</key><array>
<dict><key>UTTypeIdentifier</key><string>com.benlesh.apple-finder-sucks.path</string><key>UTTypeConformsTo</key><array><string>public.data</string></array></dict>
<dict><key>UTTypeIdentifier</key><string>com.benlesh.apple-finder-sucks.favorite</string><key>UTTypeConformsTo</key><array><string>public.data</string></array></dict>
<dict><key>UTTypeIdentifier</key><string>com.benlesh.apple-finder-sucks.search</string><key>UTTypeDescription</key><string>Saved Search</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>afsearch</string></array></dict></dict>
</array>
</dict></plist>
P
codesign --force --sign - "$app"
echo "Built $app, version $version"
[[ " $* " == *" --open "* ]] && open "$app" || true
