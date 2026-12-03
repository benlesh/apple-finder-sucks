// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import StateMachine

/// Making a folder and editing a name in place.
public enum NameMachine {
    public enum State: String, CaseIterable { case idle, creating, waitingForRow, editing, saving }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case newFolder(in: String), created(String), rename(String), shown(String), tooLong
        case finish(String), cancel, left, saved, failed(String)
        public enum Kind: String, CaseIterable { case newFolder, created, rename, shown, tooLong, finish, cancel, left, saved, failed }
        public var kind: Kind {
            switch self {
            case .newFolder: .newFolder; case .created: .created; case .rename: .rename; case .shown: .shown; case .tooLong: .tooLong
            case .finish: .finish; case .cancel: .cancel; case .left: .left; case .saved: .saved; case .failed: .failed
            }
        }
    }

    public struct Context: Hashable {
        /// The folder to make something in, or the item being named.
        public var path = "", name = ""
        public init() {}
    }

    public enum Effect: Equatable { case create(in: String), select(String), save(String, name: String), showError(String) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let target = M.Step("remember the item") { c, e, _ in if case .rename(let p) = e { c.path = p } }
    private static let error = M.Step("show the error") { _, e, out in if case .failed(let m) = e { out.append(.showError(m)) } }
    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "name", title: "Naming a file", about: "New Folder and Rename. The name is only edited once its row is on screen.",
        initial: .idle,
        states: [
            .creating: .init(runs: .init("make a folder") { .create(in: $0.path) }),
            .waitingForRow: .init(after: .init(5000, .tooLong)),
            .saving: .init(runs: .init("rename the item") { .save($0.path, name: $0.name) }),
        ],
        rules: [
            .on(.newFolder, from: .idle, to: .creating, do: .init("remember where") { c, e, _ in if case .newFolder(let p) = e { c.path = p } }),
            .on(.created, from: .creating, to: .waitingForRow, do: .init("select the new folder") { c, e, out in if case .created(let p) = e { c.path = p; out.append(.select(p)) } }),
            .on(.rename, from: .idle, .waitingForRow, .editing, to: .waitingForRow, do: target),
            .on(.shown, from: .waitingForRow, to: .editing, if: .init("it is the right row") { c, e in e == .shown(c.path) }),
            .on(.tooLong, from: .waitingForRow, to: .idle),
            .on(.finish, from: .editing, to: .saving, if: .init("the name changed") { c, e in
                if case .finish(let n) = e { !trimmed(n).isEmpty && trimmed(n) != (c.path as NSString).lastPathComponent } else { false }
            }, do: .init("remember the new name") { c, e, _ in if case .finish(let n) = e { c.name = trimmed(n) } }),
            .on(.finish, from: .editing, to: .idle),
            .on(.cancel, from: .editing, to: .idle),
            .on(.left, from: .creating, .waitingForRow, .editing, to: .idle),
            .on(.saved, from: .saving, to: .idle),
            .on(.failed, from: .creating, .saving, to: .idle, do: error),
        ])
}
