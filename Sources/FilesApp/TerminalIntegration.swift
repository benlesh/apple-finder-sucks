// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import InstallerKit
import Observation

/// Using the app from a terminal: `open <folder>` opening it here (TerminalOpen), and the `finder-sucks` command (TerminalCommand).
/// Nothing changes until the person chooses. The installed app asks once, Install Terminal Integration in the app menu asks again
/// any time, and Settings has a switch for each part.
@MainActor @Observable final class TerminalIntegration {
    static let shared = TerminalIntegration()
    /// The files the `open` line can go in. Empty until looked up, and for copies that aren't installed.
    private(set) var files: [TerminalOpen] = []
    private(set) var on: Set<URL> = []
    /// nil until looked up, and for copies that aren't installed.
    private(set) var command: TerminalCommand?
    private(set) var commandState: TerminalCommand.State = .missing
    /// True while macOS asks for the password.
    private(set) var changingCommand = false
    /// The last thing that went wrong, for each part.
    private(set) var openError: String?
    private(set) var commandError: String?
    /// Set once the person has been asked, whatever they answered. Older versions set it when they turned the line on by themselves.
    @ObservationIgnored private let key = "terminalOpen.turnedOnOnce"
    /// The folder shown as ~ in the file names. Only `useSample` changes it.
    @ObservationIgnored private var labelHome = FileManager.default.homeDirectoryForCurrentUser

    /// Only an installed copy can do this: the line and the link both point into the app, and a build or a download moves or goes away.
    var isAvailable: Bool { command != nil }

    func refresh() async {
        let app = Bundle.main.bundleURL
        guard AppState.shared.persists, TerminalOpen.isInstalled(app) else { return }
        let (found, onNow, c, state) = await Task.detached {
            let found = TerminalOpen.choices(app: app), c = TerminalCommand(app: app)
            return (found, Set(found.filter(\.isOn).map(\.file)), c, c.state)
        }.value
        files = found; on = onNow; command = c; commandState = state
    }

    /// At launch. A line that is there is kept up to date, in case the app was moved. Asks once when there is none.
    /// The command's link is not changed here: that can need a password, and a password window nobody asked for looks like an attack.
    func start() async {
        await refresh()
        for f in files where on.contains(f.file) { set(f, true) }
        guard !files.isEmpty, on.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        ask(firstTime: true)
    }

    func isOn(_ f: TerminalOpen) -> Bool { on.contains(f.file) }
    /// The file's path, with ~ for the home folder.
    func label(_ f: TerminalOpen) -> String { f.label(home: labelHome) }

    /// For --snapshots only: a made-up installed copy and the sample home, so the pictures never show this Mac's own files.
    /// Nothing on disk is read for the choices or changed; Apply is never pressed.
    func useSample(home: String) {
        let h = URL(fileURLWithPath: home, isDirectory: true), app = URL(fileURLWithPath: "/Applications/\(AppInfo.name).app")
        labelHome = h
        files = [".zshrc", ".bashrc", ".bash_profile"].map { TerminalOpen(app: app, file: h.appendingPathComponent($0)) }
        on = []
        command = TerminalCommand(app: app); commandState = .missing
    }
    func set(_ f: TerminalOpen, _ value: Bool) {
        do { try value ? f.turnOn() : f.turnOff(); openError = nil } catch { openError = error.localizedDescription }
        if f.isOn { on.insert(f.file) } else { on.remove(f.file) }
    }

    /// Adds or removes the command. Can show macOS's password window. Returns whether it ended up the way that was asked.
    @discardableResult func setCommand(_ value: Bool) async -> Bool {
        guard let command, !changingCommand else { return false }
        changingCommand = true; defer { changingCommand = false }
        let reason = "\(AppInfo.name) wants to \(value ? "add" : "remove") the \u{201C}\(TerminalCommand.name)\u{201D} command \(value ? "to" : "from") \(command.folder.path)."
        let failure: String? = await Task.detached {
            do { try command.set(value, reason: reason); return nil } catch is TerminalCommand.Cancelled { return "" } catch { return error.localizedDescription }
        }.value
        commandState = await Task.detached { command.state }.value
        if let failure, !failure.isEmpty { commandError = failure } else if failure == nil { commandError = nil }
        return (commandState == .installed) == value
    }

    static let openExplanation = "Adds one line to each shell settings file you pick. The line loads a small script inside this app, so that typing \u{201C}open\u{201D} and a folder in a new terminal window opens the folder here. Everything else, such as files, apps and \u{201C}open -a Finder\u{201D}, goes to the normal \u{201C}open\u{201D}. If you remove the app, the line does nothing."

    static func commandExplanation(_ c: TerminalCommand) -> String {
        "Type \u{201C}\(TerminalCommand.name)\u{201D} to open the folder you are in, or \u{201C}\(TerminalCommand.name)\u{201D} and any folders or files. This puts a link named \(TerminalCommand.name) in \(c.folder.path), which every terminal looks in, pointing to a script inside this app. Nothing else in that folder changes. If you remove the app, the link does nothing."
            + (c.needsPassword ? " macOS will ask for your password, because that folder belongs to the system." : "")
    }

    /// What is there now, for the command, in words. nil when it is simply not installed.
    var commandStatus: String? {
        guard let command else { return nil }
        switch commandState {
        case .missing: return nil
        case .installed: return "Installed at \(command.link.path)."
        case .otherCopy(let p): return "\(command.link.path) points to another copy of the app, at \(p). Installing points it to this one."
        case .taken: return "There is already a \(TerminalCommand.name) in \(command.folder.path) that isn\u{2019}t from this app, so it is left alone."
        }
    }

    /// The menu item. Shows what is set up now; ticking adds and unticking removes, once the person clicks Apply.
    func showSetup() {
        Task {
            await refresh()
            guard isAvailable else {
                let a = NSAlert()
                a.messageText = "Move the app to Applications first"
                a.informativeText = "Terminal integration points into the app, so only the copy in your Applications folder can set it up. This copy is at \(Bundle.main.bundleURL.path)."
                present(a) { _ in }
                return
            }
            ask(firstTime: false)
        }
    }

    func ask(firstTime: Bool) {
        guard let command else { return }
        let shell = TerminalOpen.loginShell ?? "/bin/zsh"
        let a = NSAlert()
        a.messageText = firstTime ? "Use \(AppInfo.name) from the terminal?" : "Terminal Integration"
        a.informativeText = "Nothing changes until you click Apply." + (firstTime ? " You can do this later from Install Terminal Integration in the \(AppInfo.name) menu, or in Settings." : " Untick something to remove it.")
        let width: CGFloat = 400
        func heading(_ s: String) -> NSTextField { let t = NSTextField(labelWithString: s); t.font = .boldSystemFont(ofSize: NSFont.systemFontSize); return t }
        func note(_ s: String) -> NSTextField {
            let t = NSTextField(wrappingLabelWithString: s); t.font = .systemFont(ofSize: NSFont.smallSystemFontSize); t.textColor = .secondaryLabelColor
            t.preferredMaxLayoutWidth = width; return t
        }
        let boxes = files.map { f in
            let b = NSButton(checkboxWithTitle: label(f) + (isOn(f) ? " (on now)" : f.exists ? "" : " (will be created)"), target: nil, action: nil)
            // The first time: the files the person's own shell reads, its main one always, and .bashrc only when they already have one.
            b.state = (firstTime ? f.isFor(shell: shell) && (f.exists || f.file.lastPathComponent != ".bashrc") : isOn(f)) ? .on : .off
            return b
        }
        let installed = commandState == .installed
        let commandBox = NSButton(checkboxWithTitle: "\(command.link.path)" + (installed ? " (installed)" : ""), target: nil, action: nil)
        commandBox.state = installed ? .on : .off
        commandBox.isEnabled = commandState != .taken
        var views: [NSView] = [heading("\u{201C}open\u{201D} a folder opens it here"), note(Self.openExplanation)] + boxes
        views += [heading("The \u{201C}\(TerminalCommand.name)\u{201D} command"), note(Self.commandExplanation(command))]
        if let s = commandStatus, !installed { views.append(note(s)) }
        views.append(commandBox)
        let stack = NSStackView(views: views); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        for v in views where v is NSTextField { stack.setCustomSpacing(10, after: v) }
        if let last = boxes.last { stack.setCustomSpacing(18, after: last) }
        stack.frame.size = NSSize(width: max(width, stack.fittingSize.width), height: stack.fittingSize.height)
        a.accessoryView = stack
        a.addButton(withTitle: "Apply"); a.addButton(withTitle: firstTime ? "Skip" : "Cancel")
        present(a) { [self] r in
            if firstTime, AppState.shared.persists { UserDefaults.standard.set(true, forKey: key) }
            guard r == .alertFirstButtonReturn else { return }
            let wanted = Array(zip(files, boxes.map { $0.state == .on })), want = commandBox.isEnabled ? commandBox.state == .on : nil
            Task { await apply(files: wanted, command: want) }
        }
    }

    /// Changes only what differs from now, so Apply with nothing changed touches no file.
    private func apply(files wanted: [(TerminalOpen, Bool)], command want: Bool?) async {
        var done: [String] = [], failures: [String] = []
        let changed = wanted.filter { isOn($0.0) != $0.1 }
        for (f, value) in changed { set(f, value); if let openError { failures.append(openError) } }
        if !changed.isEmpty, failures.isEmpty {
            done.append(on.isEmpty ? "\u{201C}open\u{201D} works as usual again in new terminal windows" : "\u{201C}open\u{201D} in new terminal windows opens folders here")
        }
        if let want, want != (commandState == .installed) {
            if await setCommand(want) { done.append(want ? "\u{201C}\(TerminalCommand.name)\u{201D} works in new terminal windows" : "\u{201C}\(TerminalCommand.name)\u{201D} is removed") }
            else if let commandError { failures.append(commandError) }
        }
        let model = BrowserWindowController.front?.model
        if let f = failures.first { model?.say(f) } else if !done.isEmpty { model?.say(done.joined(separator: ", and ") + ".") }
    }

    private func present(_ a: NSAlert, then: @escaping (NSApplication.ModalResponse) -> Void) {
        if let w = BrowserWindowController.front?.window ?? BrowserWindowController.all.first?.window { a.beginSheetModal(for: w, completionHandler: then) }
        else { NSApp.activate(); then(a.runModal()) }
    }
}
