// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore

/// App start, the menu bar, and the commands behind it.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = buildMenu()
        if CommandLine.arguments.contains("--snapshots") { Snapshots.run(); return }
        if CommandLine.arguments.contains("--picture") { Snapshots.picture(); return }
        if SelfTest.isOn { SelfTest.run(); return }
        if BrowserWindowController.all.isEmpty { newWindow() }
        NSApp.activate()
        // In this order, so the first-launch questions come one after the other. Folder access goes first, before anything opens a protected folder.
        Task { await FolderAccess.shared.start(); AppState.shared.startRecents(asked: false); await TerminalIntegration.shared.start(); await HideFinder.shared.start() }
        Updater.startChecking()
    }
    /// Folders and files from Finder and `open`, plus saved searches (.afsearch) and `afs:search?q=` links.
    func application(_ a: NSApplication, open urls: [URL]) {
        let searches = urls.filter(OpenSearches.isSearch)
        if !searches.isEmpty { OpenSearches.open(searches) }
        let rest = urls.filter { !OpenSearches.isSearch($0) }
        if !rest.isEmpty { OpenFolders.open(rest) }
    }
    func applicationDidBecomeActive(_ n: Notification) { AppState.shared.findTools(); AppState.shared.reloadSearches() }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { newWindow() }; return true }
    func applicationWillTerminate(_ n: Notification) { ArchiveTool.stopAll() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }

    private var model: WindowModel? { BrowserWindowController.front?.model }
    private var files: FileActions? { model.map { FileActions(model: $0) } }

    // MARK: Menu bar

    private struct Entry { var title: String, key = "", mods: NSEvent.ModifierFlags = .command, action: Selector? = nil }

    private func buildMenu() -> NSMenu {
        let up = "\u{F700}", down = "\u{F701}"
        func e(_ t: String, _ k: String, _ a: Selector, _ m: NSEvent.ModifierFlags = .command) -> Entry? { Entry(title: t, key: k, mods: m, action: a) }
        let line: Entry? = nil
        let bar = NSMenu()
        func add(_ title: String, _ entries: [Entry?]) -> NSMenu {
            let m = NSMenu(title: title), top = NSMenuItem()
            for x in entries {
                guard let x else { m.addItem(.separator()); continue }
                let i = NSMenuItem(title: x.title, action: x.action, keyEquivalent: x.key); i.keyEquivalentModifierMask = x.mods; m.addItem(i)
            }
            top.submenu = m; bar.addItem(top); return m
        }
        _ = add(AppInfo.name, [
            e("About \(AppInfo.name)", "", #selector(showAbout)), e("Check for Updates\u{2026}", "", #selector(checkForUpdates)), line,
            e("Settings\u{2026}", ",", #selector(showSettings)), e("Install Terminal Integration\u{2026}", "", #selector(terminalIntegration)), line,
            e("Hide \(AppInfo.name)", "h", #selector(NSApplication.hide(_:))),
            e("Hide Others", "h", #selector(NSApplication.hideOtherApplications(_:)), [.command, .option]), line,
            e("Quit \(AppInfo.name)", "q", #selector(NSApplication.terminate(_:)))])
        _ = add("File", [
            e("New Tab", "t", #selector(newTab)), e("New Window", "n", #selector(newWindow)), e("New Folder", "n", #selector(newFolder), [.command, .shift]), line,
            e("Open", down, #selector(openItems)), e("Open in New Tab", "\r", #selector(openInTab)), e("Open Terminal Here", "t", #selector(terminal), [.command, .control]),
            e("Open Claude Here", "", #selector(claude)), e("Open Codex Here", "", #selector(codex)), line,
            e("Quick Look", "y", #selector(quickLook)), e("Get Info", "i", #selector(getInfo)), e("Disk Space\u{2026}", "i", #selector(diskSpace), [.command, .option]), e("Rename", "", #selector(renameItem)), e("Duplicate", "d", #selector(duplicateItems)), e("Compress", "", #selector(compressItems)), e("Extract", "", #selector(extractItems)), e("Add to Favorites", "t", #selector(addFavorite), [.command, .control, .shift]), line,
            e("Print\u{2026}", "p", #selector(printItems)), line,
            e("Move to Trash", "\u{8}", #selector(trashItems)), e("Empty Trash\u{2026}", "\u{8}", #selector(emptyTrash), [.command, .shift]), line,
            e("Close Tab", "w", #selector(closeTab)), e("Close Window", "w", #selector(NSWindow.performClose(_:)), [.command, .shift]), e("Reopen Closed Tab", "t", #selector(reopenTab), [.command, .shift])])
        _ = add("Edit", [
            e("Undo", "z", Selector(("undo:"))), e("Redo", "z", Selector(("redo:")), [.command, .shift]), line,
            e("Cut", "x", #selector(NSText.cut(_:))), e("Copy", "c", #selector(NSText.copy(_:))), e("Copy Path", "c", #selector(copyPath), [.command, .option]), e("Paste", "v", #selector(NSText.paste(_:))),
            e("Select All", "a", #selector(NSText.selectAll(_:))), line, e("Find\u{2026}", "f", #selector(find))])
        _ = add("View", [
            e("Details", "1", #selector(viewAs(_:))), e("Small Icons", "2", #selector(viewAs(_:))), e("Medium Icons", "3", #selector(viewAs(_:))), e("Large Icons", "4", #selector(viewAs(_:))), line,
            e("Sort and Group\u{2026}", "j", #selector(sortAndGroup)), e("Show Hidden Files", ".", #selector(hidden), [.command, .shift]), line,
            e("Preview Panel", "p", #selector(preview), [.command, .option]), line,
            e("Enter Full Screen", "f", #selector(NSWindow.toggleFullScreen(_:)), [.command, .control])])
        _ = add("Go", [
            e("Back", "[", #selector(back)), e("Forward", "]", #selector(forward)), e("Enclosing Folder", up, #selector(parentFolder)), line,
            e("Edit Path", "l", #selector(editPath)), e("Go to Folder\u{2026}", "g", #selector(editPath), [.command, .shift]), line,
            e("Recents", "f", #selector(showRecents), [.command, .shift]), e("Home", "h", #selector(goTo(_:)), [.command, .shift]), e("Desktop", "d", #selector(goTo(_:)), [.command, .shift]), e("Documents", "o", #selector(goTo(_:)), [.command, .shift]), e("Downloads", "l", #selector(goTo(_:)), [.command, .option])])
        NSApp.windowsMenu = add("Window", [
            e("Minimize", "m", #selector(NSWindow.performMiniaturize(_:))), e("Zoom", "", #selector(NSWindow.performZoom(_:))), line,
            e("Next Tab", "\t", #selector(nextTab), .control), e("Previous Tab", "\u{19}", #selector(previousTab), [.control, .shift]), line,
            e("Bring All to Front", "", #selector(NSApplication.arrangeInFront(_:)))])
        return bar
    }

    /// True while a name, path or search is being typed. Keys then belong to the text.
    private var typing: Bool { NSApp.keyWindow?.firstResponder is NSText }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        guard let a = i.action else { return false }
        if [#selector(showAbout), #selector(checkForUpdates), #selector(showSettings), #selector(terminalIntegration), #selector(newWindow), #selector(diskSpace), #selector(showRecents)].contains(a) { return true }
        if a == #selector(newTab) { return true }
        if a == #selector(claude) { i.isHidden = AppState.shared.tools[.claude] == nil }
        if a == #selector(codex) { i.isHidden = AppState.shared.tools[.codex] == nil }
        guard let model else { return false }
        let tab = model.tab, some = !tab.selection.isEmpty, folder = tab.search == nil
        switch a {
        case #selector(openItems), #selector(openInTab), #selector(trashItems): return some && !typing
        case #selector(quickLook), #selector(getInfo), #selector(duplicateItems), #selector(compressItems), #selector(addFavorite), #selector(copy(_:)), #selector(cut(_:)): return some
        case #selector(extractItems): return some && tab.selectedItems.allSatisfy(Archive.canExtract)
        case #selector(printItems): return some && FileActions.canPrint(tab.selectedItems)
        case #selector(renameItem): return tab.selection.count == 1
        case #selector(paste(_:)): return folder && AppState.shared.clipboard != nil
        case #selector(newFolder), #selector(sortAndGroup): return folder
        case #selector(back): return tab.canGoBack
        case #selector(forward): return tab.canGoForward
        case #selector(parentFolder): return tab.canGoUp && !typing
        case #selector(reopenTab): return !model.closedTabs.isEmpty
        case #selector(viewAs(_:)): i.state = folder && Self.modes[i.title] == tab.viewMode ? .on : .off; return folder
        case #selector(hidden): i.state = AppState.shared.settings.showHidden ? .on : .off
        case #selector(preview): i.state = model.previewOpen ? .on : .off
        case #selector(copyPath): i.title = FileActions.copyPathTitle(tab.selection.count)
        default: break
        }
        return true
    }
    private static let modes: [String: ViewMode] = ["Details": .details, "Small Icons": .small, "Medium Icons": .medium, "Large Icons": .large]

    @objc func showAbout() { AboutWindow.show() }
    @objc func checkForUpdates() { UpdateWindow.check() }
    @objc func showSettings() { SettingsWindow.show() }
    @objc func terminalIntegration() { TerminalIntegration.shared.showSetup() }
    @objc func newWindow() { BrowserWindowController.open(tabs: [BrowserTab(path: AppState.shared.source.home)]) }
    @objc func newTab() { if let model { model.newTab() } else { newWindow() } }
    @objc func newFolder() { files?.newFolder() }
    @objc func openItems() { if let m = model { files?.open(m.tab.selectedItems) } }
    @objc func openInTab() { if let m = model { files?.open(m.tab.selectedItems, newTab: true) } }
    @objc func terminal() { files?.terminal() }
    @objc func claude() { files?.open(.claude) }
    @objc func codex() { files?.open(.codex) }
    @objc func quickLook() { files?.quickLook() }
    @objc func getInfo() { files?.getInfo() }
    /// The one folder selected, or else the folder showing. With no window open, the home folder.
    @objc func diskSpace() { DiskSpaceWindow.show(model.map { DiskSpaceWindow.target($0.tab) } ?? AppState.shared.source.home) }
    @objc func renameItem() { files?.beginRename() }
    @objc func duplicateItems() { files?.duplicate() }
    @objc func compressItems() { files?.compress() }
    @objc func extractItems() { files?.extract() }
    // Not `print:`, which the text views in the preview would answer themselves.
    @objc func printItems() { files?.printItems() }
    @objc func addFavorite() { files?.addFavorites() }
    @objc func trashItems() { files?.trash() }
    @objc func emptyTrash() { files?.emptyTrash() }
    @objc func closeTab() {
        // ⌘W also closes Settings, Quick Look and info windows.
        if let w = NSApp.keyWindow, !(w is BrowserWindow) { w.performClose(nil) } else if let m = model { m.close(m.activeID) }
    }
    @objc func reopenTab() { model?.reopenTab() }
    // These reach the app only when no text field wants them.
    @objc func copy(_ s: Any?) { files?.copy() }
    @objc func cut(_ s: Any?) { files?.copy(cut: true) }
    @objc func paste(_ s: Any?) { files?.paste() }
    @objc func copyPath() { files?.copyPath() }
    /// Finds in the previewed file when its text has the focus. Otherwise ⌘F opens the bar at the top, ready for a search.
    @objc func find() {
        if let f = FindViews.state(for: NSApp.keyWindow?.firstResponder) { f.show() } else { model?.findInBar() }
    }
    @objc func viewAs(_ i: NSMenuItem) { if let m = Self.modes[i.title] { model?.tab.viewMode = m } }
    @objc func sortAndGroup() { model?.toggleSortOptions() }
    @objc func hidden() { toggleHidden() }
    @objc func preview() { model?.togglePreview() }
    @objc func back() { model?.tab.goBack() }
    @objc func forward() { model?.tab.goForward() }
    @objc func parentFolder() { model?.tab.goUp() }
    @objc func editPath() { model?.editPath() }
    @objc func goTo(_ i: NSMenuItem) { let h = AppState.shared.source.home; if model == nil { newWindow() }; model?.tab.go(i.title == "Home" ? h : h + "/" + i.title) }
    @objc func showRecents() { if model == nil { newWindow() }; model?.showRecents() }
    @objc func nextTab() { model?.step(1) }
    @objc func previousTab() { model?.step(-1) }
}
