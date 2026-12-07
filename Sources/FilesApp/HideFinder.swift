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

    /// At launch: Finder starts again at login, and whenever something asks for it.
    func start() async {
        refresh()
        guard AppState.shared.persists, quits, Self.finder != nil else { return }
        // A setting turned off by hand, or by a clean-up, means Finder would refuse to quit.
        tweaks.turnOn(.quittable)
        await quitFinder()
    }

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
