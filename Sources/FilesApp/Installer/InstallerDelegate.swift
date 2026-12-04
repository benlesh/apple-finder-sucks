// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesLogic
import InstallerKit
import StateMachine
import SwiftUI

/// Lets the first drag work when another window is in front. Normally macOS uses that up to bring the window forward.
private final class GrabbableView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Runs instead of the AppDelegate while the app isn't in an Applications folder. docs/installer.md lists the options for trying it out.
@MainActor final class InstallerDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private let runner = InstallerMachine.Runner(InstallerMachine.machine, context: .init())

    private static let rehearse = "--rehearse-install", into = "--install-into", snapshots = "--install-snapshots", selftest = "--install-selftest"
    private static func folder(_ name: String) -> URL? {
        let a = CommandLine.arguments
        return a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? URL(fileURLWithPath: a[$0 + 1]) : nil }
    }
    static var isNeeded: Bool { CommandLine.arguments.contains { [rehearse, into, snapshots, selftest].contains($0) } || ThisCopy.shouldInstall(Bundle.main.bundleURL) }

    func applicationDidFinishLaunching(_ n: Notification) {
        if let out = Self.folder(Self.snapshots) { Task { await InstallerSnapshots.run(out); exit(0) }; return }
        let work: InstallerWork = CommandLine.arguments.contains(Self.rehearse) ? Rehearsal() : RealWork(folder: Self.folder(Self.into))
        Self.start(runner, work)
        let w = Self.makeWindow(runner, work); w.delegate = self; w.center(); w.makeKeyAndOrderFront(nil); window = w
        buildMenu(); NSApp.activate()
        #if DEBUG
        if let out = Self.folder(Self.selftest) { Task { await InstallerSelfTest.run(w, runner, out) } }
        #endif
    }

    static func start(_ runner: InstallerMachine.Runner, _ work: InstallerWork) {
        runner.start { effect, send in
            @MainActor func attempt(_ f: @escaping @MainActor () async throws -> InstallerMachine.Event) -> (() -> Void) {
                job { do { send(try await f()) } catch { send(.failed(error.localizedDescription)) } }
            }
            switch effect {
            case .install: return attempt { .installed(try await work.install()) }
            case .change(let s): return attempt { try await work.change(s); return .changed }
            case .tidy: return attempt { try await work.tidy(); return .tidied }
            case .open: return attempt { try await work.open(); return .opened }
            // After this event is handled, so the app no longer counts as busy.
            case .quit: DispatchQueue.main.async { NSApp.terminate(nil) }; return nil
            }
        }
    }

    static func makeWindow(_ runner: InstallerMachine.Runner, _ work: InstallerWork) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: InstallerView.width, height: 460), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = AppInfo.name; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
        let host = GrabbableView(rootView: InstallerView(runner: runner, work: work)); host.safeAreaRegions = []
        w.contentView = host; w.setContentSize(host.fittingSize)
        return w
    }

    func windowShouldClose(_ w: NSWindow) -> Bool { !InstallerMachine.isBusy(runner.state) }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { InstallerMachine.isBusy(runner.state) ? .terminateCancel : .terminateNow }

    private func buildMenu() {
        let bar = NSMenu(), top = NSMenuItem(), m = NSMenu()
        m.addItem(withTitle: "Hide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        m.addItem(withTitle: "Quit \(AppInfo.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        top.submenu = m; bar.addItem(top); NSApp.mainMenu = bar
    }
}
