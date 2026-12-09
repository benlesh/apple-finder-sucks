// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import Observation
import StateMachine

/// One window: its tabs and what is open around them.
@MainActor @Observable final class WindowModel {
    var tabs: [BrowserTab] { didSet { tabs.forEach { $0.owner = self } } }
    var activeID: UUID { didSet { if activeID != oldValue { sortOptions.send(.tabChanged); gitMenu.send(.tabChanged); pathEditor.send(.tabChanged) } } }
    var sidebarWidth: CGFloat = 212
    var panelWidth: CGFloat = 300
    /// Goes up to ask the search field to take the keyboard.
    var searchFocus = 0
    let pathEditor = PathMachine.Runner(PathMachine.machine, context: .init())
    private let sidePanel = PanelMachine.Runner(PanelMachine.machine, context: .init())
    private let sortOptions = SortOptionsMachine.Runner(SortOptionsMachine.machine, context: .init())
    let gitMenu = GitMenuMachine.Runner(GitMenuMachine.machine, context: .init())
    let gitPanel = GitPanelMachine.Runner(GitPanelMachine.machine, context: .init())
    let history = GitHistoryMachine.Runner(GitHistoryMachine.machine, context: .init())
    private let noticeBar = NoticeMachine.Runner(NoticeMachine.machine, context: .init())
    @ObservationIgnored var closedTabs: [String] = []
    @ObservationIgnored weak var window: NSWindow?

    init(tabs: [BrowserTab]) {
        self.tabs = tabs; activeID = tabs[0].id
        tabs.forEach { $0.owner = self }
        sidePanel.start(); noticeBar.start()
        sortOptions.start { [weak self] _, send in self?.watchForEscape(send) }
        gitMenu.start { e, send in
            guard case .read(let root) = e else { return nil }
            return job { do { send(.found(try await AppState.shared.source.gitDetails(root))) } catch { send(.failed(error.localizedDescription)) } }
        }
        gitPanel.start { [history] e, send in
            guard case .read(let side, let files?) = e else { return nil }
            let source = AppState.shared.source, t = files.target
            return job {
                do {
                    switch side {
                    case .preview: break
                    case .diff: send(.found(.diff(try await source.gitDiff(t))))
                    case .history:
                        let h = try await source.gitHistory(t, isFolder: files.isFolder)
                        try Task.checkCancellation()
                        history.send(.list(t, h)); send(.found(.history(h)))
                    case .blame: send(.found(.blame(try await source.gitBlame(t.root, path: t.paths[0]))))
                    }
                } catch { send(.failed(error.localizedDescription)) }
            }
        }
        history.start { e, send in
            guard case .read(let entry?, let t?) = e else { return nil }
            return job { do { send(.found(try await AppState.shared.source.gitDiff(entry, of: t))) } catch { send(.failed(error.localizedDescription)) } }
        }
        pathEditor.start { [weak self] e, send in self?.perform(e, send) }
    }

    var tab: BrowserTab { tabs.first { $0.id == activeID } ?? tabs[0] }

    // MARK: Side panel
    private var previewable: Bool {
        let s = tab.selectedItems, settings = AppState.shared.settings
        return s.count == 1 && settings.previewOnSelect && settings.previewKinds.contains(s[0].kind)
    }
    var previewOpen: Bool { PanelMachine.showsPreview(sidePanel.state, previewable: sidePanel.state == .automatic && previewable) }
    func togglePreview() { sidePanel.send(.togglePreview(previewable: previewable)) }

    // MARK: Sort options
    /// SwiftUI sets this to false when someone clicks outside the popover.
    var sortOpen: Bool { get { sortOptions.state == .open } set { if !newValue { sortOptions.send(.clickedAway) } } }
    func toggleSortOptions() { sortOptions.send(.toggle) }
    private func watchForEscape(_ send: @escaping SortOptionsMachine.Runner.Send) -> (() -> Void)? { watchForEscape { send(.escape) } }
    /// Popovers don't always have the keyboard.
    func watchForEscape(_ pressed: @escaping () -> Void) -> () -> Void {
        let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53, let self, let w = e.window, w === self.window || w.parent === self.window else { return e }
            pressed()
            return nil
        }
        return { if let m { NSEvent.removeMonitor(m) } }
    }

    // MARK: Git
    var gitOpen: Bool { get { gitMenu.state != .closed } set { if !newValue { gitMenu.send(.clickedAway) } } }
    func toggleGit() { if let root = tab.git.context.info?.root { gitMenu.send(.toggle(root: root)) } }
    /// Closes the menu first, so a question is never hidden behind it.
    func git(_ action: GitAction) {
        let c = gitMenu.context
        gitMenu.send(.chosen)
        GitWork.on(c.root).start(action, self, c.details)
    }
    func switchBranch(_ b: GitBranch) { git(.switchTo(b, (gitMenu.context.details?.usable ?? 0) > 0 ? nil : .bring)) }
    func openCommit() {
        let root = gitMenu.context.root
        gitMenu.send(.chosen)
        CommitSheet.show(self, root: root)
    }

    /// The selected files in a repository. Search results come from anywhere, so they don't count.
    var gitSelection: GitSelection? {
        let tab = tab
        guard tab.search == nil, let info = tab.git.context.info else { return nil }
        // Until the new folder is read, the branch is there but the marks aren't.
        guard tab.git.context.path == tab.path, !(info.folder.isEmpty ? "" : info.folder + "/").hasPrefix(".git/") else { return nil }
        let items = tab.selectedItems
        return items.isEmpty || items.contains { info.path($0.name) == ".git" } ? nil : GitSelection(info: info, items: items)
    }
    /// What the side panel can say about the selected files, when it is open.
    var panelFiles: GitPanelMachine.Files? {
        guard previewOpen, let s = gitSelection, !s.sides.isEmpty else { return nil }
        return .init(target: s.target, isFolder: s.items[0].isDirectory, sides: s.sides)
    }
    /// Opens the panel on that side. Lines of code need more room than a picture does, and Blame has names next to them.
    func show(_ side: GitPanelMachine.Side) {
        let width = window?.frame.width ?? 0
        if side != .preview, width >= 1000 { panelWidth = max(panelWidth, side == .blame && width >= 1200 ? 560 : 420) }
        if !previewOpen { sidePanel.send(.open) }
        gitPanel.send(.select(panelFiles)); gitPanel.send(.show(side))
    }
    /// From Blame to the commit in History.
    func showInHistory(_ e: GitHistory.Entry) {
        guard let t = gitPanel.context.files?.target else { return }
        history.send(.want(t, e)); show(.history)
    }
    func gitFiles(_ action: GitAction) { if let i = tab.git.context.info { GitWork.on(i.root).start(action, self) } }
    func commit(_ s: GitSelection) { CommitSheet.show(self, root: s.info.root, only: s.target.paths) }

    // MARK: The repository on the web
    /// `path` is a file or folder. Without one, it is the branch's page.
    func openWeb(_ info: GitInfo, path: String?) { withPage { try await AppState.shared.source.gitPage(info.root, path: path) } then: { $0.openWeb($1) } }
    func copyWebLink(_ info: GitInfo, path: String) {
        withPage { try await AppState.shared.source.gitPage(info.root, path: path) } then: { m, url in
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
            m.say("Link copied")
        }
    }
    func openWeb(_ info: GitInfo, commit: String) { withPage { try await AppState.shared.source.gitPage(info.root, commit: commit) } then: { $0.openWeb($1) } }
    func openWeb(_ p: GitPullRequest, _ info: GitInfo, path: String) { withPage { await AppState.shared.source.gitPage(p, root: info.root, path: path) } then: { $0.openWeb($1) } }
    private func withPage(_ find: @escaping @MainActor () async throws -> URL, then: @escaping @MainActor (WindowModel, URL) -> Void) {
        Task { [weak self] in
            do { let url = try await find(); if let self { then(self, url) } } catch { self?.say(error.localizedDescription) }
        }
    }
    private func openWeb(_ url: URL) {
        if AppState.shared.source.isSample { say("\(url.absoluteString) would open. That is a sample repository, so it can\u{2019}t.") }
        else if !NSWorkspace.shared.open(url) { say("The page couldn\u{2019}t be opened.") }
    }

    // MARK: Notice
    var notice: String? { noticeBar.state == .showing ? noticeBar.context.text : nil }
    func say(_ text: String) { noticeBar.send(.say(text)) }

    // MARK: Path editor
    var editingPath: Bool { pathEditor.state != .closed }
    func editPath() {
        let app = AppState.shared, home = app.source.home
        pathEditor.send(.open(current: tab.path, home: home, recents: app.recentFolders.filter { $0 != tab.path }.prefix(6).map {
            .init(path: $0, title: app.displayName($0), detail: PathInput.abbreviate($0, home: home), folder: true)
        }))
    }
    private func perform(_ e: PathMachine.Effect, _ send: @escaping PathMachine.Runner.Send) -> (() -> Void)? {
        let app = AppState.shared, tab = tab
        switch e {
        case .suggest(let typed):
            guard let p = PathInput.completionParts(typed, home: app.source.home, current: tab.path) else { send(.found([])); return nil }
            return job {
                let found = ((try? await app.source.list(p.folder)) ?? [])
                    .filter { p.prefix.isEmpty || $0.name.lowercased().hasPrefix(p.prefix.lowercased()) }
                    .sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }.prefix(8)
                send(.found(found.map { .init(path: $0.path, title: $0.name, detail: $0.kindName, folder: $0.isDirectory) }))
            }
        case .openPath(let target, let fallback):
            return job {
                guard let problem = await tab.open(typed: target) else { return send(.opened) }
                if let fallback, await tab.open(typed: "\"\(fallback)\"") == nil { send(.opened) } else { send(.missing(problem)) }
            }
        case .focusFiles: focusFiles()
        case .beep: NSSound.beep()
        }
        return nil
    }

    // MARK: Tabs
    func newTab(_ path: String? = nil, select: String? = nil, activate: Bool = true) { add(BrowserTab(path: path ?? AppState.shared.source.home, select: select), activate: activate) }
    private func add(_ t: BrowserTab, activate: Bool = true) {
        let i = tabs.firstIndex { $0.id == activeID } ?? tabs.count - 1
        tabs.insert(t, at: i + 1)
        if activate { activeID = t.id }
    }
    func insert(_ t: BrowserTab, at i: Int) { tabs.insert(t, at: max(0, min(i, tabs.count))); activeID = t.id }

    func close(_ id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs.count == 1 { window?.performClose(nil); return }
        closedTabs.append(tabs[i].path)
        remove(id)
    }
    /// Takes a tab out without closing it, for dragging to another window.
    @discardableResult func remove(_ id: UUID) -> BrowserTab? {
        guard let i = tabs.firstIndex(where: { $0.id == id }), tabs.count > 1 else { return nil }
        let t = tabs.remove(at: i)
        if activeID == id { activeID = tabs[min(i, tabs.count - 1)].id }
        return t
    }
    func reopenTab() { if let p = closedTabs.popLast() { newTab(p) } }
    func step(_ by: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activeID = tabs[(i + by + tabs.count) % tabs.count].id
    }

    // MARK: Search
    /// Shows a search in this tab, as a page in its back and forward history, like a web page.
    /// Without a question, it goes to the search already showing, or starts a blank one here.
    func startSearch(_ query: SearchQuery? = nil) {
        let tab = tab
        if let query { if query != tab.search?.query { tab.find(query) } }
        else if tab.search == nil { tab.find(SearchQuery(folder: tab.path)) }
        searchFocus += 1
    }
    /// Back to the page the search was started from.
    func leaveSearch() { if tab.search != nil { tab.goBack(); focusFiles() } }
    /// A search in a new tab (Command-Return). Back in that tab goes to the folder it was started from.
    func openSearchTab(_ q: SearchQuery) { add(BrowserTab(path: tab.path, search: q)) }
}
