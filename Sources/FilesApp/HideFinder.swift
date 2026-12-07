// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import InstallerKit
import Observation

/// Getting Finder out of the way, for people who asked to hide it. Both switches are off until the person turns them on in Settings,
/// and turning one off puts Finder's own setting back as it was and starts Finder again.
///
/// What macOS allows without turning off System Integrity Protection:
/// - Finder can quit, like any app. It leaves ⌘Tab, Force Quit and the desktop. Clicking its Dock icon, the Trash or
///   "Open in Finder" starts it again, and it starts again at login, so this app quits it each time it opens.
/// - The desktop icons can be hidden while Finder runs.
/// - The Dock icon can't be removed. That takes changing the Dock inside the system volume, which needs SIP off.
@MainActor @Observable final class HideFinder {
    static let shared = HideFinder()
    static let finderID = "com.apple.finder"
    /// Set while this app keeps Finder quit. Finder's QuitMenuItem alone doesn't say so: people turn that on by hand too.
    @ObservationIgnored private let quitKey = "hideFinder.quit"
    @ObservationIgnored private let tweaks = FinderTweaks()

    private(set) var quits = false
    private(set) var hidesDesktop = false
    /// True while Finder quits or restarts.
    private(set) var busy = false
    private(set) var error: String?

    /// The pictures and self-test show both off, whatever this Mac has.
    func refresh() {
        guard AppState.shared.persists else { quits = false; hidesDesktop = false; return }
        quits = UserDefaults.standard.bool(forKey: quitKey); hidesDesktop = tweaks.isOn(.desktop)
    }

    /// Set once the person has been asked, whatever they answered.
    @ObservationIgnored private let askedKey = "hideFinder.asked"

    /// At launch: Finder starts again at login, and whenever something asks for it.
    /// The first time an installed copy opens, after the terminal question, it asks whether to hide Finder.
    func start() async {
        refresh()
        guard AppState.shared.persists else { return }
        if quits, Self.finder != nil {
            // A setting turned off by hand, or by a clean-up, means Finder would refuse to quit.
            tweaks.turnOn(.quittable)
            await quitFinder()
        }
        if !UserDefaults.standard.bool(forKey: askedKey), TerminalOpen.isInstalled(Bundle.main.bundleURL), !quits, !hidesDesktop { ask() }
    }

    /// Asked once, never decided for the person. Settings, Replace Finder, has the same two switches.
    func ask() {
        let a = NSAlert()
        a.messageText = "Hide Finder?"
        a.informativeText = "Nothing changes unless you click Hide. You can change this later in Settings, Replace Finder."
        let width: CGFloat = 400
        func box(_ title: String, _ detail: String, on: Bool) -> [NSView] {
            let b = NSButton(checkboxWithTitle: title, target: nil, action: nil); b.state = on ? .on : .off
            let t = NSTextField(wrappingLabelWithString: detail); t.font = .systemFont(ofSize: NSFont.smallSystemFontSize); t.textColor = .secondaryLabelColor
            t.preferredMaxLayoutWidth = width
            return [b, t]
        }
        let quit = box("Quit Finder", Self.quitExplanation, on: true), desktop = box("Hide desktop icons", Self.desktopExplanation, on: false)
        let stack = NSStackView(views: quit + desktop); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 4
        stack.setCustomSpacing(14, after: quit[1])
        stack.frame.size = NSSize(width: max(width, stack.fittingSize.width), height: stack.fittingSize.height)
        a.accessoryView = stack
        a.addButton(withTitle: "Hide"); a.addButton(withTitle: "Not Now")
        let then: (NSApplication.ModalResponse) -> Void = { [self] r in
            UserDefaults.standard.set(true, forKey: askedKey)
            guard r == .alertFirstButtonReturn else { return }
            let wantsQuit = (quit[0] as? NSButton)?.state == .on, wantsDesktop = (desktop[0] as? NSButton)?.state == .on
            Task {
                if wantsDesktop { await setHidesDesktop(true) }
                if wantsQuit { await setQuits(true) }
                if let error { BrowserWindowController.front?.model.say(error) }
            }
        }
        // Queued behind the terminal question when both come at once.
        if let w = BrowserWindowController.front?.window ?? BrowserWindowController.all.first?.window { a.beginSheetModal(for: w, completionHandler: then) }
        else { NSApp.activate(); then(a.runModal()) }
    }

    static let quitExplanation = "Takes Finder out of \u{2318}Tab and off the desktop, and quits it again each time this app opens. Its Dock icon stays: click it, or the Trash, to bring Finder back for a while. macOS may ask once whether this app may control Finder."
    static let desktopExplanation = "Also while Finder is running. Finder restarts to apply it, which closes its windows."

    func setQuits(_ on: Bool) async {
        guard AppState.shared.persists, !busy else { return }
        busy = true; error = nil; defer { busy = false; refresh() }
        UserDefaults.standard.set(on, forKey: quitKey)
        if on {
            tweaks.turnOn(.quittable)
            await quitFinder()
        } else {
            tweaks.turnOff(.quittable)
            // Finder is the desktop and the Trash, so it comes back now rather than at the next click.
            // A Finder that is already running keeps its windows; its Quit menu item goes at its next start.
            if Self.finder == nil { await launchFinder() }
        }
    }

    func setHidesDesktop(_ on: Bool) async {
        guard AppState.shared.persists, !busy else { return }
        busy = true; error = nil; defer { busy = false; refresh() }
        if on { tweaks.turnOn(.desktop) } else { tweaks.turnOff(.desktop) }
        // Finder reads it when it starts. A quit Finder picks it up next time.
        if Self.finder != nil { await restartFinder() }
    }

    // MARK: Finder itself

    private static var finder: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first { !$0.isTerminated } }

    /// Asks Finder to quit, the way the Dock's Quit does. If that is ignored, an Apple event, which macOS may ask the person to allow once.
    private func quitFinder() async {
        guard let f = Self.finder else { return }
        f.terminate()
        if await gone(f) { return }
        _ = await Self.run("/usr/bin/osascript", ["-e", "tell application id \"\(Self.finderID)\" to quit"])
        if await gone(f) { return }
        error = "Finder didn\u{2019}t quit. If macOS asked whether this app may control Finder, allow it in System Settings \u{2192} Privacy & Security \u{2192} Automation, then try again."
    }

    /// Finder restarts by itself when it is stopped this way. That is how `killall Finder` applies its settings.
    private func restartFinder() async {
        guard let f = Self.finder else { return }
        _ = await Self.run("/usr/bin/killall", ["Finder"])
        _ = await gone(f)
        var tries = 0
        while Self.finder == nil, tries < 20 { try? await Task.sleep(for: .milliseconds(250)); tries += 1 }
        if Self.finder == nil { await launchFinder() }
    }

    private func launchFinder() async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.finderID) else { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        if (try? await NSWorkspace.shared.openApplication(at: url, configuration: c)) == nil {
            error = "Finder didn\u{2019}t start. Click its icon in the Dock."
        }
    }

    private func gone(_ f: NSRunningApplication) async -> Bool {
        for _ in 0..<20 { if f.isTerminated { return true }; try? await Task.sleep(for: .milliseconds(150)) }
        return f.isTerminated
    }

    private nonisolated static func run(_ tool: String, _ args: [String]) async -> Int32 {
        await Task.detached {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return -1 }
            p.waitUntilExit(); return p.terminationStatus
        }.value
    }
}
