// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// What counts as one of a person's files, for lists of the newest ones. Without this, caches and package managers fill them:
/// one `npm install` writes more files than most people make in a year.
public enum RecentRules {
    private static let folders: Set<String> = ["node_modules", "bower_components", "DerivedData", "__pycache__"]
    private static let files: Set<String> = [".DS_Store", ".localized", "Icon\r", "CACHEDIR.TAG"]
    /// Downloads that aren't finished, and editors' scratch files.
    private static let endings = [".crdownload", ".download", ".swp"]
    /// A file with this name marks a folder as a cache (bford.info/cachedir). Rust's `target` has one.
    static let cacheMark = "CACHEDIR.TAG"

    /// Folders never looked into. Dot folders hold settings, caches and Git's own files.
    public static func skipsFolder(_ name: String) -> Bool { name.hasPrefix(".") || folders.contains(name) }
    public static func skipsFile(_ name: String) -> Bool {
        files.contains(name) || name.hasPrefix("~$") || name.hasPrefix(".copying-") || endings.contains { name.hasSuffix($0) }
    }
    /// Whether a file belongs in a list of the newest files under `root`, going by its path alone.
    public static func allows(_ path: String, under root: String) -> Bool {
        let parts = path.dropFirst(root == "/" ? 1 : root.count + 1).split(separator: "/").map(String.init)
        guard let name = parts.last, !skipsFile(name) else { return false }
        return !parts.dropLast().contains(where: skipsFolder)
    }
}

/// Keeps the newest hits out of any number of them, one per file.
public struct NewestHits {
    public let sort: SearchQuery.Sort, limit: Int
    private var kept: [String: SearchHit] = [:]
    /// Once there are enough, nothing this old or older can be among the newest.
    private var floor: Date?

    public init(_ sort: SearchQuery.Sort, limit: Int = 1000) { self.sort = sort; self.limit = limit }

    /// Returns whether it may be one of the newest.
    @discardableResult public mutating func add(_ h: SearchHit) -> Bool {
        if let floor, sort.date(of: h.item) <= floor { return false }
        kept[h.id] = h
        if kept.count >= limit * 2 {
            let top = hits
            kept = Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0) })
            floor = top.last.map { sort.date(of: $0.item) }
        }
        return true
    }
    /// Newest first.
    public var hits: [SearchHit] {
        Array(kept.values.sorted {
            let a = sort.date(of: $0.item), b = sort.date(of: $1.item)
            return a != b ? a > b : $0.id < $1.id
        }.prefix(limit))
    }
}

/// The newest files of each kind, by date modified and by date created, and which folders have been read.
///
/// It doesn't hold every file, which could be millions. For each kind it keeps at least the `cap` newest by either date,
/// so a list of only PDFs is as deep as a list of everything. `floors` say from which date on nothing is missing.
struct RecentStore {
    struct Entry: Codable, Hashable {
        var name: String, kind: FileKind, size: Int64?, modified: Date, created: Date
        init(_ i: FileItem) { name = i.name; kind = i.kind; size = i.size; modified = i.modified; created = i.created }
        func date(_ s: SearchQuery.Sort) -> Date { s == .modified ? modified : created }
    }
    /// One folder, as read from the disk.
    struct Listing {
        var folder: String
        var files: [FileItem] = []
        /// The names of the folders in it to go into.
        var folders: [String] = []
    }

    let cap: Int
    private(set) var files: [String: [Entry]] = [:]
    /// Every folder read, by a hash of its path, with the folders in it. Tells which folders are new and which are gone.
    private var tree: [UInt64: [UInt64]] = [:]
    private var counts: [FileKind: Int] = [:]
    /// Everything newer than this is here. No floor: every file of that kind is.
    private(set) var floors: [SearchQuery.Sort: [FileKind: Date]] = [.modified: [:], .created: [:]]
    /// How many files above the floor came or went since it was set.
    private var balance: [SearchQuery.Sort: [FileKind: Int]] = [.modified: [:], .created: [:]]

    init(cap: Int = 2000) { self.cap = cap }

    var count: Int { counts.values.reduce(0, +) }
    var folderCount: Int { tree.count }
    func knows(_ folder: String) -> Bool { tree[Self.hash(folder)] != nil }

    /// So many files went that a list could come up short. Only reading everything again brings the older ones back.
    var isThin: Bool { balance.values.contains { $0.values.contains { $0 < -(cap / 2) } } }

    // MARK: Changing

    /// Takes in what a folder holds now. Returns the folders in it that haven't been read, and whether any file changed.
    mutating func set(_ l: Listing) -> (unread: [String], changed: Bool) {
        let id = Self.hash(l.folder), base = l.folder == "/" ? "/" : l.folder + "/"
        let inside = l.folders.map { ($0, Self.hash(base + $0)) }
        let old = tree[id] ?? [], now = Set(inside.map(\.1)), gone = old.filter { !now.contains($0) }
        tree[id] = inside.map(\.1)
        var changed = false
        if !gone.isEmpty {
            gone.forEach { forget($0) }
            for f in files.keys where f.hasPrefix(base) {
                let first = String(f.dropFirst(base.count).prefix { $0 != "/" })
                if !now.contains(Self.hash(base + first)) { replace(f, with: []); changed = true }
            }
        }
        if replace(l.folder, with: l.files.map(Entry.init)) { changed = true }
        return (inside.filter { tree[$0.1] == nil }.map { base + $0.0 }, changed)
    }

    /// Forgets a folder and everything in it, so it is read again.
    mutating func remove(_ folder: String) {
        forget(Self.hash(folder))
        let base = folder == "/" ? "/" : folder + "/"
        for f in files.keys where f == folder || f.hasPrefix(base) { replace(f, with: []) }
    }

    private mutating func forget(_ id: UInt64) {
        var todo = [id]
        while let n = todo.popLast() { if let kids = tree.removeValue(forKey: n) { todo += kids } }
    }

    @discardableResult private mutating func replace(_ folder: String, with new: [Entry]) -> Bool {
        let old = files[folder] ?? []
        let kept = new.filter { e in SearchQuery.Sort.allCases.contains { isAboveFloor(e, $0) } }.sorted { $0.name < $1.name }
        guard kept != old else { return false }
        for e in old { tally(e, -1) }
        for e in kept { tally(e, 1) }
        files[folder] = kept.isEmpty ? nil : kept
        for k in Set(kept.map(\.kind)) where counts[k, default: 0] > cap * 3 { trim(k) }
        return true
    }
    private func isAboveFloor(_ e: Entry, _ s: SearchQuery.Sort) -> Bool { floors[s]?[e.kind].map { e.date(s) > $0 } ?? true }
    private mutating func tally(_ e: Entry, _ n: Int) {
        counts[e.kind, default: 0] += n
        for s in SearchQuery.Sort.allCases where floors[s]?[e.kind] != nil && isAboveFloor(e, s) { balance[s]?[e.kind, default: 0] += n }
    }

    /// Drops the files of a kind that are among the newest by neither date.
    private mutating func trim(_ kind: FileKind) {
        let all = files.values.joined().filter { $0.kind == kind }
        for s in SearchQuery.Sort.allCases {
            let dates = all.map { $0.date(s) }.sorted(by: >)
            guard dates.count > cap else { continue }
            let was = floors[s]?[kind] ?? .distantPast
            floors[s]?[kind] = max(dates[cap], was)
            balance[s]?[kind] = 0
        }
        var left = 0
        for (f, list) in files where list.contains(where: { $0.kind == kind }) {
            let stay = list.filter { e in e.kind != kind || SearchQuery.Sort.allCases.contains { isAboveFloor(e, $0) } }
            left += stay.reduce(0) { $0 + ($1.kind == kind ? 1 : 0) }
            files[f] = stay.isEmpty ? nil : stay
        }
        counts[kind] = left
    }

    // MARK: Asking

    /// The newest files that match, and whether these are all of the newest: false when older ones that aren't kept here could belong too.
    func newest(_ query: SearchQuery, _ sort: SearchQuery.Sort, _ matcher: SearchMatcher, limit: Int, now: Date = Date()) -> (hits: [SearchHit], complete: Bool) {
        let kinds = Set(FileKind.allCases.filter { (query.kinds.isEmpty || query.kinds.contains($0)) && !query.excludedKinds.contains($0) })
        let floor = kinds.compactMap { floors[sort]?[$0] }.max()
        var all: [(folder: String, entry: Entry)] = []
        for (f, list) in files { for e in list where kinds.contains(e.kind) { all.append((f, e)) } }
        all.sort {
            let a = $0.entry.date(sort), b = $1.entry.date(sort)
            return a != b ? a > b : ($0.folder, $0.entry.name) < ($1.folder, $1.entry.name)
        }
        var hits: [SearchHit] = []
        for (f, e) in all {
            // Below the floor some are missing, so a list that goes there would have holes.
            if let floor, e.date(sort) <= floor { break }
            let item = FileItem(path: (f == "/" ? "/" : f + "/") + e.name, isDirectory: false, size: e.size, modified: e.modified, created: e.created, kind: e.kind)
            if let h = matcher.match(item, text: nil) { hits.append(h); if hits.count == limit { return (hits, true) } }
        }
        // Older files can't match a search for ones changed since a day above the floor.
        let since = sort == .modified ? query.modified?.bounds(now: now).from : nil
        return (hits, floor.map { f in since.map { $0 > f } ?? false } ?? true)
    }

    // MARK: Saving

    struct Saved: Codable {
        var cap: Int, files: [String: [Entry]], tree: Data
        var modifiedFloors: [String: Date], createdFloors: [String: Date], modifiedBalance: [String: Int], createdBalance: [String: Int]
    }
    var saved: Saved {
        // Each folder, how many are in it, and those.
        var words: [UInt64] = []
        for (id, kids) in tree { words.append(id); words.append(UInt64(kids.count)); words += kids }
        func names<T>(_ d: [FileKind: T]?) -> [String: T] { Dictionary(uniqueKeysWithValues: (d ?? [:]).map { ($0.key.rawValue, $0.value) }) }
        return Saved(cap: cap, files: files, tree: words.withUnsafeBufferPointer { Data(buffer: $0) },
                     modifiedFloors: names(floors[.modified]), createdFloors: names(floors[.created]),
                     modifiedBalance: names(balance[.modified]), createdBalance: names(balance[.created]))
    }
    /// nil when it is damaged.
    init?(_ s: Saved) {
        self.init(cap: s.cap)
        var words = [UInt64](repeating: 0, count: s.tree.count / 8)
        _ = words.withUnsafeMutableBytes { s.tree.copyBytes(to: $0) }
        var i = 0
        while i < words.count {
            guard i + 1 < words.count, words[i + 1] <= UInt64(words.count - i - 2) else { return nil }
            let n = Int(words[i + 1])
            tree[words[i]] = Array(words[(i + 2)..<(i + 2 + n)])
            i += 2 + n
        }
        func kinds<T>(_ d: [String: T]) -> [FileKind: T] { Dictionary(uniqueKeysWithValues: d.compactMap { k, v in FileKind(rawValue: k).map { ($0, v) } }) }
        floors = [.modified: kinds(s.modifiedFloors), .created: kinds(s.createdFloors)]
        balance = [.modified: kinds(s.modifiedBalance), .created: kinds(s.createdBalance)]
        files = s.files
        for e in files.values.joined() { counts[e.kind, default: 0] += 1 }
    }

    /// FNV-1a. Swift's own hashes change every time the app opens, and these are saved.
    static func hash(_ s: String) -> UInt64 { s.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }
}
