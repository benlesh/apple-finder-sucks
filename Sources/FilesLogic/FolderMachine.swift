// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import Foundation
import StateMachine

/// What one tab shows of the disk: where it is, where it has been, the files there, and which are selected.
/// A search is a page in the same history, like a web page in a browser tab. The folder stays loaded behind it.
public enum FolderMachine {
    /// A page in a tab's back and forward history: a folder, or a search the tab keeps by number.
    public enum Stop: Hashable, Sendable { case folder(String), search(Int) }

    public enum State: String, CaseIterable { case listing, arranging, ready, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case go(String, select: String?), back, forward, up, search(Int)
        case changedOnDisk, reload(select: String?)
        case listed([FileItem], free: Int64?, sort: SortSpec), arranged([FileSection]), failed(String)
        case sort(SortSpec), sortScope(SortScope), showHidden(Bool)
        case select(Set<String>), reveal(String), revealed(String)

        public enum Kind: String, CaseIterable { case go, back, forward, up, search, changedOnDisk, reload, listed, arranged, failed, sort, sortScope, showHidden, select, reveal, revealed }
        public var kind: Kind {
            switch self {
            case .go: .go; case .back: .back; case .forward: .forward; case .up: .up; case .search: .search
            case .changedOnDisk: .changedOnDisk; case .reload: .reload
            case .listed: .listed; case .arranged: .arranged; case .failed: .failed
            case .sort: .sort; case .sortScope: .sortScope; case .showHidden: .showHidden
            case .select: .select; case .reveal: .reveal; case .revealed: .revealed
            }
        }
    }

    public enum SortScope: Hashable, CaseIterable { case folder, everywhere }

    public struct Context: Hashable {
        public var path: String
        public var back: [Stop] = [], forward: [Stop] = []
        /// The search showing, by number. nil while the folder shows.
        public var search: Int?
        /// Everything in the folder, in no order.
        public var items: [FileItem] = []
        /// What is on screen: filtered, sorted and grouped.
        public var sections = [FileSection(title: nil, items: [])]
        /// Goes up whenever `sections` is replaced, so the AppKit views know to reload.
        public var version = 0
        public var freeSpace: Int64?
        public var error: String?
        public var selection: Set<String> = []
        /// What to select and scroll to once the folder has been listed.
        public var wanted: String?
        /// What the list or grid should scroll to now.
        public var reveal: String?
        public var sort = SortSpec(), sortScope = SortScope.folder, showHidden = true
        public init(path: String, select: String? = nil, sort: SortSpec = SortSpec(), showHidden: Bool = true) { self.path = path; wanted = select; self.sort = sort; self.showHidden = showHidden }
        /// The page showing.
        public var stop: Stop { search.map(Stop.search) ?? .folder(path) }
        /// True when going to that page needs no listing: it is a search, or the folder already behind the search.
        func isLoaded(_ s: Stop?) -> Bool {
            switch s { case .search?: true; case .folder(let p)?: search != nil && p == path; case nil: false }
        }
    }

    public enum Effect: Equatable {
        case list(String), arrange([FileItem], SortSpec, showHidden: Bool)
        case visited(String), rememberSort(SortSpec, path: String, SortScope)
    }

    typealias M = Machine<State, Event, Context, Effect>

    private static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    private static func hidden(_ p: String) -> Bool { (p as NSString).lastPathComponent.hasPrefix(".") }
    private static func move(_ c: inout Context, to path: String, select: String?) {
        c.path = path; c.search = nil; c.wanted = select; c.reveal = nil; c.selection = []; c.error = nil
        c.items = []; c.sections = [FileSection(title: nil, items: [])]; c.version += 1
    }

    private static let here = M.Guard("already there") { c, e in if case .go(let p, _) = e { p == c.path && c.search == nil } else { false } }
    private static let behindSearch = M.Guard("it is the folder behind the search") { c, e in if case .go(let p, _) = e { p == c.path } else { false } }
    private static let wantIt = M.Step("select it once listed") { c, e, _ in if case .go(_, let s?) = e { c.wanted = s } }
    private static let selectIt = M.Step("select it and scroll to it") { c, e, _ in if case .go(_, let s?) = e { c.selection = [s]; c.reveal = s } }
    private static let goThere = M.Step("move there, remember where you were") { c, e, _ in
        if case .go(let p, let s) = e { c.back.append(c.stop); c.forward = []; move(&c, to: p, select: s) }
    }
    private static let showFolder = M.Step("show the folder, remember the search") { c, e, _ in
        guard case .go(_, let s) = e else { return }
        c.back.append(c.stop); c.forward = []; c.search = nil
        if let s { c.selection = [s]; c.reveal = s }
    }
    private static let openSearch = M.Step("show the search, remember where you were") { c, e, _ in
        if case .search(let n) = e, c.search != n { c.back.append(c.stop); c.forward = []; c.search = n }
    }
    /// Shows a page that is already loaded.
    private static func turn(_ c: inout Context, to s: Stop) { if case .search(let n) = s { c.search = n } else { c.search = nil } }
    private static let turnBack = M.Step("show it again as it was") { c, _, _ in if let s = c.back.popLast() { c.forward.append(c.stop); turn(&c, to: s) } }
    private static let turnForward = M.Step("show it again as it was") { c, _, _ in if let s = c.forward.popLast() { c.back.append(c.stop); turn(&c, to: s) } }
    private static let goBack = M.Step("move back, select the folder you left") { c, _, _ in
        guard case .folder(let p)? = c.back.popLast() else { return }
        let from = c.path; c.forward.append(c.stop); move(&c, to: p, select: parent(from) == p ? from : nil)
    }
    private static let goForward = M.Step("move forward") { c, _, _ in
        if case .folder(let p)? = c.forward.popLast() { c.back.append(c.stop); move(&c, to: p, select: nil) }
    }
    private static let goUp = M.Step("move up, select the folder you left") { c, _, _ in
        let from = c.path; c.back.append(c.stop); c.forward = []; move(&c, to: parent(from), select: from)
    }
    private static let keepFiles = M.Step("keep the files that still exist selected") { c, e, out in
        guard case .listed(let items, let free, let sort) = e else { return }
        c.items = items; c.freeSpace = free; c.sort = sort; c.error = nil
        if !c.selection.isEmpty { c.selection.formIntersection(items.map(\.path)) }
        if let w = c.wanted { if items.contains(where: { $0.path == w }) { c.selection = [w] } else { c.wanted = nil } }
        out.append(.visited(c.path))
    }
    private static let show = M.Step("show the files, scroll to the wanted one") { c, e, _ in
        guard case .arranged(let s) = e else { return }
        c.sections = s.isEmpty ? [FileSection(title: nil, items: [])] : s; c.version += 1
        if !c.showHidden { c.selection = c.selection.filter { !hidden($0) } }
        if let w = c.wanted { c.reveal = c.selection.contains(w) ? w : nil; c.wanted = nil }
    }
    private static let showError = M.Step("clear the files, show the error") { c, e, _ in
        guard case .failed(let m) = e else { return }
        c.items = []; c.sections = [FileSection(title: nil, items: [])]; c.version += 1; c.selection = []; c.wanted = nil; c.error = m
    }
    private static let setSort = M.Step("remember the sort") { c, e, out in
        if case .sort(let s) = e { c.sort = s; out.append(.rememberSort(s, path: c.path, c.sortScope)) }
    }
    private static let setScope = M.Step("remember the sort for this folder or all") { c, e, out in
        if case .sortScope(let s) = e { c.sortScope = s; out.append(.rememberSort(c.sort, path: c.path, s)) }
    }
    private static let setHidden = M.Step("show or hide dot files") { c, e, _ in if case .showHidden(let h) = e { c.showHidden = h } }
    private static let setWanted = M.Step("remember what to select") { c, e, _ in if case .reload(let s?) = e { c.wanted = s } }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "folder", title: "Folder", about: "One tab's folder and its history, where searches are pages too: loading, sorting and selection.",
        initial: .listing,
        states: [
            .listing: .init(runs: .init("list the folder") { .list($0.path) }),
            .arranging: .init(runs: .init("filter, sort and group") { .arrange($0.items, $0.sort, showHidden: $0.showHidden) }),
        ],
        rules: [
            .on(.go, from: .listing, .arranging, if: here, do: wantIt),
            .on(.go, from: .ready, .failed, if: here, do: selectIt),
            .onAny(.go, if: behindSearch, do: showFolder),
            .onAny(.go, to: .listing, do: goThere),
            .onAny(.search, do: openSearch),
            .onAny(.back, if: .init("that page is already loaded") { c, _ in c.isLoaded(c.back.last) }, do: turnBack),
            .onAny(.back, to: .listing, if: .init("there is a folder to go back to") { c, _ in !c.back.isEmpty }, do: goBack),
            .onAny(.forward, if: .init("that page is already loaded") { c, _ in c.isLoaded(c.forward.last) }, do: turnForward),
            .onAny(.forward, to: .listing, if: .init("there is one to go forward to") { c, _ in !c.forward.isEmpty }, do: goForward),
            .onAny(.up, to: .listing, if: .init("this is not the top") { c, _ in c.path != "/" }, do: goUp),
            .onAny(.changedOnDisk, to: .listing),
            .onAny(.reload, to: .listing, do: setWanted),
            .on(.listed, from: .listing, to: .arranging, do: keepFiles),
            .on(.failed, from: .listing, to: .failed, do: showError),
            .on(.arranged, from: .arranging, to: .ready, do: show),
            .on(.sort, from: .arranging, .ready, to: .arranging, do: setSort),
            .on(.sort, from: .listing, .failed, do: setSort),
            .on(.showHidden, from: .arranging, .ready, to: .arranging, do: setHidden),
            .on(.showHidden, from: .listing, .failed, do: setHidden),
            .onAny(.sortScope, do: setScope),
            .onAny(.select, do: .init("set the selection") { c, e, _ in if case .select(let s) = e { c.selection = s } }),
            .onAny(.reveal, do: .init("scroll to it") { c, e, _ in if case .reveal(let p) = e { c.reveal = p } }),
            .onAny(.revealed, do: .init("stop scrolling") { c, e, _ in if case .revealed(let p) = e, c.reveal == p { c.reveal = nil } }),
        ])
}
