# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Makes `open <folder>` in a terminal open Apple Finder Sucks, because macOS 26 doesn't let an app replace Finder for folders.
# It is inside the app, for zsh and bash. The app adds a line that loads it to the shell's settings (TerminalOpen.swift).
# Everything that isn't just folders goes to the normal `open`, so `open -a Finder .` still works.
AFS_APP="${BASH_SOURCE[0]:-$0}"; AFS_APP="${AFS_APP%/Contents/Resources/*}"
function open {
  local p folders=$# program="$AFS_APP/Contents/MacOS/Apple Finder Sucks"
  for p in "$@"; do case "$p" in -*) folders=0;; *) [ -d "$p" ] || folders=0;; esac; done
  if [ "$folders" -gt 0 ] && [ -x "$program" ] && "$program" --are-folders "$@"; then
    /usr/bin/open -a "$AFS_APP" "$@"
  else
    /usr/bin/open "$@"
  fi
}
