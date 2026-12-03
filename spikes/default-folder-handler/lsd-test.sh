#!/bin/bash
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Writes a full-format public.folder entry, restarts only the user's lsd, tests, then always restores Finder.
cd "$(dirname "$0")" || exit 1
DOM=com.apple.LaunchServices/com.apple.launchservices.secure
W=$(mktemp -d); rm -f log.txt
swiftc check.swift -o "$W/check" || exit 1
entry(){ defaults export $DOM - | /usr/bin/python3 -I -c 'import plistlib,sys;h=plistlib.loads(sys.stdin.buffer.read())["LSHandlers"];print("  entries:",len(h),"| public.folder:",[x["LSHandlerRoleAll"] for x in h if x.get("LSHandlerContentType")=="public.folder"])'; }
who(){ "$W/check" | grep -E '^(public.folder|file~)' | cut -c1-120; }
mkdir -p backup; defaults export $DOM backup/before-lsd-test.plist || exit 1
restore(){ echo "== restoring"; ./undo.sh | grep -v Restart; killall lsd; sleep 5; entry; who; }
trap restore EXIT; trap 'exit 130' INT TERM
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$PWD/FolderProbe.app"
/usr/bin/python3 -I - backup/before-lsd-test.plist "$W/new.plist" <<'P' || exit 1
import plistlib,sys,time
d=plistlib.load(open(sys.argv[1],'rb'))
d.setdefault('LSHandlers',[]).append({'LSHandlerContentType':'public.folder','LSHandlerRoleAll':'dev.local.folderprobe','LSHandlerPreferredVersions':{'LSHandlerRoleAll':'-'},'LSHandlerModificationDate':int(time.time())-978307200})
plistlib.dump(d,open(sys.argv[2],'wb'))
P
echo "== before"; entry; pgrep -u "$USER" -x lsd | sed 's/^/  my lsd pid /'
defaults import $DOM "$W/new.plist"; killall lsd; sleep 6
echo "== after lsd restart"; entry; pgrep -u "$USER" -x lsd | sed 's/^/  my lsd pid /'; who
echo "== plain open of Downloads"; open "$HOME/Downloads"; sleep 5; cat log.txt 2>/dev/null || echo "  stub got nothing"
entry
