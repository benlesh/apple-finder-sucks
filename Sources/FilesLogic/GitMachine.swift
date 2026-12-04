// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import StateMachine

/// What a tab knows about the repository its folder is in.
public enum GitMachine {
    public enum State: String, CaseIterable { case reading, outside, shown, failed, waiting }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case folder(String), changed, pause, found(GitInfo?), failed(String)
        public enum Kind: String, CaseIterable { case folder, changed, pause, found, failed }
        public var kind: Kind { switch self { case .folder: .folder; case .changed: .changed; case .pause: .pause; case .found: .found; case .failed: .failed } }
    }

    public struct Context: Hashable {
        public var path: String
        /// Stays up while it is read again, so nothing flickers.
        public var info: GitInfo?
        public var error: String?
        /// Files changed during a read, so its answer may already be old.
        public var changedMeanwhile = false
        public init(path: String) { self.path = path }
    }

    public enum Effect: Equatable { case read(String) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let goThere = M.Step("drop the old marks, and the branch too in another repository") { c, e, _ in
        guard case .folder(let p) = e else { return }
        c.path = p; c.error = nil; c.changedMeanwhile = false
        if let i = c.info, p == i.root || p.hasPrefix(i.root + "/") { c.info?.marks = [:]; c.info?.everything = nil } else { c.info = nil }
    }
    private static let show = M.Step("take the answer") { c, e, _ in if case .found(let i) = e { c.info = i; c.error = nil; c.changedMeanwhile = false } }
    private static let fail = M.Step("drop the old answer, keep the error") { c, e, _ in if case .failed(let m) = e { c.info = nil; c.error = m; c.changedMeanwhile = false } }
    private static let behind = M.Guard("files changed meanwhile") { c, _ in c.changedMeanwhile }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git", title: "Git", about: "Reads the branch and file marks, and reads them again after files change. A busy folder is never read twice at once.",
        initial: .reading,
        states: [
            .reading: .init(runs: .init("ask Git about the folder") { .read($0.path) }),
            .waiting: .init(after: .init(400, .pause)),
        ],
        rules: [
            .onAny(.folder, to: .reading, do: goThere),
            .on(.changed, from: .reading, do: .init("remember to read again") { c, _, _ in c.changedMeanwhile = true }),
            .on(.changed, from: .outside, .shown, .failed, to: .waiting),
            .on(.pause, from: .waiting, to: .reading),
            .on(.found, from: .reading, to: .waiting, if: behind, do: show),
            .on(.found, from: .reading, to: .outside, if: .init("not in a repository") { _, e in e == .found(nil) }, do: show),
            .on(.found, from: .reading, to: .shown, do: show),
            .on(.failed, from: .reading, to: .waiting, if: behind, do: fail),
            .on(.failed, from: .reading, to: .failed, do: fail),
        ])
}
