// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore

// `open` in a terminal asks this first (scripts/open.sh), so apps and other packages still open as usual.
if CommandLine.arguments.dropFirst().first == "--are-folders" { exit(CommandLine.arguments.dropFirst(2).allSatisfy(OpenRequest.isFolder) ? 0 : 1) }

let app = CommandLine.arguments.contains("--selftest") ? SelfTestApplication.shared : NSApplication.shared
let delegate: any NSApplicationDelegate = MainActor.assumeIsolated {
    // Opened from anywhere but Applications, the app installs itself first. See docs/installer.md.
    if InstallerDelegate.isNeeded { return InstallerDelegate() as any NSApplicationDelegate }
    return AppDelegate()
}
// Until December 2026 the app was "dev.local.apple-finder-sucks". Bring its settings across once.
if let id = Bundle.main.bundleIdentifier, id != AppInfo.oldIdentifier, UserDefaults.standard.persistentDomain(forName: id) == nil,
   let old = UserDefaults.standard.persistentDomain(forName: AppInfo.oldIdentifier) {
    UserDefaults.standard.setPersistentDomain(old, forName: id)
}
// Hover text. macOS waits almost two seconds, and starts over whenever the mouse moves, so it looked as if buttons had none.
UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 400])
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
