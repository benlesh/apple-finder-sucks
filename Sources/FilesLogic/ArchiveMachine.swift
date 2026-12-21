// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import StateMachine

/// Extracting some archives, one after the other, or making one.
public enum ArchiveMachine {
    public enum State: String, CaseIterable { case new, working, askingPassword, showingError, done }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Work: Hashable, Sendable {
        case extract([String]), compress([String], in: String, as: ArchiveFormat)
        public var isExtracting: Bool { if case .extract = self { true } else { false } }
        /// Every archive to extract is a step of its own.
        public var steps: Int { if case .extract(let p) = self { p.count } else { 1 } }
    }
    public enum Event: MachineEvent {
        case start, progress(Int), worked(String), needsPassword(wrong: Bool), password(String), failed(String), dismissed, stop
        public enum Kind: String, CaseIterable { case start, progress, worked, needsPassword, password, failed, dismissed, stop }
        public var kind: Kind {
            switch self {
            case .start: .start; case .progress: .progress; case .worked: .worked; case .needsPassword: .needsPassword
            case .password: .password; case .failed: .failed; case .dismissed: .dismissed; case .stop: .stop
            }
        }
    }
    public struct Context: Hashable {
        public let work: Work
        public var step = 0, percent = 0
        /// Tried on the archives after it too, because a set often shares one.
        public var password: String?
        /// Whether the password was typed for this archive, so asking again means it was wrong.
        public var typedPassword = false
        public var error = ""
        /// What is finished. Stopping keeps it, and Undo takes it back.
        public var made: [String] = []
        public init(_ work: Work) { self.work = work }
        var isLast: Bool { step + 1 >= work.steps }
    }
    public enum Effect: Equatable { case work(Work, step: Int, password: String?), askPassword(step: Int, wrong: Bool), showError(String), finish([String]) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let more = M.Guard("there is another archive") { c, _ in !c.isLast }
    private static let next = M.Step("go on to the next one") { c, _, _ in c.step += 1; c.percent = 0; c.typedPassword = false }
    private static let keep = M.Step("remember what was made") { c, e, _ in if case .worked(let p) = e { c.made.append(p) } }
    private static let finish = M.Step("select what was made, with Undo") { c, _, out in if !c.made.isEmpty { out.append(.finish(c.made)) } }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "archive", title: "Archive", about: "Extracting archives one after the other, or making one. Each appears only when it is whole. A failure or a wrong password leaves nothing behind, and doesn't keep the others.",
        initial: .new,
        states: [
            .working: .init(runs: .init("extract or compress") { .work($0.work, step: $0.step, password: $0.password) }),
            .askingPassword: .init(runs: .init("ask for the password") { .askPassword(step: $0.step, wrong: $0.typedPassword) }),
            .showingError: .init(runs: .init("show the error") { .showError($0.error) }),
            .done: .init(isFinal: true),
        ],
        rules: [
            .on(.start, from: .new, to: .working),
            .on(.progress, from: .working, do: .init("show how far it is") { c, e, _ in if case .progress(let p) = e { c.percent = min(100, max(c.percent, p)) } }),
            .on(.worked, from: .working, to: .working, if: more, do: keep, next),
            .on(.worked, from: .working, to: .done, do: keep, finish),
            .on(.needsPassword, from: .working, to: .askingPassword, do: .init("remember if one was wrong") { c, e, _ in
                // A password left over from the archive before was never typed for this one.
                if case .needsPassword(let wrong) = e { c.typedPassword = wrong && c.typedPassword }; c.password = nil }),
            .on(.password, from: .askingPassword, to: .working, do: .init("try it") { c, e, _ in if case .password(let p) = e { c.password = p; c.typedPassword = true; c.percent = 0 } }),
            .on(.failed, from: .working, to: .showingError, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.dismissed, from: .showingError, to: .working, if: more, do: next),
            .on(.dismissed, from: .showingError, to: .done, do: finish),
            .on(.stop, from: .working, .askingPassword, to: .done, do: finish),
        ])
}
