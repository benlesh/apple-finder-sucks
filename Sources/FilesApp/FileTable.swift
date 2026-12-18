// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

/// The details list.
struct FileTable: NSViewRepresentable {
    var model: WindowModel
    var tab: BrowserTab

    func makeCoordinator() -> Coordinator { Coordinator(model, tab) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ v: NSScrollView, context: Context) {
        let app = AppState.shared
        context.coordinator.update(version: tab.version, selection: tab.selection, sort: tab.sort, naming: tab.naming.state,
                                   reveal: tab.reveal, git: tab.git.context.info, cut: app.clipboard.map { $0.cut ? Set($0.paths) : [] } ?? [])
    }

    enum Row { case group(String), item(FileItem) }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        let model: WindowModel, tab: BrowserTab
        private(set) var rows: [Row] = []
        private let table = TableView()
        private var version = -1, shownSelection: Set<String> = [], cut: Set<String> = [], sort: SortSpec?, git: GitInfo?
        private var syncing = false, oldName = ""
        lazy var clickRename = ClickToRename { [weak self] in self?.renameClicked($0) }

        init(_ m: WindowModel, _ t: BrowserTab) { model = m; tab = t }

        static let columns: [(SortField, String, CGFloat, CGFloat)] = [(.name, "Name", 340, 160), (.modified, "Modified", 142, 110), (.size, "Size", 80, 64), (.kind, "Kind", 120, 80)]

        /// Only shown in a repository.
        private static let gitColumn = NSUserInterfaceItemIdentifier("git")

        func makeView() -> NSScrollView {
            table.coordinator = self
            if tab.naming.state == .editing { tab.naming.send(.left) } // the view it was edited in is gone
            table.style = .inset
            table.rowHeight = 30
            table.intercellSpacing = NSSize(width: 14, height: 0)
            table.allowsMultipleSelection = true
            table.allowsColumnReordering = true
            table.columnAutoresizingStyle = .noColumnAutoresizing
            table.usesAlternatingRowBackgroundColors = false
            table.floatsGroupRows = false
            for (f, title, width, min) in Self.columns {
                let c = NSTableColumn(identifier: .init(f.rawValue))
                c.title = title; c.width = width; c.minWidth = min
                c.sortDescriptorPrototype = NSSortDescriptor(key: f.rawValue, ascending: f.startsAscending)
                if f == .size { c.headerCell.alignment = .right }
                table.addTableColumn(c)
                if f == .name {
                    let g = NSTableColumn(identifier: Self.gitColumn)
                    g.title = "Git"; g.width = 96; g.minWidth = 80; g.isHidden = true
                    table.addTableColumn(g)
                }
            }
            table.autosaveName = AppState.shared.persists ? "details" : nil
            table.autosaveTableColumns = AppState.shared.persists
            // A column layout saved before there was a Git column puts it last. Move it next to the name once, and leave it alone after that.
            if AppState.shared.persists, !UserDefaults.standard.bool(forKey: "gitColumnPlaced") {
                let git = table.column(withIdentifier: Self.gitColumn), name = table.column(withIdentifier: .init(SortField.name.rawValue))
                if git > name + 1 { table.moveColumn(git, toColumn: name + 1) }
                UserDefaults.standard.set(true, forKey: "gitColumnPlaced")
            }
            table.dataSource = self; table.delegate = self
            table.target = self; table.doubleAction = #selector(doubleClick)
            table.registerForDraggedTypes([.filePaths])
            table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: true)
            table.setDraggingSourceOperationMask(.copy, forLocal: false)
            table.setAccessibilityLabel("Files")
            let s = NSScrollView()
            s.documentView = table; s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true; s.drawsBackground = false
            table.backgroundColor = .clear
            s.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification, object: s.contentView)
            DispatchQueue.main.async { [table] in table.window?.makeFirstResponder(table) }
            return s
        }

        /// The name column takes whatever width the others leave.
        @objc private func fitColumns() {
            guard let clip = table.enclosingScrollView?.contentView, clip.bounds.width > 100, table.numberOfColumns > 0,
                  let name = table.tableColumns.first(where: { $0.identifier.rawValue == SortField.name.rawValue }) else { return }
            let shown = table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
            guard let first = shown.first, let last = shown.last else { return }
            let spare = clip.bounds.width - table.rect(ofColumn: first).minX - table.rect(ofColumn: last).maxX
            if abs(spare) >= 1 { name.width = max(name.minWidth, name.width + spare) }
        }

        func update(version v: Int, selection: Set<String>, sort s: SortSpec, naming: NameMachine.State, reveal: String?, git g: GitInfo?, cut c: Set<String>) {
            if naming == .editing { return } // a reload would throw away what is being typed; it happens when editing ends
            if sort != s {
                sort = s; syncing = true
                table.sortDescriptors = s.levels.map { NSSortDescriptor(key: $0.field.rawValue, ascending: $0.ascending) }
                syncing = false
            }
            var reload = cut != c || git?.marks != g?.marks || git?.everything != g?.everything
            cut = c; git = g
            // Checked every time: the saved column layout can bring the column back on its own.
            if let col = table.tableColumn(withIdentifier: Self.gitColumn), col.isHidden != (g == nil) { col.isHidden = g == nil; fitColumns() }
            if version != v {
                version = v; reload = true
                rows = tab.sections.flatMap { s in (s.title.map { [Row.group($0)] } ?? []) + s.items.map(Row.item) }
            }
            if reload { syncing = true; table.reloadData(); syncing = false }
            if reload || shownSelection != selection { applySelection(selection) }
            if let reveal, let i = index(of: reveal) {
                table.scrollRowToVisible(i)
                DispatchQueue.main.async { [tab] in tab.folder.send(.revealed(reveal)) }
            }
            if naming == .waitingForRow { DispatchQueue.main.async { self.beginRename() } }
        }

        private func index(of path: String) -> Int? { rows.firstIndex { if case .item(let i) = $0 { i.path == path } else { false } } }
        private func applySelection(_ s: Set<String>) {
            shownSelection = s; syncing = true
            var set = IndexSet()
            if !s.isEmpty { for (n, r) in rows.enumerated() { if case .item(let i) = r, s.contains(i.path) { set.insert(n) } } }
            table.selectRowIndexes(set, byExtendingSelection: false)
            syncing = false
        }

        /// The file whose name a press is on, when that file is already the only one selected.
        func nameUnder(_ e: NSEvent) -> String? {
            guard ClickToRename.plainClick(e, in: table), tab.naming.state == .idle else { return nil }
            let at = table.convert(e.locationInWindow, from: nil), row = table.row(at: at), col = table.column(at: at)
            guard row >= 0, row < rows.count, col >= 0, table.tableColumns[col].identifier.rawValue == SortField.name.rawValue,
                  case .item(let i) = rows[row], tab.selection == [i.path],
                  let cell = table.view(atColumn: col, row: row, makeIfNecessary: false) as? Cell,
                  cell.label.isOnText(table.convert(at, to: cell.label)) else { return nil }
            return i.path
        }
        private func renameClicked(_ path: String) {
            guard tab.selection == [path], tab.naming.state == .idle, model.tab === tab, table.window?.isKeyWindow == true else { return }
            FileActions(model: model).beginRename()
        }

        @objc private func doubleClick() {
            guard table.clickedRow >= 0, case .item = rows[table.clickedRow] else { return }
            FileActions(model: model).open(tab.selectedItems)
        }
        func rightClicked(row: Int) -> NSMenu {
            if row >= 0, case .item(let i) = rows[row] {
                if !tab.selection.contains(i.path) { tab.selection = [i.path]; applySelection([i.path]) }
                return ContextMenu(model).build(hasSelection: true)
            }
            tab.selection = []; applySelection([])
            return ContextMenu(model).build(hasSelection: false)
        }

        // MARK: Data
        func numberOfRows(in t: NSTableView) -> Int { rows.count }
        func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool { if case .group = rows[row] { true } else { false } }
        func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { if case .item = rows[row] { true } else { false } }
        func tableView(_ t: NSTableView, typeSelectStringFor c: NSTableColumn?, row: Int) -> String? { if case .item(let i) = rows[row] { i.name } else { nil } }
        func tableViewSelectionDidChange(_ n: Notification) {
            guard !syncing else { return }
            let s = Set(table.selectedRowIndexes.compactMap { if case .item(let i) = rows[$0] { i.path } else { nil } })
            shownSelection = s; tab.selection = s
        }
        func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !syncing, let d = t.sortDescriptors.first, let f = d.key.flatMap(SortField.init) else { return }
            var s = tab.sort; s.clicked(f); sort = nil; tab.sort = s
        }

        func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            switch rows[row] {
            case .group(let title):
                let id = NSUserInterfaceItemIdentifier("group")
                let l = t.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? { let l = NSTextField(labelWithString: ""); l.identifier = id; return l }()
                l.stringValue = title; l.font = .systemFont(ofSize: 11, weight: .semibold); l.textColor = .secondaryLabelColor
                return l
            case .item(let item):
                if let column, column.identifier == Self.gitColumn {
                    let cell = t.makeView(withIdentifier: column.identifier, owner: nil) as? GitCell ?? GitCell(id: column.identifier)
                    cell.mark = git?.mark(item.name)
                    return cell
                }
                guard let column, let f = SortField(rawValue: column.identifier.rawValue) else { return nil }
                let cell = t.makeView(withIdentifier: column.identifier, owner: nil) as? Cell ?? Cell(field: f, id: column.identifier, delegate: self)
                cell.show(item, f, folderSizes: tab.sort.folderSizes, faded: cut.contains(item.path) || git?.mark(item.name) == .ignored)
                return cell
            }
        }

        final class GitCell: NSTableCellView {
            private let label = NSTextField(labelWithString: ""), icon = NSImageView()
            var mark: GitMark? { didSet { restyle() } }
            override var backgroundStyle: NSView.BackgroundStyle { didSet { restyle() } }
            init(id: NSUserInterfaceItemIdentifier) {
                super.init(frame: .zero)
                identifier = id; label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular); label.lineBreakMode = .byTruncatingTail
                icon.cell?.setAccessibilityElement(false); label.allowsExpansionToolTips = true
                let row = NSStackView(views: [icon, label]); row.spacing = 6; row.translatesAutoresizingMaskIntoConstraints = false
                addSubview(row)
                NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor), row.centerYAnchor.constraint(equalTo: centerYAnchor)])
            }
            required init?(coder: NSCoder) { fatalError() }
            private func restyle() {
                let on = backgroundStyle == .emphasized
                label.stringValue = mark?.title ?? ""
                label.textColor = on ? .alternateSelectedControlTextColor : mark?.color
                icon.image = mark?.image(14, selected: on); icon.isHidden = icon.image == nil
            }
        }

        final class Cell: NSTableCellView {
            let label = NSTextField(labelWithString: ""), icon = NSImageView()
            init(field: SortField, id: NSUserInterfaceItemIdentifier, delegate: NSTextFieldDelegate) {
                super.init(frame: .zero)
                identifier = id; textField = label
                label.font = field == .name ? .systemFont(ofSize: 13) : .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                label.textColor = field == .name ? .labelColor : .secondaryLabelColor
                label.lineBreakMode = field == .name ? .byTruncatingMiddle : .byTruncatingTail
                label.alignment = field == .size ? .right : .left
                label.allowsExpansionToolTips = true // the whole text, when it is cut off
                icon.cell?.setAccessibilityElement(false) // the name and kind say it
                label.translatesAutoresizingMaskIntoConstraints = false; icon.translatesAutoresizingMaskIntoConstraints = false
                addSubview(label)
                var lead = label.leadingAnchor.constraint(equalTo: leadingAnchor)
                if field == .name {
                    label.delegate = delegate
                    icon.imageScaling = .scaleProportionallyUpOrDown; icon.wantsLayer = true; icon.layer?.masksToBounds = true; icon.layer?.cornerRadius = 3
                    addSubview(icon)
                    NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), icon.centerYAnchor.constraint(equalTo: centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 22), icon.heightAnchor.constraint(equalToConstant: 20)])
                    lead = label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8)
                }
                NSLayoutConstraint.activate([lead, label.trailingAnchor.constraint(equalTo: trailingAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
            }
            required init?(coder: NSCoder) { fatalError() }
            private var shown = ""
            func show(_ i: FileItem, _ f: SortField, folderSizes: Bool, faded: Bool) {
                switch f {
                case .name: label.stringValue = i.name; icon.image = Artwork.best(i); shown = i.path
                    Artwork.load(i) { [weak self] in if self?.shown == i.path { self?.icon.image = $0 } }; icon.alphaValue = i.isHidden || faded ? 0.5 : 1
                case .modified: label.stringValue = Format.date(i.modified)
                case .created: label.stringValue = Format.date(i.created)
                case .size: label.stringValue = Format.size(of: i, folderSizes: folderSizes)
                case .kind: label.stringValue = i.kindName
                case .fileExtension: label.stringValue = i.fileExtension
                }
            }
        }

        // MARK: Renaming
        private func beginRename() {
            let path = tab.naming.context.path
            guard tab.naming.state == .waitingForRow, let row = index(of: path), let col = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == SortField.name.rawValue }) else { return }
            table.scrollRowToVisible(row)
            guard let cell = table.view(atColumn: col, row: row, makeIfNecessary: true) as? Cell else { return }
            oldName = cell.label.stringValue
            startEditing(cell.label)
            tab.naming.send(.shown(path))
        }
        func controlTextDidEndEditing(_ n: Notification) {
            guard let l = n.object as? NSTextField, l.isEditable else { return }
            let typed = l.stringValue
            finishEditing(l); l.stringValue = oldName // the list shows the new name once it is saved
            tab.naming.send(.finish(typed))
            DispatchQueue.main.async { [table] in table.window?.makeFirstResponder(table) }
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)), tab.naming.state == .editing { tab.naming.send(.cancel); textView.string = oldName; table.window?.makeFirstResponder(table); return true }
            return false
        }

        // MARK: Drag and drop
        func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard case .item(let i) = rows[row] else { return nil }
            return i.dragItem
        }
        private func target(_ row: Int, _ op: NSTableView.DropOperation) -> (String, Int)? {
            if op == .on, row >= 0, row < rows.count, case .item(let i) = rows[row], i.isDirectory { return (i.path, row) }
            return (tab.path, -1)
        }
        func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            guard let (folder, r) = target(row, op) else { return [] }
            t.setDropRow(r, dropOperation: .on)
            return dropOperation(info, into: folder)
        }
        func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
            guard let (folder, _) = target(row, op) else { return false }
            let o = FilesApp.dropOperation(info, into: folder); guard o != [] else { return false }
            FileActions(model: model).move(info.draggingPasteboard.filePaths, to: folder, copy: o == .copy)
            return true
        }
    }

    final class TableView: NSTableView {
        weak var coordinator: Coordinator?
        override func keyDown(with e: NSEvent) { coordinator?.clickRename.cancel(); if let c = coordinator, handleFileKey(e, c.model) { return }; super.keyDown(with: e) }
        override func mouseDown(with e: NSEvent) {
            // Asked before the table handles the press, while the selection is still what it was.
            coordinator?.clickRename.pressed(coordinator?.nameUnder(e))
            super.mouseDown(with: e)
            coordinator?.clickRename.afterPress()
        }
        override func mouseUp(with e: NSEvent) { super.mouseUp(with: e); coordinator?.clickRename.released() }
        override func rightMouseDown(with e: NSEvent) { coordinator?.clickRename.cancel(); super.rightMouseDown(with: e) }
        override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: any NSDraggingSource) -> NSDraggingSession {
            coordinator?.clickRename.cancel()
            return super.beginDraggingSession(with: items, event: event, source: source)
        }
        override func menu(for e: NSEvent) -> NSMenu? { coordinator?.rightClicked(row: row(at: convert(e.locationInWindow, from: nil))) }
    }
}

@MainActor func startEditing(_ l: NSTextField) {
    l.isEditable = true; l.isSelectable = true; l.drawsBackground = true; l.backgroundColor = .textBackgroundColor; l.textColor = .labelColor
    l.window?.makeFirstResponder(l)
    // Select the name but not the extension.
    let name = l.stringValue as NSString, ext = name.pathExtension
    l.currentEditor()?.selectedRange = NSRange(location: 0, length: ext.isEmpty || name.length == ext.count + 1 ? name.length : name.length - ext.count - 1)
}
@MainActor func finishEditing(_ l: NSTextField) { l.isEditable = false; l.isSelectable = false; l.drawsBackground = false }
