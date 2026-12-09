// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

struct SearchView: View {
    let model: WindowModel
    @Bindable var tab: BrowserTab
    @Bindable var search: SearchModel
    @FocusState private var listFocus: Bool
    /// The query as typed. It is parsed on every change, and only rewritten when the chips change the query.
    @State private var line = ""
    private var home: String { AppState.shared.source.home }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) { field; filters }.padding(.horizontal, 18).padding(.vertical, 13)
            Divider()
            results
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var field: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            CommandField(text: $line, onCommand: { sel in
                switch sel {
                case #selector(NSResponder.cancelOperation(_:)): model.leaveSearch()
                case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)): if let h = ordered.first { tab.selection = [h.id]; listFocus = true }
                default: return false
                }
                return true
            }, onEnd: {}, size: 15, label: "Search", placeholder: "Search names and contents, or try kind:pdf modified:thisweek", focus: model.searchFocus)
                .onAppear { line = shown(search.query) }
                .onChange(of: line) { _, new in let q = parsed(new); if q != search.query { search.query = q } }
                .onChange(of: search.query) { _, q in if parsed(line) != q { line = shown(q) } }
            if search.running { ProgressView().controlSize(.small).accessibilityLabel("Searching") }
            Chip("Aa", on: search.query.matchCase, help: "Match case") { search.query.matchCase.toggle() }
            Chip(".* Regex", on: search.query.regex, help: regexHelp) { search.query.regex.toggle() }
                .disabled(!regexAllowed).opacity(regexAllowed ? 1 : 0.4)
        }
        .padding(.horizontal, 12).frame(height: 38)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(search.error != nil ? Color.red : .accentColor, lineWidth: 1.5))
    }

    private var filters: some View {
        HStack(spacing: 6) {
            MenuChip(scopeLabel, help: "Where to search", on: true) {
                let spots = [tab.path, home, "/"]
                ForEach(Array(Set(spots + [search.query.folder])).sorted(), id: \.self) { p in Button("\(AppState.shared.displayName(p))  (\(PathInput.abbreviate(p, home: home)))") { searchIn(p) } }
                Button("This Git repository") { var q = search.query; q.folder = tab.path; q.scope = .repo; search.query = q }
                Button("Everywhere") { var q = search.query; q.folder = tab.path; q.scope = .everywhere; search.query = q }
                Divider()
                ForEach(AppState.shared.locations.filter { $0.path != "/" }) { l in Button(l.name) { searchIn(l.path) } }
            }
            MenuChip(search.query.target.label, help: "What to search", on: true) { ForEach(SearchQuery.Target.allCases, id: \.self) { t in Button(t.label) { search.query.target = t } } }
            if let m = search.query.modified {
                MenuChip(m.label(), help: "Date modified", on: true, remove: { search.query.modified = nil }) { ages }
            }
            if !search.query.kinds.isEmpty {
                let label = FileKind.allCases.filter(search.query.kinds.contains).map(Self.kindLabel).joined(separator: ", ")
                MenuChip(label, help: "Kind", on: true, remove: { search.query.kinds = [] }) { kinds }
            }
            if let m = search.query.size { MenuChip(m.label, help: "Size", on: true, remove: { search.query.size = nil }) { sizes } }
            Chip(search.query.includeHidden ? "Dot files included" : "Dot files skipped", on: search.query.includeHidden, help: "Include or skip dot files and folders") { search.query.includeHidden.toggle() }
            MenuChip("Filter", help: "Add a filter", symbol: "plus", on: false) {
                Menu("Date modified") { ages }
                Menu("Kind") { kinds }
                Menu("Size") { sizes }
            }
            Spacer(minLength: 0)
            Button("Save search") { SearchSharing(model: model).save(search.query, name: shown(search.query)) }.buttonStyle(.plain).foregroundStyle(Color.accentColor).disabled(search.query.isEmpty).opacity(search.query.isEmpty ? 0.4 : 1).fixedSize()
            if !search.query.isEmpty { MenuChip("Share", help: "Copy or export this search", symbol: "square.and.arrow.up", on: false) { shareMenu } }
        }
        .font(.system(size: 12))
    }
    private static let datePresets: [DateFilter] = DateKeyword.allCases.map { .keyword($0) } + [.age(.less, 7, .day), .age(.less, 30, .day), .age(.less, 1, .year)]
    private var ages: some View { ForEach(Self.datePresets, id: \.self) { d in Button(d.label()) { search.query.modified = d } } }
    private var kinds: some View { ForEach(FileKind.allCases.filter { $0 != .other }, id: \.self) { k in Button(Self.kindLabel(k)) { search.query.kinds = [k] } } }
    private var sizes: some View { ForEach([1_000_000, 10_000_000, 100_000_000, 1_000_000_000] as [Int64], id: \.self) { n in Button("Over \(Format.size(n))") { search.query.size = .compare(.greaterOrEqual, n) } } }
    private func parsed(_ s: String) -> SearchQuery { SearchQuery.parse(s, currentFolder: tab.path, home: home) }
    private func shown(_ q: SearchQuery) -> String { q.formatted(home: home, currentFolder: tab.path) }
    /// A regular expression matches names and contents both, so it can't be turned on while words are limited to one of them.
    private var regexAllowed: Bool { search.query.regex || search.query.target == .both }
    private var regexHelp: String { regexAllowed ? "Use a regular expression" : "Regular expressions search names and contents. Choose \u{201C}Names and contents\u{201D} first." }
    private func searchIn(_ folder: String) { var q = search.query; q.folder = folder; q.scope = .folder; search.query = q }
    private var scopeLabel: String {
        switch search.query.scope {
        case .folder: AppState.shared.displayName(search.query.folder)
        case .repo: "Repository: \(AppState.shared.displayName(search.query.root))"
        case .everywhere: "Everywhere"
        }
    }
    static func kindLabel(_ k: FileKind) -> String {
        switch k { case .folder: "Folders"; case .image: "Images"; case .movie: "Movies"; case .audio: "Audio"; case .pdf: "PDFs"; case .document: "Documents"; case .spreadsheet: "Spreadsheets"; case .code: "Code"; case .model: "3D models"; case .archive: "Archives"; case .diskImage: "Disk images"; case .other: "Other" }
    }
    @ViewBuilder private var shareMenu: some View {
        let share = SearchSharing(model: model), q = search.query
        Button("Copy Link") { share.copyLink(q) }
        Button("Copy as fd Command") { share.copyFd(q) }
        Button("Copy as find Command") { share.copyFind(q) }
        Divider()
        let name = shown(q)
        Button("Export Search\u{2026}") { share.export(q, name: name.isEmpty ? "Search" : name) }
        Button("Export Results as Text\u{2026}") { share.exportResults(ordered.map(\.item), as: .text, name: name.isEmpty ? "Results" : name) }.disabled(search.hits.isEmpty)
        Button("Export Results as CSV\u{2026}") { share.exportResults(ordered.map(\.item), as: .csv, name: name.isEmpty ? "Results" : name) }.disabled(search.hits.isEmpty)
    }

    /// Exact name matches first, then other names, then matches inside files.
    private var ordered: [SearchHit] { SearchHit.ranked(search.hits, words: search.query.nameWords) }

    @ViewBuilder private var results: some View {
        if let e = search.error { message("exclamationmark.triangle", e) }
        else if search.query.isEmpty { message("magnifyingglass", "Type to search names and the text inside files.") }
        else if search.hits.isEmpty, !search.running {
            VStack(spacing: 14) {
                let root = search.query.root
                message("magnifyingglass", "Nothing in \(AppState.shared.displayName(root)) matches.").frame(maxHeight: 90)
                if let wider = root == "/" ? nil : root.hasPrefix(home + "/") ? home : "/" { Button("Search \(AppState.shared.displayName(wider)) instead") { searchIn(wider) } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        else {
            let all = ordered, names = all.filter { $0.place == .name }, inside = all.filter { $0.place == .contents }
            List(selection: $tab.selection) {
                if !names.isEmpty { Section(search.query.terms.contains { !$0.excluded } ? "Name matches" : "Files") { ForEach(names) { NameRow(hit: $0, home: home).tag($0.id).onDrag(provider($0)) } } }
                if !inside.isEmpty { Section("Inside files") { ForEach(inside) { TextRow(hit: $0, home: home).tag($0.id).onDrag(provider($0)) } } }
            }
            .focused($listFocus).listStyle(.inset).scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in menu(ids) } primaryAction: { _ in FileActions(model: model).open(tab.selectedItems) }
            .onKeyPress(keys: [.space, .delete, .deleteForward, .escape]) { k in
                let a = FileActions(model: model)
                switch k.key { case .space: a.quickLook(); case .escape: if QuickLook.isOpen { QuickLook.close() } else { model.searchFocus += 1 }; default: a.trash() }
                return .handled
            }
        }
    }
    private func provider(_ h: SearchHit) -> () -> NSItemProvider {
        { let p = NSItemProvider(); p.registerDataRepresentation(forTypeIdentifier: "com.benlesh.apple-finder-sucks.path", visibility: .ownProcess) { $0(Data(h.item.path.utf8), nil); return nil }; return p }
    }
    @ViewBuilder private func menu(_ ids: Set<String>) -> some View {
        if !ids.isEmpty {
            let a = FileActions(model: model)
            // A right-click can land outside the selection, so act on what was clicked.
            let act: (@escaping () -> Void) -> Void = { run in tab.selection = ids; run() }
            Button("Open") { act { a.open(tab.selectedItems) } }
            if ids.count == 1 { Button("Show in Folder") { act { if let i = tab.selectedItems.first { a.showInFolder(i) } } } }
            Button("Open Terminal Here") { act { a.terminal() } }
            ForEach(AppState.shared.installedTools, id: \.self) { t in Button("Open \(t.title) Here") { act { a.open(t) } } }
            Divider()
            Button("Quick Look") { act { a.quickLook() } }
            Button("Get Info") { act { a.getInfo() } }
            Button("Copy Path") { act { a.copyPath() } }
            Divider()
            Button("Copy") { act { a.copy() } }
            if ids.count == 1, let i = search.hits.first(where: { ids.contains($0.id) })?.item, AppState.shared.source.isText(i) { Button("Copy Content") { act { a.copyContent(i) } } }
            if ids.count == 1 { Button("Rename\u{2026}") { act { a.beginRename() } } }
            Divider()
            Button("Move to Trash") { act { a.trash() } }
        }
    }
    private func message(_ symbol: String, _ s: String) -> some View {
        VStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 26, weight: .light)); Text(s).font(.system(size: 14)) }
            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Matched parts get a yellow background, like a highlighter.
@MainActor func highlighted(_ pieces: [SearchHit.Piece]) -> AttributedString {
    pieces.reduce(into: AttributedString()) { out, p in
        var a = AttributedString(p.text)
        if p.matched { a.backgroundColor = Color(red: 1, green: 0.88, blue: 0.54); a.foregroundColor = .black }
        out += a
    }
}

private struct NameRow: View {
    let hit: SearchHit, home: String
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Artwork.best(hit.item)).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(highlighted(hit.pieces)).lineLimit(1)
                Text(PathInput.abbreviate(hit.item.parent, home: home)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if hit.item.size != nil { Text(Format.size(of: hit.item, folderSizes: true)).foregroundStyle(.secondary) }
            Text(Format.date(hit.item.modified)).foregroundStyle(.secondary).lineLimit(1).frame(width: 130, alignment: .trailing)
        }.font(.system(size: 13)).monospacedDigit().frame(height: 40)
    }
}
private struct TextRow: View {
    let hit: SearchHit, home: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: Artwork.best(hit.item)).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(hit.item.name).lineLimit(1)
                    Text(PathInput.abbreviate(hit.item.parent, home: home)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.date(hit.item.modified)).foregroundStyle(.secondary).fixedSize()
                }
                Text(highlighted(hit.pieces)).font(.system(size: 12)).lineLimit(1)
            }
        }.font(.system(size: 13)).monospacedDigit().padding(.vertical, 4)
    }
}

struct Chip: View {
    let title: String, on: Bool, help: String, action: () -> Void
    init(_ t: String, on: Bool, help: String, action: @escaping () -> Void) { title = t; self.on = on; self.help = help; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).modifier(ChipStyle(on: on)) }.buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct MenuChip<M: View>: View {
    let title: String, help: String, symbol: String?, on: Bool, remove: (() -> Void)?, menu: () -> M
    init(_ t: String, help: String, symbol: String? = nil, on: Bool, remove: (() -> Void)? = nil, @ViewBuilder menu: @escaping () -> M) { title = t; self.help = help; self.symbol = symbol; self.on = on; self.remove = remove; self.menu = menu }
    var body: some View {
        HStack(spacing: 5) {
            Menu { menu() } label: {
                HStack(spacing: 5) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).accessibilityHidden(true) }
                    Text(title).accessibilityLabel("\(help): \(title)")
                    if symbol == nil, remove == nil { Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true) }
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(help)
            if let remove { Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }.buttonStyle(.plain).help("Remove this filter").accessibilityLabel("Remove filter \(title)") }
        }
        .modifier(ChipStyle(on: on))
    }
}
private struct ChipStyle: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on ? Color.accentColor : .primary).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 26).background(on ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.06), in: .capsule).contentShape(Capsule())
    }
}
