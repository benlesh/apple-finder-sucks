// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

@MainActor enum SettingsWindow {
    static private(set) var window: NSWindow?
    static func show(_ page: SettingsView.Page = .finder) {
        if let window, window.isVisible { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Settings"; w.isReleasedWhenClosed = false; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        let host = NSHostingView(rootView: SettingsView(page: page)); host.safeAreaRegions = []
        w.contentView = host; w.setContentSize(NSSize(width: 820, height: 600)); w.center()
        w.makeKeyAndOrderFront(nil); window = w
    }
}

struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case finder = "Replace Finder", general = "General", search = "Search", previews = "Previews", terminal = "Terminal"
        var id: Self { self }
        var symbol: String { switch self { case .finder: "folder"; case .general: "gearshape"; case .search: "magnifyingglass"; case .previews: "sidebar.right"; case .terminal: "terminal" } }
    }
    @State var page: Page
    @Bindable private var app = AppState.shared
    private let terminalOpen = TerminalOpenSwitch.shared
    @State private var checksForUpdates = Updater.checksAutomatically

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Page.allCases) { p in SideRow(icon: p.symbol, title: p.rawValue, selected: page == p) { page = p } trailing: { EmptyView() } }
                Spacer()
            }.padding(EdgeInsets(top: 44, leading: 8, bottom: 10, trailing: 8)).frame(width: 190).background(SidebarMaterial())
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue).font(.system(size: 22, weight: .bold)).padding(EdgeInsets(top: 30, leading: 20, bottom: 0, trailing: 20))
                Form { content }.formStyle(.grouped).scrollContentBackground(.hidden)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 820, height: 600).background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .finder:
            Section {
                Toggle(isOn: Binding(get: { terminalOpen.isOn }, set: { terminalOpen.set($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\u{201C}open\u{201D} in Terminal")
                        Text(terminalOpen.error ?? "Typing \u{201C}open\u{201D} and a folder opens it here. Works in new terminal windows, with zsh and bash. To get Finder anyway, type \u{201C}open -a Finder\u{201D} and the folder.")
                            .font(.system(size: 12)).foregroundStyle(terminalOpen.error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    }
                }.disabled(terminalOpen.setup == nil).task { await terminalOpen.refresh() }
            }
            Section {
                off("Folders opened by other apps", "A small helper notices the Finder window, opens the same folder here, and closes that window.")
                off("\u{201C}Show in Finder\u{201D} in other apps", "Opens the folder here with the file selected.")
                off("Open at login", "So the first folder opens right away.")
            } header: { Text("Not connected yet.").foregroundStyle(.orange) }
            footer: { Text("Finder still runs the desktop, the Trash in the Dock, and Open and Save windows. macOS does not let other apps take those over.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        case .general:
            Section {
                Picker("Return key", selection: $app.settings.returnKey) { Text("Opens the selected item").tag(ReturnKeyAction.open); Text("Renames it, like Finder").tag(ReturnKeyAction.rename) }
                Toggle("Show hidden files", isOn: Binding(get: { app.settings.showHidden }, set: { _ in toggleHidden() }))
                Toggle("Ask before moving items to the Trash", isOn: $app.settings.confirmTrash)
            }
            Section {
                Toggle(isOn: Binding(get: { checksForUpdates }, set: { checksForUpdates = $0; Updater.checksAutomatically = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check for updates automatically")
                        Text("Once a day. A button appears in the toolbar when there is a new version. Nothing is installed until you say so.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                LabeledContent("Folders with their own sort order", value: "\(app.settings.folderSorts.count)")
                Button("Reset Sorting Everywhere") { app.settings.folderSorts = [:]; app.settings.defaultSort = SortSpec(); for w in BrowserWindowController.all { w.model.tabs.forEach { $0.sort = SortSpec() } } }
            }
        case .search:
            Section { LabeledContent("Index", value: "Not built yet") } footer: { Text("For now each search reads the disk, so a big folder takes a while. It skips your Library folder unless you start there. Search will keep its own index, because Spotlight skips dot files and most project files. This page will choose which folders it covers.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        case .previews:
            Section("Open the preview panel automatically for") {
                ForEach([FileKind.image, .movie, .audio, .pdf, .document, .spreadsheet, .code], id: \.self) { k in
                    Toggle(SearchView.kindLabel(k), isOn: Binding(get: { app.settings.previewKinds.contains(k) }, set: { if $0 { app.settings.previewKinds.insert(k) } else { app.settings.previewKinds.remove(k) } }))
                }
            }
        case .terminal:
            Section { Picker("Open folders in", selection: $app.settings.terminal) { ForEach(["Terminal", "iTerm", "Ghostty", "Warp"], id: \.self) { Text($0) } } } footer: { Text("Claude and Codex open in Terminal for now.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
    private func off(_ title: String, _ detail: String) -> some View {
        Toggle(isOn: .constant(false)) { VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.system(size: 12)).foregroundStyle(.secondary) } }.disabled(true)
    }
}
