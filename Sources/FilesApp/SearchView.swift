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
    /// Set when the question changes, until the new answer is there and the list has gone to its top.
    @State private var goToTop = false
    /// Whether the list is at its top. New files then come into view, and otherwise the list stays where someone scrolled it.
    @State private var atTop = true
    private var home: String { AppState.shared.source.home }

    var body: some View {
        VStack(spacing: 0) {
            // The search is typed in the bar at the top. The chips here are another view of the same query.
            filters.padding(.horizontal, 18).padding(.vertical, 11)
            Divider()
            results
        }
        .background(Color(nsColor: .controlBackgroundColor))
        // A search from the bar hands the keyboard to the results, so the arrow keys move through them.
        .onChange(of: model.searchFocus) { _, _ in listFocus = true }
        // The newest files stay current while they show, and catch up when the page comes back.
        .onAppear { search.refresh() }
        .onChange(of: AppState.shared.recents.version) { _, _ in search.refresh() }
        .onChange(of: search.running) { _, on in if !on { search.refresh() } }
    }

    /// The chips wrap onto more lines when the column is narrow, so none are cut off and the row never pushes the
    /// column wider than its place in the window (which used to cover the sidebar and its divider).
    private var filters: some View {
        HStack(alignment: .top, spacing: 12) {
            ChipFlow(spacing: 6, lineSpacing: 6) { chips }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                // A search that's already saved says so, and offers to rename or remove it, instead of saving a copy.
                if let saved = AppState.shared.savedSearch(for: search.query) {
                    MenuChip("Saved", help: "Saved as \u{201C}\(saved.name)\u{201D}", symbol: "bookmark.fill", on: true) {
                        Text("Saved as \u{201C}\(saved.name)\u{201D}")
                        Button("Rename\u{2026}") { SearchSharing(model: model).rename(saved) }
                        Button("Remove Saved Search") { SearchSharing(model: model).remove(saved) }
                    }
                } else {
                    Button("Save search") { SearchSharing(model: model).save(search.query, name: shown(search.query)) }.buttonStyle(.plain).foregroundStyle(Color.accentText).disabled(search.query.isEmpty).opacity(search.query.isEmpty ? 0.4 : 1).fixedSize()
                }
                if !search.query.isEmpty { MenuChip("Share", help: "Copy or export this search", symbol: "square.and.arrow.up", on: false) { shareMenu } }
            }
            .frame(height: 26)
        }
        .font(.system(size: 12))
    }
    private var isRecents: Bool { search.query.isRecents(home: home) }
    @ViewBuilder private var chips: some View {
        if isRecents { recentChips } else { searchChips }
        MenuChip("Filter", help: "Add a filter", symbol: "plus", on: false) {
            Menu("Date modified") { ages }
            Menu("Kind") { kinds }
            Menu("Size") { sizes }
            if !isRecents { Menu("Newest first") { sorts } }
        }
    }
    /// Recents has one question: changed or made. What words match doesn't matter until there are some.
    @ViewBuilder private var recentChips: some View {
        ForEach(SearchQuery.Sort.allCases, id: \.self) { s in
            Chip(s.label, on: search.query.sort == s, help: s == .modified ? "Show the files changed last" : "Show the files made last") { AppState.shared.settings.recentSort = s; search.query.sort = s }
        }
        if search.query.kinds.isEmpty { MenuChip("All kinds", help: "Kind", on: false) { kinds } }
        filterChips
    }
    private var sorts: some View { ForEach(SearchQuery.Sort.allCases, id: \.self) { s in Button(s.label) { search.query.sort = s } } }
    @ViewBuilder private var searchChips: some View {
        MenuChip(scopeLabel, help: "Where to search", on: true) {
            let spots = [tab.path, home, "/"]
            ForEach(Array(Set(spots + [search.query.folder])).sorted(), id: \.self) { p in Button("\(AppState.shared.displayName(p))  (\(PathInput.abbreviate(p, home: home)))") { searchIn(p) } }
            Button("This Git repository") { var q = search.query; q.folder = tab.path; q.scope = .repo; search.query = q }
            Button("Everywhere") { var q = search.query; q.folder = tab.path; q.scope = .everywhere; search.query = q }
            Divider()
            ForEach(AppState.shared.locations.filter { $0.path != "/" }) { l in Button(l.name) { searchIn(l.path) } }
        }
        MenuChip(search.query.target.label, help: "What to search", on: true) { ForEach(SearchQuery.Target.allCases, id: \.self) { t in Button(t.label) { search.query.target = t } } }
        if let s = search.query.sort { MenuChip(s.label, help: "Newest first", on: true, remove: { search.query.sort = nil }) { sorts } }
        filterChips
        Chip("Aa", on: search.query.matchCase, help: "Match case") { search.query.matchCase.toggle() }
        Chip(".* Regex", on: search.query.regex, help: regexHelp) { search.query.regex.toggle() }
            .disabled(!regexAllowed).opacity(regexAllowed ? 1 : 0.4)
        Chip(search.query.includeHidden ? "Dot files included" : "Dot files skipped", on: search.query.includeHidden, help: "Include or skip dot files and folders") { search.query.includeHidden.toggle() }
    }
    @ViewBuilder private var filterChips: some View {
        if let m = search.query.modified {
            MenuChip(m.label(), help: "Date modified", on: true, remove: { search.query.modified = nil }) { ages }
        }
        if !search.query.kinds.isEmpty {
            let label = FileKind.allCases.filter(search.query.kinds.contains).map(Self.kindLabel).joined(separator: ", ")
            MenuChip(label, help: "Kind", on: true, remove: { search.query.kinds = [] }) { kinds }
        }
        if let m = search.query.size { MenuChip(m.label, help: "Size", on: true, remove: { search.query.size = nil }) { sizes } }
    }
    private static let datePresets: [DateFilter] = DateKeyword.allCases.map { .keyword($0) } + [.age(.less, 7, .day), .age(.less, 30, .day), .age(.less, 1, .year)]
    private var ages: some View { ForEach(Self.datePresets, id: \.self) { d in Button(d.label()) { search.query.modified = d } } }
    private var kinds: some View { ForEach(FileKind.allCases.filter { $0 != .other }, id: \.self) { k in Button(Self.kindLabel(k)) { search.query.kinds = [k] } } }
    private var sizes: some View { ForEach([1_000_000, 10_000_000, 100_000_000, 1_000_000_000] as [Int64], id: \.self) { n in Button("Over \(Format.size(n))") { search.query.size = .compare(.greaterOrEqual, n) } } }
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
    /// The newest files are in the order they came.
    private var ordered: [SearchHit] { search.query.sort != nil ? search.hits : SearchHit.ranked(search.hits, words: search.query.nameWords) }

    @ViewBuilder private var results: some View {
        if let e = search.error { message("exclamationmark.triangle", e) }
        else if search.query.isEmpty { message("magnifyingglass", "Type to search names and the text inside files.") }
        else if search.hits.isEmpty, isRecents, AppState.shared.recents.reading != nil { message("clock", "Reading your folders for the first time. Your newest files will show up here.") }
        else if search.hits.isEmpty, !search.running {
            VStack(spacing: 14) {
                let root = search.query.root
                message("magnifyingglass", "Nothing in \(AppState.shared.displayName(root)) matches.").frame(maxHeight: 90)
                if let wider = root == "/" ? nil : root.hasPrefix(home + "/") ? home : "/" { Button("Search \(AppState.shared.displayName(wider)) instead") { searchIn(wider) } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        else {
            let all = ordered, names = all.filter { $0.place == .name }, inside = all.filter { $0.place == .contents }
            ScrollViewReader { scroller in List(selection: $tab.selection) {
                if let sort = search.query.sort {
                    ForEach(SearchHit.byAge(all, sort)) { g in
                        Section(g.title) { ForEach(g.hits) { h in
                            Group { if h.place == .name { NameRow(hit: h, home: home, sort: sort) } else { TextRow(hit: h, home: home, sort: sort) } }.tag(h.id).onDrag(provider(h))
                        } }
                    }
                }
                else if !names.isEmpty { Section(search.query.terms.contains { !$0.excluded } ? "Name matches" : "Files") { ForEach(names) { NameRow(hit: $0, home: home).tag($0.id).onDrag(provider($0)) } } }
                if search.query.sort == nil, !inside.isEmpty { Section("Inside files") { ForEach(inside) { TextRow(hit: $0, home: home).tag($0.id).onDrag(provider($0)) } } }
            }
            .focused($listFocus).listStyle(.inset).scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in menu(ids) } primaryAction: { _ in FileActions(model: model).open(tab.selectedItems) }
            .onKeyPress(keys: [.space, .delete, .deleteForward, .escape]) { k in
                let a = FileActions(model: model)
                switch k.key { case .space: a.quickLook(); case .escape: if QuickLook.isOpen { QuickLook.close() } else { model.findInBar() }; default: a.trash() }
                return .handled
            }
            // A list keeps the row at its top in place when rows come in above it, which would hide the newest files.
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 2 } action: { _, top in atTop = top }
            .onChange(of: search.query) { _, _ in if search.query.sort != nil { goToTop = true } }
            .onChange(of: all.first?.id) { _, first in if search.query.sort != nil, atTop || goToTop { show(first, scroller) } }
            .onChange(of: search.running) { _, on in if !on, goToTop { goToTop = false; show(all.first?.id, scroller) } }
            }
        }
    }
    /// Once the list has its new rows.
    private func show(_ id: String?, _ scroller: ScrollViewProxy) { if let id { DispatchQueue.main.async { scroller.scrollTo(id, anchor: .bottom); scroller.scrollTo(id, anchor: .top) } } }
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
            Button(FileActions.copyPathTitle(ids.count)) { act { a.copyPath() } }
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
    var sort = SearchQuery.Sort.modified
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Artwork.best(hit.item)).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(highlighted(hit.pieces)).lineLimit(1)
                Text(PathInput.abbreviate(hit.item.parent, home: home)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if hit.item.size != nil { Text(Format.size(of: hit.item, folderSizes: true)).foregroundStyle(.secondary) }
            Text(Format.date(sort.date(of: hit.item))).foregroundStyle(.secondary).lineLimit(1).frame(width: 130, alignment: .trailing)
        }.font(.system(size: 13)).monospacedDigit().frame(height: 40)
    }
}
private struct TextRow: View {
    let hit: SearchHit, home: String
    var sort = SearchQuery.Sort.modified
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: Artwork.best(hit.item)).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(hit.item.name).lineLimit(1)
                    Text(PathInput.abbreviate(hit.item.parent, home: home)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.date(sort.date(of: hit.item))).foregroundStyle(.secondary).fixedSize()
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
        content.font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on ? Color.accentText : .primary).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 26).background(on ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.06), in: .capsule).contentShape(Capsule())
    }
}

/// Lays chips out left to right and starts a new line when the next one doesn't fit, like words in a paragraph.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6, lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (frames, size) = arrange(subviews, width: proposal.width)
        return frames.isEmpty ? .zero : CGSize(width: proposal.width.map { min($0, size.width) } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (frames, _) = arrange(subviews, width: bounds.width)
        for (v, f) in zip(subviews, frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    /// Each chip's frame, and the size of them all. No width (or infinity) means one line.
    private func arrange(_ subviews: Subviews, width: CGFloat?) -> ([CGRect], CGSize) {
        let limit = width ?? .infinity
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > limit { x = 0; y += line + lineSpacing; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}
