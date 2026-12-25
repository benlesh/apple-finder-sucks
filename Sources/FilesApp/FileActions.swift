// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import StateMachine
import SwiftUI

/// What the menus, keys, buttons and drops do. Everything goes through the file source.
@MainActor struct FileActions {
    let model: WindowModel
    private var app: AppState { .shared }
    private var tab: BrowserTab { model.tab }
    private var undo: UndoManager? { model.window?.undoManager }

    /// Runs one change to files: asks first when there is a question, and shows the error if it fails.
    func attempt(asking ask: ((@escaping (Bool) -> Void) -> Void)? = nil, _ work: @escaping @MainActor () async throws -> Void) {
        let run = JobMachine.Runner(JobMachine.machine, context: .init())
        run.start { e, send in
            _ = run // stays alive until it reaches a final state, which lets go of this closure
            switch e {
            case .ask: ask? { send($0 ? .yes : .no) }
            case .work: return job { do { try await work(); send(.worked) } catch { send(.failed(error.localizedDescription)) } }
            case .showError(let m): showError(m) { send(.dismissed) }
            }
            return nil
        }
        run.send(.start(askFirst: ask != nil))
    }
    func showError(_ message: String, then done: @escaping () -> Void) {
        let a = NSAlert(); a.alertStyle = .warning
        a.messageText = "That didn\u{2019}t work"; a.informativeText = message
        if let w = model.window { a.beginSheetModal(for: w) { _ in done() } } else { done() }
    }

    func open(_ items: [FileItem], newTab: Bool = false) {
        let folders = items.filter(\.isDirectory), all = items.filter { !$0.isDirectory }
        if newTab { for i in items { i.isDirectory ? model.newTab(i.path) : model.newTab(i.parent, select: i.path) }; return }
        if folders.count == 1, all.isEmpty { tab.go(folders[0].path) }
        else if folders.count > 1 { for f in folders { model.newTab(f.path) } }
        // An archive is extracted next to itself, as in Finder. No other app is needed.
        let archives = all.filter(Archive.canExtract)
        if !archives.isEmpty { extract(archives) }
        let files = all.filter { !Archive.canExtract($0) }
        if !app.source.isSample {
            // A saved search opens here, in this window, without going through Launch Services.
            let searches = files.filter { $0.path.lowercased().hasSuffix("." + SearchFile.fileExtension) }
            for f in searches {
                if let file = try? SearchFile.read(URL(fileURLWithPath: f.path)) { model.startSearch(app.query(of: file)) }
                else { model.say("\(f.name) isn\u{2019}t a saved search this app can read.") }
            }
            for f in files where !searches.contains(f) && !NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) { model.say("\(f.name) couldn\u{2019}t be opened.") }
        } else if let f = files.first { model.say(files.count == 1 ? "\(f.name) is a sample file, so there is nothing to open." : "These are sample files, so there is nothing to open.") }
    }

    func showInFolder(_ item: FileItem) { tab.go(item.parent, select: item.path) }

    func newFolder() { if tab.search == nil { tab.naming.send(.newFolder(in: tab.path)) } }
    func makeFolder(in folder: String) async throws -> String {
        let p = try await app.source.newFolder(in: folder)
        registerTrashUndo([p], name: "New Folder")
        return p
    }

    /// Edits the name in place, or asks for it in search results, where there is no editable list.
    func beginRename() {
        let items = tab.selectedItems, tab = tab
        guard items.count == 1 else { return }
        guard tab.search != nil, let w = model.window else { tab.naming.send(.rename(items[0].path)); return }
        let a = NSAlert(); a.messageText = "Rename \u{201C}\(items[0].name)\u{201D}"
        let f = NSTextField(string: items[0].name); f.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        a.accessoryView = f; a.window.initialFirstResponder = f
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        attempt(asking: { answer in a.beginSheetModal(for: w) { r in answer(r == .alertFirstButtonReturn && f.stringValue != items[0].name) } }) {
            try await applyName(f.stringValue, to: items[0].path, in: tab)
        }
    }
    func applyName(_ name: String, to path: String, in tab: BrowserTab) async throws {
        let new = try await app.source.rename(path, to: name)
        if new != path { renamed(path, new, in: tab) }
    }
    private func renamed(_ old: String, _ new: String, in tab: BrowserTab) {
        app.pathsMoved([Transfer(from: old, to: new)])
        tab.selection = [new]
        if let s = tab.search { s.run() } else { tab.folder.send(.reload(select: new)) }
        registerUndo("Rename") { let back = try await app.source.rename(new, to: (old as NSString).lastPathComponent); renamed(new, back, in: tab) }
    }

    func duplicate() {
        let paths = tab.selectedItems.map(\.path); guard !paths.isEmpty else { return }
        attempt { let new = try await app.source.duplicate(paths); tab.selection = Set(new); registerTrashUndo(new, name: "Duplicate") }
    }

    func copy(cut: Bool = false) {
        let paths = tab.selectedItems.map(\.path); guard !paths.isEmpty else { return }
        let pb = NSPasteboard.general; pb.clearContents()
        // Other apps get a copy of the files. A cut only moves files inside this app.
        if app.source.isSample { pb.setString(paths.joined(separator: "\n"), forType: .string) } else { pb.writeObjects(paths.map { NSURL(fileURLWithPath: $0) }) }
        // After writing, so it matches what is on the clipboard now.
        app.clipboard = (paths, cut)
    }
    func paste() {
        guard tab.search == nil, let c = app.clipboard else { return }
        if c.cut { app.clipboard = nil }
        move(c.paths, to: tab.path, copy: !c.cut)
    }
    func copyPath() { copyPaths(tab.selectedItems.isEmpty ? [tab.path] : tab.selectedItems.map(\.path)) }
    /// One path as it is. Several as one line a terminal takes as separate arguments, quoted where a shell would split or expand them.
    func copyPaths(_ paths: [String]) {
        let text = paths.count == 1 ? paths[0] : ShellQuote.line(paths)
        let pb = NSPasteboard.general; pb.clearContents(); pb.setString(text, forType: .string)
        model.say(paths.count == 1 ? "Path copied" : "\(paths.count) paths copied, ready to paste in a terminal")
    }
    /// What the menu item says for the selection.
    static func copyPathTitle(_ count: Int) -> String { count > 1 ? "Copy Paths" : "Copy Path" }

    /// The text inside a file, to paste anywhere.
    func copyContent(_ item: FileItem, to pb: NSPasteboard = .general) {
        attempt {
            let text = try await app.source.wholeText(item.path)
            pb.clearContents(); pb.setString(text, forType: .string)
            model.say("Content of \(item.name) copied")
        }
    }

    func move(_ paths: [String], to folder: String, copy: Bool) {
        let tab = tab
        attempt {
            let done = try await app.source.transfer(paths, to: folder, copy: copy)
            guard !done.isEmpty else { return }
            if !copy { app.pathsMoved(done) }
            if folder == tab.path { tab.selection = Set(done.map(\.to)) }
            if copy { registerTrashUndo(done.map(\.to), name: "Copy") }
            else {
                registerUndo("Move") {
                    var back: [Transfer] = []
                    for (parent, group) in Dictionary(grouping: done, by: { ($0.from as NSString).deletingLastPathComponent }) {
                        back += try await app.source.transfer(group.map(\.to), to: parent, copy: false)
                    }
                    app.pathsMoved(back)
                }
            }
        }
    }

    // MARK: Archives
    func extract(_ items: [FileItem]? = nil) {
        let paths = (items ?? tab.selectedItems).filter(Archive.canExtract).map(\.path)
        if !paths.isEmpty { ArchiveJob.start(.extract(paths), model) }
    }
    /// The new archive goes next to the items. Search results from several places go in the folder that was searched from.
    func compress(as format: ArchiveFormat = .zip) {
        let items = tab.selectedItems; guard let first = items.first else { return }
        let folder = items.allSatisfy { $0.parent == first.parent } ? first.parent : tab.path
        ArchiveJob.start(.compress(items.map(\.path), in: folder, as: format), model)
    }
    static func compressTitle(_ items: [FileItem]) -> String { items.count == 1 ? "Compress \u{201C}\(short(items[0].name))\u{201D}" : "Compress \(items.count.formatted()) Items" }
    /// Long names lose their middle, so the end that tells files apart stays.
    static func short(_ name: String, _ limit: Int = 32) -> String { name.count <= limit ? name : "\(name.prefix(limit / 2))\u{2026}\(name.suffix(limit / 2 - 1))" }
    /// After an archive job: selects what was made, says so, and lets Undo take it back.
    func made(_ paths: [String], by work: ArchiveMachine.Work, in tab: BrowserTab) {
        registerTrashUndo(paths, name: work.isExtracting ? "Extract" : "Compress")
        // Someone who has gone elsewhere meanwhile keeps their place and their selection.
        let here = tab.search == nil && paths.allSatisfy { ($0 as NSString).deletingLastPathComponent == tab.path }
        if here { tab.folder.send(.reload(select: paths[0])) }
        let name = "\u{201C}\((paths[0] as NSString).lastPathComponent)\u{201D}"
        let what = work.isExtracting ? (paths.count == 1 ? "Extracted \(name)" : "Extracted \(paths.count.formatted()) archives") : "Made \(name)"
        model.say(here ? what : what + " in \(app.displayName((paths[0] as NSString).deletingLastPathComponent))")
    }

    func trash() {
        let items = tab.selectedItems; guard !items.isEmpty else { return }
        if tab.path == app.source.trashPath, tab.search == nil { NSSound.beep(); return }
        // Always asks, because Delete on its own does this. There is no way to turn the question off.
        guard let w = model.window else { return }
        let a = NSAlert()
        a.messageText = items.count == 1 ? "Move \u{201C}\(items[0].name)\u{201D} to the Trash?" : "Move \(items.count.formatted()) items to the Trash?"
        let bytes = items.compactMap(\.size).reduce(0, +)
        a.informativeText = (bytes > 0 ? "This frees \(Format.size(bytes)) once you empty the Trash. " : "") + "You can undo this with \u{2318}Z."
        if items.count > 1 { a.accessoryView = list(items) }
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        doTrash(items.map(\.path)) { answer in a.beginSheetModal(for: w) { r in answer(r == .alertFirstButtonReturn) } }
    }
    private func list(_ items: [FileItem]) -> NSView {
        let v = NSHostingView(rootView: VStack(alignment: .leading, spacing: 6) {
            ForEach(items.prefix(5)) { i in HStack(spacing: 7) { Image(nsImage: Artwork.icon(i)).resizable().frame(width: 18, height: 18); Text(i.name).lineLimit(1); Spacer(minLength: 0) } }
            if items.count > 5 { Text("and \((items.count - 5).formatted()) more").foregroundStyle(.secondary) }
        }.font(.system(size: 12)).padding(10).frame(width: 230, alignment: .leading).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8)))
        v.frame.size = v.fittingSize
        return v
    }
    /// Dragging to the Trash is deliberate, so it does not ask. Undo still works.
    func trash(paths: [String]) { if !paths.isEmpty { doTrash(paths) } }
    private func doTrash(_ paths: [String], asking ask: ((@escaping (Bool) -> Void) -> Void)? = nil) {
        let tab = tab
        attempt(asking: ask) {
            let t = try await app.source.trash(paths)
            tab.selection = []; tab.search?.run()
            registerUndo("Move to Trash") { try await app.source.restore(t); tab.selection = Set(t.map(\.original)); tab.search?.run() }
        }
    }
    func emptyTrash() {
        guard let w = model.window else { return }
        let a = NSAlert(); a.alertStyle = .critical
        a.messageText = "Permanently delete everything in the Trash?"; a.informativeText = "You can\u{2019}t undo this."
        a.addButton(withTitle: "Empty Trash").hasDestructiveAction = true; a.addButton(withTitle: "Cancel")
        attempt(asking: { answer in a.beginSheetModal(for: w) { answer($0 == .alertFirstButtonReturn) } }) { try await app.source.emptyTrash(); undo?.removeAllActions() }
    }

    private func registerTrashUndo(_ paths: [String], name: String) { registerUndo(name) { _ = try await app.source.trash(paths) } }
    private func registerUndo(_ name: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard let undo else { return }
        undo.registerUndo(withTarget: model) { _ in MainActor.assumeIsolated { attempt(work) } }
        undo.setActionName(name)
    }

    /// The selected folder, or the one on screen.
    private var workingFolder: String {
        let s = tab.selectedItems
        return s.count == 1 && s[0].isDirectory ? s[0].path : (tab.search == nil ? tab.path : s.first?.parent ?? tab.path)
    }
    func terminal() {
        let folder = workingFolder
        let name = app.settings.terminal
        if app.source.isSample { model.say("\(name) would open in \(PathInput.abbreviate(folder, home: app.source.home)). That is a sample folder, so it can\u{2019}t."); return }
        let ids = ["Terminal": "com.apple.Terminal", "iTerm": "com.googlecode.iterm2", "Ghostty": "com.mitchellh.ghostty", "Warp": "dev.warp.Warp-Stable"]
        guard let id = ids[name], let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { model.say("\(name) isn\u{2019}t installed. You can choose another in Settings."); return }
        attempt { _ = try await NSWorkspace.shared.open([URL(fileURLWithPath: folder, isDirectory: true)], withApplicationAt: url, configuration: .init()) }
    }
    /// Starts Claude or Codex in a new Terminal window. A script file needs no permission to control Terminal.
    func open(_ tool: CommandLineTool) {
        let folder = workingFolder
        guard let command = app.tools[tool] else { return }
        if app.source.isSample { model.say("\(tool.title) would open in \(PathInput.abbreviate(folder, home: app.source.home)). That is a sample folder, so it can\u{2019}t."); return }
        attempt { try await tool.start(command, in: folder) }
    }
    func addFavorites() { for i in tab.selectedItems where i.isDirectory { app.addFavorite(i.path) } }
    func notYet(_ what: String) { model.say("\(what) isn\u{2019}t built yet.") }
    func quickLook() { if !tab.selectedItems.isEmpty || QuickLook.isOpen { QuickLook.toggle(model) } }
    func getInfo() { for i in tab.selectedItems.prefix(5) { InfoWindow.show(i) } }
}

extension CommandLineTool {
    /// Opens a new Terminal window running the tool in a folder, with a question already asked if there is one.
    @MainActor func start(_ command: String, in folder: String, asking question: String? = nil) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(title) \(UUID().uuidString.prefix(8)).command")
        try CommandLineTool.script(command: command, folder: folder, arguments: question.map(asking) ?? []).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: .init())
    }
}

/// The right-click menu. The same actions back the menu bar.
@MainActor final class ContextMenu: NSObject {
    private let actions: FileActions
    private var handlers: [() -> Void] = []
    init(_ model: WindowModel) { actions = FileActions(model: model) }

    func build(hasSelection: Bool) -> NSMenu {
        let m = NSMenu(), tab = actions.model.tab, items = tab.selectedItems
        m.autoenablesItems = false
        func add(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, _ run: @escaping () -> Void) {
            let i = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = self; i.tag = handlers.count
            i.representedObject = self // keeps this object alive as long as the menu is
            handlers.append(run); m.addItem(i)
        }
        let a = actions
        if hasSelection {
            add("Open", "\u{F701}") { a.open(items) }
            add("Open in New Tab", "\r") { a.open(items, newTab: true) }
            if tab.search != nil, items.count == 1 { add("Show in Folder") { a.showInFolder(items[0]) } }
            add("Open Terminal Here", "t", [.control, .command]) { a.terminal() }
            for t in AppState.shared.installedTools { add("Open \(t.title) Here") { a.open(t) } }
            if let s = a.model.gitSelection { addGit(to: m, s) }
            m.addItem(.separator())
            add("Quick Look", " ", []) { a.quickLook() }
            if FileActions.canPrint(items) { add("Print\u{2026}", "p") { a.printItems(items) } }
            add("Get Info", "i") { a.getInfo() }
            if items.count == 1, items[0].isDirectory { add("Disk Space\u{2026}", "i", [.option, .command]) { DiskSpaceWindow.show(items[0].path) } }
            add(FileActions.copyPathTitle(items.count), "c", [.option, .command]) { a.copyPath() }
            m.addItem(.separator())
            add("Cut", "x") { a.copy(cut: true) }
            add("Copy", "c") { a.copy() }
            if items.count == 1, AppState.shared.source.isText(items[0]) { add("Copy Content") { a.copyContent(items[0]) } }
            add("Duplicate", "d") { a.duplicate() }
            if items.count == 1 { add("Rename", "\u{F705}", []) { a.beginRename() } }
            m.addItem(.separator())
            if items.allSatisfy(Archive.canExtract) { add("Extract") { a.extract(items) } }
            add(FileActions.compressTitle(items)) { a.compress() }
            let formats = NSMenu(); formats.autoenablesItems = false
            for f in ArchiveFormat.allCases {
                let i = NSMenuItem(title: "\(f.title) (.\(f.fileExtension))", action: #selector(run(_:)), keyEquivalent: "")
                i.target = self; i.tag = handlers.count; i.representedObject = self
                handlers.append { a.compress(as: f) }; formats.addItem(i)
            }
            let compressAs = NSMenuItem(title: "Compress As", action: nil, keyEquivalent: ""); compressAs.submenu = formats; m.addItem(compressAs)
            if items.contains(where: \.isDirectory) { m.addItem(.separator()); add("Add to Favorites") { a.addFavorites() } }
            m.addItem(.separator())
            add("Move to Trash", "\u{8}", []) { a.trash() }
        } else {
            add("New Folder", "n", [.shift, .command]) { a.newFolder() }
            if AppState.shared.clipboard != nil { add("Paste", "v") { a.paste() } }
            add("Open Terminal Here", "t", [.control, .command]) { a.terminal() }
            for t in AppState.shared.installedTools { add("Open \(t.title) Here") { a.open(t) } }
            add("Copy Path", "c", [.option, .command]) { a.copyPath() }
            add("Disk Space\u{2026}", "i", [.option, .command]) { DiskSpaceWindow.show(tab.path) }
            if tab.path == AppState.shared.source.trashPath { m.addItem(.separator()); add("Empty Trash") { a.emptyTrash() } }
        }
        return m
    }
    /// What fits the marks on the files that were clicked. Nothing for ignored files, or ones that only have a past.
    private func addGit(to m: NSMenu, _ s: GitSelection) {
        let model = actions.model, paths = s.target.paths, calm = s.info.conflicts == 0
        func item(_ title: String, in m: NSMenu, enabled: Bool = true, _ run: @escaping () -> Void) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
            i.target = self; i.tag = handlers.count; i.representedObject = self; i.isEnabled = enabled
            handlers.append(run); m.addItem(i)
            return i
        }
        let more = NSMenu(); more.autoenablesItems = false
        if s.hasHistory { _ = item(s.items[0].isDirectory ? "Folder History" : "File History", in: more) { model.show(.history) } }
        if s.hasBlame { _ = item("Blame", in: more) { model.show(.blame) } }
        if s.canDiff {
            m.addItem(.separator())
            _ = item("Git Diff", in: m) { model.show(.diff) }
            _ = item("Git Add", in: m, enabled: s.canAdd) { model.gitFiles(.add(paths)) }
            _ = item("Commit \(s.these)\u{2026}", in: m, enabled: calm) { model.commit(s) }
            _ = item("Stash \(s.these)", in: more, enabled: calm && s.info.commit != nil) { model.gitFiles(.stashFiles(paths)) }
            _ = item("Add to .gitignore", in: more, enabled: s.isNew) { model.gitFiles(.ignore(s.ignorable)) }
        }
        if let web = s.info.web, web.hasFilePages, s.items.count == 1, !s.isNew, !s.isIgnored {
            if !more.items.isEmpty { more.addItem(.separator()) }
            let request = item("", in: more) { if let p = PullRequests.known(s.info) { model.openWeb(p, s.info, path: paths[0]) } }
            // Comes in when the host has answered, also while the menu is open.
            func show(_ p: GitPullRequest?) { request.title = p.map { "View in \($0.title)" } ?? ""; request.isHidden = p == nil }
            show(PullRequests.known(s.info)); PullRequests.find(s.info) { show($0) }
            _ = item("View on \(web.name)", in: more) { model.openWeb(s.info, path: paths[0]) }
            _ = item("Copy \(web.name) Link", in: more) { model.copyWebLink(s.info, path: paths[0]) }
        }
        if s.canDiff {
            more.addItem(.separator())
            let i = item("Discard Changes\u{2026}", in: more, enabled: s.canDiscard) { model.gitFiles(.discard(paths)) }
            if i.isEnabled { i.attributedTitle = NSAttributedString(string: i.title, attributes: [.foregroundColor: GitMark.conflict.color, .font: NSFont.menuFont(ofSize: 0)]) }
        }
        guard !more.items.isEmpty else { return }
        if !s.canDiff { m.addItem(.separator()) }
        let i = NSMenuItem(title: s.canDiff ? "More Git" : "Git", action: nil, keyEquivalent: "")
        i.submenu = more; m.addItem(i)
    }
    @objc private func run(_ i: NSMenuItem) { handlers[i.tag]() }
}

/// Keys shared by the list and the grid. Returns false when the view should handle the key itself.
@MainActor func handleFileKey(_ e: NSEvent, _ model: WindowModel) -> Bool {
    let a = FileActions(model: model), mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
    guard mods.isEmpty else { return false }
    let items = model.tab.selectedItems
    switch e.keyCode {
    case 51, 117: a.trash()
    case 49: a.quickLook()
    case 120: if items.count == 1 { a.beginRename() }
    case 36, 76:
        if AppState.shared.settings.returnKey == .open { a.open(items) } else if items.count == 1 { a.beginRename() }
    case 53: if QuickLook.isOpen { QuickLook.close() } else { model.tab.selection = [] }
    default: return false
    }
    return true
}

/// Move inside a drive, copy between drives, and Option always copies. The same rules Finder uses.
func dropOperation(_ paths: [String], into folder: String, forceCopy: Bool) -> NSDragOperation {
    guard !paths.isEmpty, !paths.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) else { return [] }
    func drive(_ p: String) -> String { p.hasPrefix("/Volumes/") ? String(p.split(separator: "/").prefix(2).joined(separator: "/")) : "/" }
    let copy = forceCopy || drive(paths[0]) != drive(folder)
    if !copy, paths.allSatisfy({ ($0 as NSString).deletingLastPathComponent == folder }) { return [] }
    return copy ? .copy : .move
}
@MainActor func dropOperation(_ info: NSDraggingInfo, into folder: String) -> NSDragOperation {
    dropOperation(info.draggingPasteboard.filePaths, into: folder, forceCopy: info.draggingSourceOperationMask == .copy)
}
