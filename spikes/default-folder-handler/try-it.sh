#!/bin/bash
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Makes FolderProbe the default folder app for under a minute, checks what macOS
# sends it, then restores Finder. Restores on Ctrl-C and on failure too.
cd "$(dirname "$0")" || exit 1
W=$(mktemp -d); LOG="$PWD/log.txt"; rm -f "$LOG"
OLD=$(defaults read -g NSFileViewer 2>/dev/null)
swiftc set-default.swift -o "$W/set-default" && swiftc reveal.swift -o "$W/reveal" || exit 1
restore(){ echo "Restoring Finder..."; "$W/set-default" /System/Library/CoreServices/Finder.app && echo "Finder restored and checked." || echo "WARNING: FINDER NOT FULLY RESTORED. Run this script's restore step again."
  if [ -n "$OLD" ]; then defaults write -g NSFileViewer -string "$OLD"; else defaults delete -g NSFileViewer 2>/dev/null; fi; }
trap restore EXIT; trap 'exit 130' INT TERM
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$PWD/FolderProbe.app"
echo "Setting FolderProbe as default..."; "$W/set-default" "$PWD/FolderProbe.app"
defaults write -g NSFileViewer -string dev.local.folderprobe
open "$HOME/Downloads"; sleep 7
"$W/reveal" "$PWD/main.swift"; sleep 3
grep -q "OPEN $HOME/Downloads" "$LOG" 2>/dev/null && echo "PASS  open a folder" || echo "FAIL  open a folder (went to Finder)"
grep -q "main.swift" "$LOG" 2>/dev/null && echo "PASS  Reveal in Finder" || echo "FAIL  Reveal in Finder"
