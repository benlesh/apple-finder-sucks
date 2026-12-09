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
    /// No longer used: the Trash always asks. Kept so saved settings still read.
    var confirmTrash = true
    var returnKey = ReturnKeyAction.open
    /// Selecting one file opens the preview panel, for the kinds below. Settings, Previews turns it off.
    var previewOnSelect = true
    var previewKinds: Set<FileKind> = Settings.allPreviewKinds
    var terminal = "Terminal"
    var favorites: [String] = []
    var savedSearches: [SavedSearch] = []
    var defaultSort = SortSpec()
    var folderSorts: [String: SortSpec] = [:]
    var viewMode = ViewMode.details

    /// The names of every stored setting, to check that reading saved settings misses none.
    static var storedNames: Set<String> { Set(Mirror(reflecting: Settings()).children.compactMap(\.label)) }

    /// Every kind of file. Folders never open the preview by themselves.
    static let allPreviewKinds = Set(FileKind.allCases.filter { $0 != .folder })

    init() {}

    /// Reads what an older version saved: a setting it didn't have keeps its default instead of throwing every setting away.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var seen: Set<String> = []
        func read<T: Decodable>(_ k: CodingKeys, _ into: inout T) {
            seen.insert(k.stringValue)
            if let v = try? c.decodeIfPresent(T.self, forKey: k) { into = v }
        }
        read(.showHidden, &showHidden); read(.confirmTrash, &confirmTrash); read(.returnKey, &returnKey)
        read(.previewOnSelect, &previewOnSelect); read(.previewKinds, &previewKinds); read(.terminal, &terminal)
        read(.favorites, &favorites); read(.savedSearches, &savedSearches); read(.defaultSort, &defaultSort)
        read(.folderSorts, &folderSorts); read(.viewMode, &viewMode)
        // A new setting has to be read above too, or it would go back to its default every time the app opens.
        assert(seen == Self.storedNames, "Settings.init(from:) doesn't read \(Self.storedNames.subtracting(seen).sorted())")
        // Before this switch existed the preview opened only for pictures, media, documents and 3D models. Opening it for every file is the new default.
        if !c.contains(.previewOnSelect) { previewKinds.formUnion([.code, .archive, .diskImage, .other]) }
    }

    /// Version 0.1.0 showed only sample files and saved their paths. Points them at the real home folder,
    /// and drops the ones that aren't there.
    mutating func leaveSample(for home: String) {
        let old = "/Users/sample"
        func fix(_ p: String) -> String { p == old || p.hasPrefix(old + "/") ? home + p.dropFirst(old.count) : p }
        guard home != old else { return }
        favorites = favorites.compactMap { let p = fix($0); return p == $0 || FileManager.default.fileExists(atPath: p) ? p : nil }
        for i in savedSearches.indices { savedSearches[i].query.folder = fix(savedSearches[i].query.folder) }
        folderSorts = Dictionary(folderSorts.map { (fix($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
    }
}

/// Shared by every window: the disk, the settings, and the clipboard for files.
@MainActor @Observable final class AppState {
    static let shared = AppState()

    let source: any FileSource
    var settings: Settings { didSet { save() } }
    var locations: [Location] = []
    var recentFolders: [String] = []
    /// Where this person goes most, for the path bar. Kept apart from the settings and never synced, because it says where they have been.
    private(set) var frecency = Frecency() { didSet { saveFrecency() } }
    @ObservationIgnored private let frecencyKey = "frecency.v1"
    /// The command line assistants on this Mac, by where they are.
    private(set) var tools: [CommandLineTool: String] = [:]
    var installedTools: [CommandLineTool] { CommandLineTool.allCases.filter { tools[$0] != nil } }
    /// What the icon view button goes back to.
    var lastGrid = ViewMode.large
    /// The files of the last Copy or Cut in this app. Gone once anything else is copied, here or in another app,
    /// so ⌘V never moves files that were cut long ago and forgotten.
    var clipboard: (paths: [String], cut: Bool)? {
        get { copied.flatMap { $0.board == NSPasteboard.general.changeCount ? ($0.paths, $0.cut) : nil } }
        set { copied = newValue.map { ($0.paths, $0.cut, NSPasteboard.general.changeCount) } }
    }
    private var copied: (paths: [String], cut: Bool, board: Int)?
    @ObservationIgnored private let key = "settings.v1"
    /// Off during snapshot, self-test and sample runs, so pictures never depend on or change what the user has set.
    @ObservationIgnored var persists = AppState.usesRealFiles
    /// The self-test moves and deletes things, so test runs must never get the real disk.
    private static let usesRealFiles = !CommandLine.arguments.contains("--snapshots") && !CommandLine.arguments.contains("--sample") && !SelfTest.isOn

    private init() {
        source = Self.usesRealFiles ? DiskFileSource() : SampleFileSource()
        var s = Settings()
        if persists, let d = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Settings.self, from: d) { s = saved }
        let h = source.home, real = !source.isSample
        if real { s.leaveSample(for: h) }
        if s.favorites.isEmpty {
            s.favorites = [h] + ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Projects"].map { h + "/" + $0 }.filter { !real || FileManager.default.fileExists(atPath: $0) }
        }
        if s.savedSearches.isEmpty {
            var q = SearchQuery(folder: h); q.size = .compare(.greaterOrEqual, 100_000_000); q.modified = .keyword(.thismonth)
            s.savedSearches = [SavedSearch(name: "Big files this month", query: q)]
        }
        settings = s
        if persists, let d = UserDefaults.standard.data(forKey: frecencyKey), let saved = try? JSONDecoder().decode(Frecency.self, from: d) { frecency = saved }
        if s.viewMode.isGrid { lastGrid = s.viewMode }
        findTools()
        Task { await reloadLocations() }
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { _ in Task { @MainActor in await AppState.shared.reloadLocations() } }
        }
    }

    private func save() {
        guard persists, let d = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }

    private func saveFrecency() {
        guard persists, let d = try? JSONEncoder().encode(frecency) else { return }
        UserDefaults.standard.set(d, forKey: frecencyKey)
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
        frecency.visit(path)
    }

    /// ⇧Delete on a place in the path bar's list, as in a browser.
    func forget(_ path: String) {
        recentFolders.removeAll { $0 == path }
        frecency.forget(path)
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
            frecency.moved(from: m.from, to: m.to)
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
