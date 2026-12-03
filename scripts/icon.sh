#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Rebuilds assets/AppIcon.icns and assets/logo.png from assets/logo.svg. Needs Google Chrome to draw the SVG.
set -euo pipefail
cd "${0:A:h}/.."
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
{ print '<style>*{margin:0}svg{display:block;width:1024px;height:1024px}</style>'; cat assets/logo.svg; } > "$t/logo.html"
"$chrome" --headless --disable-gpu --hide-scrollbars --user-data-dir="$t/profile" --force-device-scale-factor=1 \
  --default-background-color=00000000 --window-size=1024,1024 --screenshot="$PWD/assets/logo.png" "file://$t/logo.html" 2>/dev/null
mkdir "$t/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s assets/logo.png --out "$t/AppIcon.iconset/icon_${s}x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) assets/logo.png --out "$t/AppIcon.iconset/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$t/AppIcon.iconset" -o assets/AppIcon.icns
echo "Built assets/AppIcon.icns"
