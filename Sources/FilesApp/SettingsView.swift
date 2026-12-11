// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import InstallerKit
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
    private let terminalOpen = TerminalIntegration.shared
    private let hideFinder = HideFinder.shared
    private let folderAccess = FolderAccess.shared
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
                LabeledContent {
                    Text(folderAccess.fullDisk ? "On" : folderAccess.waiting ? "Waiting for System Settings\u{2026}" : "Off").foregroundStyle(.secondary)
                } label: { detail("Full Disk Access", FolderAccess.explanation) }
                HStack {
                    Button("Open System Settings\u{2026}") { folderAccess.openSystemSettings() }
                    Button("Ask for Each Folder Now") { Task { await folderAccess.askEachFolder() } }.disabled(folderAccess.fullDisk || folderAccess.asking)
                }
            } header: { Text("Folder access") }
            footer: {
                Text("Turn on \u{201C}\(AppInfo.name)\u{201D} in Privacy & Security, Full Disk Access. If it isn\u{2019}t listed, click + and pick it from Applications. If an update ever turns it off, turn it off and on again.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .task { folderAccess.refresh() }
            Section {
                if terminalOpen.files.isEmpty { Text("Only the app in an Applications folder can do this.").foregroundStyle(.secondary) }
                ForEach(terminalOpen.files, id: \.file) { f in
                    Toggle(terminalOpen.label(f), isOn: Binding(get: { terminalOpen.isOn(f) }, set: { terminalOpen.set(f, $0) }))
                }
            } header: { Text("\u{201C}open\u{201D} in Terminal") }
            footer: {
                Text(terminalOpen.openError ?? TerminalIntegration.openExplanation)
                    .font(.system(size: 12)).foregroundStyle(terminalOpen.openError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.errorText)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .task { await terminalOpen.refresh() }
            Section {
                Toggle(isOn: Binding(get: { hideFinder.quits }, set: { on in Task { await hideFinder.setQuits(on) } })) {
                    detail("Quit Finder", HideFinder.quitExplanation)
                }.disabled(hideFinder.busy)
                Toggle(isOn: Binding(get: { hideFinder.hidesDesktop }, set: { on in Task { await hideFinder.setHidesDesktop(on) } })) {
                    detail("Hide desktop icons", HideFinder.desktopExplanation)
                }.disabled(hideFinder.busy)
            } header: { Text("Hide Finder") }
            footer: {
                Text(hideFinder.error ?? "Turn either off to put Finder back exactly as it was. macOS doesn\u{2019}t let any app remove Finder\u{2019}s Dock icon without turning off System Integrity Protection, so this app won\u{2019}t.")
                    .font(.system(size: 12)).foregroundStyle(hideFinder.error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.errorText)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .task { hideFinder.refresh() }
            Section {
                off("Folders opened by other apps", "A small helper notices the Finder window, opens the same folder here, and closes that window.")
                off("\u{201C}Show in Finder\u{201D} in other apps", "Opens the folder here with the file selected.")
                off("Open at login", "So the first folder opens right away.")
            } header: { Text("Not connected yet.").foregroundStyle(.orange) }
            footer: { Text("Finder still runs the desktop, the Trash in the Dock, and Open and Save windows while it is running. macOS does not let other apps take those over.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        case .general:
            Section {
                Picker("Return key", selection: $app.settings.returnKey) { Text("Opens the selected item").tag(ReturnKeyAction.open); Text("Renames it, like Finder").tag(ReturnKeyAction.rename) }
                Toggle("Show hidden files", isOn: Binding(get: { app.settings.showHidden }, set: { _ in toggleHidden() }))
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
            Section {
                Toggle(isOn: $app.settings.previewOnSelect) {
                    detail("Open the preview when you select a file", "The preview button in the toolbar, or \u{2325}\u{2318}P, still opens and closes it any time.")
                }
            }
            Section("For these kinds of file") {
                ForEach([FileKind.image, .movie, .audio, .pdf, .document, .spreadsheet, .code, .model, .archive, .diskImage, .other], id: \.self) { k in
                    Toggle(SearchView.kindLabel(k), isOn: Binding(get: { app.settings.previewKinds.contains(k) }, set: { if $0 { app.settings.previewKinds.insert(k) } else { app.settings.previewKinds.remove(k) } }))
                }
            }.disabled(!app.settings.previewOnSelect)
        case .terminal:
            Section { Picker("Open folders in", selection: $app.settings.terminal) { ForEach(["Terminal", "iTerm", "Ghostty", "Warp"], id: \.self) { Text($0) } } } footer: { Text("Claude and Codex open in Terminal for now.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            Section {
                if let c = terminalOpen.command {
                    LabeledContent {
                        Button(terminalOpen.commandState == .installed ? "Remove" : "Install") { Task { await terminalOpen.setCommand(terminalOpen.commandState != .installed) } }
                            .disabled(terminalOpen.commandState == .taken || terminalOpen.changingCommand)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.link.path).font(.system(size: 13, design: .monospaced))
                            Text(terminalOpen.commandStatus ?? "Not installed.").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                } else { Text("Only the app in an Applications folder can do this.").foregroundStyle(.secondary) }
            } header: { Text("The \u{201C}\(TerminalCommand.name)\u{201D} command") }
            footer: {
                Text(terminalOpen.commandError ?? terminalOpen.command.map { TerminalIntegration.commandExplanation($0) } ?? "")
                    .font(.system(size: 12)).foregroundStyle(terminalOpen.commandError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.errorText)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .task { await terminalOpen.refresh() }
        }
    }
    private func off(_ title: String, _ text: String) -> some View {
        Toggle(isOn: .constant(false)) { detail(title, text) }.disabled(true)
    }
    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title); Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }
    }
}
