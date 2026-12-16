// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// Looking for a newer version of the app, and installing it.
public enum UpdateMachine {
    public enum State: String, CaseIterable { case idle, checkingQuietly, checking, upToDate, available, downloading, installing, restarting, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        /// `checkQuietly` is the app's own daily look. `check` is the user asking.
        case check, checkQuietly, latest(Release), update, skip, progress(Int), downloaded(URL), installed, failed(String), cancel
        public enum Kind: String, CaseIterable { case check, checkQuietly, latest, update, skip, progress, downloaded, installed, failed, cancel }
        public var kind: Kind {
            switch self {
            case .check: .check; case .checkQuietly: .checkQuietly; case .latest: .latest; case .update: .update; case .skip: .skip; case .progress: .progress
            case .downloaded: .downloaded; case .installed: .installed; case .failed: .failed; case .cancel: .cancel
            }
        }
    }
    public struct Context: Hashable {
        /// The version that is running.
        public let current: AppVersion
        /// The newer version. nil unless there is one.
        public var release: Release?
        public var percent = 0
        /// The new app, checked and ready to be put in place.
        public var ready: URL?
        public var error: String?
        /// The version the user said to skip. Quiet checks don't offer it; asking still does.
        public var skipped: AppVersion?
        public init(current: AppVersion, skipped: AppVersion? = nil) { self.current = current; self.skipped = skipped }
    }
    /// `skip` asks to remember the version for next time.
    public enum Effect: Equatable { case check, download(Release), install(URL), restart, skip(AppVersion) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let forget = M.Step("forget the last answer") { c, _, _ in c = Context(current: c.current, skipped: c.skipped) }
    private static let remember = M.Step("remember the release") { c, e, _ in if case .latest(let r) = e { c.release = r } }
    private static func newer(_ c: Context, _ e: Event) -> Bool { if case .latest(let r) = e { r.version > c.current } else { false } }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "update", title: "App update", about: "Check for Updates, by the user or quietly once a day. Nothing is downloaded before the user says Update, and nothing is installed before it is checked.",
        initial: .idle,
        states: [
            .checkingQuietly: .init(runs: .init("ask GitHub for the latest release") { _ in .check }),
            .checking: .init(runs: .init("ask GitHub for the latest release") { _ in .check }),
            .downloading: .init(runs: .init("download, unpack and check it") { .download($0.release!) }),
            .installing: .init(runs: .init("swap the app for the new one") { .install($0.ready!) }),
            .restarting: .init(runs: .init("quit and open the new version") { _ in .restart }),
        ],
        rules: [
            .on(.check, from: .idle, .upToDate, .failed, to: .checking, do: forget),
            .on(.checkQuietly, from: .idle, to: .checkingQuietly, do: forget),
            // The daily look while a version is on offer keeps the offer, so a newer release can replace it and a failed look changes nothing.
            .on(.checkQuietly, from: .available, to: .checkingQuietly),
            .on(.latest, from: .checking, to: .available, if: .init("it is newer than this one", newer), do: remember),
            .on(.latest, from: .checking, to: .upToDate),
            // A quiet check only shows something when there is a version to offer. The window stays closed; the toolbar shows it.
            .on(.latest, from: .checkingQuietly, to: .available, if: .init("it is newer and not skipped") { c, e in
                if case .latest(let r) = e { newer(c, e) && r.version != c.skipped } else { false } }, do: remember),
            .on(.latest, from: .checkingQuietly, to: .idle, do: forget),
            .on(.failed, from: .checkingQuietly, to: .available, if: .init("a version is still on offer") { c, _ in c.release != nil }),
            .on(.failed, from: .checkingQuietly, to: .idle),
            .on(.check, from: .checkingQuietly, to: .checking, do: forget),
            .on(.cancel, from: .checkingQuietly, to: .idle, do: forget),
            .on(.skip, from: .available, to: .idle, do: .init("remember to skip it") { c, _, out in
                if let v = c.release?.version { out.append(.skip(v)); c = Context(current: c.current, skipped: v) } }),
            .on(.update, from: .available, to: .downloading),
            .on(.progress, from: .downloading, do: .init("show how far it is") { c, e, _ in if case .progress(let p) = e { c.percent = min(100, max(c.percent, p)) } }),
            .on(.downloaded, from: .downloading, to: .installing, do: .init("remember the new app") { c, e, _ in if case .downloaded(let u) = e { c.ready = u } }),
            .on(.installed, from: .installing, to: .restarting),
            .on(.failed, from: .checking, .downloading, .installing, to: .failed, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.failed, from: .restarting, to: .failed, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            // Not while installing: the swap can't be stopped halfway. Not on an offer either: Not Now closes the window,
            // and the toolbar button stays until the user says Update or Skip This Version.
            .on(.cancel, from: .checking, .upToDate, to: .idle, do: forget),
            .on(.cancel, from: .downloading, .failed, to: .idle, do: forget),
        ])
}
