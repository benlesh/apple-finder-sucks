#!/bin/bash
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Writes the folder setting the way ForkLift documents. Takes effect after a restart. Undo with undo.sh.
cd "$(dirname "$0")" || exit 1
DOM="${1:-com.apple.LaunchServices/com.apple.launchservices.secure}"
if [ -z "$1" ]; then
  B="$PWD/backup"; mkdir -p "$B"
  [ -f "$B/launchservices.plist" ] || defaults export "$DOM" "$B/launchservices.plist" || exit 1
  echo "Backup: $B/launchservices.plist"
fi
defaults write "$DOM" LSHandlers -array-add '{LSHandlerContentType="public.folder";LSHandlerRoleAll="dev.local.folderprobe";}'
