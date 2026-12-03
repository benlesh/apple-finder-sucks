// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// The path bar while it is being typed in, with its suggestions.
public enum PathMachine {
    public enum State: String, CaseIterable { case closed, recents, looking, suggestions, lookingThenGoing, checking, notFound }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public struct Row: Identifiable, Hashable {
        public var path: String, title: String, detail: String, folder: Bool
        public var id: String { path }
        public init(path: String, title: String, detail: String, folder: Bool) { self.path = path; self.title = title; self.detail = detail; self.folder = folder }
    }

    public enum Event: MachineEvent {
        case open(current: String, home: String, recents: [Row])
        case typed(String), found([Row]), up, down, hover(Int), complete, enter, pick(Int)
        case opened, missing(String), cancel, lostFocus, tabChanged
        public enum Kind: String, CaseIterable { case open, typed, found, up, down, hover, complete, enter, pick, opened, missing, cancel, lostFocus, tabChanged }
        public var kind: Kind {
            switch self {
            case .open: .open; case .typed: .typed; case .found: .found; case .up: .up; case .down: .down; case .hover: .hover; case .complete: .complete
            case .enter: .enter; case .pick: .pick; case .opened: .opened; case .missing: .missing; case .cancel: .cancel; case .lostFocus: .lostFocus; case .tabChanged: .tabChanged
            }
        }
    }

    public struct Context: Hashable {
        /// The folder the tab shows. Typed paths can be relative to it.
        public var current = "", home = ""
        public var text = "", recents: [Row] = [], rows: [Row] = []
        public var picked: Int?
        public var error: String?
        /// What to open: the text as typed, and the suggestion to use if that isn't there.
        public var target = "", fallback: String?
        public init() {}
    }

    public enum Effect: Equatable { case suggest(String), openPath(String, fallback: String?), focusFiles, beep }
    typealias M = Machine<State, Event, Context, Effect>

    /// Nothing to complete yet: the path as it was, or no text.
    private static func untouched(_ s: String, _ c: Context) -> Bool {
        s == PathInput.abbreviate(c.current, home: c.home) || PathInput.completionParts(s, home: c.home, current: c.current) == nil
    }
    private static let hasRows = M.Guard("there are suggestions") { c, _ in !c.rows.isEmpty }
    private static let take = M.Step("take the text") { c, e, _ in if case .typed(let s) = e { c.text = s; c.error = nil } }
    private static let showRecents = M.Step("show recent folders") { c, _, _ in c.rows = c.recents; c.picked = nil }
    private static let showFound = M.Step("show the suggestions, highlight the first") { c, e, _ in if case .found(let r) = e { c.rows = r; c.picked = r.isEmpty ? nil : 0 } }
    private static let aim = M.Step("open the text, or else the highlighted suggestion") { c, _, _ in c.target = c.text; c.fallback = c.picked.map { c.rows[$0].path } }
    private static let aimAtRow = M.Step("open the highlighted folder") { c, _, _ in if let p = c.picked { c.target = "\"\(c.rows[p].path)\""; c.fallback = nil } }
    private static let done = M.Step.effect("go to the files", .focusFiles)

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "path", title: "Path editor", about: "Typing or pasting a path, with suggestions. Return during a lookup waits for it.",
        initial: .closed,
        states: [
            .looking: .init(runs: .init("find suggestions") { .suggest($0.text) }),
            .lookingThenGoing: .init(runs: .init("find suggestions") { .suggest($0.text) }),
            .checking: .init(runs: .init("open the path") { .openPath($0.target, fallback: $0.fallback) }),
        ],
        rules: [
            .on(.open, from: .closed, to: .recents, do: .init("start from the current path") { c, e, _ in
                guard case .open(let p, let h, let r) = e else { return }
                c = Context(); c.current = p; c.home = h; c.recents = r; c.rows = r; c.text = PathInput.abbreviate(p, home: h)
            }),
            .on(.typed, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .recents,
                if: .init("nothing to complete") { c, e in if case .typed(let s) = e { untouched(s, c) } else { false } }, do: take, showRecents),
            .on(.typed, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .looking, do: take),
            .on(.found, from: .looking, to: .suggestions, do: showFound),
            .on(.found, from: .lookingThenGoing, to: .checking, do: showFound, aim),
            .on(.down, from: .recents, .looking, .suggestions, if: hasRows, do: .init("highlight the next") { c, _, _ in c.picked = min(c.rows.count - 1, (c.picked ?? -1) + 1) }),
            .on(.up, from: .recents, .looking, .suggestions, do: .init("highlight the one before") { c, _, _ in if let p = c.picked { c.picked = p > 0 ? p - 1 : nil } }),
            .on(.hover, from: .recents, .looking, .suggestions, if: .init("the row exists") { c, e in if case .hover(let n) = e { c.rows.indices.contains(n) } else { false } },
                do: .init("highlight it") { c, e, _ in if case .hover(let n) = e { c.picked = n } }),
            .on(.complete, from: .recents, .looking, .suggestions, to: .looking, if: hasRows, do: .init("finish the text with the suggestion") { c, _, _ in
                let r = c.rows[c.picked ?? 0]; c.text = PathInput.abbreviate(r.path, home: c.home) + (r.folder ? "/" : "")
            }),
            .on(.complete, from: .recents, .looking, .suggestions, .notFound, do: .effect("beep", .beep)),
            .on(.enter, from: .recents, to: .checking, if: .init("a folder is highlighted") { c, _ in c.picked != nil }, do: aimAtRow),
            .on(.enter, from: .recents, .suggestions, .notFound, to: .checking, do: aim),
            .on(.enter, from: .looking, to: .lookingThenGoing),
            .on(.pick, from: .recents, .looking, .suggestions, to: .checking, if: .init("the row exists") { c, e in if case .pick(let n) = e { c.rows.indices.contains(n) } else { false } },
                do: .init("highlight it") { c, e, _ in if case .pick(let n) = e { c.picked = n } }, aimAtRow),
            .on(.opened, from: .checking, to: .closed, do: done),
            .on(.missing, from: .checking, to: .notFound, do: .init("show the error") { c, e, _ in if case .missing(let m) = e { c.error = m; c.rows = []; c.picked = nil } }),
            .on(.cancel, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .closed, do: done),
            .on(.lostFocus, from: .recents, .looking, .suggestions, .lookingThenGoing, .notFound, to: .closed, do: done),
            .on(.tabChanged, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .closed),
        ])
}
