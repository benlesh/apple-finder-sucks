// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// Looking for a newer version of the app, and installing it.
public enum UpdateMachine {
    public enum State: String, CaseIterable { case idle, checking, upToDate, available, downloading, installing, restarting, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case check, latest(Release), update, progress(Int), downloaded(URL), installed, failed(String), cancel
        public enum Kind: String, CaseIterable { case check, latest, update, progress, downloaded, installed, failed, cancel }
        public var kind: Kind {
            switch self { case .check: .check; case .latest: .latest; case .update: .update; case .progress: .progress; case .downloaded: .downloaded; case .installed: .installed; case .failed: .failed; case .cancel: .cancel }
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
        public init(current: AppVersion) { self.current = current }
    }
    public enum Effect: Equatable { case check, download(Release), install(URL), restart }
    typealias M = Machine<State, Event, Context, Effect>

    private static let forget = M.Step("forget the last answer") { c, _, _ in c = Context(current: c.current) }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "update", title: "App update", about: "Check for Updates. Nothing is downloaded before the user says Update, and nothing is installed before it is checked.",
        initial: .idle,
        states: [
            .checking: .init(runs: .init("ask GitHub for the latest release") { _ in .check }),
            .downloading: .init(runs: .init("download, unpack and check it") { .download($0.release!) }),
            .installing: .init(runs: .init("swap the app for the new one") { .install($0.ready!) }),
            .restarting: .init(runs: .init("quit and open the new version") { _ in .restart }),
        ],
        rules: [
            .on(.check, from: .idle, .upToDate, .failed, to: .checking, do: forget),
            .on(.latest, from: .checking, to: .available, if: .init("it is newer than this one") { c, e in if case .latest(let r) = e { r.version > c.current } else { false } },
                do: .init("remember the release") { c, e, _ in if case .latest(let r) = e { c.release = r } }),
            .on(.latest, from: .checking, to: .upToDate),
            .on(.update, from: .available, to: .downloading),
            .on(.progress, from: .downloading, do: .init("show how far it is") { c, e, _ in if case .progress(let p) = e { c.percent = min(100, max(c.percent, p)) } }),
            .on(.downloaded, from: .downloading, to: .installing, do: .init("remember the new app") { c, e, _ in if case .downloaded(let u) = e { c.ready = u } }),
            .on(.installed, from: .installing, to: .restarting),
            .on(.failed, from: .checking, .downloading, .installing, to: .failed, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.failed, from: .restarting, to: .failed, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            // Not while installing: the swap can't be stopped halfway.
            .on(.cancel, from: .checking, .upToDate, .available, to: .idle, do: forget),
            .on(.cancel, from: .downloading, .failed, to: .idle, do: forget),
        ])
}
