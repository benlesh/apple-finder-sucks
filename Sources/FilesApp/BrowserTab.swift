// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import Observation
import StateMachine

/// One tab. The decisions are made by its machines; this carries out what they ask for.
@MainActor @Observable final class BrowserTab: Identifiable {
    let id = UUID()
    let app = AppState.shared
    let folder: FolderMachine.Runner
    let naming = NameMachine.Runner(NameMachine.machine, context: .init())
    let git: GitMachine.Runner
    /// The searches in this tab's history, by number. Each keeps its results, so Back and Forward show them as they were.
    private var searches: [Int: SearchModel]
    @ObservationIgnored private var nextSearch = 1
    /// The search showing. nil while the folder shows.
    var search: SearchModel? { folder.context.search.flatMap { searches[$0] } }
    /// The window the tab is in now. It changes when the tab is dragged to another one.
    @ObservationIgnored weak var owner: WindowModel?
    var viewMode: ViewMode { didSet { app.settings.viewMode = viewMode; if viewMode.isGrid { app.lastGrid = viewMode } } }
    @ObservationIgnored private var watchTask: Task<Void, Never>?

    init(path: String, select: String? = nil, search query: SearchQuery? = nil) {
        let s = AppState.shared.settings
        var c = FolderMachine.Context(path: path, select: select, sort: Self.sort(for: path), showHidden: s.showHidden)
        // A tab opened on a search has its folder behind it, so Back goes there.
        if query != nil { c.back = [.folder(path)]; c.search = 0 }
        folder = .init(FolderMachine.machine, context: c)
        git = .init(GitMachine.machine, context: .init(path: path))
        searches = query.map { [0: SearchModel(query: $0)] } ?? [:]
        viewMode = s.viewMode
        folder.start { [weak self] e, send in self?.perform(e, send) }
        naming.start { [weak self] e, send in self?.perform(e, send) }
        git.start { [weak self, source = app.source] e, send in
            guard case .read(let path) = e else { return nil }
            return job {
                do { send(.found(try await source.git(path))) } catch { send(.failed(error.localizedDescription)) }
                // The marks can be the same while the lines in a file are not.
                if let self, let owner = self.owner, owner.tab === self { owner.gitPanel.send(.changed) }
            }
        }
        let stream = app.source.changes()
        watchTask = Task { [weak self] in
            for await folders in stream {
                guard let self else { return }
                let here = folders.contains(self.path)
                if here { self.folder.send(.changedOnDisk) }
                if here || self.git.context.info?.isTouched(by: folders) == true { self.git.send(.changed) }
            }
        }
    }
    deinit { watchTask?.cancel() }

    // MARK: What the views show
    var path: String { folder.context.path }
    var items: [FileItem] { folder.context.items }
    var sections: [FileSection] { folder.context.sections }
    var version: Int { folder.context.version }
    var freeSpace: Int64? { folder.context.freeSpace }
    var error: String? { folder.context.error }
    var reveal: String? { folder.context.reveal }
    var loading: Bool { folder.state == .listing || folder.state == .arranging }
    var title: String {
        if let search { if search.query.isRecents(home: app.source.home) { return "Recents" }; let t = search.query.formatted(home: app.source.home, currentFolder: path); return t.isEmpty ? "Search" : "Search: \(t)" }
        return app.displayName(path)
    }
    /// The picture on the tab.
    var symbol: String { search?.query.isRecents(home: app.source.home) == true ? "clock" : "folder" }
    var visibleItems: [FileItem] { sections.flatMap(\.items) }
    var selectedItems: [FileItem] {
        let chosen = selection
        return chosen.isEmpty ? [] : (search.map { $0.hits.map(\.item) } ?? visibleItems).filter { chosen.contains($0.path) }
    }
    /// The files selected in whichever page is showing.
    var selection: Set<String> {
        get { search?.selection ?? folder.context.selection }
        set { if let search { search.selection = newValue } else { folder.send(.select(newValue)) } }
    }
    var sort: SortSpec {
        get { folder.context.sort }
        set { if newValue != sort { folder.send(.sort(newValue)) } }
    }
    var sortScope: FolderMachine.SortScope {
        get { folder.context.sortScope }
        set { folder.send(.sortScope(newValue)) }
    }
    var canGoBack: Bool { !folder.context.back.isEmpty }
    var canGoForward: Bool { !folder.context.forward.isEmpty }
    var canGoUp: Bool { path != "/" && search == nil }

    // MARK: Going places
    func go(_ new: String, select: String? = nil) { travel(.go(new, select: select)) }
    /// To the page before this one, which can be a search.
    func goBack() { travel(.back) }
    func goForward() { travel(.forward) }
    func goUp() { if canGoUp { travel(.up) } }
    /// Shows a search in this tab, as a new page in its history.
    func find(_ q: SearchQuery) {
        let n = nextSearch; nextSearch += 1
        searches[n] = SearchModel(query: q)
        travel(.search(n))
    }
    private func travel(_ e: FolderMachine.Event) {
        let was = path, page = folder.context.stop
        folder.send(e)
        if folder.context.stop != page { naming.send(.left) }
        if path != was { git.send(.folder(path)) }
        // A search that can't be reached by Back or Forward any more is let go.
        let c = folder.context, kept = Set(([c.stop] + c.back + c.forward).compactMap { if case .search(let n) = $0 { n } else { nil } })
        if searches.keys.contains(where: { !kept.contains($0) }) { searches = searches.filter { kept.contains($0.key) } }
    }

    /// Opens whatever the path bar resolved to: a folder, or a file's folder with the file selected.
    /// Returns a message when there is nothing there.
    func open(typed: String) async -> String? {
        guard let p = PathInput.resolve(typed, home: app.source.home, current: path) else { return "That isn\u{2019}t a path." }
        guard let item = await app.source.item(p) else { return "\(PathInput.abbreviate(p, home: app.source.home)) doesn\u{2019}t exist." }
        if item.isDirectory { go(p) } else { go(item.parent, select: p) }
        return nil
    }

    // MARK: What the machines ask for
    private static func sort(for path: String) -> SortSpec { AppState.shared.settings.folderSorts[path] ?? AppState.shared.settings.defaultSort }

    private func perform(_ e: FolderMachine.Effect, _ send: @escaping FolderMachine.Runner.Send) -> (() -> Void)? {
        switch e {
        case .list(let path):
            return job { [source = app.source] in
                do {
                    let list = try await source.list(path), free = await source.freeSpace(path)
                    send(.listed(list, free: free, sort: Self.sort(for: path)))
                } catch { send(.failed(error.localizedDescription)) }
            }
        case .arrange(let items, let spec, let showHidden):
            // Off the main thread, so a huge folder never freezes the window.
            return job {
                send(.arranged(await Task.detached(priority: .userInitiated) { Sorter.arrange(showHidden ? items : items.filter { !$0.isHidden }, spec: spec) }.value))
            }
        case .visited(let p): app.visited(p)
        case .rememberSort(let s, let p, .folder): app.settings.folderSorts[p] = s
        case .rememberSort(let s, _, .everywhere): app.settings.defaultSort = s; app.settings.folderSorts = [:]
        }
        return nil
    }

    private func perform(_ e: NameMachine.Effect, _ send: @escaping NameMachine.Runner.Send) -> (() -> Void)? {
        guard let owner else { return nil }
        let files = FileActions(model: owner)
        switch e {
        case .create(let folder):
            return job { do { send(.created(try await files.makeFolder(in: folder))) } catch { send(.failed(error.localizedDescription)) } }
        case .select(let p): folder.send(.reload(select: p))
        case .save(let p, let name):
            return job { do { try await files.applyName(name, to: p, in: self); send(.saved) } catch { send(.failed(error.localizedDescription)) } }
        case .showError(let m): files.showError(m) {}
        }
        return nil
    }
}

/// A search's machine, with the bits SwiftUI binds to.
@MainActor @Observable final class SearchModel {
    let machine: SearchMachine.Runner
    init(query: SearchQuery) {
        machine = .init(SearchMachine.machine, state: SearchMachine.start(query), context: .init(query: query))
        Clicks.watch()
        machine.start { [weak self] e, send in
            guard case .search(let q) = e else { return nil }
            self?.asked = AppState.shared.recents.version
            let deliver = AfterClicks(send)
            let stop = job {
                let start = Date(); var found: [SearchHit] = [], top = q.sort.map { NewestHits($0) }
                do {
                    for try await batch in AppState.shared.source.search(q) {
                        if top != nil { batch.forEach { top?.add($0) }; found = top?.hits ?? [] } else { found += batch }
                        deliver(.partial(found))
                    }
                    deliver(.results(found, seconds: Date().timeIntervalSince(start)))
                } catch { deliver(.failed(q.regex ? "That regular expression isn\u{2019}t valid." : error.localizedDescription)) }
            }
            return { stop(); deliver.cancel() }
        }
    }
    var query: SearchQuery { get { machine.context.query } set { refreshing = false; machine.send(.ask(newValue)) } }
    var selection: Set<String> { get { machine.context.selection } set { machine.send(.select(newValue)) } }
    var hits: [SearchHit] { machine.context.hits }
    var seconds: Double? { machine.context.seconds }
    var error: String? { machine.context.error }
    var running: Bool { machine.state == .waiting || machine.state == .searching }
    func run() { refreshing = false; machine.send(.again) }

    /// The version of the newest files the results are from.
    @ObservationIgnored private var asked = 0
    /// Asking again because files changed, which isn't worth a spinner.
    private(set) var refreshing = false
    /// Asks for the newest files again when they have changed. Only when the last answer was quick, so a search that has to read the disk isn't started over and over.
    func refresh() {
        guard query.sort != nil, !running, let seconds, seconds < 0.5, asked != AppState.shared.recents.version else { return }
        refreshing = true; machine.send(.again)
    }
}

/// Whether someone is in the middle of a click.
@MainActor enum Clicks {
    private static var lastPress = Date.distantPast
    private static var monitor: Any?
    static func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in lastPress = Date(); return e }
    }
    /// While a button is down, and for a double-click's length after a press, in case a second click is on its way.
    static var happening: Bool { NSEvent.pressedMouseButtons != 0 || Date().timeIntervalSince(lastPress) < NSEvent.doubleClickInterval }
}

/// Hands a running search's results to its machine, but never in the middle of a click.
///
/// New results change the rows of the list. A list that changes between a click's press and its release, or between
/// the two clicks of a double-click, drops the click, so while results kept coming most clicks on them did nothing.
/// Each batch carries everything found so far, so only the newest one waiting is worth handing over.
@MainActor final class AfterClicks {
    private let send: (SearchMachine.Event) -> Void
    private var waiting: SearchMachine.Event?
    private var waiter: Task<Void, Never>?
    init(_ send: @escaping (SearchMachine.Event) -> Void) { self.send = send }

    func callAsFunction(_ e: SearchMachine.Event) {
        guard Clicks.happening || waiter != nil else { send(e); return }
        waiting = e
        if waiter == nil {
            waiter = Task { [weak self] in
                while Clicks.happening, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                guard let self, !Task.isCancelled else { return }
                self.waiter = nil
                if let e = self.waiting { self.waiting = nil; self.send(e) }
            }
        }
    }
    func cancel() { waiter?.cancel(); waiter = nil; waiting = nil }
}
