// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import UniformTypeIdentifiers

extension UTType {
    /// A saved search: `Name.afsearch`, JSON. Declared in Info.plist (scripts/build-app.sh).
    static let savedSearch = UTType(exportedAs: SearchFile.typeIdentifier, conformingTo: .json)
}

/// Opens saved search files and `afs:search?q=` links, from Finder, Terminal's `open`, other apps, or this app.
@MainActor enum OpenSearches {
    static func isSearch(_ url: URL) -> Bool {
        url.isFileURL ? url.pathExtension.lowercased() == SearchFile.fileExtension : url.scheme?.lowercased() == SearchLink.scheme
    }

    static func open(_ urls: [URL]) {
        for u in urls {
            if u.isFileURL {
                do { ask(AppState.shared.query(of: try SearchFile.read(u)), from: "\u{201C}\(u.lastPathComponent)\u{201D}") }
                catch { warn("\u{201C}\(u.lastPathComponent)\u{201D} isn\u{2019}t a saved search this app can read.") }
            } else if let line = SearchLink.query(from: u) {
                let home = AppState.shared.source.home
                ask(SearchQuery.parse(line, currentFolder: home, home: home), from: "A link")
            } else {
                warn("This app opens links that start with \(SearchLink.scheme):search?q=")
            }
        }
        NSApp.activate()
    }

    /// A search from outside the app runs at once only when it stays in the home folder and has no regular expression.
    /// Anything wider (the whole disk, network folders, other drives) or costlier asks first.
    static func needsAsking(_ q: SearchQuery, home: String) -> Bool {
        let root = q.scope == .everywhere ? "/" : q.root
        return !(root == home || root.hasPrefix(home + "/")) || q.terms.contains { $0.isRegex }
    }

    private static func ask(_ q: SearchQuery, from source: String) {
        let home = AppState.shared.source.home
        guard needsAsking(q, home: home) else { show(q); return }
        let a = NSAlert()
        a.messageText = "Run this search?"
        a.informativeText = "\(source) asks to search:\n\n\(q.formatted(home: home, currentFolder: nil))\n\nIt looks outside your home folder or uses a regular expression, so it can take a while."
        a.addButton(withTitle: "Search"); a.addButton(withTitle: "Cancel")
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { show(q) }
    }

    /// In the front window, or a new one when none is open yet (as at launch).
    static func show(_ q: SearchQuery) {
        if let w = BrowserWindowController.front ?? BrowserWindowController.all.first {
            w.model.startSearch(q)
            if w.window?.isMiniaturized == true { w.window?.deminiaturize(nil) }
            w.window?.makeKeyAndOrderFront(nil)
        } else {
            BrowserWindowController.open(tabs: [BrowserTab(path: AppState.shared.source.home, search: q)])
        }
    }

    private static func warn(_ text: String) {
        if let m = BrowserWindowController.front?.model { m.say(text) } else { NSLog("%@", text) }
    }
}

/// Copying and exporting a search: as a link, a Terminal command, an .afsearch file, or a frozen list of results.
@MainActor struct SearchSharing {
    let model: WindowModel
    private var home: String { AppState.shared.source.home }

    func line(_ q: SearchQuery) -> String { AppState.line(q, home: home) }

    func copyLink(_ q: SearchQuery) { copy(SearchLink.string(for: line(q)), "Link copied") }
    func copyFd(_ q: SearchQuery) { copy(SearchCommand.fd(q, home: home), "fd command copied") }
    func copyFind(_ q: SearchQuery) { copy(SearchCommand.find(q, home: home), "find command copied") }

    private func copy(_ s: String, _ said: String) {
        let pb = NSPasteboard.general; pb.clearContents(); pb.setString(s, forType: .string)
        model.say(said)
    }

    /// Asks for a name, then saves the search into the Searches folder, where the sidebar shows it.
    func save(_ q: SearchQuery, name suggested: String) {
        guard let w = model.window else { return }
        ask(in: w, title: "Save this search", info: "It appears in the sidebar and always shows current results.",
            name: suggested.isEmpty ? "New search" : suggested, button: "Save") { name in
            do { try AppState.shared.saveSearch(q, name: name); model.say("Saved \u{201C}\(name)\u{201D}") }
            catch { FileActions(model: model).showError(error.localizedDescription) {} }
        }
    }

    func rename(_ e: SavedSearchEntry) {
        guard let w = model.window else { return }
        ask(in: w, title: "Rename \u{201C}\(e.name)\u{201D}", info: "", name: e.name, button: "Rename") { name in
            do { try AppState.shared.renameSearch(e, to: name) } catch { FileActions(model: model).showError(error.localizedDescription) {} }
        }
    }

    /// Takes the search out of the sidebar. Only the saved search goes; the files it finds stay where they are.
    func remove(_ e: SavedSearchEntry) {
        AppState.shared.removeSearch(e)
        model.say("Removed \u{201C}\(e.name)\u{201D} from saved searches. No files were moved.")
    }

    /// Writes an .afsearch file anywhere, to send to someone or keep in a project.
    func export(_ q: SearchQuery, name: String) {
        guard let w = model.window else { return }
        let p = NSSavePanel(); p.allowedContentTypes = [.savedSearch]; p.nameFieldStringValue = StoreName.file(name)
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let url = p.url else { return }
            do { try SearchFile(name: name, query: line(q)).data().write(to: url, options: .atomic) }
            catch { FileActions(model: model).showError(error.localizedDescription) {} }
        }
    }

    enum ResultsFormat { case text, csv }
    /// The results as they are now: a .txt of paths, or a .csv with name, path, size and date.
    func exportResults(_ items: [FileItem], as format: ResultsFormat, name: String) {
        guard let w = model.window else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [format == .csv ? .commaSeparatedText : .plainText]
        p.nameFieldStringValue = StoreName.base(name) + (format == .csv ? ".csv" : ".txt")
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let url = p.url else { return }
            let body = format == .csv ? ResultsExport.csv(items) : ResultsExport.text(items)
            do { try Data(body.utf8).write(to: url, options: .atomic); model.say("\(items.count) results exported") }
            catch { FileActions(model: model).showError(error.localizedDescription) {} }
        }
    }

    private func ask(in w: NSWindow, title: String, info: String, name: String, button: String, done: @escaping (String) -> Void) {
        let a = NSAlert(); a.messageText = title; a.informativeText = info
        let f = NSTextField(string: name); f.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        a.accessoryView = f; a.window.initialFirstResponder = f
        a.addButton(withTitle: button); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: w) { r in
            let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if r == .alertFirstButtonReturn, !n.isEmpty { done(n) }
        }
    }
}

private enum StoreName {
    static func base(_ name: String) -> String { SearchStore.baseName(name) }
    static func file(_ name: String) -> String { base(name) + "." + SearchFile.fileExtension }
}
