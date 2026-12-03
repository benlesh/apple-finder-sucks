// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import StateMachine

/// One change to files, such as a move or a trip to the Trash: ask if needed, do it, and say so if it fails.
public enum JobMachine {
    public enum State: String, CaseIterable { case new, asking, working, showingError, done, cancelled }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case start(askFirst: Bool), yes, no, worked, failed(String), dismissed
        public enum Kind: String, CaseIterable { case start, yes, no, worked, failed, dismissed }
        public var kind: Kind { switch self { case .start: .start; case .yes: .yes; case .no: .no; case .worked: .worked; case .failed: .failed; case .dismissed: .dismissed } }
    }
    public struct Context: Hashable { public var error = ""; public init() {} }
    public enum Effect: Equatable { case ask, work, showError(String) }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "file-job", title: "File job", about: "One change to files. Nothing is changed before the question is answered.",
        initial: .new,
        states: [
            .asking: .init(runs: .init("ask the question") { _ in .ask }),
            .working: .init(runs: .init("make the change") { _ in .work }),
            .showingError: .init(runs: .init("show the error") { .showError($0.error) }),
            .done: .init(isFinal: true), .cancelled: .init(isFinal: true),
        ],
        rules: [
            .on(.start, from: .new, to: .asking, if: .init("it needs a yes") { _, e in e == .start(askFirst: true) }),
            .on(.start, from: .new, to: .working),
            .on(.yes, from: .asking, to: .working),
            .on(.no, from: .asking, to: .cancelled),
            .on(.worked, from: .working, to: .done),
            .on(.failed, from: .working, to: .showingError, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.dismissed, from: .showingError, to: .done),
        ])
}

/// The play button and position in the preview.
public enum PlayerMachine {
    public enum State: String, CaseIterable { case paused, playing }
    public typealias Runner = MachineActor<State, Event, Context, Effect>
    public enum Event: MachineEvent {
        case toggle, tick, seek(Double)
        public enum Kind: String, CaseIterable { case toggle, tick, seek }
        public var kind: Kind { switch self { case .toggle: .toggle; case .tick: .tick; case .seek: .seek } }
    }
    public struct Context: Hashable {
        /// Tenths of a second.
        public var at = 0, length: Int
        public init(length: Int) { self.length = max(1, length) }
    }
    public enum Effect: Equatable {}

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "player", title: "Player", about: "Playing a movie or sound in the preview.",
        initial: .paused,
        states: [.playing: .init(after: .init(100, .tick))],
        rules: [
            .on(.toggle, from: .paused, to: .playing),
            .on(.toggle, from: .playing, to: .paused),
            .on(.tick, from: .playing, to: .paused, if: .init("at the end") { c, _ in c.at + 1 >= c.length }, do: .init("go back to the start") { c, _, _ in c.at = 0 }),
            .on(.tick, from: .playing, to: .playing, do: .init("move on a tenth of a second") { c, _, _ in c.at += 1 }),
            .onAny(.seek, do: .init("jump there") { c, e, _ in if case .seek(let f) = e { c.at = Int(Double(c.length - 1) * min(1, max(0, f))) } }),
        ])
}
