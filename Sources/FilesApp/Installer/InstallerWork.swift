// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import InstallerKit

/// What installing does to the Mac. Rehearsing swaps all of it for pauses.
@MainActor protocol InstallerWork: AnyObject {
    /// The folder macOS may ask about when the download in it is thrown away.
    var guardedFolder: String? { get }
    func install() async throws -> [InstallerSetting]
    func change(_ s: InstallerSetting) async throws
    func tidy() async throws
    func open() async throws
}

@MainActor final class RealWork: InstallerWork {
    private let folders: [URL]?
    private var app: URL?, me = ThisCopy.find(Bundle.main.bundleURL, zipName: AppVersion(AppInfo.version).map(Release.fileName))
    var guardedFolder: String? { me?.guardedFolder() }

    /// `folder` is for trying it out without touching Applications.
    init(folder: URL?) { folders = folder.map { [$0] } }

    func install() async throws -> [InstallerSetting] {
        let this = Bundle.main.bundleURL, copy = folders.map { AppCopy(of: this, into: $0) } ?? AppCopy(of: this)
        let at = try await Task.detached { try await copy.install() }.value
        app = at
        return MacSettings.needed(by: at)
    }
    func change(_ s: InstallerSetting) async throws { if let app { try await MacSettings.set(s, for: app) } }
    func tidy() async throws {
        // macOS may stop here to ask the person, so this can't be on the main thread.
        if let me { try await Task.detached { try me.moveToTrash() }.value }
    }
    func open() async throws {
        guard let app else { return }
        // Without this, macOS brings forward another copy that is open, such as this one.
        let how = NSWorkspace.OpenConfiguration(), path = app.resolvingSymlinksInPath()
        how.createsNewApplicationInstance = !NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.resolvingSymlinksInPath() == path }
        do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: how) } catch { throw Trouble("It\u{2019}s installed, but it didn\u{2019}t open. Look for it in \(app.deletingLastPathComponent().path).") }
    }
}

/// Every screen, with nothing installed, changed, deleted or opened.
@MainActor final class Rehearsal: InstallerWork {
    private let seconds: Double
    init(installing seconds: Double = 3) { self.seconds = seconds }
    var guardedFolder: String? { "Downloads" }
    private func pause(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }
    func install() async throws -> [InstallerSetting] { try await pause(seconds); return [] }
    func change(_ s: InstallerSetting) async throws { try await pause(1) }
    func tidy() async throws { try await pause(1) }
    func open() async throws {}
}
