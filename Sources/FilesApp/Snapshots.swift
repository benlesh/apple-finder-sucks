// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic

/// `--snapshots <folder>` opens windows in known states, writes a picture of each, and quits.
@MainActor enum Snapshots {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func run() {
        let args = CommandLine.arguments
        let out = URL(fileURLWithPath: args.firstIndex(of: "--snapshots").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "snapshots")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { await all(out); NSApp.terminate(nil) }
    }

    /// `--picture <output folder> <path> [details|large] [diff|history|blame]` opens one real folder, or selects one real file, writes a picture, and quits. It changes no files.
    static func picture() {
        let a = Array(CommandLine.arguments.drop { $0 != "--picture" }.dropFirst())
        guard a.count >= 2 else { print("--picture <output folder> <path> [details|large] [diff|history|blame]"); exit(1) }
        let out = URL(fileURLWithPath: a[0])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task {
            let app = AppState.shared; app.persists = false
            guard let i = await app.source.item(a[1]) else { print("no such path"); exit(1) }
            app.settings.viewMode = a.count > 2 ? ViewMode(rawValue: a[2]) ?? .details : .details
            let c = BrowserWindowController.open(tabs: [i.isDirectory ? BrowserTab(path: i.path) : BrowserTab(path: i.parent, select: i.path)], frame: NSRect(x: 60, y: 60, width: 1280, height: 800), activate: false)
            await wait(4000)
            if let side = a.lazy.compactMap(GitPanelMachine.Side.init).last { c.model.show(side); await wait(3000) }
            let t = c.model.tab
            print("\(t.path): \(t.visibleItems.count) items, error: \(t.error ?? "none"), favorites: \(app.settings.favorites.count), locations: \(app.locations.map(\.name))")
            save(c.window!, "picture-" + (i.name == "/" ? "root" : i.name), out)
            NSApp.terminate(nil)
        }
    }

    private static func wait(_ ms: Int = 700) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static func save(_ w: NSWindow, _ name: String, _ out: URL) {
        // Pictures of this app's own windows need no permission. The call is only missing from newer headers.
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { print("no capture"); return }
        guard let img = unsafeBitCast(f, to: Capture.self)(.null, 1 << 3, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { print("no image for \(name)"); return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        print("wrote \(name)")
    }

    /// Compressing, extracting and the password question, in the Downloads of the sample disk. Leaves it as it was.
    private static func archives(_ m: WindowModel, _ w: NSWindow, _ out: URL) async {
        let a = FileActions(model: m)
        func choose(_ names: String...) { m.tab.selection = Set(m.tab.visibleItems.filter { names.contains($0.name) }.map(\.path)) }
        func idle() async { for _ in 0..<40 where !m.archives.isEmpty { await wait(100) }; await wait() }
        choose("receipts", "budget-2027.xlsx", "standup-notes.md"); a.compress(); await wait(600); save(w, "25-compressing", out)
        await idle(); save(w, "25-compressed", out)
        choose("photo-export.zip"); a.extract(); await wait(600); save(w, "25-extracting", out)
        await idle(); save(w, "25-extracted", out)
        for wrong in [false, true] {
            ArchiveJob.passwordAlert("photo-export.zip", wrong: wrong).beginSheetModal(for: w) { _ in }; await wait(1000)
            if let s = w.attachedSheet { save(s, wrong ? "25-password-wrong" : "25-password", out); w.endSheet(s) }
            await wait()
        }
        m.window?.undoManager?.undo(); await wait(); m.window?.undoManager?.undo(); await wait()
        m.tab.selection = []
    }

    /// The Print button under a preview, and the pages a script, some Markdown and a picture make. No print dialog, which would name the Mac's own printers.
    private static func printing(_ m: WindowModel, _ w: NSWindow, _ out: URL) async {
        let files = ["deploy.sh", "standup-notes.md", "aurora.jpg"].compactMap { n in m.tab.visibleItems.first { $0.name == n } }
        if let f = files.first { m.tab.selection = [f.path]; if !m.previewOpen { m.togglePreview() } }
        await wait(1000); save(w, "28-print-button", out)
        if let pages = try? await PrintPages.document(files, paper: CGSize(width: 612, height: 792)) {
            for n in 0..<pages.pageCount {
                guard let page = pages.page(at: n) else { continue }
                let size = page.bounds(for: .mediaBox).size, image = page.thumbnail(of: CGSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
                if let t = image.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("28-print-page-\(n + 1).png")) }
            }
        }
        m.togglePreview(); m.tab.selection = []
    }

    /// Recents by date modified, by date created, and only the images.
    private static func recents(_ m: WindowModel, _ w: NSWindow, _ out: URL) async {
        m.showRecents(); await wait(1000); save(w, "27-recents-modified", out)
        m.tab.search?.query.sort = .created; await wait(1000); save(w, "27-recents-created", out)
        m.tab.search?.query.kinds = [.image]; await wait(1000)
        if let i = m.tab.search?.hits.first { m.tab.selection = [i.id] }
        await wait(1000); save(w, "27-recents-images", out)
        w.appearance = NSAppearance(named: .darkAqua); await wait(); save(w, "27-recents-dark", out); w.appearance = NSAppearance(named: .aqua)
        m.leaveSearch(); await wait()
    }

    private static func all(_ out: URL) async {
        let h = AppState.shared.source.home
        func open(_ paths: [String], dark: Bool = false) -> (WindowModel, NSWindow) {
            let c = BrowserWindowController.open(tabs: paths.map { BrowserTab(path: $0) }, frame: NSRect(x: 60, y: 60, width: 1280, height: 800), activate: false)
            c.window!.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            return (c.model, c.window!)
        }
        let (m, w) = open([h + "/Downloads", h + "/Pictures/Iceland 2025", h + "/Projects"])
        await wait(1200)
        m.tab.sort.levels = [SortLevel(.modified)]
        await wait()
        if let i = m.tab.visibleItems.first(where: { $0.kind == .image }) { m.tab.selection = [i.path] }
        await wait(); save(w, "01-details", out)
        if let i = m.tab.visibleItems.first(where: { $0.kind == .audio }) { m.tab.selection = [i.path] }
        await wait(); save(w, "02-audio", out)
        if let i = m.tab.visibleItems.first(where: { $0.kind == .pdf }) { m.tab.selection = [i.path] }
        await wait(); save(w, "03-pdf", out)
        if let i = m.tab.visibleItems.first(where: { $0.name == "deploy.sh" }) { m.tab.selection = [i.path]; if !m.previewOpen { m.togglePreview() } }
        await wait(); save(w, "04-code", out)
        // Closing it and opening it on an image goes back to automatic.
        m.togglePreview(); m.tab.selection = Set(m.tab.visibleItems.filter { $0.kind == .image }.prefix(1).map(\.path)); m.togglePreview(); m.tab.selection = []
        m.tab.sort.levels = [SortLevel(.size), SortLevel(.name)]; m.tab.sort.group = .kind
        await wait(); save(w, "05-grouped", out)
        m.tab.sort = SortSpec()
        m.tab.viewMode = .medium; await wait(); save(w, "06-medium", out)
        m.tab.viewMode = .small; await wait(); save(w, "07-small", out)
        m.tab.viewMode = .details
        m.editPath(); await wait(); save(w, "08-path", out); m.pathEditor.send(.cancel)
        if let i = m.tab.visibleItems.first { m.tab.selection = [i.path]; m.tab.naming.send(.rename(i.path)) }
        await wait(); save(w, "09-rename", out); w.makeFirstResponder(nil); await wait(200)
        m.tab.selection = Set(m.tab.visibleItems.prefix(3).map(\.path)); FileActions(model: m).trash()
        await wait(1000); if let s = w.attachedSheet { save(s, "10-trash", out); w.endSheet(s) }
        await wait(); await printing(m, w, out); await archives(m, w, out)
        var q = SearchQuery(folder: h); q.terms = [.init("invoice")]; q.modified = .age(.less, 1, .year)
        m.startSearch(q); await wait(1000); if let i = m.tab.search?.hits.first { m.tab.selection = [i.id] }
        await wait(); save(w, "11-search", out); m.leaveSearch()
        await recents(m, w, out)
        // The first run's saved search: its many chips wrap instead of spilling over the sidebar.
        if let s = AppState.shared.searches.first {
            m.startSearch(AppState.shared.query(of: s.file)); await wait(1000); save(w, "24-saved-search", out); m.leaveSearch()
        }
        m.tab.go(h + "/" + SampleFileSource.bigFolderName); await wait(4000); save(w, "12-big-folder", out)
        let site = h + "/Projects/website"
        m.tab.go(site); await wait(); save(w, "18-git", out)
        if let i = m.tab.visibleItems.first(where: { $0.name == "README.md" }) { m.tab.selection = [i.path] }
        m.toggleGit(); await wait(); for (n, p) in (w.childWindows ?? []).enumerated() { save(p, "18-git-menu-\(n)", out) }
        save(w, "18-git-selected", out)
        m.gitMenu.send(.search("dark")); await wait(); for (n, p) in (w.childWindows ?? []).enumerated() { save(p, "18-git-menu-search-\(n)", out) }
        if let b = m.gitMenu.context.firstMatch { m.switchBranch(b); await wait(1000); if let s = w.attachedSheet { save(s, "18-git-switch", out); w.endSheet(s) } }
        await wait(); m.toggleGit(); await wait(); m.openCommit(); await wait(1000)
        if let s = w.attachedSheet { save(s, "18-git-commit", out); w.endSheet(s) }
        await wait()
        func choose(_ names: String...) { m.tab.selection = Set(m.tab.visibleItems.filter { names.contains($0.name) }.map(\.path)) }
        choose("README.md"); m.show(.diff); await wait(); save(w, "19-diff", out)
        m.panelWidth = 300; await wait(); save(w, "19-diff-narrow", out); m.panelWidth = 420
        choose("src", "launch-notes.md"); await wait(); save(w, "19-diff-many", out)
        choose(".gitignore"); await wait(); save(w, "19-diff-unchanged", out)
        for (n, names) in [["README.md"], ["launch-notes.md"], ["package.json"], ["src", "README.md"], [".gitignore"], ["node_modules"], [".git"]].enumerated() {
            m.tab.selection = Set(m.tab.visibleItems.filter { names.contains($0.name) }.map(\.path))
            _ = ContextMenu(m).build(hasSelection: true); await wait(100) // the second time, the pull request is known
            func list(_ menu: NSMenu) -> String { menu.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "-" : $0.title + ($0.isEnabled ? "" : " (off)") + ($0.submenu.map { " [" + list($0) + "]" } ?? "") }.joined(separator: ", ") }
            print("menu \(n) \(names): " + list(ContextMenu(m).build(hasSelection: true)))
        }
        choose("README.md"); m.show(.history); await wait(); save(w, "20-history-first", out)
        func views<V: NSView>(_ t: V.Type, _ v: NSView? = nil) -> [V] { let v = v ?? w.contentView!; return (v as? V).map { [$0] } ?? v.subviews.flatMap { views(t, $0) } }
        func mouse(_ t: NSEvent.EventType, _ v: NSView, _ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        if let t = views(NSTableView.self).last(where: { $0.numberOfRows == m.history.context.entries.count }) { t.selectRowIndexes([2], byExtendingSelection: false) } // tables ignore made-up clicks in a window that isn't active
        await wait(); print("chosen in History: \(m.history.context.entry?.subject ?? "none")"); save(w, "20-history", out)
        m.show(.blame); await wait(); save(w, "21-blame", out)
        if let t = views(CodeView.self).first {
            let p = NSPoint(x: 40, y: 13 * DiffRows.rowHeight + 5)
            t.mouseMoved(with: mouse(.mouseMoved, t, p)); await wait(200); save(w, "21-blame-hover", out); t.mouseDown(with: mouse(.leftMouseDown, t, p))
        }
        await wait(); print("clicked in Blame: \(m.gitPanel.context.side) \(m.history.context.entry?.subject ?? "none")"); save(w, "21-blame-clicked", out)
        choose("src"); m.show(.history); await wait(); save(w, "20-history-folder", out); choose("README.md"); m.panelWidth = 300; await wait(); save(w, "20-history-narrow", out)
        m.gitPanel.send(.show(.preview)); m.togglePreview()
        m.gitFiles(.discard(["README.md"])); await wait(1000); if let s = w.attachedSheet { save(s, "19-discard", out); w.endSheet(s) }
        await wait(); m.tab.selection = []
        m.editPath(); await wait(); save(w, "18-git-path", out); m.pathEditor.send(.cancel)
        w.close()
        let (g, gw) = open([site], dark: true)
        for mode in [ViewMode.large, .medium, .small, .details] { g.tab.viewMode = mode; await wait(); save(gw, "18-git-dark-\(mode)", out) }
        g.tab.selection = [site + "/README.md"]; for s in [GitPanelMachine.Side.diff, .history, .blame] { g.show(s); await wait(); save(gw, "19-dark-\(s)", out) }
        gw.close()
        let (d, dw) = open([h + "/Pictures/Iceland 2025", h + "/Downloads"], dark: true)
        d.tab.viewMode = .large; await wait(1200)
        d.tab.selection = Set(d.tab.visibleItems.prefix(2).map(\.path)); d.togglePreview(); d.togglePreview()
        await wait(); save(dw, "13-large-dark", out)
        d.tab.viewMode = .details; d.tab.selection = Set(d.tab.visibleItems.filter { $0.kind == .movie }.prefix(1).map(\.path)); d.togglePreview()
        await wait(); save(dw, "14-details-dark", out)
        // Install Terminal Integration, for a made-up installed copy in the sample home.
        TerminalIntegration.shared.useSample(home: h)
        dw.appearance = NSAppearance(named: .aqua)
        for first in [true, false] {
            TerminalIntegration.shared.ask(firstTime: first); await wait(1000)
            if let s = dw.attachedSheet { save(s, first ? "22-terminal-first" : "22-terminal-menu", out); dw.endSheet(s) }
        }
        // The first-launch folder question, and the one after an update. Nothing on this Mac is read; no button is pressed.
        for lost in [false, true] {
            FolderAccess.shared.alert(lost: lost).beginSheetModal(for: dw) { _ in }; await wait(1000)
            if let s = dw.attachedSheet { save(s, lost ? "23-folder-access-update" : "23-folder-access", out); dw.endSheet(s) }
        }
        dw.close()
        for p in [SettingsView.Page.finder, .previews, .terminal] {
            SettingsWindow.show(p); await wait(); if let s = SettingsWindow.window { save(s, "15-settings-\(p)", out); s.close() }
        }
        NSApp.mainMenu?.item(at: 0)?.submenu?.performActionForItem(at: 0) // About, through its menu item
        for dark in [false, true] {
            AboutWindow.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await wait(); if let a = AboutWindow.window { save(a, dark ? "16-about-dark" : "16-about", out) }
        }
        AboutWindow.window?.close()
        // Made-up situations; nothing is asked of GitHub.
        var u = UpdateMachine.Context(current: AppVersion("0.1.0")!)
        u.release = Release(version: AppVersion("0.2.0")!, notes: "## What\u{2019}s new\n- Opens **real** files\n- Faster search, see [the list](https://github.com/\(AppInfo.repository))", page: URL(string: "https://github.com")!, download: URL(string: "https://github.com")!, sha256: "")
        u.percent = 40
        for s in [UpdateMachine.State.upToDate, .available, .downloading, .failed] {
            if s == .failed { u.error = "The download is damaged. Try again." }
            let w = UpdateWindow.show(.init(UpdateMachine.machine, state: s, context: u)); await wait(); save(w, "17-update-\(s)", out)
        }
        UpdateWindow.window?.close()
        await diskSpace(out)
    }

    /// Disk Space on a sample drive: the map and list, the pointer over a box, a folder inside, the largest files, and the questions before an agent and the Trash.
    private static func diskSpace(_ out: URL) async {
        let drive = "/Volumes/Backup Drive"
        let w = DiskSpaceWindow.show(drive)
        w.appearance = NSAppearance(named: .aqua)
        await wait(2500)
        guard let m = DiskSpaceWindow.models[drive] else { print("no Disk Space model"); return }
        print("disk space: \(m.state) \(m.totalBytes) bytes in \(m.totalFiles) files, \(m.tiles.count) boxes")
        save(w, "26-disk-space", out)
        if let t = m.tiles.first(where: { $0.name == "old-windows.img" }) {
            m.click(t, adding: false); m.pointer = CGPoint(x: t.rect.midX, y: t.rect.midY); m.hover = t
            await wait(); save(w, "26-disk-space-pointer", out); m.hover = nil
        }
        m.ask(); await wait(1000); if let s = w.attachedSheet { save(s, "26-disk-space-ask", out); w.endSheet(s) }
        await wait(); m.go(drive + "/Photos"); await wait(); save(w, "26-disk-space-folder", out)
        m.goBack(); m.view = .largest; await wait(); save(w, "26-disk-space-largest", out)
        m.select(Set(m.rows.prefix(2).map(\.path))); await wait()
        m.trash(); await wait(1000); if let s = w.attachedSheet { save(s, "26-disk-space-trash", out); w.endSheet(s) }
        await wait(); m.view = .folders; m.select([])
        w.appearance = NSAppearance(named: .darkAqua); await wait(); save(w, "26-disk-space-dark", out)
        w.close()
    }
}
