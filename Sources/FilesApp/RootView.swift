// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

struct RootView: View {
    @Bindable var model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                TabStrip(model: model).frame(height: TabStrip.height)
                Toolbar(model: model).frame(height: 47)
                Divider()
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .zIndex(2) // path suggestions hang down over the files
            HStack(spacing: 0) {
                Sidebar(model: model).frame(width: model.sidebarWidth)
                Splitter(title: "Sidebar width", width: $model.sidebarWidth, range: 160...340, direction: 1)
                content.frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .controlBackgroundColor))
                    .clipped() // nothing in the middle may spill over the sidebar or its divider
                if model.previewOpen {
                    Splitter(title: "Preview panel width", width: $model.panelWidth, range: 260...560, direction: -1)
                    PreviewPanel(model: model).frame(width: model.panelWidth).background(Color(nsColor: .controlBackgroundColor))
                }
            }
            Divider()
            StatusBar(model: model)
        }
        .overlay(alignment: .bottom) {
            if let n = model.notice {
                Text(n).font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: .capsule)
                    .overlay(Capsule().strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    .padding(.bottom, 46).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.notice)
        .ignoresSafeArea()
        .onChange(of: model.notice) { _, n in if let n { announce(n) } }
        .onChange(of: model.panelFiles, initial: true) { _, f in model.gitPanel.send(.select(f)) }
        .onChange(of: model.tab.title, initial: true) { _, t in model.window?.title = t } // shown in the Window menu and Mission Control
    }

    @ViewBuilder private var content: some View {
        let tab = model.tab
        if let search = tab.search { SearchView(model: model, tab: tab, search: search).id(ObjectIdentifier(search)) }
        else {
            ZStack {
                if tab.viewMode.isGrid { FileGrid(model: model, tab: tab) } else { FileTable(model: model, tab: tab) }
                if let e = tab.error { ContentUnavailableView("Can\u{2019}t open this folder", systemImage: "folder.badge.questionmark", description: Text(e)) }
                else if tab.loading, tab.visibleItems.isEmpty { ProgressView() }
                else if !tab.loading, tab.sections.allSatisfy(\.items.isEmpty) {
                    Text(tab.items.isEmpty ? (tab.path == AppState.shared.source.trashPath ? "The Trash is empty" : "This folder is empty") : "Only hidden files here")
                        .font(.system(size: 15)).foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            .id(tab.id)
        }
    }
}

/// A one-point line with a wider invisible grab area.
struct Splitter: View {
    let title: String
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>, direction: CGFloat
    @State private var start: CGFloat?
    var body: some View {
        Rectangle().fill(.separator).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { g in let s = start ?? width; start = s; width = min(range.upperBound, max(range.lowerBound, s + g.translation.width * direction)) }
                        .onEnded { _ in start = nil })
            }
            .zIndex(1)
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { d in width = min(range.upperBound, max(range.lowerBound, width + (d == .increment ? 20 : -20))) }
    }
}

struct StatusBar: View {
    var model: WindowModel
    var body: some View {
        let tab = model.tab, app = AppState.shared
        HStack(spacing: 16) {
            Text(summary(tab)).lineLimit(1)
            Spacer()
            ForEach(model.archives.prefix(2)) { ArchiveProgress(job: $0) }
            if model.archives.count > 2 { Text("and \(model.archives.count - 2) more") }
            if tab.search == nil, tab.viewMode.isGrid {
                HStack(spacing: 6) {
                    Image(systemName: "photo").font(.system(size: 9)).accessibilityHidden(true)
                    Slider(value: Binding(get: { Double([.small, .medium, .large].firstIndex(of: tab.viewMode) ?? 1) },
                                          set: { tab.viewMode = [.small, .medium, .large][Int($0.rounded())] }), in: 0...2, step: 1)
                        .controlSize(.mini).frame(width: 90).accessibilityLabel("Icon size").accessibilityValue(tab.viewMode == .small ? "Small" : tab.viewMode == .medium ? "Medium" : "Large").help("Icon size (\u{2318}2 to \u{2318}4)")
                    Image(systemName: "photo").font(.system(size: 13)).accessibilityHidden(true)
                }
            }
            if tab.search == nil {
                Button { toggleHidden() } label: {
                    Label(app.settings.showHidden ? "Hidden files shown" : "Hidden files not shown", systemImage: app.settings.showHidden ? "eye" : "eye.slash")
                        .foregroundStyle(app.settings.showHidden ? Color.accentText : .secondary)
                }
                .buttonStyle(.plain).help("Show or hide dot files (\u{21E7}\u{2318}.)")
            }
            if let f = tab.freeSpace { Text("\(Format.size(f)) free") }
        }
        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
        .padding(.horizontal, 14).frame(height: 30).background(Color(nsColor: .windowBackgroundColor))
    }
    private func summary(_ t: BrowserTab) -> String {
        let total = t.search?.hits.count ?? t.sections.reduce(0) { $0 + $1.items.count }
        let newest = t.search?.query.sort != nil, reading = AppState.shared.recents.reading
        var s = Format.count(total, t.search == nil ? "item" : newest ? "file" : "result")
        if newest { if total >= 1000 { s = "The newest \(s)" } } else if let sec = t.search?.seconds { s += String(format: " in %.2f s", sec) }
        if newest, let reading { s += ". Reading your folders for the first time, \(reading.formatted()) so far" }
        if !t.selection.isEmpty {
            let sel = t.selectedItems, bytes = sel.compactMap(\.size).reduce(0, +)
            s += ", \(sel.count.formatted()) selected" + (bytes > 0 ? ", \(Format.size(bytes))" : "")
        }
        return s
    }
}

/// VoiceOver reads this out. For messages that appear away from where the person is.
@MainActor func announce(_ s: String) { AccessibilityNotification.Announcement(s).post() }

@MainActor func toggleHidden() {
    AppState.shared.settings.showHidden.toggle()
    for w in BrowserWindowController.all { w.model.tabs.forEach { $0.folder.send(.showHidden(AppState.shared.settings.showHidden)) } }
}

extension WindowModel {
    /// Gives the keyboard back to the files after typing somewhere else.
    func focusFiles() {
        func find(_ v: NSView) -> NSView? {
            if v is FileTable.TableView || v is FileGrid.GridView { return v }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        DispatchQueue.main.async { [weak self] in if let w = self?.window, let c = w.contentView, let v = find(c) { w.makeFirstResponder(v) } }
    }
}
