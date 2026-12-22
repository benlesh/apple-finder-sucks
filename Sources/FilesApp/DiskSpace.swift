// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import Observation
import StateMachine
import SwiftUI

/// Disk Space: what is taking room in a folder or drive, folder by folder, and its largest files, with a way to move them to the Trash.
/// One window per folder measured. File > Disk Space, or right-click a folder or a drive.
@MainActor enum DiskSpaceWindow {
    private static var open: [String: NSWindow] = [:]
    private(set) static var models: [String: DiskSpaceModel] = [:]

    @discardableResult static func show(_ path: String) -> NSWindow {
        if let w = open[path] { w.makeKeyAndOrderFront(nil); return w }
        let model = DiskSpaceModel(root: path)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 580), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Disk Space: \(AppState.shared.displayName(path))"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 600, height: 380)
        w.contentView = NSHostingView(rootView: DiskSpaceView(model: model))
        model.window = w
        model.closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { model.close(); open[path] = nil; models[path] = nil }
        }
        if let f = BrowserWindowController.front?.window?.frame { w.setFrameTopLeftPoint(NSPoint(x: f.minX + 60, y: f.maxY - 60)) } else { w.center() }
        w.makeKeyAndOrderFront(nil)
        open[path] = w; models[path] = model
        return w
    }

    /// The folder File > Disk Space measures: the one folder selected, or else the folder showing.
    static func target(_ tab: BrowserTab) -> String {
        let s = tab.selectedItems
        return s.count == 1 && s[0].isDirectory ? s[0].path : tab.path
    }
}

/// The window's measure and what it shows. The machine decides; this measures, reads the tree and moves things to the Trash.
@MainActor @Observable final class DiskSpaceModel {
    let root: String
    let machine: SpaceMachine.Runner
    private(set) var listing: SpaceTree.Listing?
    /// The folder showing, with its totals.
    private(set) var current: SpaceTree.Row?
    private(set) var largest: [SpaceTree.Row] = []
    private(set) var totalBytes: Int64 = 0
    private(set) var totalFiles = 0
    private(set) var unreadable: [String] = []
    private(set) var free: Int64?
    /// App data folders left out because macOS would ask about each app's data without Full Disk Access.
    private(set) var leftOut: [String] = []
    var selection: Set<String> = []

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var closing: (any NSObjectProtocol)?
    @ObservationIgnored private var tree: SpaceTree
    @ObservationIgnored private var seen = -1
    @ObservationIgnored private var ticker: Task<Void, Never>?
    private var app: AppState { .shared }

    init(root: String) {
        self.root = root
        tree = SpaceTree(root: root)
        machine = .init(SpaceMachine.machine, context: .init(root: root))
        machine.start { [weak self] e, send in self?.perform(e, send) }
        // Reads the tree a few times a second while it fills. Cheap when nothing changed.
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { guard let self else { return }; self.refresh() }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        Task { [weak self, source = app.source] in let f = await source.freeSpace(root); self?.free = f }
    }

    func close() {
        ticker?.cancel(); ticker = nil
        if machine.state == .measuring { machine.send(.stop) }
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
    }

    // MARK: What the window shows
    var context: SpaceMachine.Context { machine.context }
    var state: SpaceMachine.State { machine.state }
    var folder: String { context.folder }
    var view: SpaceMachine.View {
        get { context.view }
        set { machine.send(.view(newValue)); refresh(force: true) }
    }
    var canGoBack: Bool { !context.back.isEmpty }
    var rows: [SpaceTree.Row] { view == .folders ? listing?.rows ?? [] : largest }
    var selectedRows: [SpaceTree.Row] { rows.filter { selection.contains($0.path) } }
    /// The folders from what was measured down to the one showing, for the path at the top.
    var crumbs: [(name: String, path: String)] {
        var out = [(name: app.displayName(root), path: root)], p = root
        let rest = folder == root ? "" : String(folder.dropFirst(root == "/" ? 1 : root.count + 1))
        for part in rest.split(separator: "/") { p = (p as NSString).appendingPathComponent(String(part)); out.append((name: String(part), path: p)) }
        return out
    }
    func short(_ path: String) -> String { PathInput.abbreviate(path, home: app.source.home) }
    /// Where a largest file is, from the folder showing.
    func place(_ row: SpaceTree.Row) -> String {
        let p = row.parent
        if p == folder { return "Here" }
        return p.hasPrefix(folder == "/" ? "/" : folder + "/") ? String(p.dropFirst(folder == "/" ? 1 : folder.count + 1)) : short(p)
    }

    /// Reads the tree again when it changed, or when what is showing changed.
    func refresh(force: Bool = false) {
        let v = tree.version
        guard force || v != seen else { return }
        seen = v
        let f = folder
        listing = tree.listing(f)
        current = tree.folderRow(f)
        largest = view == .largest ? tree.largest(under: f) : []
        totalBytes = tree.bytes; totalFiles = tree.files; unreadable = tree.unreadable
        let shown = Set(rows.map(\.path))
        if !selection.isSubset(of: shown) { selection.formIntersection(shown) }
    }

    // MARK: Going places
    func open(_ row: SpaceTree.Row) {
        guard !row.isFolder else { go(row.path); return }
        guard view == .largest else { return }
        // A largest file, shown among the things next to it.
        if row.parent == folder { machine.send(.view(.folders)) } else { machine.send(.open(row.parent)) }
        selection = [row.path]; refresh(force: true)
    }
    func go(_ path: String) { machine.send(.open(path)); selection = []; refresh(force: true) }
    func goBack() { machine.send(.back); selection = []; refresh(force: true) }
    func again() { machine.send(.again) }
    func stop() { machine.send(.stop); refresh(force: true) }

    /// Opens the item's folder in a browser window, with the item selected.
    func showInFolder(_ row: SpaceTree.Row) {
        if let c = BrowserWindowController.front { c.model.newTab(row.parent, select: row.path); c.window?.makeKeyAndOrderFront(nil) }
        else { BrowserWindowController.open(tabs: [BrowserTab(path: row.parent, select: row.path)]) }
    }

    // MARK: Measuring
    private func perform(_ e: SpaceMachine.Effect, _ send: @escaping SpaceMachine.Runner.Send) -> (() -> Void)? {
        switch e {
        case .measure(let root):
            let tree = SpaceTree(root: root), source = app.source, skipping = skipped(root)
            self.tree = tree; seen = -1; selection = []
            refresh()
            let work = Task.detached(priority: .utility) { () -> String? in
                do {
                    for try await batch in source.measure(root, skipping: skipping) { tree.add(batch) }
                    return nil
                } catch is CancellationError { return nil } catch { return error.localizedDescription }
            }
            let stop = job { [weak self] in
                let failure = await work.value
                guard !Task.isCancelled else { return }
                self?.refresh(force: true)
                if let failure { send(.failed(failure)) } else { send(.finished) }
            }
            return { work.cancel(); stop() }
        }
    }

    /// Without Full Disk Access, reading another app's data makes macOS ask about each app, so those folders are left out and said so.
    private func skipped(_ root: String) -> Set<String> {
        var s = SpaceTree.skipped(measuring: root)
        let lib = app.source.home + "/Library"
        let protected = [lib + "/Containers", lib + "/Group Containers"].filter { $0 != root && !root.hasPrefix($0 + "/") && $0.hasPrefix(root == "/" ? "/" : root + "/") }
        leftOut = !app.source.isSample && !FolderAccess.shared.fullDisk ? protected : []
        s.formUnion(leftOut)
        return s
    }

    // MARK: The Trash
    var canTrash: Bool { !selectedRows.isEmpty && selectedRows.allSatisfy { SpaceTree.mayTrash($0.path, home: app.source.home) } }
    var selectedBytes: Int64 { selectedRows.reduce(0) { $0 + $1.bytes } }

    func trash() {
        let rows = selectedRows
        guard !rows.isEmpty, let w = window else { return }
        guard canTrash else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = rows.count == 1 ? "Move \u{201C}\(rows[0].name)\u{201D} to the Trash?" : "Move \(rows.count.formatted()) items to the Trash?"
        a.informativeText = "This frees \(Format.size(rows.reduce(0) { $0 + $1.bytes })) once you empty the Trash. You can undo this with \u{2318}Z."
        if rows.count > 1 { a.accessoryView = list(rows) }
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        let paths = rows.map(\.path)
        attempt(asking: { answer in a.beginSheetModal(for: w) { answer($0 == .alertFirstButtonReturn) } }) { [weak self] in
            guard let self else { return }
            let source = self.app.source, tree = self.tree
            let moved = try await source.trash(paths)
            let gone = tree.remove(paths)
            self.selection = []; self.refresh(force: true)
            w.undoManager?.registerUndo(withTarget: self) { m in
                MainActor.assumeIsolated {
                    m.attempt {
                        try await source.restore(moved)
                        tree.putBack(gone); m.selection = Set(paths); m.refresh(force: true)
                    }
                }
            }
            w.undoManager?.setActionName("Move to Trash")
        }
    }

    private func list(_ rows: [SpaceTree.Row]) -> NSView {
        let v = NSHostingView(rootView: VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.prefix(5)) { r in
                HStack(spacing: 7) { Image(nsImage: Artwork.icon(r.item)).resizable().frame(width: 18, height: 18); Text(r.name).lineLimit(1); Spacer(minLength: 0); Text(Format.size(r.bytes)).foregroundStyle(.secondary) }
            }
            if rows.count > 5 { Text("and \((rows.count - 5).formatted()) more").foregroundStyle(.secondary) }
        }.font(.system(size: 12)).padding(10).frame(width: 260, alignment: .leading).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8)))
        v.frame.size = v.fittingSize
        return v
    }

    /// One change to files, through the same machine as the browser's: ask, do it, show what went wrong.
    private func attempt(asking ask: ((@escaping (Bool) -> Void) -> Void)? = nil, _ work: @escaping @MainActor () async throws -> Void) {
        let run = JobMachine.Runner(JobMachine.machine, context: .init())
        run.start { [weak self] e, send in
            _ = run
            switch e {
            case .ask: ask? { send($0 ? .yes : .no) }
            case .work: return job { do { try await work(); send(.worked) } catch { send(.failed(error.localizedDescription)) } }
            case .showError(let m):
                let a = NSAlert(); a.alertStyle = .warning; a.messageText = "That didn\u{2019}t work"; a.informativeText = m
                if let w = self?.window { a.beginSheetModal(for: w) { _ in send(.dismissed) } } else { send(.dismissed) }
            }
            return nil
        }
        run.send(.start(askFirst: ask != nil))
    }
}

extension SpaceTree.Row {
    /// Enough of a file item for its icon.
    var item: FileItem { FileItem(path: path, isDirectory: isFolder, size: bytes, modified: modified) }
}

// MARK: - The window's contents

struct DiskSpaceView: View {
    @Bindable var model: DiskSpaceModel

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            Divider()
            if let e = model.context.error, model.state == .failed {
                ContentUnavailableView("Couldn\u{2019}t measure this folder", systemImage: "exclamationmark.triangle", description: Text(e)).frame(maxHeight: .infinity)
            } else if model.view == .folders, model.listing == nil, model.state != .measuring {
                ContentUnavailableView("This folder is gone", systemImage: "folder.badge.questionmark", description: Text("It went to the Trash. Go back, or measure again.")).frame(maxHeight: .infinity)
            } else {
                table
            }
            Divider()
            footer.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(minWidth: 600, minHeight: 380)
    }

    // MARK: Header
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.canGoBack).help("Back").accessibilityLabel("Back")
                crumbs
                Spacer(minLength: 12)
                Picker("Show", selection: $model.view) {
                    Text("Folders").tag(SpaceMachine.View.folders)
                    Text("Largest Files").tag(SpaceMachine.View.largest)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 8) {
                Text(summary).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                if let f = model.free { Text("\(Format.size(f)) free on this drive").foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                status
            }
            if !notes.isEmpty {
                Label(notes, systemImage: "info.circle").font(.system(size: 11)).foregroundStyle(.secondary).help(model.unreadable.prefix(10).map { model.short($0) }.joined(separator: "\n"))
            }
        }
    }

    private var crumbs: some View {
        let all = model.crumbs
        return HStack(spacing: 2) {
            ForEach(Array(all.enumerated()), id: \.offset) { n, c in
                if n > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
                if n == all.count - 1 {
                    Text(c.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                } else {
                    Button(c.name) { model.go(c.path) }.buttonStyle(.plain).foregroundStyle(.secondary).lineLimit(1).help(model.short(c.path))
                }
            }
        }.truncationMode(.middle)
    }

    private var summary: String {
        let r = model.current
        let bytes = r?.bytes ?? model.totalBytes, files = r?.files ?? model.totalFiles
        return "\(Format.size(bytes)) in \(Format.count(files, "file"))"
    }

    private var notes: String {
        var out: [String] = []
        if !model.unreadable.isEmpty { out.append("\(Format.count(model.unreadable.count, "folder")) couldn\u{2019}t be read, so \(model.unreadable.count == 1 ? "it isn\u{2019}t" : "they aren\u{2019}t") counted.") }
        if !model.leftOut.isEmpty { out.append("Other apps\u{2019} data in Library isn\u{2019}t counted. Turn on Full Disk Access in Settings to include it.") }
        return out.joined(separator: " ")
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .measuring:
            ProgressView().controlSize(.small)
            Text("Measuring\u{2026}").foregroundStyle(.secondary)
            Button("Stop") { model.stop() }
        case .stopped:
            Text("Stopped part way").foregroundStyle(.secondary)
            Button("Measure Again") { model.again() }
        case .done, .failed:
            Button { model.again() } label: { Label("Measure Again", systemImage: "arrow.clockwise") }
        }
    }

    // MARK: List
    private var table: some View {
        let parentBytes = max(model.current?.bytes ?? 0, 1), folders = model.view == .folders
        let third: String = folders ? "Files" : "Where"
        return Table(model.rows, selection: $model.selection) {
            TableColumn("Name") { r in NameCell(row: r) }.width(min: 180, ideal: 300)
            TableColumn("Size") { r in SizeCell(bytes: r.bytes, fraction: folders ? Double(r.bytes) / Double(parentBytes) : nil) }.width(min: 110, ideal: 170)
            TableColumn(third) { r in Text(folders ? (r.isFolder ? r.files.formatted() : "") : model.place(r)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
                .width(min: 60, ideal: folders ? 80 : 220)
            TableColumn("Modified") { r in Text(r.modified == .distantPast ? "" : Format.date(r.modified)).foregroundStyle(.secondary) }.width(min: 90, ideal: 140)
        }
        .contextMenu(forSelectionType: String.self) { paths in
            let rows = model.rows.filter { paths.contains($0.path) }
            if rows.count == 1, rows[0].isFolder { Button("Open") { model.open(rows[0]) } }
            if rows.count == 1, !rows[0].isFolder, model.view == .largest { Button("Show Its Folder Here") { model.open(rows[0]) } }
            if rows.count == 1 { Button("Show in Browser") { model.showInFolder(rows[0]) } }
            if !rows.isEmpty {
                Divider()
                Button("Move to Trash") { model.selection = paths; model.trash() }.disabled(!rows.allSatisfy { SpaceTree.mayTrash($0.path, home: AppState.shared.source.home) })
            }
        } primaryAction: { paths in
            if let r = model.rows.first(where: { paths.contains($0.path) }) { model.open(r) }
        }
        .onDeleteCommand { model.trash() }
    }

    // MARK: Footer
    private var footer: some View {
        HStack(spacing: 10) {
            if let more = model.listing, model.view == .folders, more.more > 0 {
                Text("And \(Format.count(more.more, "smaller item")), \(Format.size(more.moreBytes))").foregroundStyle(.secondary)
            } else if model.view == .largest {
                Text(model.state == .measuring ? "The largest so far, anywhere in this folder" : "The \(model.rows.count.formatted()) largest files anywhere in this folder").foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !model.selection.isEmpty {
                Text("\(model.selection.count.formatted()) selected, \(Format.size(model.selectedBytes))").foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Show in Browser") { if let r = model.selectedRows.first { model.showInFolder(r) } }
                .disabled(model.selectedRows.count != 1)
            Button("Move to Trash\u{2026}") { model.trash() }
                .disabled(!model.canTrash)
                .help(model.selectedRows.isEmpty || model.canTrash ? "Moves the selected items to the Trash. You can undo it." : "macOS\u{2019}s own folders, the top of a drive and your Library folders can\u{2019}t be moved to the Trash here.")
        }.font(.system(size: 12))
    }
}

private struct NameCell: View {
    var row: SpaceTree.Row
    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: Artwork.icon(row.item)).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
            Text(row.name).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// The size, and in the folders list a bar for how much of the folder showing it takes.
private struct SizeCell: View {
    var bytes: Int64, fraction: Double?
    var body: some View {
        HStack(spacing: 8) {
            Text(Format.size(bytes)).monospacedDigit().frame(width: 72, alignment: .trailing)
            if let fraction { ShareBar(fraction: fraction) }
        }
    }
}

/// How much of the folder showing a row takes.
private struct ShareBar: View {
    var fraction: Double
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.quaternary)
            Capsule().fill(Color.accentColor.opacity(0.75)).frame(width: max(2, 70 * min(1, max(0, fraction))))
        }
        .frame(width: 70, height: 6)
        .accessibilityHidden(true)
    }
}
