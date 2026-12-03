// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
print("NSFileViewer (this process):",UserDefaults.standard.string(forKey:"NSFileViewer") ?? "nil")
NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:CommandLine.arguments[1])]); sleep(3)
