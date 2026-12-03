#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Builds the app and drives it with real mouse and key events on the sample files. Takes about a minute.
cd "${0:A:h}/.."
swift build 2>&1 | grep -E "error:" && exit 1
.build/debug/FilesApp --selftest & p=$!
for i in {1..150}; do kill -0 $p 2>/dev/null || { wait $p; exit $?; }; sleep 1; done
echo "HUNG"; kill -9 $p; exit 1
