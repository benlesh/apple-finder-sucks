// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

struct ToolButton: View {
    var symbol = ""
    /// Shown in place of the symbol.
    var image: NSImage?
    let title: String
    var keys = ""
    var on = false
    var enabled = true
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Group { if let image { Image(nsImage: image).renderingMode(.template) } else { Image(systemName: symbol).font(.system(size: 14, weight: .regular)) } }
                .foregroundStyle(on ? Color.accentText : .primary).opacity(enabled ? 1 : 0.3)
                .frame(width: 32, height: 30)
                .background(on ? Color.accentColor.opacity(0.14) : (hover && enabled ? Color.primary.opacity(0.07) : .clear), in: .rect(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).onHover { hover = $0 }
        .help(keys.isEmpty ? title : "\(title) (\(keys))").accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Toolbar: View {
    @Bindable var model: WindowModel
    var body: some View {
        let tab = model.tab, files = FileActions(model: model)
        HStack(spacing: 2) {
            ToolButton(symbol: "chevron.left", title: "Back", keys: "\u{2318}[", enabled: tab.canGoBack) { tab.goBack() }
            ToolButton(symbol: "chevron.right", title: "Forward", keys: "\u{2318}]", enabled: tab.canGoForward) { tab.goForward() }
            ToolButton(symbol: "arrow.up", title: "Enclosing folder", keys: "\u{2318}\u{2191}", enabled: tab.canGoUp) { tab.goUp() }
            PathBar(model: model).padding(.horizontal, 8)
            ToolButton(symbol: "magnifyingglass", title: "Search", keys: "\u{2318}F", on: tab.search != nil) { if tab.search == nil { model.findInBar() } else { model.leaveSearch() } }
            line
            ToolButton(symbol: "list.bullet", title: "Details", keys: "\u{2318}1", on: tab.viewMode == .details && tab.search == nil, enabled: tab.search == nil) { tab.viewMode = .details }
            ToolButton(symbol: "square.grid.2x2", title: "Icons", keys: "\u{2318}2 to \u{2318}4", on: tab.viewMode.isGrid && tab.search == nil, enabled: tab.search == nil) { if !tab.viewMode.isGrid { tab.viewMode = AppState.shared.lastGrid } }
            ToolButton(symbol: "arrow.up.arrow.down", title: "Sort and group", keys: "\u{2318}J", on: model.sortOpen, enabled: tab.search == nil) { model.toggleSortOptions() }
                .popover(isPresented: $model.sortOpen, arrowEdge: .bottom) { SortPopover(tab: tab) }
            line
            ToolButton(symbol: "terminal", title: "Open Terminal here", keys: "\u{2303}\u{2318}T") { files.terminal() }
            ForEach(AppState.shared.installedTools, id: \.self) { t in ToolButton(image: t.icon, title: "Open \(t.title) here") { files.open(t) } }
            ToolButton(symbol: "sidebar.right", title: "Preview", keys: "\u{2325}\u{2318}P", on: model.previewOpen) { model.togglePreview() }
            line
            // Always there, quiet: a click checks, as Check for Updates does. Highlighted while a newer version is on offer;
            // Not Now and closing the window keep that, Update or Skip This Version end it. On an offer, checking shows it.
            if Updater.runner.state == .available, let v = Updater.runner.context.release?.version {
                ToolButton(symbol: "arrow.down.circle.fill", title: "Version \(v) is available", on: true) { UpdateWindow.check() }
            } else {
                ToolButton(symbol: "arrow.down.circle", title: "Check for Updates") { UpdateWindow.check() }
            }
        }
        .padding(.horizontal, 12)
    }
    private var line: some View { Rectangle().fill(.separator).frame(width: 1, height: 18).padding(.horizontal, 6) }
}

struct PathBar: View {
    @Bindable var model: WindowModel
    var body: some View {
        Group {
            if model.editingPath { PathEditor(model: model) } else if let search = model.tab.search { searching(search) } else { crumbs }
        }
        .frame(maxWidth: .infinity).frame(height: 32)
    }

    private var crumbs: some View {
        let app = AppState.shared
        let all = PathInput.crumbs(model.tab.path, home: app.source.home, locations: app.locations)
        return HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                row(all, hidden: 0)
                ForEach([4, 3, 2], id: \.self) { n in if all.count > n { row(Array(all.suffix(n)), hidden: all.count - n) } }
                Text(all.last?.label ?? "").lineLimit(1).truncationMode(.middle).padding(.horizontal, 7)
            }
            Spacer(minLength: 24)
            GitControl(model: model)
        }
        .padding(.leading, 5).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
        .contentShape(Rectangle())
        .onTapGesture { model.editPath() }
        .help("Click to type a path or a search (\u{2318}L)")
        .contextMenu {
            Button("Copy Path") { FileActions(model: model).copyPath() }
            Button("Edit Path") { model.editPath() }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Path").accessibilityAction(named: "Edit path") { model.editPath() }
    }
    /// On a search page the bar shows the search, as a browser shows the address of the page.
    private func searching(_ search: SearchModel) -> some View {
        let home = AppState.shared.source.home
        return HStack(spacing: 7) {
            Image(systemName: search.query.isRecents(home: home) ? "clock" : "magnifyingglass").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(search.query.formatted(home: home, currentFolder: search.query.folder)).lineLimit(1).truncationMode(.tail)
            if search.running, !search.refreshing { ProgressView().controlSize(.small).accessibilityLabel("Searching") }
            Spacer(minLength: 12)
        }
        .font(.system(size: 13)).padding(.horizontal, 11).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
        .contentShape(Rectangle())
        .onTapGesture { model.findInBar() }
        .help("Click to change the search (\u{2318}F)")
        .accessibilityElement(children: .combine).accessibilityLabel("Search").accessibilityAddTraits(.isButton).accessibilityAction { model.findInBar() }
    }
    private func row(_ list: [PathInput.Crumb], hidden: Int) -> some View {
        HStack(spacing: 1) {
            if hidden > 0 { Text("\u{2026}").foregroundStyle(.secondary).padding(.leading, 6).accessibilityHidden(true); chevron }
            ForEach(Array(list.enumerated()), id: \.element.id) { n, c in
                if n > 0 { chevron }
                CrumbButton(model: model, crumb: c, last: n == list.count - 1)
            }
        }.fixedSize()
    }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
}

private struct CrumbButton: View {
    let model: WindowModel, crumb: PathInput.Crumb, last: Bool
    @State private var hover = false
    var body: some View {
        Button { if last, model.tab.search == nil { model.editPath() } else { model.tab.go(crumb.path) } } label: {
            Text(crumb.label).font(.system(size: 13, weight: last ? .medium : .regular)).foregroundStyle(last ? .primary : .secondary)
                .padding(.horizontal, 7).frame(height: 24)
                .background(hover ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(last && model.tab.search == nil ? "Click to type or paste a path (\u{2318}L)" : "Go to \(PathInput.abbreviate(crumb.path, home: AppState.shared.source.home))")
        .fileDrop(model, into: crumb.path)
    }
}

/// The path or search as text, with suggestions below it. See PathMachine for what each key does.
struct PathEditor: View {
    let model: WindowModel
    private var editor: PathMachine.Runner { model.pathEditor }

    var body: some View {
        let c = editor.context
        HStack(spacing: 0) {
            CommandField(text: Binding(get: { editor.context.text }, set: { editor.send(.typed($0)) }), onCommand: command, onEnd: { editor.send(.lostFocus) },
                         label: "Path or search", placeholder: "Search, or type a path").padding(.horizontal, 11)
            GitControl(model: model)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(c.error == nil ? Color.accentColor : .red, lineWidth: 2))
            .onChange(of: c.error) { _, e in if let e { announce(e) } }
            .onChange(of: c.picked) { _, n in if let n, c.rows.indices.contains(n) { announce("\(c.rows[n].title), \(c.rows[n].detail)") } }
            .overlay(alignment: .topLeading) { if c.error != nil || !c.rows.isEmpty { suggestions.offset(y: 38) } }
    }

    private var suggestions: some View {
        let c = editor.context
        return VStack(alignment: .leading, spacing: 0) {
            if let error = c.error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText).padding(.horizontal, 10).frame(height: 30) }
            ForEach(Array(c.rows.enumerated()), id: \.element.id) { n, r in
                if let h = heading(n) { Text(h).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, n == 0 ? 0 : 6).padding(.bottom, 4) }
                row(r, on: c.picked == n)
                    .onHover { if $0 { editor.send(.hover(n)) } }
                    .onTapGesture { editor.send(.pick(n)) }
                    .accessibilityAction { editor.send(.pick(n)) }
            }
            if !c.rows.isEmpty {
                Divider().padding(.vertical, 5).padding(.horizontal, 10)
                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 5)
            }
        }
        .font(.system(size: 13)).padding(6).frame(width: 520, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
    }

    /// Before the first row of each kind, while nothing is typed yet.
    private func heading(_ n: Int) -> String? {
        let rows = editor.context.rows
        guard editor.state == .recents, n == 0 || rows[n - 1].kind != rows[n].kind else { return nil }
        switch rows[n].kind { case .place: return "Frequent places"; case .saved: return "Saved searches"; default: return nil }
    }

    private func row(_ r: PathMachine.Row, on: Bool) -> some View {
        HStack(spacing: 9) {
            switch r.kind {
            case .search, .saved: Image(systemName: "magnifyingglass").frame(width: 18, height: 18).foregroundStyle(on ? .white : Color.accentColor)
            case .value: Image(systemName: r.folder ? "folder" : "line.3.horizontal.decrease").frame(width: 18, height: 18).foregroundStyle(on ? .white : .secondary)
            case .goTo, .place: Image(nsImage: Artwork.icon(FileItem(path: r.value, isDirectory: r.folder, size: nil, modified: .now))).resizable().frame(width: 18, height: 18)
            }
            Text(r.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Text(r.detail).lineLimit(1).truncationMode(.head).foregroundStyle(on ? .white : .secondary).font(.system(size: 12))
        }
        .foregroundStyle(on ? .white : .primary)
        .padding(.horizontal, 10).frame(height: 28)
        .background(on ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel("\(r.title), \(r.detail)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var hint: String {
        editor.context.intent == .search && !editor.context.text.isEmpty
            ? "\u{21A9} searches   \u{2318}\u{21A9} new tab   \u{2325}\u{21A9} everywhere   \u{21E7}\u{2318}\u{21A9} this repository   \u{21E5} completes"
            : "\u{21E5} completes   \u{21A9} goes there   \u{2318}\u{21A9} new tab   esc cancels"
    }

    /// Return with ⌘, ⌥ or ⇧⌘, from the key that was pressed.
    private static func how() -> PathMachine.Open {
        let m = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        if m.contains(.command) { return m.contains(.shift) ? .repo : .newTab }
        return m.contains(.option) ? .everywhere : .here
    }
    private static var returnPressed: Bool { [36, 76].contains(NSApp.currentEvent?.keyCode ?? 0) && NSApp.currentEvent?.type == .keyDown }
    private static var shiftDown: Bool { NSApp.currentEvent?.modifierFlags.contains(.shift) == true }
    /// The caret is at the end of the text with nothing selected, so Right-arrow has nothing left to do.
    private static var atEnd: Bool {
        guard let t = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        return t.selectedRange().length == 0 && t.selectedRange().location == (t.string as NSString).length
    }

    private func command(_ sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertTab(_:)): editor.send(.complete)
        case #selector(NSResponder.moveRight(_:)) where Self.atEnd && editor.context.pickedRow?.completes == true: editor.send(.complete)
        case #selector(NSResponder.moveDown(_:)): editor.send(.down)
        case #selector(NSResponder.moveUp(_:)): editor.send(.up)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): editor.send(.enter(Self.how()))
        // ⌘Return and ⇧⌘Return have no key binding, so they arrive as noop.
        case Selector(("noop:")) where Self.returnPressed: editor.send(.enter(Self.how()))
        // ⇧Delete forgets a recent place, as in a browser.
        case #selector(NSResponder.deleteBackward(_:)) where Self.shiftDown && editor.state == .recents && editor.context.pickedRow?.kind == .place,
             #selector(NSResponder.deleteForward(_:)) where Self.shiftDown && editor.state == .recents && editor.context.pickedRow?.kind == .place: editor.send(.forget)
        case #selector(NSResponder.cancelOperation(_:)): editor.send(.cancel)
        default: return false
        }
        return true
    }
}

/// A plain text field that reports Tab, Return, Escape and the arrow keys.
struct CommandField: NSViewRepresentable {
    @Binding var text: String
    let onCommand: (Selector) -> Bool
    let onEnd: () -> Void
    var size: CGFloat = 13
    var label = "Path"
    var placeholder: String?
    /// Takes the keyboard again whenever this changes.
    var focus = 0
    func makeCoordinator() -> C { C(self) }
    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(); f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none; f.font = .systemFont(ofSize: size); f.placeholderString = placeholder
        f.usesSingleLineMode = true; f.cell?.isScrollable = true; f.delegate = context.coordinator; f.setAccessibilityLabel(label)
        context.coordinator.focused = focus
        DispatchQueue.main.async { f.window?.makeFirstResponder(f); f.currentEditor()?.selectAll(nil) }
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.focused != focus { context.coordinator.focused = focus; DispatchQueue.main.async { f.window?.makeFirstResponder(f) } }
        if f.stringValue != text {
            f.stringValue = text
            f.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }
    final class C: NSObject, NSTextFieldDelegate {
        var parent: CommandField
        var focused = 0
        init(_ p: CommandField) { parent = p }
        func controlTextDidChange(_ n: Notification) { parent.text = (n.object as! NSTextField).stringValue }
        func controlTextDidEndEditing(_ n: Notification) { let p = parent; DispatchQueue.main.async { p.onEnd() } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool { parent.onCommand(s) }
    }
}
