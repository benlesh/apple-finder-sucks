// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// The bar at the top while it is being typed in: a path, or a search, with suggestions below it, like a browser's address bar.
public enum PathMachine {
    public enum State: String, CaseIterable { case closed, recents, looking, suggestions, lookingThenGoing, checking, notFound }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    /// One line in the list below the bar.
    public struct Row: Identifiable, Hashable {
        public enum Kind: String, Hashable { case search, goTo, place, saved, value }
        public var kind: Kind
        /// A folder or file for goTo and place, the text for search and value, the saved search's id for saved.
        public var value: String
        public var title: String, detail: String
        public var folder: Bool
        public var id: String { kind.rawValue + ":" + value }
        public init(_ kind: Kind, _ value: String, title: String, detail: String, folder: Bool = false) {
            self.kind = kind; self.value = value; self.title = title; self.detail = detail; self.folder = folder
        }
        /// Tab and Right-arrow can put this one into the text.
        public var completes: Bool { kind != .search && kind != .saved }
    }

    /// What Return does with modifier keys.
    public enum Open: String, Hashable, CaseIterable {
        /// Return, ⌘Return, ⌥Return (search everywhere instead), ⇧⌘Return (search the Git repository instead).
        case here, newTab, everywhere, repo
        var newTab: Bool { self == .newTab }
    }

    public enum Event: MachineEvent {
        /// `text` is what to start with: nil for the current path.
        case open(current: String, home: String, recents: [Row], text: String?)
        case typed(String), found([Row]), up, down, hover(Int), complete, enter(Open), pick(Int), forget
        case opened, missing(String), cancel, lostFocus, tabChanged
        public enum Kind: String, CaseIterable { case open, typed, found, up, down, hover, complete, enter, pick, forget, opened, missing, cancel, lostFocus, tabChanged }
        public var kind: Kind {
            switch self {
            case .open: .open; case .typed: .typed; case .found: .found; case .up: .up; case .down: .down; case .hover: .hover; case .complete: .complete
            case .enter: .enter; case .pick: .pick; case .forget: .forget; case .opened: .opened; case .missing: .missing; case .cancel: .cancel; case .lostFocus: .lostFocus; case .tabChanged: .tabChanged
            }
        }
    }

    public struct Context: Hashable {
        /// The folder the tab shows. Typed paths and searches start from it.
        public var current = "", home = ""
        /// What the bar showed when it opened. Until that changes, the list shows recent places.
        public var initial = ""
        public var text = "", recents: [Row] = [], rows: [Row] = []
        public var picked: Int?
        public var error: String?
        /// What to open: the text as typed, and the suggestion to use if that isn't there.
        public var target = "", fallback: String?
        public var newTab = false
        public init() {}

        public var intent: Omnibox.Intent { Omnibox.intent(text) }
        public var pickedRow: Row? { picked.flatMap { rows.indices.contains($0) ? rows[$0] : nil } }
    }

    public enum Effect: Equatable {
        case suggest(String), openPath(String, fallback: String?, newTab: Bool), search(String, newTab: Bool), openSaved(String, newTab: Bool)
        case forget(String), focusFiles, beep
    }
    typealias M = Machine<State, Event, Context, Effect>

    /// Nothing typed yet: the text it opened with, the path as it was, or no text.
    private static func untouched(_ s: String, _ c: Context) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || s == c.initial || s == PathInput.abbreviate(c.current, home: c.home)
    }
    /// The row Return takes when the text is a search. Always first, so Return never waits for the disk.
    static func searchRow(_ c: Context) -> Row {
        let q = Omnibox.searchText(c.text)
        let scoped = Omnibox.tokens(q).contains { $0.key == .`in` }
        return Row(.search, q, title: "Search for \u{201C}\(q)\u{201D}", detail: scoped ? "" : "in " + PathInput.abbreviate(c.current, home: c.home))
    }
    private static func searchable(_ c: Context) -> Bool { !Omnibox.searchText(c.text).isEmpty }
    /// After the text changes without typing: the search row follows it, and the rest stays until the new suggestions come.
    private static func refresh(_ c: inout Context) {
        guard c.intent == .search, searchable(c) else { return }
        c.rows = [searchRow(c)] + c.rows.filter { $0.kind != .search }; c.picked = 0
    }

    private static let hasRows = M.Guard("there are suggestions") { c, _ in !c.rows.isEmpty }
    private static let isPath = M.Guard("the text is a path") { c, _ in c.intent == .path }
    private static let take = M.Step("take the text") { c, e, _ in if case .typed(let s) = e { c.text = s; c.error = nil } }
    private static let showRecents = M.Step("show recent places and saved searches") { c, _, _ in c.rows = c.recents; c.picked = nil }
    private static let showSearch = M.Step("put the search first and highlight it") { c, _, _ in
        if c.intent == .search, searchable(c) { c.rows = [searchRow(c)]; c.picked = 0 } else { c.rows = []; c.picked = nil }
    }
    private static let showFound = M.Step("show the suggestions, highlight the first") { c, e, _ in
        guard case .found(let r) = e else { return }
        if c.intent == .search, searchable(c) {
            // Keep the highlight where it was if the person moved it.
            let was = c.pickedRow
            c.rows = [searchRow(c)] + r
            c.picked = was.flatMap { w in c.rows.firstIndex { $0.id == w.id } } ?? 0
        } else { c.rows = r; c.picked = r.isEmpty ? nil : 0 }
    }
    private static let aim = M.Step("open the text, or else the highlighted suggestion") { c, e, _ in
        c.target = c.text; c.fallback = c.pickedRow.map(\.value)
        if case .enter(let how) = e { c.newTab = how.newTab }
    }
    private static let done = M.Step.effect("go to the files", .focusFiles)

    /// Return or a click on a row. A search or a saved search closes the bar; a place is checked first.
    private static func act(_ c: inout Context, _ row: Row, _ how: Open, _ out: inout [Effect]) -> State {
        switch (row.kind, how) {
        case (_, .everywhere), (_, .repo):
            out.append(.search(Omnibox.widen(c.text, to: how == .repo ? "repo" : "everywhere"), newTab: false)); out.append(.focusFiles); return .closed
        case (.search, _): out.append(.search(row.value, newTab: how.newTab)); out.append(.focusFiles); return .closed
        case (.saved, _): out.append(.openSaved(row.value, newTab: how.newTab)); out.append(.focusFiles); return .closed
        case (.goTo, _), (.place, _): c.target = "\"\(row.value)\""; c.fallback = nil; c.newTab = how.newTab; return .checking
        case (.value, _): c.text = row.value; c.error = nil; refresh(&c); return .looking
        }
    }
    /// Return when the text is a search, or a row was chosen. The state after it depends on the row, so it is worked out here.
    private static func takeRow(_ c: Context, _ e: Event) -> (State, Context, [Effect])? {
        var c = c, out: [Effect] = []
        let how: Open, row: Row?
        switch e {
        // ⌥ and ⇧⌘ widen a search. On a path they mean nothing more than Return.
        case .enter(let h): how = c.intent == .search && searchable(c) ? h : h.newTab ? .newTab : .here; row = c.pickedRow ?? (c.intent == .search && searchable(c) ? searchRow(c) : nil)
        case .pick(let n): how = .here; row = c.rows.indices.contains(n) ? c.rows[n] : nil
        default: return nil
        }
        guard let row else { return nil }
        let s = act(&c, row, how, &out)
        return (s, c, out)
    }
    private static func chosen(_ s: State) -> String { s == .closed ? "a search is chosen" : s == .checking ? "a place is chosen" : "a value is chosen" }
    private static func rowLeadsTo(_ s: State) -> M.Guard { M.Guard(chosen(s)) { c, e in takeRow(c, e)?.0 == s } }
    private static func searching(_ s: State) -> M.Guard { M.Guard("the text is a search and " + chosen(s)) { c, e in c.intent == .search && takeRow(c, e)?.0 == s } }
    private static let takeIt = M.Step("take the highlighted row") { c, e, out in
        if case let (_, next, effects)? = takeRow(c, e) { c = next; out += effects }
    }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "path", title: "Path and search bar",
        about: "Typing a path or a search, with suggestions. A path opens; anything else searches. Return on a path during a lookup waits for it.",
        initial: .closed,
        states: [
            .looking: .init(runs: .init("find suggestions") { .suggest($0.text) }),
            .lookingThenGoing: .init(runs: .init("find suggestions") { .suggest($0.text) }),
            .checking: .init(runs: .init("open the path") { .openPath($0.target, fallback: $0.fallback, newTab: $0.newTab) }),
        ],
        rules: [
            .on(.open, from: .closed, to: .recents, do: .init("start from the current path, or the search") { c, e, _ in
                guard case .open(let p, let h, let r, let t) = e else { return }
                c = Context(); c.current = p; c.home = h; c.recents = r; c.rows = r; c.text = t ?? PathInput.abbreviate(p, home: h); c.initial = c.text
            }),
            .on(.typed, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .recents,
                if: .init("nothing typed yet") { c, e in if case .typed(let s) = e { untouched(s, c) } else { false } }, do: take, showRecents),
            .on(.typed, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .looking, do: take, showSearch),
            .on(.found, from: .looking, to: .suggestions, do: showFound),
            .on(.found, from: .lookingThenGoing, to: .checking, do: showFound, aim),
            .on(.down, from: .recents, .looking, .suggestions, if: hasRows, do: .init("highlight the next") { c, _, _ in c.picked = min(c.rows.count - 1, (c.picked ?? -1) + 1) }),
            .on(.up, from: .recents, .looking, .suggestions, do: .init("highlight the one before") { c, _, _ in if let p = c.picked { c.picked = p > 0 ? p - 1 : nil } }),
            .on(.hover, from: .recents, .looking, .suggestions, if: .init("the row exists") { c, e in if case .hover(let n) = e { c.rows.indices.contains(n) } else { false } },
                do: .init("highlight it") { c, e, _ in if case .hover(let n) = e { c.picked = n } }),
            .on(.complete, from: .recents, .looking, .suggestions, to: .looking, if: .init("a suggestion can complete the text") { c, _ in c.pickedRow?.completes == true || c.rows.contains(where: \.completes) },
                do: .init("finish the text with the suggestion") { c, _, _ in
                    guard let r = c.pickedRow?.completes == true ? c.pickedRow : c.rows.first(where: \.completes) else { return }
                    c.text = r.kind == .value ? r.value : PathInput.abbreviate(r.value, home: c.home) + (r.folder ? "/" : "")
                    refresh(&c)
                }),
            .on(.complete, from: .recents, .looking, .suggestions, .notFound, do: .effect("beep", .beep)),
            .on(.forget, from: .recents, if: .init("a recent place is highlighted") { c, _ in c.pickedRow?.kind == .place },
                do: .init("forget it") { c, _, out in
                    guard let r = c.pickedRow else { return }
                    out.append(.forget(r.value))
                    c.recents.removeAll { $0 == r }; c.rows = c.recents; c.picked = c.rows.isEmpty ? nil : min(c.picked ?? 0, c.rows.count - 1)
                }),
            .on(.enter, from: .recents, to: .closed, if: .init("plain Return on the text it opened with, nothing highlighted") { c, e in e == .enter(.here) && c.picked == nil && c.text == c.initial }, do: done),
            .on(.enter, from: .recents, to: .closed, if: rowLeadsTo(.closed), do: takeIt),
            .on(.enter, from: .recents, to: .checking, if: rowLeadsTo(.checking), do: takeIt),
            // For a typed path, Return opens the text and the highlight is only the fallback, so `~/Projects/` never opens its first child.
            .on(.enter, from: .looking, .suggestions, .notFound, to: .closed, if: searching(.closed), do: takeIt),
            .on(.enter, from: .looking, .suggestions, .notFound, to: .checking, if: searching(.checking), do: takeIt),
            .on(.enter, from: .looking, .suggestions, to: .looking, if: searching(.looking), do: takeIt),
            .on(.enter, from: .looking, to: .lookingThenGoing, if: isPath, do: .init("remember the keys") { c, e, _ in if case .enter(let how) = e { c.newTab = how.newTab } }),
            .on(.enter, from: .recents, .suggestions, .notFound, to: .checking, if: isPath, do: aim),
            .on(.enter, from: .recents, .looking, .suggestions, .notFound, do: .effect("beep", .beep)),
            .on(.pick, from: .recents, .looking, .suggestions, to: .closed, if: rowLeadsTo(.closed), do: takeIt),
            .on(.pick, from: .recents, .looking, .suggestions, to: .checking, if: rowLeadsTo(.checking), do: takeIt),
            .on(.pick, from: .looking, .suggestions, to: .looking, if: rowLeadsTo(.looking), do: takeIt),
            .on(.opened, from: .checking, to: .closed, do: done),
            .on(.missing, from: .checking, to: .notFound, do: .init("show the error") { c, e, _ in if case .missing(let m) = e { c.error = m; c.rows = []; c.picked = nil } }),
            .on(.cancel, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .closed, do: done),
            .on(.lostFocus, from: .recents, .looking, .suggestions, .lookingThenGoing, .notFound, to: .closed, do: done),
            .on(.tabChanged, from: .recents, .looking, .suggestions, .lookingThenGoing, .checking, .notFound, to: .closed),
        ])
}
