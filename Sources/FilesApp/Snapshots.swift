// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore

/// `--snapshots <folder>` opens windows in known states, writes a picture of each, and quits.
@MainActor enum Snapshots {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func run() {
        let args = CommandLine.arguments
        let out = URL(fileURLWithPath: args.firstIndex(of: "--snapshots").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "snapshots")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { await all(out); NSApp.terminate(nil) }
    }

    private static func wait(_ ms: Int = 700) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static func save(_ w: NSWindow, _ name: String, _ out: URL) {
        // Pictures of this app's own windows need no permission. The call is only missing from newer headers.
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { print("no capture"); return }
        guard let img = unsafeBitCast(f, to: Capture.self)(.null, 1 << 3, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { print("no image for \(name)"); return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        print("wrote \(name)")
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
        if let i = m.tab.visibleItems.first(where: { $0.name == "deploy.sh" }) { m.tab.selection = [i.path]; m.togglePreview() }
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
        var q = SearchQuery(scope: h); q.text = "invoice"; q.age = .year
        m.startSearch(q); await wait(1000); if let i = m.tab.search?.hits.first { m.tab.selection = [i.id] }
        await wait(); save(w, "11-search", out); m.leaveSearch()
        m.tab.go(h + "/" + SampleFileSource.bigFolderName); await wait(4000); save(w, "12-big-folder", out)
        w.close()
        let (d, dw) = open([h + "/Pictures/Iceland 2025", h + "/Downloads"], dark: true)
        d.tab.viewMode = .large; await wait(1200)
        d.tab.selection = Set(d.tab.visibleItems.prefix(2).map(\.path)); d.togglePreview(); d.togglePreview()
        await wait(); save(dw, "13-large-dark", out)
        d.tab.viewMode = .details; d.tab.selection = Set(d.tab.visibleItems.filter { $0.kind == .movie }.prefix(1).map(\.path)); d.togglePreview()
        await wait(); save(dw, "14-details-dark", out); dw.close()
        for p in [SettingsView.Page.finder, .previews] {
            SettingsWindow.show(p); await wait(); if let s = SettingsWindow.window { save(s, "15-settings-\(p)", out); s.close() }
        }
        NSApp.mainMenu?.item(at: 0)?.submenu?.performActionForItem(at: 0) // About, through its menu item
        for dark in [false, true] {
            AboutWindow.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await wait(); if let a = AboutWindow.window { save(a, dark ? "16-about-dark" : "16-about", out) }
        }
        AboutWindow.window?.close()
    }
}
