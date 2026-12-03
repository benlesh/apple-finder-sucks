#!/bin/zsh
# Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
# SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
# Rebuilds assets/AppIcon.icns from the PNGs in assets/AppIcon.iconset. Run it after changing any of them.
set -euo pipefail
cd "${0:A:h}/.."
iconutil -c icns assets/AppIcon.iconset -o assets/AppIcon.icns
echo "Built assets/AppIcon.icns"
