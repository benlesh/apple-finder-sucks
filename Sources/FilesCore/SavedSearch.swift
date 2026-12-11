// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A saved search as a file: `Name.afsearch`, a small JSON file whose `query` is the search as one line of text.
/// The query line is the contract. Everything else is optional, so `{"query": "invoice kind:pdf in:~/Documents"}` is a whole file.
public struct SearchFile: Codable, Hashable, Sendable {
    public static let fileExtension = "afsearch"
    public static let typeIdentifier = "com.benlesh.apple-finder-sucks.search"
    public static let currentVersion = 1

    /// The format version. Files without it are read as version 1.
    public var afsearch: Int
    public var name: String?
    public var query: String
    /// How the results are shown. Optional, and kept as it is when the app doesn't know a key yet.
    public var view: [String: String]?

    public init(name: String?, query: String, view: [String: String]? = nil) {
        afsearch = Self.currentVersion; self.name = name; self.query = query; self.view = view
    }

    enum CodingKeys: String, CodingKey { case afsearch, name, query, view }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        afsearch = try c.decodeIfPresent(Int.self, forKey: .afsearch) ?? Self.currentVersion
        name = try c.decodeIfPresent(String.self, forKey: .name)
        query = try c.decode(String.self, forKey: .query)
        view = try c.decodeIfPresent([String: String].self, forKey: .view)
    }

    public static func read(_ data: Data) throws -> SearchFile { try JSONDecoder().decode(SearchFile.self, from: data) }
    public static func read(_ url: URL) throws -> SearchFile { try read(Data(contentsOf: url)) }

    /// Pretty JSON, keys in a fixed order, ending in a newline, so the file reads well with `cat` and diffs cleanly.
    public func data() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self) + Data("\n".utf8)
    }

    /// The name to show: the one in the file, or else the file's own name.
    public func title(fileName url: URL) -> String {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? url.deletingPathExtension().lastPathComponent : n
    }
}

/// `afs:search?q=<query>`: a saved search as a link, for the clipboard, a README, or `open` in Terminal.
public enum SearchLink {
    public static let scheme = "afs"
    /// Everything else is percent-encoded, so the link survives Markdown, chat apps and shells.
    private static let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~:/")

    public static func string(for query: String) -> String {
        "\(scheme):search?q=" + (query.addingPercentEncoding(withAllowedCharacters: safe) ?? query)
    }
    public static func url(for query: String) -> URL? { URL(string: string(for: query)) }

    /// The query line in a link, or nil when it isn't a search link. Takes `afs:search?q=` and `afs://search?q=`.
    /// A `+` stays a plus sign, because regular expressions use it.
    public static func query(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let what = (parts.host ?? parts.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard what == "search" else { return nil }
        return parts.queryItems?.first { $0.name == "q" }?.value
    }
}

/// One saved search on disk.
public struct SavedSearchEntry: Identifiable, Hashable, Sendable {
    public var url: URL
    public var file: SearchFile
    public var name: String { file.title(fileName: url) }
    public var id: String { url.path }
    public init(url: URL, file: SearchFile) { self.url = url; self.file = file }
}

/// The folder of saved searches: `~/Library/Application Support/<app>/Searches`, so nothing is added to people's own folders.
public struct SearchStore: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public static func standardFolder(appName: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("Searches", isDirectory: true)
    }

    /// Every readable `.afsearch` file in the folder, by name. Files that don't parse are left out, not deleted.
    public func load() -> [SavedSearchEntry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == SearchFile.fileExtension }
            .compactMap { u in (try? SearchFile.read(u)).map { SavedSearchEntry(url: u, file: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// True when no saved search file is in the folder yet (or the folder doesn't exist).
    public var isEmpty: Bool { load().isEmpty }

    /// Writes the file unless one with the same name and query is already there. Each copy of the app (an installed
    /// one, a build being tried out) keeps its own settings, but they all share this folder, so moving searches out of
    /// the settings can meet ones another copy already wrote. Returns whether it wrote anything.
    @discardableResult public func addIfMissing(_ file: SearchFile) throws -> Bool {
        guard !load().contains(where: { Self.same($0.file, file) }) else { return false }
        try add(file)
        return true
    }

    /// The extra copies among these: files with the same name and query as one before them.
    /// The one kept is the one with the shortest file name (`Name.afsearch` over `Name 2.afsearch`).
    public static func duplicates(in entries: [SavedSearchEntry]) -> [SavedSearchEntry] {
        let ordered = entries.sorted {
            let a = $0.url.lastPathComponent, b = $1.url.lastPathComponent
            return a.count != b.count ? a.count < b.count : a.localizedStandardCompare(b) == .orderedAscending
        }
        var kept: [SavedSearchEntry] = []
        return ordered.filter { e in
            if kept.contains(where: { same($0.file, e.file) && $0.name == e.name }) { return true }
            kept.append(e); return false
        }
    }

    /// Two files that save the same search under the same name.
    static func same(_ a: SearchFile, _ b: SearchFile) -> Bool {
        a.query.trimmingCharacters(in: .whitespaces) == b.query.trimmingCharacters(in: .whitespaces)
            && (a.name ?? "").trimmingCharacters(in: .whitespaces) == (b.name ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Writes a new file named after the search. A name already taken gets a number, as Finder does: `Name 2.afsearch`.
    @discardableResult public func add(_ file: SearchFile) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = freeURL(for: file.name ?? "Search")
        try file.data().write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Changes what a saved file holds, keeping its file name unless the name changed.
    @discardableResult public func update(_ entry: SavedSearchEntry, to file: SearchFile) throws -> URL {
        var url = entry.url
        let now = entry.url.deletingPathExtension().lastPathComponent, wanted = Self.baseName(file.name ?? "")
        if file.name != entry.file.name, wanted != now {
            // Only capitals changing is the same file on most Macs, so it keeps its name without a number.
            url = wanted.lowercased() == now.lowercased()
                ? folder.appendingPathComponent(wanted).appendingPathExtension(SearchFile.fileExtension)
                : freeURL(for: wanted)
            try FileManager.default.moveItem(at: entry.url, to: url)
        }
        try file.data().write(to: url, options: .atomic)
        return url
    }

    func freeURL(for name: String) -> URL {
        let base = Self.baseName(name)
        var n = 1, url = folder.appendingPathComponent(base).appendingPathExtension(SearchFile.fileExtension)
        while FileManager.default.fileExists(atPath: url.path) {
            n += 1; url = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(SearchFile.fileExtension)
        }
        return url
    }

    /// A file name for a search name: no slashes or colons, no leading dot, not empty, not too long.
    public static func baseName(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        s = String(s.prefix(120)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Search" : s
    }
}
