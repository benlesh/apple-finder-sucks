#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Draws every state machine into docs/machines and lists the ones that changed. Needs Node.
# Open docs/machines/index.html to see them all.
set -e
cd "${0:A:h}/.."
[[ -d scripts/graphs/node_modules ]] || npm ci --prefix scripts/graphs --ignore-scripts --no-audit --no-fund --silent
swift build --product MachineGraphs 2>&1 | grep -E "error:" && exit 1
.build/debug/MachineGraphs | node scripts/graphs/render.mjs docs/machines
