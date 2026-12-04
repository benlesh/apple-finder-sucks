#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Lets a real build install itself with made-up drags: copy itself, trash the download, open the installed copy, quit.
# It goes into a temporary folder, not your Applications. The test download ends up in the Trash, because that is what is being tested.
# Leave the window alone. Pictures of the steps are left in the folder it prints.
set -euo pipefail
cd "${0:A:h}/.."
name="Apple Finder Sucks"
scripts/build-app.sh >/dev/null
swift build --product FilesApp 2>&1 | grep -E "error:" && exit 1
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "build/$name.app/Contents/Info.plist")
t=$(mktemp -d); t=${t:A}; apps="$t/Applications"; mkdir "$apps" "$t/pictures" "$t/download"
download="$t/download/$name.app"; ditto "build/$name.app" "$download"
ditto -c -k --keepParent "$download" "$t/download/Apple-Finder-Sucks-$version.zip"
# The made-up mouse is only in debug builds.
cp .build/debug/FilesApp "$download/Contents/MacOS/$name"
codesign --force --sign - "$download" 2>/dev/null
windows() { swift - "$1" <<'S'
import CoreGraphics
import Foundation
let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
let sizes = all.filter { "\($0["kCGWindowOwnerPID"] ?? "")" == CommandLine.arguments[1] && $0["kCGWindowLayer"] as? Int == 0 }.compactMap { ($0["kCGWindowBounds"] as? [String: Double]).map { "\(Int($0["Width"]!))x\(Int($0["Height"]!))" } }
print(sizes.joined(separator: " "))
S
}
fail=0; check() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi }
# First just opened, the way a person would.
open -n "$download"; sleep 3; shown=$(windows "$(pgrep -f "$download" | head -1)")
check '[[ "$shown" == *760x460* ]]' "opened outside Applications, it shows the dragging window"
pkill -f "$download"; sleep 1
open -n -W --stdout "$t/log" --stderr "$t/log" "$download" --args --install-into "$apps" --install-selftest "$t/pictures" &
for i in {1..60}; do kill -0 $! 2>/dev/null || break; sleep 1; done
cat "$t/log"; grep -q FAIL "$t/log" && fail=1
grep -q "and then installs: [a-z]*$" "$t/log" || { echo "FAIL the self-test didn't finish"; fail=1; }
check '! pgrep -f "$download" >/dev/null' "the downloaded copy quit"
check '[[ -z "$(ls "$t/download")" ]]' "the download and its .zip are gone from where they were"
check 'codesign --verify --deep --strict "$apps/$name.app"' "the installed app is intact"
check 'pgrep -f "$apps/$name.app" >/dev/null' "the installed app opened"
sleep 2
shown=$(windows "$(pgrep -f "$apps/$name.app" | head -1)"); echo "     its windows: $shown"
check '[[ -n "$shown" && "$shown" != *760x460* ]]' "it shows files, and doesn't ask to be installed again"
pkill -f "$download" || true; pkill -f "$apps/$name.app" || true
rm -rf "$apps" "$t/download"; echo "Pictures: $t/pictures"; exit $fail
