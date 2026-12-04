// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import InstallerKit
import Observation

/// Whether `open <folder>` in a terminal opens this app. It is turned on once, the first time the installed app opens.
@MainActor @Observable final class TerminalOpenSwitch {
    static let shared = TerminalOpenSwitch()
    private(set) var isOn = false
    private(set) var error: String?
    /// nil until it is looked up, and for copies that aren't installed and shells that don't work with this.
    private(set) var setup: TerminalOpen?
    @ObservationIgnored private let key = "terminalOpen.turnedOnOnce"

    private func find() async {
        let app = Bundle.main.bundleURL
        guard AppState.shared.persists, TerminalOpen.isInstalled(app) else { return }
        let s = await Task.detached { TerminalOpen.forThisMac(app: app) }.value
        setup = s; isOn = s?.isOn ?? false
    }

    /// After that it stays the way the person leaves it. A line that is there is kept up to date, in case the app was moved.
    func start() async {
        await find()
        let first = !UserDefaults.standard.bool(forKey: key)
        guard setup != nil, first || isOn else { return }
        let was = isOn
        set(true)
        guard error == nil else { return }
        UserDefaults.standard.set(true, forKey: key)
        if !was { BrowserWindowController.front?.model.say("\u{201C}open\u{201D} in new terminal windows now opens folders here. Settings can turn it off.") }
    }
    func refresh() async { await find() }

    func set(_ on: Bool) {
        guard let setup else { return }
        do { try on ? setup.turnOn() : setup.turnOff(); error = nil } catch { self.error = error.localizedDescription }
        isOn = setup.isOn
    }
}
