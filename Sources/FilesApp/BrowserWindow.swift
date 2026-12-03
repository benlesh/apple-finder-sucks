// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import SwiftUI

@MainActor final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    static private(set) var all: [BrowserWindowController] = []
    let model: WindowModel

    static var front: BrowserWindowController? {
        let key = NSApp.keyWindow ?? NSApp.mainWindow
        return all.first { $0.window === key } ?? NSApp.orderedWindows.lazy.compactMap { w in all.first { $0.window === w } }.first
    }

    @discardableResult static func open(tabs: [BrowserTab], frame: NSRect? = nil, activate: Bool = true) -> BrowserWindowController {
        let c = BrowserWindowController(model: WindowModel(tabs: tabs))
        if let frame { c.window?.setFrame(frame, display: true) }
        else if let last = front?.window { c.window?.setFrame(last.frame.offsetBy(dx: 28, dy: -28), display: true) }
        else { c.window?.center() }
        all.append(c)
        if activate { c.showWindow(nil) } else { c.window?.orderFront(nil) }
        return c
    }

    init(model: WindowModel) {
        self.model = model
        let w = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.minSize = NSSize(width: 760, height: 440)
        w.tabbingMode = .disallowed // this app draws its own tabs
        w.isReleasedWhenClosed = false
        // macOS drags a window by its title bar before the app sees the click, so dragging a tab would move the window too.
        // With this off, the empty part of the tab strip starts the window drag itself.
        w.isMovable = false // see BrowserWindow.validateMenuItem for Fill and Center
        w.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: w)
        model.window = w
        w.delegate = self
        let host = NSHostingView(rootView: RootView(model: model))
        host.safeAreaRegions = []
        host.sizingOptions = []
        w.contentView = host
    }
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ n: Notification) { Self.all.removeAll { $0 === self } }
    func windowWillReturnUndoManager(_ w: NSWindow) -> UndoManager? { undo }
    private let undo = UndoManager()
}

final class BrowserWindow: NSWindow {
    /// macOS turns off Fill and Center in the Window menu for windows that can't be dragged by the title bar.
    /// This window can be moved, so say so while the menu is checked and while the command runs.
    override func validateMenuItem(_ i: NSMenuItem) -> Bool { asMovable { super.validateMenuItem(i) } }
    override func tryToPerform(_ action: Selector, with object: Any?) -> Bool { asMovable { super.tryToPerform(action, with: object) } }
    private func asMovable<T>(_ f: () -> T) -> T { let was = isMovable; isMovable = true; defer { isMovable = was }; return f() }

    override var isKeyWindow: Bool { SelfTest.isOn || super.isKeyWindow }
    override var isMainWindow: Bool { SelfTest.isOn || super.isMainWindow }

    /// The tab strip is taller than a standard title bar, so the window buttons move down to its middle.
    override func layoutIfNeeded() { super.layoutIfNeeded(); placeButtons() }
    override func setFrame(_ r: NSRect, display: Bool) { super.setFrame(r, display: display); placeButtons() }
    override func becomeKey() { super.becomeKey(); placeButtons() }
    override func resignKey() { super.resignKey(); placeButtons() }

    func placeButtons() {
        guard !styleMask.contains(.fullScreen) else { return }
        for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = standardWindowButton(kind), let box = b.superview else { continue }
            let target = NSPoint(x: 16 + CGFloat(i) * 22, y: box.isFlipped ? (TabStrip.height - b.frame.height) / 2 : box.frame.height - (TabStrip.height + b.frame.height) / 2)
            if b.frame.origin != target { b.setFrameOrigin(target) }
        }
    }
}
