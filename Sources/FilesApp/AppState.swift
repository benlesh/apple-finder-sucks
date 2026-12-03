// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import Observation

enum ViewMode: String, Codable, CaseIterable { case details, small, medium, large
    var isGrid: Bool { self != .details }
}

enum ReturnKeyAction: String, Codable, CaseIterable { case open, rename }

struct SavedSearch: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var query: SearchQuery }

struct Settings: Codable {
    var showHidden = true
    var confirmTrash = true
    var returnKey = ReturnKeyAction.open
    var previewKinds: Set<FileKind> = [.image, .movie, .audio, .pdf, .document, .spreadsheet]
    var terminal = "Terminal"
    var favorites: [String] = []
    var savedSearches: [SavedSearch] = []
    var defaultSort = SortSpec()
    var folderSorts: [String: SortSpec] = [:]
    var viewMode = ViewMode.details
}

/// Shared by every window: the disk, the settings, and the clipboard for files.
@MainActor @Observable final class AppState {
    static let shared = AppState()

    let source: any FileSource
    var settings: Settings { didSet { save() } }
    var locations: [Location] = []
    var recentFolders: [String] = []
    /// The command line assistants on this Mac, by where they are.
    private(set) var tools: [CommandLineTool: String] = [:]
    var installedTools: [CommandLineTool] { CommandLineTool.allCases.filter { tools[$0] != nil } }
    /// What the icon view button goes back to.
    var lastGrid = ViewMode.large
    var clipboard: (paths: [String], cut: Bool)?
    @ObservationIgnored private let key = "settings.v1"
    /// Off during snapshot and self-test runs, so pictures never depend on or change what the user has set.
    @ObservationIgnored var persists = !CommandLine.arguments.contains("--snapshots") && !SelfTest.isOn

    private init() {
        source = SampleFileSource()
        var s = Settings()
        if persists, let d = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Settings.self, from: d) { s = saved }
        let h = source.home
        if s.favorites.isEmpty { s.favorites = [h] + ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Projects"].map { h + "/" + $0 } }
        if s.savedSearches.isEmpty {
            var q = SearchQuery(scope: h); q.minimumSize = 100_000_000; q.age = .month
            s.savedSearches = [SavedSearch(name: "Big files this month", query: q)]
        }
        settings = s
        if s.viewMode.isGrid { lastGrid = s.viewMode }
        findTools()
        Task { await reloadLocations() }
    }

    private func save() {
        guard persists, let d = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }

    /// Runs each time the app comes to the front, so a tool installed meanwhile shows up.
    func findTools() {
        // Test runs show both, so pictures and click positions are the same on every Mac.
        guard persists else { tools = [.claude: "/usr/bin/true", .codex: "/usr/bin/true"]; return }
        let folders = CommandLineTool.searchFolders(home: NSHomeDirectory(), path: ProcessInfo.processInfo.environment["PATH"] ?? "")
        let found = Dictionary(uniqueKeysWithValues: CommandLineTool.allCases.compactMap { t in t.find(in: folders).map { (t, $0) } })
        if found != tools { tools = found }
    }

    func reloadLocations() async { locations = await source.locations() }

    func visited(_ path: String) {
        recentFolders.removeAll { $0 == path }
        recentFolders.insert(path, at: 0)
        if recentFolders.count > 12 { recentFolders.removeLast() }
    }

    func addFavorite(_ path: String, at index: Int? = nil) {
        var f = settings.favorites
        let old = f.firstIndex(of: path)
        if let old { f.remove(at: old) }
        var at = index ?? f.count
        if let old, old < at { at -= 1 }
        f.insert(path, at: max(0, min(at, f.count)))
        settings.favorites = f
    }

    /// Keeps favorites pointing at folders that were renamed or moved inside the app.
    func pathsMoved(_ moves: [Transfer]) {
        for m in moves {
            settings.favorites = settings.favorites.map { $0 == m.from ? m.to : ($0.hasPrefix(m.from + "/") ? m.to + $0.dropFirst(m.from.count) : $0) }
        }
    }

    func displayName(_ path: String) -> String {
        if path == source.home { return "Home" }
        if path == source.trashPath { return "Trash" }
        if let l = locations.first(where: { $0.path == path }) { return l.name }
        return path == "/" ? "Macintosh HD" : (path as NSString).lastPathComponent
    }
}
