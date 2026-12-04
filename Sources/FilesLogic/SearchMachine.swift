// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// One search: what is asked for, and what was found.
public enum SearchMachine {
    public enum State: String, CaseIterable { case blank, waiting, searching, found, nothing, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case ask(SearchQuery), again, pause, partial([SearchHit]), results([SearchHit], seconds: Double), failed(String), select(Set<String>)
        public enum Kind: String, CaseIterable { case ask, again, pause, partial, results, failed, select }
        public var kind: Kind { switch self { case .ask: .ask; case .again: .again; case .pause: .pause; case .partial: .partial; case .results: .results; case .failed: .failed; case .select: .select } }
    }

    public struct Context: Hashable {
        public var query: SearchQuery
        /// The last results stay up while the next search runs.
        public var hits: [SearchHit] = []
        public var seconds: Double?
        public var error: String?
        public var selection: Set<String> = []
        public init(query: SearchQuery) { self.query = query }
    }

    public enum Effect: Equatable { case search(SearchQuery) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let setQuery = M.Step("take the new question") { c, e, _ in if case .ask(let q) = e { c.query = q; c.error = nil } }
    private static let clear = M.Step("clear the results") { c, e, _ in if case .ask(let q) = e { c.query = q }; c.hits = []; c.seconds = nil; c.error = nil; c.selection = [] }
    private static let show = M.Step("show the results, keep what is still there selected") { c, e, _ in
        if case .results(let h, let s) = e { c.hits = h; c.seconds = s; c.error = nil; c.selection.formIntersection(h.map(\.id)) }
    }
    private static let showSome = M.Step("show what was found so far") { c, e, _ in if case .partial(let h) = e { c.hits = h; c.seconds = nil; c.selection.formIntersection(h.map(\.id)) } }
    private static let fail = M.Step("clear the results, show the error") { c, e, _ in if case .failed(let m) = e { c.hits = []; c.seconds = nil; c.selection = []; c.error = m } }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "search", title: "Search", about: "Waits for a pause in typing, then searches. A new question drops the old answer.",
        initial: .blank, alsoStarts: [.waiting],
        states: [
            .waiting: .init(after: .init(80, .pause)),
            .searching: .init(runs: .init("search names and contents") { .search($0.query) }),
        ],
        rules: [
            .onAny(.ask, if: .init("nothing changed") { c, e in if case .ask(let q) = e { q == c.query } else { false } }),
            .onAny(.ask, to: .blank, if: .init("nothing to look for") { _, e in if case .ask(let q) = e { q.isEmpty } else { false } }, do: clear),
            .onAny(.ask, to: .waiting, do: setQuery),
            .on(.again, from: .waiting, .searching, .found, .nothing, .failed, to: .waiting),
            .on(.pause, from: .waiting, to: .searching),
            .on(.partial, from: .searching, do: showSome),
            .on(.results, from: .searching, to: .nothing, if: .init("no matches") { _, e in if case .results(let h, _) = e { h.isEmpty } else { false } }, do: show),
            .on(.results, from: .searching, to: .found, do: show),
            .on(.failed, from: .searching, to: .failed, do: fail),
            .onAny(.select, do: .init("set the selection") { c, e, _ in if case .select(let s) = e { c.selection = s } }),
        ])

    /// Where a search for this question starts.
    public static func start(_ q: SearchQuery) -> State { q.isEmpty ? .blank : .waiting }
}

/// Whether a tab shows its folder or a search. A search always gets its own tab, so the folder you came from stays as it was.
public enum PageMachine {
    public enum State: String, CaseIterable { case folder, search, closed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case find(SearchQuery?), leave(otherTabs: Bool), openFolder
        public enum Kind: String, CaseIterable { case find, leave, openFolder }
        public var kind: Kind { switch self { case .find: .find; case .leave: .leave; case .openFolder: .openFolder } }
    }
    public struct Context: Hashable { public init() {} }
    public enum Effect: Equatable { case openSearchTab(SearchQuery?), changeQuery(SearchQuery), focusSearchField, endSearch, closeTab, focusFiles }
    typealias M = Machine<State, Event, Context, Effect>

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "page", title: "Tab page", about: "Whether a tab shows a folder or a search, and what leaving a search does.",
        initial: .folder, alsoStarts: [.search],
        states: [.folder: .init(staysPut: true), .closed: .init(isFinal: true)],
        rules: [
            .on(.find, from: .folder, do: .init("open a search tab") { _, e, out in if case .find(let q) = e { out.append(.openSearchTab(q)) } }),
            .on(.find, from: .search, do: .init("change the question, go to the search field") { _, e, out in
                if case .find(let q?) = e { out.append(.changeQuery(q)) }
                out.append(.focusSearchField)
            }),
            .on(.leave, from: .search, to: .closed, if: .init("other tabs are open") { _, e in e == .leave(otherTabs: true) }, do: .effect("close this tab", .closeTab), .effect("go to the files", .focusFiles)),
            .on(.leave, from: .search, to: .folder, do: .effect("drop the search", .endSearch), .effect("go to the files", .focusFiles)),
            .on(.openFolder, from: .search, to: .folder, do: .effect("drop the search", .endSearch)),
        ])
}
