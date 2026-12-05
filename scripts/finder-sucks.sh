#!/bin/zsh -f
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# The `finder-sucks` command. It is inside the app as Contents/Resources/finder-sucks, and Install Terminal Integration in the
# app menu links it into /usr/local/bin (TerminalCommand.swift). The link follows the app when it updates, and goes dead with it.
# -f: someone's own zsh settings never run, so it starts fast and behaves the same everywhere.
me=${0:t}
# The real place of this file, through the link, is inside the app.
app=${${0:A}%/Contents/Resources/*}
usage="usage: $me [folder or file ...]
Opens folders in Apple Finder Sucks, and files selected in their folder. With nothing, opens the folder you are in."
case ${1-} in
  -h|--help) print -r -- "$usage"; exit 0;;
  -v|--version) print -r -- "Apple Finder Sucks $(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist" 2>/dev/null)"; exit 0;;
  --) shift;;
  -?*) print -ru2 -- "$me: unknown option $1"; print -ru2 -- "$usage"; exit 2;;
esac
[[ $app == *.app && -d $app ]] || { print -ru2 -- "$me: can't find Apple Finder Sucks. Run it from the copy inside the app."; exit 1; }
(( $# )) || set -- .
paths=()
for p in "$@"; do
  [[ -e $p ]] || { print -ru2 -- "$me: $p: no such file or folder"; exit 1; }
  # Full paths, so nothing can look like an option to `open`. :a keeps links as typed, like Finder's own path bar.
  paths+=("${p:a}")
done
exec /usr/bin/open -a "$app" "${paths[@]}"
