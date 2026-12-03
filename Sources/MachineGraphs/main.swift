// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesLogic
import Foundation

// Writes every machine as JSON for scripts/graphs/render.mjs. Run scripts/graphs.sh instead of this.
let list = AllMachines.graphs.map { ["id": $0.id, "title": $0.title, "about": $0.about, "dot": $0.dot, "states": $0.states, "rules": $0.rules] as [String: Any] }
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys]))
