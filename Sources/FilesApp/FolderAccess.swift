// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import InstallerKit
import Observation

/// macOS asks before any app reads Desktop, Documents, Downloads, iCloud Drive, other drives and network volumes, one folder at a time,
/// the first time each is opened. A file manager opens all of them, so the installed app settles it once, the first time it opens,
/// before the other questions. No app can grant itself access; the person picks one of:
/// - Full Disk Access, in System Settings. One switch covers every folder and drive. The app opens that page and notices when it is on.
/// - The folder questions now, one after the other, by reading each folder once.
/// - Not now: macOS asks as before.
///
/// The app is signed ad hoc, so macOS can tie a Full Disk Access switch to one exact build. When an update loses it, the app asks again.
@MainActor @Observable final class FolderAccess {
    static let shared = FolderAccess()

    /// Whether this copy can read every folder now. Always false in the pictures and the self-test.
    private(set) var fullDisk = false
    /// True while the app waits for Full Disk Access to be turned on in System Settings.
    private(set) var waiting = false
    /// True while macOS's folder questions are up.
    private(set) var asking = false

    /// Set once the person has been asked, whatever they answered.
    @ObservationIgnored private let askedKey = "folderAccess.asked"
    /// Set when Full Disk Access was seen on, so a launch that finds it off again knows an update lost it.
    @ObservationIgnored private let grantedKey = "folderAccess.fullDisk"

    func refresh() {
        guard AppState.shared.persists else { fullDisk = false; return }
        fullDisk = Self.hasFullDiskAccess()
        if fullDisk { UserDefaults.standard.set(true, forKey: grantedKey) }
    }

    /// At launch, before the terminal and Hide Finder questions, which wait until this one is answered.
    func start() async {
        refresh()
        guard AppState.shared.persists, TerminalOpen.isInstalled(Bundle.main.bundleURL), !fullDisk else { return }
        let lost = UserDefaults.standard.bool(forKey: grantedKey)
        guard lost || !UserDefaults.standard.bool(forKey: askedKey) else { return }
        let answer = await present(alert(lost: lost))
        UserDefaults.standard.set(true, forKey: askedKey)
        switch answer {
        case .alertFirstButtonReturn: openSystemSettings()
        case .alertSecondButtonReturn where !lost: await askEachFolder()
        default:
            // Not Now after an update: forget it was on, so the next launch doesn't ask again.
            if lost { UserDefaults.standard.set(false, forKey: grantedKey) }
        }
    }

    static let explanation = "macOS asks before any app opens your Desktop, Documents and Downloads folders, iCloud Drive, other drives and network volumes, one at a time, the first time each one opens. Full Disk Access answers all of those at once, now and for drives you connect later. The app only reads what you open in it."

    /// The question. `lost`: Full Disk Access was on before this update.
    func alert(lost: Bool) -> NSAlert {
        let a = NSAlert()
        if lost {
            a.messageText = "Turn Full Disk Access on again?"
            a.informativeText = "\(AppInfo.name) was updated, and macOS no longer applies the switch you turned on for the old version. In System Settings, turn \(AppInfo.name) off and on again, or remove it with \u{2212} and add it again with +."
            a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Not Now")
        } else {
            a.messageText = "Let \(AppInfo.name) open all your folders?"
            a.informativeText = Self.explanation + "\n\nOpen System Settings, turn on \(AppInfo.name) under Full Disk Access (click + and pick it from Applications if it isn\u{2019}t listed), and come back. Or answer macOS\u{2019}s questions for Desktop, Documents and Downloads now. You can do either later in Settings, Replace Finder."
            a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Ask for Each Folder"); a.addButton(withTitle: "Not Now")
        }
        return a
    }

    private func present(_ a: NSAlert) async -> NSApplication.ModalResponse {
        if let w = BrowserWindowController.front?.window ?? BrowserWindowController.all.first?.window {
            return await withCheckedContinuation { c in a.beginSheetModal(for: w) { c.resume(returning: $0) } }
        }
        NSApp.activate(); return a.runModal()
    }

    // MARK: Full Disk Access

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Opens Privacy & Security, Full Disk Access, and watches for the switch for a few minutes. When it comes on, the app comes back to the front.
    func openSystemSettings() {
        NSWorkspace.shared.open(Self.settingsPage)
        guard AppState.shared.persists, !waiting else { return }
        waiting = true
        Task {
            defer { waiting = false }
            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(1))
                if Self.hasFullDiskAccess() {
                    refresh(); NSApp.activate()
                    BrowserWindowController.front?.model.say("Full Disk Access is on. macOS won\u{2019}t ask about folders again.")
                    return
                }
            }
        }
    }

    /// The system's own privacy database can only be opened with Full Disk Access. Trying never shows a question.
    nonisolated static func hasFullDiskAccess() -> Bool {
        let fd = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        Darwin.close(fd); return true
    }

    // MARK: One folder at a time

    /// The folders macOS asks about, in the order it asks. iCloud Drive only when it is set up.
    nonisolated static func protectedFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let fm = FileManager.default
        var folders = ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0, isDirectory: true) }
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if fm.fileExists(atPath: iCloud.path) { folders.append(iCloud) }
        return folders.filter { fm.fileExists(atPath: $0.path) }
    }

    /// Reads each folder's list once, so macOS asks its question for each now, one after the other. Nothing is kept.
    func askEachFolder() async {
        guard AppState.shared.persists, !asking else { return }
        asking = true; defer { asking = false }
        let folders = Self.protectedFolders()
        await Task.detached { for f in folders { _ = try? FileManager.default.contentsOfDirectory(atPath: f.path) } }.value
        NSApp.activate()
    }
}
