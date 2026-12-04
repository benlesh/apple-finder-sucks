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
        pathEditor.start { [weak self] e, send in self?.perform(e, send) }
    }

    var tab: BrowserTab { tabs.first { $0.id == activeID } ?? tabs[0] }

    // MARK: Side panel
    private var previewable: Bool {
        let s = tab.selectedItems
        return s.count == 1 && AppState.shared.settings.previewKinds.contains(s[0].kind)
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
    func startSearch(_ query: SearchQuery? = nil) { tab.page.send(.find(query)) }
    func leaveSearch() { if tab.search != nil { tab.goBack() } }
    func openSearchTab(_ q: SearchQuery) { add(BrowserTab(path: tab.path, search: q)) }
    /// Goes back to the tab on the left, where the search was started.
    func closeSearchTab(_ id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        let before = tabs[max(0, i - 1)].id
        remove(id)
        if tabs.contains(where: { $0.id == before }) { activeID = before }
    }
}
