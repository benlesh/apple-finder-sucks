#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Builds "build/Apple Finder Sucks.app". Add --open to start it. The icon comes from scripts/icon.sh.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product FilesApp
name="Apple Finder Sucks"
app="build/$name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cp "$(swift build -c release --show-bin-path)/FilesApp" "$app/Contents/MacOS/$name"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>dev.local.apple-finder-sucks</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Copyright (c) 2026 Ben Lesh &lt;ben@benlesh.com&gt;</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>UTExportedTypeDeclarations</key><array>
<dict><key>UTTypeIdentifier</key><string>dev.local.apple-finder-sucks.path</string><key>UTTypeConformsTo</key><array><string>public.data</string></array></dict>
<dict><key>UTTypeIdentifier</key><string>dev.local.apple-finder-sucks.favorite</string><key>UTTypeConformsTo</key><array><string>public.data</string></array></dict>
</array>
</dict></plist>
P
codesign --force --sign - "$app"
echo "Built $app"
[[ "${1:-}" == "--open" ]] && open "$app" || true
