// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

/// The small, medium and large icon views.
struct FileGrid: NSViewRepresentable {
    var model: WindowModel
    var tab: BrowserTab
    func makeCoordinator() -> Coordinator { Coordinator(model, tab) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ v: NSScrollView, context: Context) {
        context.coordinator.update(version: tab.version, mode: tab.viewMode, selection: tab.selection, naming: tab.naming.state, reveal: tab.reveal, git: tab.git.context.info,
                                   cut: AppState.shared.clipboard.map { $0.cut ? Set($0.paths) : [] } ?? [])
    }

    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSTextFieldDelegate {
        let model: WindowModel, tab: BrowserTab
        private let grid = GridView(), layout = NSCollectionViewFlowLayout()
        private var version = -1, mode = ViewMode.medium, shown: Set<String> = [], cut: Set<String> = [], git: GitInfo?
        private(set) var sections: [FileSection] = []
        private var oldName = ""
        lazy var clickRename = ClickToRename { [weak self] in self?.renameClicked($0) }
        init(_ m: WindowModel, _ t: BrowserTab) { model = m; tab = t }

        func makeView() -> NSScrollView {
            grid.coordinator = self
            if tab.naming.state == .editing { tab.naming.send(.left) } // the view it was edited in is gone
            grid.collectionViewLayout = layout
            grid.dataSource = self; grid.delegate = self
            grid.isSelectable = true; grid.allowsMultipleSelection = true; grid.allowsEmptySelection = true
            grid.backgroundColors = [.clear]
            grid.register(GridItem.self, forItemWithIdentifier: GridItem.id)
            grid.register(Header.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: Header.id)
            grid.registerForDraggedTypes([.filePaths])
            grid.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: true)
            grid.setDraggingSourceOperationMask(.copy, forLocal: false)
            grid.setAccessibilityLabel("Files")
            let s = NSScrollView(); s.documentView = grid; s.hasVerticalScroller = true; s.drawsBackground = false; s.autohidesScrollers = true
            DispatchQueue.main.async { [grid] in grid.window?.makeFirstResponder(grid) }
            return s
        }

        func update(version v: Int, mode m: ViewMode, selection: Set<String>, naming: NameMachine.State, reveal: String?, git g: GitInfo?, cut c: Set<String>) {
            if naming == .editing { return } // a reload would throw away what is being typed; it happens when editing ends
            let reload = version != v || mode != m || cut != c || git?.marks != g?.marks || git?.everything != g?.everything || sections.isEmpty
            version = v; mode = m; cut = c; git = g
            if reload {
                sections = tab.sections
                layout.sectionInset = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16)
                layout.minimumInteritemSpacing = m == .small ? 10 : 8
                layout.minimumLineSpacing = m == .small ? 2 : 8
                grid.reloadData()
            }
            if reload || shown != selection { apply(selection) }
            if let reveal, let p = indexPath(reveal) {
                grid.scrollToItems(at: [p], scrollPosition: .nearestHorizontalEdge)
                DispatchQueue.main.async { [tab] in tab.folder.send(.revealed(reveal)) }
            }
            if naming == .waitingForRow { DispatchQueue.main.async { self.beginRename() } }
        }

        func item(_ p: IndexPath) -> FileItem? { p.section < sections.count && p.item < sections[p.section].items.count ? sections[p.section].items[p.item] : nil }
        func indexPath(_ path: String) -> IndexPath? {
            for (s, sec) in sections.enumerated() { if let i = sec.items.firstIndex(where: { $0.path == path }) { return IndexPath(item: i, section: s) } }
            return nil
        }
        func apply(_ s: Set<String>) {
            shown = s
            var set = Set<IndexPath>()
            if !s.isEmpty { for (n, sec) in sections.enumerated() { for (i, f) in sec.items.enumerated() where s.contains(f.path) { set.insert(IndexPath(item: i, section: n)) } } }
            grid.selectionIndexPaths = set
        }
        func selectionChanged() {
            let s = Set(grid.selectionIndexPaths.compactMap { item($0)?.path })
            guard s != shown else { return }
            shown = s; tab.selection = s
        }

        func numberOfSections(in c: NSCollectionView) -> Int { sections.count }
        func collectionView(_ c: NSCollectionView, numberOfItemsInSection s: Int) -> Int { sections[s].items.count }
        func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt p: IndexPath) -> NSCollectionViewItem {
            let v = c.makeItem(withIdentifier: GridItem.id, for: p) as! GridItem
            if let i = item(p) { v.show(i, mode, git: git?.mark(i.name), cut: cut.contains(i.path)); v.label.delegate = self }
            return v
        }
        func collectionView(_ c: NSCollectionView, viewForSupplementaryElementOfKind k: String, at p: IndexPath) -> NSView {
            let h = c.makeSupplementaryView(ofKind: k, withIdentifier: Header.id, for: p) as! Header
            h.label.stringValue = sections[p.section].title ?? ""
            return h
        }
        func collectionView(_ c: NSCollectionView, layout l: NSCollectionViewLayout, referenceSizeForHeaderInSection s: Int) -> NSSize {
            sections[s].title == nil ? .zero : NSSize(width: 10, height: 26)
        }
        func collectionView(_ c: NSCollectionView, layout l: NSCollectionViewLayout, sizeForItemAt p: IndexPath) -> NSSize {
            let (ideal, gap): (CGFloat, CGFloat) = mode == .small ? (210, 10) : mode == .medium ? (116, 8) : (190, 8)
            let room = c.bounds.width - 33
            let n = max(1, floor((room + gap) / (ideal + gap)))
            let w = floor((room - gap * (n - 1)) / n)
            return NSSize(width: w, height: mode == .small ? 32 : mode == .medium ? 118 : floor((w - 16) * 0.69) + 46)
        }
        func collectionView(_ c: NSCollectionView, didSelectItemsAt p: Set<IndexPath>) { selectionChanged() }
        func collectionView(_ c: NSCollectionView, didDeselectItemsAt p: Set<IndexPath>) { selectionChanged() }

        func rightClicked(_ p: IndexPath?) -> NSMenu {
            if let p, let i = item(p) {
                if !tab.selection.contains(i.path) { tab.selection = [i.path]; apply([i.path]) }
                return ContextMenu(model).build(hasSelection: true)
            }
            tab.selection = []; apply([])
            return ContextMenu(model).build(hasSelection: false)
        }

        /// The file whose name a press is on, when that file is already the only one selected.
        func nameUnder(_ e: NSEvent) -> String? {
            guard ClickToRename.plainClick(e, in: grid), tab.naming.state == .idle else { return nil }
            let at = grid.convert(e.locationInWindow, from: nil)
            guard let p = grid.indexPathForItem(at: at), let i = item(p), tab.selection == [i.path], let v = grid.item(at: p) as? GridItem,
                  v.label.isOnText(grid.convert(at, to: v.label)) else { return nil }
            return i.path
        }
        private func renameClicked(_ path: String) {
            guard tab.selection == [path], tab.naming.state == .idle, model.tab === tab, grid.window?.isKeyWindow == true else { return }
            FileActions(model: model).beginRename()
        }

        private func beginRename() {
            let path = tab.naming.context.path
            guard tab.naming.state == .waitingForRow, let p = indexPath(path), let v = grid.item(at: p) as? GridItem else { return }
            oldName = v.label.stringValue
            startEditing(v.label)
            tab.naming.send(.shown(path))
        }
        func controlTextDidEndEditing(_ n: Notification) {
            guard let l = n.object as? NSTextField, l.isEditable else { return }
            let typed = l.stringValue, path = tab.naming.context.path
            finishEditing(l); l.stringValue = oldName // the list shows the new name once it is saved
            if let p = indexPath(path) { (grid.item(at: p) as? GridItem)?.restyle() }
            tab.naming.send(.finish(typed))
            DispatchQueue.main.async { [grid] in grid.window?.makeFirstResponder(grid) }
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)), tab.naming.state == .editing { tab.naming.send(.cancel); textView.string = oldName; grid.window?.makeFirstResponder(grid); return true }
            return false
        }

        func collectionView(_ c: NSCollectionView, canDragItemsAt p: Set<IndexPath>, with e: NSEvent) -> Bool { true }
        func collectionView(_ c: NSCollectionView, pasteboardWriterForItemAt p: IndexPath) -> (any NSPasteboardWriting)? {
            guard let i = item(p) else { return nil }
            return i.dragItem
        }
        private func target(_ p: IndexPath, _ op: NSCollectionView.DropOperation) -> String {
            if op == .on, let i = item(p), i.isDirectory { return i.path }
            return tab.path
        }
        func collectionView(_ c: NSCollectionView, validateDrop info: NSDraggingInfo, proposedIndexPath p: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation op: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            // Only folders take a drop; anywhere else means the folder being shown.
            let at = c.indexPathForItem(at: c.convert(info.draggingLocation, from: nil))
            if let at, let i = item(at), i.isDirectory { p.pointee = at as NSIndexPath; op.pointee = .on; return dropOperation(info, into: i.path) }
            op.pointee = .before
            return dropOperation(info, into: tab.path)
        }
        func collectionView(_ c: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath p: IndexPath, dropOperation op: NSCollectionView.DropOperation) -> Bool {
            let folder = target(p, op), o = FilesApp.dropOperation(info, into: folder); guard o != [] else { return false }
            FileActions(model: model).move(info.draggingPasteboard.filePaths, to: folder, copy: o == .copy)
            return true
        }
    }

    final class GridView: NSCollectionView {
        weak var coordinator: Coordinator?
        private var anchor: IndexPath?
        /// A plain press on one of several selected files. Letting go selects only that one; dragging takes them all.
        private var pressed: IndexPath?
        private var typed = "", typedAt = Date.distantPast

        override func setFrameSize(_ s: NSSize) { let w = frame.width; super.setFrameSize(s); if w != s.width { collectionViewLayout?.invalidateLayout() } }

        private func order(_ p: IndexPath) -> Int { (0..<p.section).reduce(0) { $0 + numberOfItems(inSection: $1) } + p.item }
        private func path(_ n: Int) -> IndexPath {
            var n = n
            for s in 0..<numberOfSections { let c = numberOfItems(inSection: s); if n < c { return IndexPath(item: n, section: s) }; n -= c }
            return IndexPath(item: 0, section: 0)
        }

        override func mouseDown(with e: NSEvent) {
            let hit = indexPathForItem(at: convert(e.locationInWindow, from: nil))
            pressed = nil
            // Asked before anything handles the press, while the selection is still what it was.
            coordinator?.clickRename.pressed(coordinator?.nameUnder(e))
            if e.clickCount == 2, hit != nil, let c = coordinator { FileActions(model: c.model).open(c.tab.selectedItems); return }
            // Shift-click selects everything from the last plain click to here, in reading order.
            if let hit, e.modifierFlags.contains(.shift) {
                let from = anchor ?? selectionIndexPaths.min() ?? hit
                let a = order(from), b = order(hit)
                let range = Set((min(a, b)...max(a, b)).map(path))
                selectionIndexPaths = e.modifierFlags.contains(.command) ? selectionIndexPaths.union(range) : range
                anchor = from; window?.makeFirstResponder(self); coordinator?.selectionChanged()
                return
            }
            anchor = hit
            if let hit, selectionIndexPaths.count > 1, selectionIndexPaths.contains(hit), e.modifierFlags.intersection([.command, .control]).isEmpty { pressed = hit }
            super.mouseDown(with: e)
            coordinator?.selectionChanged()
            coordinator?.clickRename.afterPress()
        }
        override func mouseUp(with e: NSEvent) {
            super.mouseUp(with: e)
            coordinator?.clickRename.released()
            if let p = pressed, selectionIndexPaths.contains(p) { selectionIndexPaths = [p]; coordinator?.selectionChanged() }
            pressed = nil
        }
        override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: any NSDraggingSource) -> NSDraggingSession {
            pressed = nil; coordinator?.clickRename.cancel()
            return super.beginDraggingSession(with: items, event: event, source: source)
        }
        override func selectAll(_ sender: Any?) { super.selectAll(sender); coordinator?.selectionChanged() }
        override func menu(for e: NSEvent) -> NSMenu? { coordinator?.rightClicked(indexPathForItem(at: convert(e.locationInWindow, from: nil))) }

        override func keyDown(with e: NSEvent) {
            coordinator?.clickRename.cancel()
            guard let c = coordinator else { return super.keyDown(with: e) }
            if handleFileKey(e, c.model) { return }
            if let s = e.charactersIgnoringModifiers, let ch = s.unicodeScalars.first, e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               CharacterSet.alphanumerics.union(.punctuationCharacters).contains(ch), ch.value < 0xF700 {
                typed = Date().timeIntervalSince(typedAt) < 1 ? typed + s : s; typedAt = Date()
                if let i = c.sections.flatMap(\.items).first(where: { $0.name.lowercased().hasPrefix(typed.lowercased()) }) { c.tab.selection = [i.path]; c.tab.folder.send(.reveal(i.path)) }
                return
            }
            super.keyDown(with: e)
            coordinator?.selectionChanged()
        }
    }

    final class Header: NSView {
        static let id = NSUserInterfaceItemIdentifier("header")
        let label = NSTextField(labelWithString: "")
        override init(frame: NSRect) {
            super.init(frame: frame)
            label.font = .systemFont(ofSize: 11, weight: .semibold); label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 22, y: 2, width: 400, height: 16); addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError() }
    }
}

final class GridItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("file")
    let label = NSTextField(labelWithString: ""), badge = NSTextField(labelWithString: "")
    private let icon = NSImageView(), pill = NSView(), mark = NSImageView()
    private var mode = ViewMode.medium, photo = false, shown = ""

    override func loadView() {
        let v = LayoutView(); v.owner = self; v.wantsLayer = true; v.layer?.cornerRadius = 11; v.layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown; icon.wantsLayer = true; icon.layer?.masksToBounds = true
        icon.unregisterDraggedTypes()
        pill.wantsLayer = true; pill.layer?.cornerRadius = 5
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); badge.textColor = .white; badge.alignment = .center
        badge.wantsLayer = true; badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor; badge.layer?.cornerRadius = 4
        [icon, mark, badge, pill, label].forEach(v.addSubview)
        imageView = icon; textField = label; view = v
    }

    func show(_ i: FileItem, _ m: ViewMode, git: GitMark?, cut: Bool) {
        mode = m
        let thumb = Artwork.thumbnail(i); photo = thumb != nil; shown = i.path
        icon.image = thumb ?? Artwork.icon(i)
        Artwork.load(i) { [weak self] _ in if let self, self.shown == i.path { self.show(i, m, git: git, cut: cut) } }
        icon.alphaValue = i.isHidden || cut || git == .ignored ? 0.5 : 1
        let size: CGFloat = if case .inside = git { m == .small ? 8 : 14 } else { m == .small ? 12 : 22 }
        mark.image = git?.image(size, ring: m == .small ? 1.5 : 2); mark.isHidden = mark.image == nil; mark.cell?.setAccessibilityElement(false); icon.cell?.setAccessibilityElement(false)
        icon.layer?.cornerRadius = photo ? (m == .large ? 7 : m == .medium ? 5 : 3) : 0
        label.stringValue = i.name; label.toolTip = i.name
        label.font = .systemFont(ofSize: m == .medium ? 12 : 13)
        label.alignment = m == .small ? .left : .center
        label.lineBreakMode = .byTruncatingMiddle
        badge.stringValue = i.details["Duration"] ?? ""; badge.isHidden = m != .large || i.kind != .movie || badge.stringValue.isEmpty
        view.setAccessibilityElement(true); view.setAccessibilityRole(.cell); view.setAccessibilityLabel("\(i.name), \(i.kindName)" + (git.map { ", \($0.title)" } ?? ""))
        view.needsLayout = true; restyle()
    }
    override var isSelected: Bool { didSet { view.setAccessibilitySelected(isSelected); restyle() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { restyle() } }

    func restyle() {
        let on = isSelected || highlightState == .forSelection, drop = highlightState == .asDropTarget
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = on || drop ? NSColor.controlAccentColor.withAlphaComponent(drop ? 0.28 : 0.15).cgColor : nil
            pill.layer?.backgroundColor = on && mode != .small ? NSColor.selectedContentBackgroundColor.cgColor : nil
        }
        if !label.isEditable { label.textColor = on && mode != .small ? .alternateSelectedControlTextColor : .labelColor }
    }

    private func arrange() {
        let b = view.bounds, lh = label.intrinsicContentSize.height
        if mode == .small {
            icon.frame = NSRect(x: 8, y: (b.height - 24) / 2, width: 26, height: 24)
            placeMark(NSPoint(x: icon.frame.minX - 3, y: icon.frame.minY - 3))
            label.frame = NSRect(x: 41, y: (b.height - lh) / 2, width: b.width - 48, height: lh); pill.frame = .zero; return
        }
        let textWidth = min(b.width - 10, ceil(label.intrinsicContentSize.width) + 4)
        label.frame = NSRect(x: (b.width - textWidth) / 2, y: 10, width: textWidth, height: lh)
        pill.frame = label.frame.insetBy(dx: -4, dy: -1.5)
        let box = NSRect(x: 8, y: lh + 20, width: b.width - 16, height: b.height - lh - 28)
        if photo, let s = icon.image?.size, s.width > 0 {
            let k = min(box.width / s.width, box.height / s.height), w = s.width * k, h = s.height * k
            icon.frame = NSRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
        } else {
            let side = min(box.width, box.height, mode == .large ? 112 : 72)
            icon.frame = NSRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        }
        placeMark(NSPoint(x: icon.frame.minX + (photo ? -4 : icon.frame.width * 0.08), y: icon.frame.minY - (photo ? 4 : 0)))
        let bw = badge.intrinsicContentSize.width + 8
        badge.frame = NSRect(x: icon.frame.maxX - bw - 6, y: icon.frame.minY + 6, width: bw, height: 16)
    }
    private func placeMark(_ p: NSPoint) { if let s = mark.image?.size { mark.frame = NSRect(origin: p, size: s) } }
    private final class LayoutView: NSView {
        weak var owner: GridItem?
        override func layout() { super.layout(); owner?.arrange() }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); owner?.restyle() }
    }
}
