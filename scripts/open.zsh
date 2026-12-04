# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Makes `open <folder>` in a terminal open Apple Finder Sucks, because macOS 26 doesn't let an app replace Finder for folders.
# It is inside the app. Load it from ~/.zshrc. Everything that isn't just folders goes to the normal `open`, so `open -a Finder .` still works.
typeset -g AFS_APP="${${(%):-%x}:A:h:h:h}"
function open {
  emulate -L zsh
  local p program="$AFS_APP/Contents/MacOS/Apple Finder Sucks" folders=$#
  for p; do [[ "$p" != -* && -d "$p" ]] || folders=0; done
  if (( folders )) && [[ -x "$program" ]] && "$program" --are-folders "$@"; then
    /usr/bin/open -a "$AFS_APP" "$@"
  else
    /usr/bin/open "$@"
  fi
}
