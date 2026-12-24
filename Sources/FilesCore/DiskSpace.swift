// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// One thing found while measuring a folder: a file, a folder, a package such as an app (measured whole, as one item),
/// or a folder that couldn't be read.
public struct UsageEntry: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable { case file, folder, package, unreadable }
    public var path: String
    public var kind: Kind
    /// The space it takes on the disk. Always 0 for folders: their size is what is inside them.
    public var bytes: Int64
    public var modified: Date
    public init(path: String, kind: Kind, bytes: Int64, modified: Date) { self.path = path; self.kind = kind; self.bytes = bytes; self.modified = modified }
}

/// What a measured folder holds, for the Disk Space window. One measure fills it; looking around it measures nothing again.
/// It fills on one thread while the window reads it on another, so every use takes the lock.
public final class SpaceTree: @unchecked Sendable {
    public struct Row: Hashable, Sendable, Identifiable {
        public var path: String, name: String, kind: UsageEntry.Kind
        public var bytes: Int64
        /// Files inside, counting a package as one. 1 for a file.
        public var files: Int
        /// For a folder, the newest change to anything inside it.
        public var modified: Date
        public var id: String { path }
        public var isFolder: Bool { kind == .folder }
        public var parent: String { (path as NSString).deletingLastPathComponent }
    }
    /// A folder's contents, biggest first. A folder of many small things lists the biggest, and sums up the rest.
    public struct Listing: Hashable, Sendable {
        public var rows: [Row]
        public var more: Int, moreBytes: Int64
    }

    private struct Node {
        var name: String, parent: Int, kind: UsageEntry.Kind
        var bytes: Int64, files: Int, modified: Date
        var children: [Int] = []
        var gone = false
    }

    public let root: String
    private let lock = NSLock()
    private var nodes: [Node]
    private var folders: [String: Int]
    private var unreadablePaths: [String] = []
    private var changes = 0

    public init(root: String) {
        self.root = root
        nodes = [Node(name: root, parent: -1, kind: .folder, bytes: 0, files: 0, modified: .distantPast)]
        folders = [root: 0]
    }

    // MARK: Filling

    public func add(_ entries: [UsageEntry]) {
        lock.withLock {
            for e in entries { insert(e) }
            changes += 1
        }
    }

    private func isInside(_ p: String) -> Bool { p.hasPrefix(root == "/" ? "/" : root + "/") && p != root }
    private static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    private static func name(_ p: String) -> String { (p as NSString).lastPathComponent }

    private func insert(_ e: UsageEntry) {
        if e.kind == .unreadable { if e.path == root || isInside(e.path) { unreadablePaths.append(e.path) }; return }
        guard isInside(e.path) else { return }
        // A folder can be made before its own entry, for something inside it that came first.
        if e.kind == .folder, let id = folders[e.path] {
            if e.modified > nodes[id].modified { nodes[id].modified = e.modified }
            return
        }
        let pid = folder(Self.parent(e.path)), id = nodes.count
        nodes.append(Node(name: Self.name(e.path), parent: pid, kind: e.kind, bytes: e.bytes, files: e.kind == .folder ? 0 : 1, modified: e.modified))
        nodes[pid].children.append(id)
        if e.kind == .folder { folders[e.path] = id; newer(e.modified, from: pid) }
        else { change(from: pid, bytes: e.bytes, files: 1); newer(e.modified, from: pid) }
    }

    private func folder(_ path: String) -> Int {
        if let id = folders[path] { return id }
        let pid = folder(Self.parent(path)), id = nodes.count
        nodes.append(Node(name: Self.name(path), parent: pid, kind: .folder, bytes: 0, files: 0, modified: .distantPast))
        nodes[pid].children.append(id); folders[path] = id
        return id
    }

    /// Adds to a folder and every folder above it.
    private func change(from id: Int, bytes: Int64, files: Int) {
        var p = id
        while p >= 0 { nodes[p].bytes += bytes; nodes[p].files += files; p = nodes[p].parent }
    }
    private func newer(_ d: Date, from id: Int) {
        var p = id
        while p >= 0, d > nodes[p].modified { nodes[p].modified = d; p = nodes[p].parent }
    }

    // MARK: Reading

    /// Goes up whenever anything changes, so a view can tell when to read again.
    public var version: Int { lock.withLock { changes } }
    public var bytes: Int64 { lock.withLock { nodes[0].bytes } }
    public var files: Int { lock.withLock { nodes[0].files } }
    /// Folders that macOS wouldn't let the measure read, so what is in them isn't counted.
    public var unreadable: [String] { lock.withLock { unreadablePaths } }

    private func path(of id: Int) -> String {
        var names: [String] = [], i = id
        while i > 0 { names.append(nodes[i].name); i = nodes[i].parent }
        let rest = names.reversed().joined(separator: "/")
        return rest.isEmpty ? root : (root == "/" ? "/" : root + "/") + rest
    }
    private func row(_ id: Int) -> Row {
        let n = nodes[id]
        return Row(path: path(of: id), name: id == 0 ? Self.name(root) : n.name, kind: n.kind, bytes: n.bytes, files: n.files, modified: n.modified)
    }
    private func isGone(_ id: Int) -> Bool {
        var i = id
        while i >= 0 { if nodes[i].gone { return true }; i = nodes[i].parent }
        return false
    }
    private func find(_ path: String) -> Int? {
        if let id = folders[path] { return id }
        guard isInside(path), let pid = folders[Self.parent(path)] else { return nil }
        let name = Self.name(path)
        return nodes[pid].children.first { nodes[$0].name == name }
    }

    /// The folder itself, with its totals. nil when it wasn't measured, or has since gone to the Trash.
    public func folderRow(_ path: String) -> Row? {
        lock.withLock { folders[path].flatMap { isGone($0) ? nil : row($0) } }
    }

    public func listing(_ path: String, limit: Int = 500) -> Listing? {
        lock.withLock {
            guard let id = folders[path], !isGone(id) else { return nil }
            let kids = nodes[id].children.filter { !nodes[$0].gone }.sorted {
                nodes[$0].bytes != nodes[$1].bytes ? nodes[$0].bytes > nodes[$1].bytes : nodes[$0].name.localizedStandardCompare(nodes[$1].name) == .orderedAscending
            }
            let shown = kids.prefix(limit), rest = kids.dropFirst(limit)
            return Listing(rows: shown.map { row($0) }, more: rest.count, moreBytes: rest.reduce(0) { $0 + nodes[$1].bytes })
        }
    }

    /// The biggest files anywhere inside the folder, biggest first. A package counts as one file and is never looked into.
    public func largest(under path: String, limit: Int = 200) -> [Row] {
        lock.withLock {
            guard let start = folders[path], !isGone(start), limit > 0 else { return [] }
            // Smallest first, so the one to drop is always at the front.
            var top: [(bytes: Int64, id: Int)] = [], todo = [start]
            while let f = todo.popLast() {
                for c in nodes[f].children where !nodes[c].gone {
                    let n = nodes[c]
                    if n.kind == .folder { todo.append(c); continue }
                    guard top.count < limit || n.bytes > top[0].bytes else { continue }
                    let at = top.firstIndex { $0.bytes >= n.bytes } ?? top.count
                    top.insert((bytes: n.bytes, id: c), at: at)
                    if top.count > limit { top.removeFirst() }
                }
            }
            return top.reversed().map { row($0.id) }
        }
    }

    /// The rows at these paths, in the order of their size. Something inside a folder that is also listed is left out, so nothing counts twice.
    public func rows(at paths: Set<String>) -> [Row] {
        lock.withLock {
            var out: [Row] = [], names: [String: Set<String>] = [:]
            for p in paths where isInside(p) {
                var up = Self.parent(p)
                while isInside(up), !paths.contains(up) { up = Self.parent(up) }
                if isInside(up) { continue }
                if let id = folders[p] { if !isGone(id) { out.append(row(id)) } } else { names[Self.parent(p), default: []].insert(Self.name(p)) }
            }
            // One look through each folder, however many of its files are asked for.
            for (parent, wanted) in names {
                guard let pid = folders[parent], !isGone(pid) else { continue }
                for c in nodes[pid].children where !nodes[c].gone && wanted.contains(nodes[c].name) { out.append(row(c)) }
            }
            return out.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }
        }
    }

    /// The boxes for a map of a folder, filling a space of this size. Each folder comes before what is in it.
    public func map(_ path: String, in size: CGSize) -> [SpaceMap.Tile] {
        lock.withLock {
            guard let id = folders[path], !isGone(id), size.width > 20, size.height > 20 else { return [] }
            var out: [SpaceMap.Tile] = []
            place(id, in: CGRect(origin: .zero, size: size), depth: 0, &out)
            return out
        }
    }

    /// Adds the boxes for what is in a folder. False when everything in it is too small to draw.
    @discardableResult private func place(_ folder: Int, in rect: CGRect, depth: Int, _ out: inout [SpaceMap.Tile]) -> Bool {
        var kids: [(id: Int, bytes: Int64)] = [], sum: Int64 = 0
        for c in nodes[folder].children where !nodes[c].gone && nodes[c].bytes > 0 { sum += nodes[c].bytes }
        guard sum > 0 else { return false }
        let scale = rect.width * rect.height / CGFloat(sum)
        var small = 0, smallBytes: Int64 = 0
        for c in nodes[folder].children where !nodes[c].gone && nodes[c].bytes > 0 {
            if CGFloat(nodes[c].bytes) * scale >= SpaceMap.smallest { kids.append((c, nodes[c].bytes)) } else { small += 1; smallBytes += nodes[c].bytes }
        }
        guard !kids.isEmpty || depth == 0 else { return false }
        // -1 is all the small things together.
        if smallBytes > 0 { kids.append((-1, smallBytes)) }
        kids.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        for (kid, piece) in zip(kids, SpaceMap.split(kids.map { Double($0.bytes) }, in: rect)) {
            let box = piece.insetBy(dx: min(SpaceMap.gap / 2, piece.width / 4), dy: min(SpaceMap.gap / 2, piece.height / 4))
            guard kid.id >= 0 else {
                let f = nodes[folder]
                out.append(.init(path: self.path(of: folder), name: f.name, kind: .folder, content: .smaller(small), group: .other, bytes: smallBytes, modified: .distantPast, rect: box, depth: depth))
                continue
            }
            let n = nodes[kid.id], at = out.count
            out.append(.init(path: self.path(of: kid.id), name: n.name, kind: n.kind, content: .item, group: .of(name: n.name, kind: n.kind), bytes: n.bytes, modified: n.modified, rect: box, depth: depth))
            guard n.kind == .folder, depth < SpaceMap.deepest, box.width >= 60, box.height >= 46 else { continue }
            let pad = SpaceMap.padding
            let inside = CGRect(x: box.minX + pad, y: box.minY + SpaceMap.nameHeight, width: box.width - pad * 2, height: box.height - SpaceMap.nameHeight - pad)
            if place(kid.id, in: inside, depth: depth + 1, &out) { out[at].content = .frame }
        }
        return true
    }

    // MARK: After the Trash

    /// Takes things that went to the Trash out of the totals, without measuring again. Returns what to give `putBack` to undo it.
    public func remove(_ paths: [String]) -> [Int] {
        lock.withLock {
            var out: [Int] = []
            // Outer folders first, so something inside one that also went isn't taken off twice.
            for p in paths.sorted(by: { $0.count < $1.count }) {
                guard let id = find(p), id != 0, !isGone(id) else { continue }
                nodes[id].gone = true
                change(from: nodes[id].parent, bytes: -nodes[id].bytes, files: -nodes[id].files)
                out.append(id)
            }
            changes += 1
            return out
        }
    }

    /// Undoes `remove`.
    public func putBack(_ ids: [Int]) {
        lock.withLock {
            for id in ids.reversed() where id > 0 && id < nodes.count && nodes[id].gone {
                nodes[id].gone = false
                change(from: nodes[id].parent, bytes: nodes[id].bytes, files: nodes[id].files)
            }
            changes += 1
        }
    }

    // MARK: Rules

    /// Places a measure never goes into unless it starts there: other views of the same disk, and devices.
    public static func skipped(measuring root: String) -> Set<String> {
        Set(["/System/Volumes", "/Volumes", "/dev", "/net", "/Network"].filter { root != $0 && !root.hasPrefix($0 + "/") })
    }

    /// Whether Disk Space may move this to the Trash. Never macOS's own folders, the top of a drive, the home folder,
    /// its Library and the folders straight inside it, or anything already in the Trash.
    public static func mayTrash(_ path: String, home: String) -> Bool {
        let p = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard p.hasPrefix("/"), !p.contains("/../"), !p.hasSuffix("/..") else { return false }
        let library = home + "/Library", trash = home + "/.Trash"
        if [home, library, trash, "/Users", "/Volumes"].contains(p) { return false }
        // The top of the disk, and the top of each drive.
        let parts = p.split(separator: "/")
        if parts.count <= 1 { return false }
        if parts[0] == "Volumes", parts.count <= 2 { return false }
        for system in ["/System", "/usr", "/bin", "/sbin", "/private", "/Library/Apple"] where p.hasPrefix(system + "/") {
            if !p.hasPrefix("/usr/local/") { return false }
        }
        if [library, "/Library", "/Users"].contains(Self.parent(p)) || p.hasPrefix(trash + "/") { return false }
        for cloud in [library + "/Mobile Documents", library + "/CloudStorage"] where Self.parent(p) == cloud { return false }
        return true
    }
}

// MARK: - Measuring the real disk

/// Walks a folder once and reports everything in it. Used by `DiskFileSource.measure`.
struct DiskMeasure {
    let root: String, skipping: Set<String>

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isVolumeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey, .linkCountKey]
    private static let keySet = Set(keys)
    private static let packageKeys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .linkCountKey]

    /// Folders the walk couldn't open. The error handler runs on the walking thread, but it is a closure macOS keeps, so this is locked.
    private final class Failures: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        func add(_ p: String) { lock.withLock { paths.append(p) } }
        func take() -> [String] { lock.withLock { defer { paths = [] }; return paths } }
    }

    func run(_ send: ([UsageEntry]) -> Void) throws {
        let fm = FileManager.default, real = DiskFileSource.real(root)
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: real, isDirectory: &isFolder), isFolder.boolValue else { throw FileSourceError.notAFolder(root) }
        let failures = Failures()
        func shown(_ p: String) -> String { real == root || !p.hasPrefix(real) ? p : root + p.dropFirst(real.count) }
        guard let walker = fm.enumerator(at: URL(fileURLWithPath: real, isDirectory: true), includingPropertiesForKeys: Self.keys, options: [],
                                         errorHandler: { url, _ in failures.add(url.path); return true }) else { throw FileSourceError.notFound(root) }
        // A file with several hard links takes its space once.
        var linked = Set<UInt64>(), batch: [UsageEntry] = [], count = 0, sent = Date()
        while true {
            if Task.isCancelled { throw CancellationError() }
            let more: Bool = autoreleasepool {
                guard let url = walker.nextObject() as? URL else { return false }
                let path = shown(url.path)
                if skipping.contains(path) { walker.skipDescendants(); return true }
                guard let v = try? url.resourceValues(forKeys: Self.keySet) else { return true }
                let modified = v.contentModificationDate ?? .distantPast
                if v.isDirectory == true, v.isSymbolicLink != true {
                    // Another drive mounted in here is measured on its own.
                    if v.isVolume == true { walker.skipDescendants(); return true }
                    if v.isPackage == true {
                        walker.skipDescendants()
                        batch.append(UsageEntry(path: path, kind: .package, bytes: Self.packageBytes(url, &linked), modified: modified))
                    } else {
                        batch.append(UsageEntry(path: path, kind: .folder, bytes: 0, modified: modified))
                    }
                } else {
                    batch.append(UsageEntry(path: path, kind: .file, bytes: Self.bytes(v, url, &linked), modified: modified))
                }
                return true
            }
            for f in failures.take() { batch.append(UsageEntry(path: shown(f), kind: .unreadable, bytes: 0, modified: .distantPast)) }
            count += 1
            if !batch.isEmpty, !more || batch.count >= 5000 || (count % 512 == 0 && Date().timeIntervalSince(sent) > 0.2) {
                send(batch); batch = []; sent = Date()
            }
            if !more { break }
        }
        if !batch.isEmpty { send(batch) }
    }

    private static func bytes(_ v: URLResourceValues, _ url: URL, _ linked: inout Set<UInt64>) -> Int64 {
        let n = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        if (v.linkCount ?? 1) > 1, v.isSymbolicLink != true {
            var s = stat()
            if lstat(url.path, &s) == 0, !linked.insert(UInt64(s.st_ino)).inserted { return 0 }
        }
        return n
    }

    private static func packageBytes(_ url: URL, _ linked: inout Set<UInt64>) -> Int64 {
        guard let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(packageKeys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        var sum: Int64 = 0
        while let u = inside.nextObject() as? URL {
            if Task.isCancelled { return sum }
            autoreleasepool {
                guard let v = try? u.resourceValues(forKeys: packageKeys), v.isDirectory != true else { return }
                sum += bytes(v, u, &linked)
            }
        }
        return sum
    }
}

extension DiskFileSource {
    /// Measures everything inside a folder, in batches, on a background thread. Stops when the stream is dropped.
    public func measure(_ root: String, skipping: Set<String>) -> AsyncThrowingStream<[UsageEntry], Error> {
        AsyncThrowingStream { c in
            let task = Task.detached(priority: .utility) {
                do { try DiskMeasure(root: root, skipping: skipping).run { c.yield($0) }; c.finish() } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}
