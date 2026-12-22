// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import StateMachine

/// The Disk Space window: measures a folder or drive once, then goes in and out of its folders and lists the
/// largest files without measuring again.
public enum SpaceMachine {
    public enum State: String, CaseIterable { case measuring, done, stopped, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    /// What the window lists: the folder showing, biggest first, or the largest files anywhere inside it.
    public enum View: String, Hashable, CaseIterable, Sendable { case folders, largest }

    public enum Event: MachineEvent {
        case finished, failed(String), stop, again, open(String), back, view(View)
        public enum Kind: String, CaseIterable { case finished, failed, stop, again, open, back, view }
        public var kind: Kind {
            switch self {
            case .finished: .finished; case .failed: .failed; case .stop: .stop; case .again: .again
            case .open: .open; case .back: .back; case .view: .view
            }
        }
    }

    public struct Context: Hashable {
        /// What was measured.
        public var root: String
        /// The folder showing.
        public var folder: String
        public var back: [String] = []
        public var view = View.folders
        public var error: String?
        public init(root: String) { self.root = root; folder = root }
        public func isInside(_ p: String) -> Bool { p == root || p.hasPrefix(root == "/" ? "/" : root + "/") }
    }

    public enum Effect: Equatable { case measure(String) }

    typealias M = Machine<State, Event, Context, Effect>

    public static let machine = M(
        id: "disk-space", title: "Disk space", about: "Measuring a folder or drive once, then going in and out of its folders and listing the largest files without measuring again.",
        initial: .measuring,
        states: [.measuring: .init(runs: .init("measure everything inside") { .measure($0.root) })],
        rules: [
            .on(.finished, from: .measuring, to: .done),
            .on(.failed, from: .measuring, to: .failed, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.stop, from: .measuring, to: .stopped),
            .on(.again, from: .done, .stopped, .failed, to: .measuring, do: .init("start again from the top") { c, _, _ in c.error = nil; c.folder = c.root; c.back = [] }),
            .onAny(.open, if: .init("it is inside what was measured and isn't showing") { c, e in if case .open(let p) = e { c.isInside(p) && p != c.folder } else { false } },
                   do: .init("go into it, remember where you were") { c, e, _ in if case .open(let p) = e { c.back.append(c.folder); c.folder = p; c.view = .folders } }),
            .onAny(.back, if: .init("there is a folder to go back to") { c, _ in !c.back.isEmpty }, do: .init("go back") { c, _, _ in if let p = c.back.popLast() { c.folder = p } }),
            .onAny(.view, do: .init("show its folders or its largest files") { c, e, _ in if case .view(let v) = e { c.view = v } }),
        ])
}
