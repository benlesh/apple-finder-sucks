#!/bin/bash
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Gives folders back to Finder. Removes only the entry that apply.sh added, then restart.
# An optional argument points at a different preferences domain or plist (used for rehearsal).
cd "$(dirname "$0")" || exit 1
DOM="${1:-com.apple.LaunchServices/com.apple.launchservices.secure}"
T=$(mktemp -d)
defaults export "$DOM" "$T/in.plist" || exit 1
/usr/bin/python3 -I - "$T/in.plist" "$T/out.plist" <<'P' || exit 1
import plistlib,sys
d=plistlib.load(open(sys.argv[1],'rb')); h=d.get('LSHandlers',[])
k=[x for x in h if not(x.get('LSHandlerContentType')=='public.folder' and x.get('LSHandlerRoleAll')=='dev.local.folderprobe')]
print(f"Removed {len(h)-len(k)} FolderProbe entry, kept {len(k)} others."); d['LSHandlers']=k
plistlib.dump(d,open(sys.argv[2],'wb'))
P
defaults import "$DOM" "$T/out.plist" || exit 1
if [ -z "$1" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/FolderProbe.app" 2>/dev/null
  echo "Done. Restart your Mac to finish giving folders back to Finder."
fi
