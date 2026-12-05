// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import InstallerKit
import Observation

/// Whether `open <folder>` in a terminal opens this app. Nothing changes until the person chooses: the installed app asks once,
/// which shell settings files to add the line to, and Settings can change it later.
@MainActor @Observable final class TerminalOpenSwitch {
    static let shared = TerminalOpenSwitch()
    /// The files it can go in. Empty until looked up, and for copies that aren't installed.
    private(set) var files: [TerminalOpen] = []
    private(set) var on: Set<URL> = []
    private(set) var error: String?
    /// Set once the person has been asked, whatever they answered. Older versions set it when they turned the line on by themselves.
    @ObservationIgnored private let key = "terminalOpen.turnedOnOnce"

    private func find() async {
        let app = Bundle.main.bundleURL
        guard AppState.shared.persists, TerminalOpen.isInstalled(app) else { return }
        let found = await Task.detached { TerminalOpen.choices(app: app) }.value
        files = found; on = Set(found.filter(\.isOn).map(\.file))
    }
    func refresh() async { await find() }

    /// At launch. A line that is there is kept up to date, in case the app was moved. Asks once when there is none.
    func start() async {
        await find()
        for f in files where on.contains(f.file) { set(f, true) }
        guard !files.isEmpty, on.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        ask()
    }

    func isOn(_ f: TerminalOpen) -> Bool { on.contains(f.file) }
    func set(_ f: TerminalOpen, _ value: Bool) {
        do { try value ? f.turnOn() : f.turnOff(); error = nil } catch { self.error = error.localizedDescription }
        if f.isOn { on.insert(f.file) } else { on.remove(f.file) }
    }

    static let explanation = "This adds one line to each file you pick. The line loads a small script inside this app, so that typing \u{201C}open\u{201D} and a folder in a new terminal window opens the folder here. Everything else, such as files, apps and \u{201C}open -a Finder\u{201D}, goes to the normal \u{201C}open\u{201D}. If you remove the app, the line does nothing."

    private func ask() {
        guard let w = BrowserWindowController.front?.window ?? BrowserWindowController.all.first?.window else { return }
        let shell = TerminalOpen.loginShell ?? "/bin/zsh"
        let a = NSAlert()
        a.messageText = "Open folders here from the terminal?"
        a.informativeText = Self.explanation + " You can change this later in Settings, under Replace Finder."
        let boxes = files.map { f in
            let b = NSButton(checkboxWithTitle: f.label() + (f.exists ? "" : " (will be created)"), target: nil, action: nil)
            // The files the person's own shell reads: its main one always, and .bashrc only when they already have one.
            b.state = f.isFor(shell: shell) && (f.exists || f.file.lastPathComponent != ".bashrc") ? .on : .off
            return b
        }
        let stack = NSStackView(views: boxes); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.frame.size = stack.fittingSize
        a.accessoryView = stack
        a.addButton(withTitle: "Add the Line"); a.addButton(withTitle: "Skip")
        a.beginSheetModal(for: w) { [self] r in
            UserDefaults.standard.set(true, forKey: key)
            guard r == .alertFirstButtonReturn else { return }
            for (f, b) in zip(files, boxes) where b.state == .on { set(f, true) }
            if let error { BrowserWindowController.front?.model.say(error) }
            else if !on.isEmpty { BrowserWindowController.front?.model.say("\u{201C}open\u{201D} in new terminal windows now opens folders here.") }
        }
    }
}
