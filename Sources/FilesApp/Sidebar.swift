// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let filePaths = UTType(exportedAs: "com.benlesh.apple-finder-sucks.path")
    /// A favorite being reordered. Separate from files, so a slip never moves the folder itself.
    static let favorite = UTType(exportedAs: "com.benlesh.apple-finder-sucks.favorite")
}

struct Sidebar: View {
    let model: WindowModel
    @State private var insertAt: Int?
    @State private var dropOn: String?
    private var app: AppState { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                SideRow(icon: "clock", title: "Recents", tip: "Your newest files, by date modified or created (\u{21E7}\u{2318}F)", selected: model.tab.search?.query.isRecents(home: app.source.home) == true) {
                    model.showRecents(newTab: NSEvent.modifierFlags.contains(.command))
                } trailing: { EmptyView() }
                    .contextMenu { Button("Open in New Tab") { model.showRecents(newTab: true) } }
                Color.clear.frame(height: 6)

                header("Favorites") {
                    Button { app.addFavorite(model.tab.path); model.say("\(app.displayName(model.tab.path)) added to Favorites") } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("Add the current folder to Favorites").accessibilityLabel("Add the current folder to Favorites")
                }
                ForEach(Array(app.settings.favorites.enumerated()), id: \.element) { n, path in favorite(path, n) }
                Color.clear.frame(height: 10)
                    .overlay(alignment: .top) { if insertAt == app.settings.favorites.count { mark } }
                    .contentShape(Rectangle())
                    .onDrop(of: [.filePaths, .favorite], delegate: FavoriteDrop(model: model, index: app.settings.favorites.count, path: nil, insertAt: $insertAt, dropOn: $dropOn))

                header("Locations") { EmptyView() }
                ForEach(app.locations) { l in
                    SideRow(icon: icon(l), title: l.name, tip: l.path, selected: selected(l.path)) { open(l.path) } trailing: {
                        if l.canEject {
                            Button { eject(l) } label: { Image(systemName: "eject").font(.system(size: 11)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                                .buttonStyle(.plain).help("Eject \(l.name)").accessibilityLabel("Eject \(l.name)")
                        }
                    }
                    .fileDrop(model, into: l.path)
                    .contextMenu { Button("Open in New Tab") { model.newTab(l.path) }; Button("Copy Path") { FileActions(model: model).copyPaths([l.path]) }; Button("Disk Space\u{2026}") { DiskSpaceWindow.show(l.path) }; if l.canEject { Button("Eject") { eject(l) } } }
                }
                Color.clear.frame(height: 10)

                if !app.searches.isEmpty {
                    header("Saved searches") { EmptyView() }
                    ForEach(app.searches) { s in savedSearch(s) }
                    Color.clear.frame(height: 10)
                }
                SideRow(icon: "trash", title: "Trash", selected: selected(app.source.trashPath)) { open(app.source.trashPath) } trailing: { EmptyView() }
                    .onDrop(of: [.filePaths], delegate: TrashDrop(model: model))
                    .contextMenu { Button("Empty Trash\u{2026}") { FileActions(model: model).emptyTrash() } }
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
        }
        .scrollIndicators(.never)
        .background(SidebarMaterial())
    }

    /// A saved .afsearch file. Drags out as the file itself, so it can go to AirDrop, Mail or a project folder.
    private func savedSearch(_ s: SavedSearchEntry) -> some View {
        let q = app.query(of: s.file), share = SearchSharing(model: model)
        return SideRow(icon: "magnifyingglass", title: s.name, tip: s.file.query, selected: model.tab.search?.query == q) { model.startSearch(q) } trailing: { EmptyView() }
            .onDrag { NSItemProvider(contentsOf: s.url) ?? NSItemProvider() }
            .contextMenu {
                Button("Open in New Tab") { model.openSearchTab(q) }
                Button("Rename\u{2026}") { share.rename(s) }
                Button("Show in Folder") { model.tab.go(s.url.deletingLastPathComponent().path, select: s.url.path) }
                Divider()
                Button("Copy Link") { share.copyLink(q) }
                Button("Copy as fd Command") { share.copyFd(q) }
                Button("Copy as find Command") { share.copyFind(q) }
                Button("Export\u{2026}") { share.export(q, name: s.name) }
                Divider()
                Button("Remove Saved Search") { share.remove(s) }
            }
    }

    private func favorite(_ path: String, _ n: Int) -> some View {
        SideRow(icon: favoriteIcon(path), title: app.displayName(path), tip: PathInput.abbreviate(path, home: app.source.home), selected: selected(path), target: dropOn == path) { open(path) } trailing: { EmptyView() }
            .overlay(alignment: .top) { if insertAt == n { mark.offset(y: -1.5) } }
            .onDrag { let p = NSItemProvider(); p.registerDataRepresentation(forTypeIdentifier: UTType.favorite.identifier, visibility: .ownProcess) { $0(Data(path.utf8), nil); return nil }; return p }
            .onDrop(of: [.filePaths, .favorite], delegate: FavoriteDrop(model: model, index: n, path: path, insertAt: $insertAt, dropOn: $dropOn))
            .contextMenu {
                Button("Open in New Tab") { model.newTab(path) }
                Button("Copy Path") { FileActions(model: model).copyPaths([path]) }
                Button("Move Up") { app.addFavorite(path, at: n - 1) }.disabled(n == 0)
                Button("Move Down") { app.addFavorite(path, at: n + 2) }.disabled(n == app.settings.favorites.count - 1)
                Divider()
                Button("Remove from Favorites") { app.settings.favorites.removeAll { $0 == path } }
            }
    }
    private var mark: some View { Capsule().fill(Color.accentColor).frame(height: 2).padding(.horizontal, 6) }
    private func header<T: View>(_ s: String, @ViewBuilder _ trailing: () -> T) -> some View {
        HStack { Text(s).font(.system(size: 11, weight: .semibold)); Spacer(); trailing() }
            .foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 22).accessibilityAddTraits(.isHeader)
    }
    private func selected(_ p: String) -> Bool { model.tab.search == nil && model.tab.path == p }
    private func open(_ p: String) {
        if NSEvent.modifierFlags.contains(.command) { model.newTab(p) } else { model.tab.go(p) }
        model.focusFiles()
    }
    private func eject(_ l: Location) {
        Task {
            do {
                try await app.source.eject(l); await app.reloadLocations()
                for w in BrowserWindowController.all { for t in w.model.tabs where t.path == l.path || t.path.hasPrefix(l.path + "/") { t.go(app.source.home) } }
                model.say("\(l.name) ejected")
            } catch { model.say("\(l.name) couldn\u{2019}t be ejected. \(error.localizedDescription)") }
        }
    }
    private func icon(_ l: Location) -> String {
        switch l.kind { case .internalDisk: "internaldrive"; case .removable: "mediastick"; case .external: "externaldrive"; case .network: "server.rack"; case .cloud: l.name.contains("iCloud") ? "icloud" : "cloud" }
    }
    private func favoriteIcon(_ p: String) -> String {
        if p == app.source.home { return "house" }
        return ["Desktop": "menubar.dock.rectangle", "Documents": "doc", "Downloads": "arrow.down.circle", "Pictures": "photo", "Movies": "film", "Music": "music.note", "Applications": "square.grid.3x3"][(p as NSString).lastPathComponent] ?? "folder"
    }
}

struct SideRow<T: View>: View {
    let icon: String, title: String
    /// Hover text. Without it, the title, which may be cut off.
    var tip: String?
    let selected: Bool
    var target = false
    let action: () -> Void
    @ViewBuilder let trailing: () -> T
    @State private var hover = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Color.accentColor).frame(width: 20).accessibilityHidden(true)
            Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).accessibilityHidden(true)
            Spacer(minLength: 0)
            trailing().foregroundStyle(.secondary)
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: 28)
        .background(target ? Color.accentColor.opacity(0.25) : selected ? Color.primary.opacity(0.1) : hover ? Color.primary.opacity(0.04) : .clear, in: .rect(cornerRadius: 7))
        .contentShape(Rectangle()).onHover { hover = $0 }
        .onTapGesture(perform: action).help(tip ?? title)
        // Tab stops here when "Keyboard navigation" is on in System Settings, as it does for buttons.
        .focusable(interactions: .activate).onKeyPress(keys: [.space, .return]) { _ in action(); return .handled }
        .accessibilityElement(children: .contain).accessibilityLabel(title).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
    }
}

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .sidebar; v.blendingMode = .behindWindow; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: Drops

private let dragBoard = NSPasteboard(name: .drag)

/// The edges of a row insert a favorite there. The middle moves the files into that folder.
private struct FavoriteDrop: DropDelegate {
    let model: WindowModel, index: Int, path: String?
    @Binding var insertAt: Int?
    @Binding var dropOn: String?

    private func plan(_ info: DropInfo) -> (insert: Int?, into: String?) {
        let reorder = info.hasItemsConforming(to: [.favorite])
        guard let path else { return (index, nil) }
        if reorder { return (info.location.y < 14 ? index : index + 1, nil) }
        if info.location.y < 7 { return (index, nil) }
        if info.location.y > 21 { return (index + 1, nil) }
        return (nil, path)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let p = plan(info)
        insertAt = p.insert; dropOn = nil
        guard let into = p.into else { return DropProposal(operation: info.hasItemsConforming(to: [.favorite]) ? .move : .copy) }
        let op = dropOperation(dragBoard.filePaths, into: into, forceCopy: NSEvent.modifierFlags.contains(.option))
        if op == [] { return DropProposal(operation: .forbidden) }
        dropOn = into
        return DropProposal(operation: op == .copy ? .copy : .move)
    }
    func dropExited(info: DropInfo) { insertAt = nil; dropOn = nil }
    func performDrop(info: DropInfo) -> Bool {
        let p = plan(info); insertAt = nil; dropOn = nil
        if info.hasItemsConforming(to: [.favorite]) {
            guard let i = p.insert, let item = info.itemProviders(for: [.favorite]).first else { return false }
            item.loadDataRepresentation(forTypeIdentifier: UTType.favorite.identifier) { d, _ in
                if let d, let s = String(data: d, encoding: .utf8) { Task { @MainActor in AppState.shared.addFavorite(s, at: i) } }
            }
            return true
        }
        let paths = dragBoard.filePaths
        if let into = p.into {
            let op = dropOperation(paths, into: into, forceCopy: NSEvent.modifierFlags.contains(.option)); guard op != [] else { return false }
            FileActions(model: model).move(paths, to: into, copy: op == .copy); return true
        }
        guard let i = p.insert else { return false }
        Task {
            var at = i, added = false
            for path in paths { if await AppState.shared.source.item(path)?.isDirectory == true { AppState.shared.addFavorite(path, at: at); at += 1; added = true } }
            if !added { model.say("Only folders can be favorites.") }
        }
        return true
    }
}

private struct TrashDrop: DropDelegate {
    let model: WindowModel
    func performDrop(info: DropInfo) -> Bool { FileActions(model: model).trash(paths: dragBoard.filePaths); return true }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

private struct FolderDrop: DropDelegate {
    let model: WindowModel, folder: String
    @Binding var on: Bool
    private var op: NSDragOperation { dropOperation(dragBoard.filePaths, into: folder, forceCopy: NSEvent.modifierFlags.contains(.option)) }
    func dropUpdated(info: DropInfo) -> DropProposal? { on = op != []; return DropProposal(operation: op == [] ? .forbidden : op == .copy ? .copy : .move) }
    func dropExited(info: DropInfo) { on = false }
    func performDrop(info: DropInfo) -> Bool {
        on = false; let o = op; guard o != [] else { return false }
        FileActions(model: model).move(dragBoard.filePaths, to: folder, copy: o == .copy); return true
    }
}
private struct FileDropModifier: ViewModifier {
    let model: WindowModel, folder: String
    @State private var on = false
    func body(content: Content) -> some View {
        content.background(on ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 7))
            .onDrop(of: [.filePaths], delegate: FolderDrop(model: model, folder: folder, on: $on))
    }
}
extension View { func fileDrop(_ model: WindowModel, into folder: String) -> some View { modifier(FileDropModifier(model: model, folder: folder)) } }
