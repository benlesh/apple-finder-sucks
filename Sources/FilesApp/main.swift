// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit

let app = CommandLine.arguments.contains("--selftest") ? SelfTestApplication.shared : NSApplication.shared
let delegate: any NSApplicationDelegate = MainActor.assumeIsolated {
    // Opened from anywhere but Applications, the app installs itself first. See docs/installer.md.
    if InstallerDelegate.isNeeded { return InstallerDelegate() as any NSApplicationDelegate }
    return AppDelegate()
}
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
