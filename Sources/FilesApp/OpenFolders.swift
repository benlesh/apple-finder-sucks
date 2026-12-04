// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore

/// Opens what other apps and the `open` command hand to this app. A folder that already has a tab gets that tab.
@MainActor enum OpenFolders {
    static func open(_ urls: [URL]) {
        let requests = urls.filter(\.isFileURL).map { OpenRequest($0.path(percentEncoded: false)) }
        guard !requests.isEmpty else { return }
        // At launch this comes before applicationDidFinishLaunching, which opens the home folder only if there is no window yet.
        if BrowserWindowController.all.isEmpty {
            BrowserWindowController.open(tabs: [BrowserTab(path: requests[0].folder, select: requests[0].select)])
        }
        Task { for r in requests { await show(r) } }
        NSApp.activate()
    }

    /// Every tab that shows a folder, the ones in front first.
    private static var tabs: [(window: BrowserWindowController, tab: BrowserTab)] {
        let front = BrowserWindowController.front
        let windows = [front].compactMap { $0 } + BrowserWindowController.all.filter { $0 !== front }
        return windows.flatMap { w in ([w.model.tab] + w.model.tabs.filter { $0.id != w.model.activeID }).map { (w, $0) } }.filter { $0.1.search == nil }
    }

    private static func show(_ r: OpenRequest) async {
        let paths = tabs.map(\.tab.path)
        let match = await Task.detached(priority: .userInitiated) { r.match(in: paths) }.value
        // The tabs can have changed meanwhile, so they are looked up again.
        if let found = tabs.first(where: { $0.tab.path == r.folder || $0.tab.path == match }) {
            found.window.model.activeID = found.tab.id
            if let s = r.select { found.tab.go(found.tab.path, select: (found.tab.path as NSString).appendingPathComponent((s as NSString).lastPathComponent)) }
            bringForward(found.window)
        } else if let w = BrowserWindowController.front ?? BrowserWindowController.all.first {
            w.model.newTab(r.folder, select: r.select)
            bringForward(w)
        } else {
            BrowserWindowController.open(tabs: [BrowserTab(path: r.folder, select: r.select)])
        }
    }

    private static func bringForward(_ w: BrowserWindowController) {
        if w.window?.isMiniaturized == true { w.window?.deminiaturize(nil) }
        w.window?.makeKeyAndOrderFront(nil)
    }
}
