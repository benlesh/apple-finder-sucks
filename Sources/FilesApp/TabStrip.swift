// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

/// The tab bar. Drag a tab sideways to reorder it, away from the bar to make a new window,
/// or onto another window's bar to move it there.
struct TabStrip: NSViewRepresentable {
    static let height = CGFloat(TabDragMachine.barHeight)
    var model: WindowModel
    func makeNSView(context: Context) -> TabStripView { TabStripView(model: model) }
    func updateNSView(_ v: TabStripView, context: Context) {
        // Read what the strip shows, so SwiftUI calls this again when any of it changes.
        _ = model.tabs.map(\.title); _ = model.activeID
        v.sync()
    }
}

final class TabStripView: NSView {
    let model: WindowModel
    private var cells: [UUID: TabCell] = [:]
    private let plus = NSButton()
    private let drag = TabDragMachine.Runner(TabDragMachine.machine, context: .init())
    /// How far into the tab the mouse went down.
    private var grab: CGFloat = 0
    /// The window being carried, and where the mouse holds it.
    private var floating: (window: NSWindow, offset: NSPoint)?
    private let left: CGFloat = 92, gap: CGFloat = 6

    init(model: WindowModel) {
        self.model = model
        super.init(frame: .zero)
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New tab")
        plus.isBordered = false; plus.toolTip = "New tab (\u{2318}T)"
        plus.target = self; plus.action = #selector(addTab)
        plus.setAccessibilityLabel("New tab")
        addSubview(plus)
        registerForDraggedTypes([.filePaths])
        setAccessibilityRole(.tabGroup)
        drag.start { [weak self] e, _ in self?.perform(e); return nil }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    @objc private func addTab() { model.newTab() }

    private var tabWidth: CGFloat {
        let room = bounds.width - left - 50
        return min(190, max(60, room / CGFloat(max(1, model.tabs.count)) - gap))
    }
    private func slot(_ i: Int) -> NSRect { NSRect(x: left + CGFloat(i) * (tabWidth + gap), y: 7, width: tabWidth, height: 32) }

    func sync() {
        let ids = Set(model.tabs.map(\.id))
        for (id, c) in cells where !ids.contains(id) { c.removeFromSuperview(); cells[id] = nil }
        for t in model.tabs {
            let c = cells[t.id] ?? { let c = TabCell(id: t.id, strip: self); cells[t.id] = c; addSubview(c); return c }()
            c.show(title: t.title, symbol: t.symbol, active: t.id == model.activeID)
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        for (i, t) in model.tabs.enumerated() where drag.state != .sliding || drag.context.tab != t.id { cells[t.id]?.frame = slot(i) }
        plus.frame = NSRect(x: slot(model.tabs.count).minX, y: 9, width: 28, height: 28)
        window?.layoutIfNeeded()
    }

    func close(_ id: UUID) { model.close(id) }

    private func point(_ e: NSEvent) -> TabDragMachine.Point { let p = convert(e.locationInWindow, from: nil); return .init(x: p.x, y: p.y) }
    func beginDrag(_ id: UUID, _ e: NSEvent) { let p = point(e); grab = p.x - (cells[id]?.frame.minX ?? CGFloat(p.x)); drag.send(.press(id, at: p)) }
    func continueDrag(_ e: NSEvent) { drag.send(.move(point(e), tabs: model.tabs.count)) }
    func endDrag() { drag.send(.release) }

    private func perform(_ e: TabDragMachine.Effect) {
        let mouse = NSEvent.mouseLocation
        switch e {
        case .show(let id): model.activeID = id
        case .slide(let id, let p): slide(id, to: p.x)
        case .liftWindow: if let window { floating = (window, NSPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)) }
        case .tearOff(let id):
            guard let window, let tab = model.remove(id) else { return }
            cells[id]?.removeFromSuperview(); cells[id] = nil
            let size = window.frame.size, offset = NSPoint(x: left + min(grab, 150), y: size.height - TabStrip.height / 2)
            let c = BrowserWindowController.open(tabs: [tab], frame: NSRect(x: mouse.x - offset.x, y: mouse.y - offset.y, width: size.width, height: size.height), activate: false)
            c.window?.alphaValue = 0.92
            floating = (c.window!, offset)
            sync()
        case .followMouse: if let f = floating { f.window.setFrameOrigin(NSPoint(x: mouse.x - f.offset.x, y: mouse.y - f.offset.y)) }
        case .drop(let id): drop(id, at: mouse); settle()
        case .settle: settle()
        }
    }
    private func settle() { cells.values.forEach { $0.layer?.zPosition = 0 }; needsLayout = true }

    private func slide(_ id: UUID, to x: CGFloat) {
        guard let cell = cells[id] else { return }
        cell.frame.origin.x = max(left - 4, min(x - grab, bounds.width - tabWidth))
        cell.layer?.zPosition = 10
        let to = max(0, min(model.tabs.count - 1, Int(((cell.frame.midX - left) / (tabWidth + gap)).rounded(.down))))
        guard let from = model.tabs.firstIndex(where: { $0.id == id }), from != to else { return }
        let t = model.tabs.remove(at: from); model.tabs.insert(t, at: to)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15; ctx.allowsImplicitAnimation = true
            for (i, t) in model.tabs.enumerated() where t.id != id { cells[t.id]?.animator().frame = slot(i) }
        }
    }

    private func drop(_ id: UUID, at mouse: NSPoint) {
        guard let f = floating else { return }
        floating = nil
        f.window.alphaValue = 1
        // Dropped on another window's tab bar? Join it.
        for w in NSApp.orderedWindows where w !== f.window {
            guard let target = BrowserWindowController.all.first(where: { $0.window === w }), w.frame.contains(mouse) else { continue }
            if mouse.y > w.frame.maxY - TabStrip.height,
               let source = BrowserWindowController.all.first(where: { $0.window === f.window }),
               let tab = source.model.tabs.first(where: { $0.id == id }) {
                target.model.insert(tab, at: Int(((mouse.x - w.frame.minX - left) / (tabWidth + gap)).rounded()))
                f.window.close()
                w.makeKeyAndOrderFront(nil)
                return
            }
            break // another window is in the way
        }
        f.window.makeKeyAndOrderFront(nil)
    }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) }
    }

    // Dropping folders on the bar opens them as tabs.
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .link }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let paths = s.draggingPasteboard.filePaths
        Task {
            for p in paths { if let i = await AppState.shared.source.item(p) { i.isDirectory ? model.newTab(p) : model.newTab(i.parent, select: p) } }
        }
        return !paths.isEmpty
    }
}

private final class TabCell: NSView {
    let id: UUID
    unowned let strip: TabStripView
    private let icon = NSImageView(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!)
    private let label = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private var active = false, hovering = false

    init(id: UUID, strip: TabStripView) {
        self.id = id; self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9; layer?.cornerCurve = .continuous
        icon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        label.lineBreakMode = .byTruncatingTail; label.font = .systemFont(ofSize: 13)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close tab")?.withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        closeButton.isBordered = false; closeButton.target = self; closeButton.action = #selector(closeTab)
        closeButton.toolTip = "Close tab"
        // The tab itself says its name.
        icon.cell?.setAccessibilityElement(false); label.cell?.setAccessibilityElement(false)
        [icon, label, closeButton].forEach(addSubview)
        setAccessibilityElement(true); setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func closeTab() { strip.close(id) }
    override func accessibilityPerformPress() -> Bool { strip.model.activeID = id; return true }

    private var symbol = "folder"
    func show(title: String, symbol: String, active: Bool) {
        if symbol != self.symbol { self.symbol = symbol; icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        label.stringValue = title; toolTip = title; self.active = active
        label.font = .systemFont(ofSize: 13, weight: active ? .medium : .regular)
        label.textColor = active ? .labelColor : .secondaryLabelColor
        icon.contentTintColor = label.textColor
        closeButton.contentTintColor = label.textColor
        setAccessibilityLabel(title); setAccessibilityValue(active); closeButton.setAccessibilityLabel("Close tab \(title)")
        needsDisplay = true
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = active ? NSColor.controlBackgroundColor.cgColor : (hovering ? NSColor.quaternaryLabelColor.cgColor : nil)
            layer?.borderWidth = active ? 1 : 0
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        icon.frame = NSRect(x: 9, y: (h - 16) / 2, width: 18, height: 16)
        closeButton.frame = NSRect(x: w - 26, y: (h - 20) / 2, width: 20, height: 20)
        let lh = label.intrinsicContentSize.height
        label.frame = NSRect(x: 31, y: (h - lh) / 2, width: max(0, w - 60), height: lh)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hovering = false; needsDisplay = true }

    // The strip runs the drag. It outlives this cell when the tab is pulled into a new window.
    override func mouseDown(with e: NSEvent) {
        strip.beginDrag(id, e)
        let strip = strip
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp { break }
            strip.continueDrag(next)
        }
        strip.endDrag()
    }
    override func otherMouseDown(with e: NSEvent) { if e.buttonNumber == 2 { strip.close(id) } }
}

extension NSPasteboard.PasteboardType {
    /// Paths for drags inside this app. Real files also go out as file URLs, so other apps can take them.
    static let filePaths = NSPasteboard.PasteboardType("com.benlesh.apple-finder-sucks.path")
}
extension FileItem {
    @MainActor var dragItem: NSPasteboardItem {
        let p = NSPasteboardItem(); p.setString(path, forType: .filePaths)
        if !AppState.shared.source.isSample { p.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL) }
        return p
    }
}
extension NSPasteboard {
    var filePaths: [String] { pasteboardItems?.compactMap { $0.string(forType: .filePaths) } ?? [] }
}
