// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import CoreServices
import Foundation

/// How far the list of the newest files is.
public struct RecentStatus: Hashable, Sendable {
    /// Goes up when the newest files changed, so a page showing them can ask again.
    public var version = 0
    /// Folders read so far while the home folder is being read for the first time. nil once it has been.
    public var reading: Int?
    public init(version: Int = 0, reading: Int? = nil) { self.version = version; self.reading = reading }
}

/// The newest files in the home folder, ready before anyone asks.
///
/// The home folder is read once, in the background. After that macOS says which folders change, and only those are read again.
/// What was found is saved, together with macOS's place in its record of changes, so the next launch starts from the saved
/// list and catches up on what happened while the app was closed. The saved file stays on this Mac.
public actor RecentIndex {
    private struct File: Codable { var format: Int, home: String, disk: String, event: UInt64, skipping: [String], date: Date, store: RecentStore.Saved }
    private static let format = 1
    /// Older saved lists are read from scratch: macOS doesn't keep its record of changes forever.
    private static let keepsFor: TimeInterval = 7 * 86_400

    private let home: String
    private var store = RecentStore()
    private var skipping: Set<String> = []
    private var file: URL?
    private var started = false
    private var status = RecentStatus()
    private var listeners: [UUID: AsyncStream<RecentStatus>.Continuation] = [:]
    /// The first full read, or the one after macOS lost track.
    private var reader: Task<Void, Never>?
    private var events: FolderEvents?
    private var eventTask: Task<Void, Never>?
    /// The last change taken in.
    private var event: UInt64 = 0
    private var announcing = false, unsaved = false, saver: Task<Void, Never>?

    public init(home: String) { self.home = home }
    deinit { reader?.cancel(); eventTask?.cancel(); saver?.cancel() }

    // MARK: Starting

    /// Starts reading and watching. Does nothing the second time. `skipping` are paths not to go into, and `file` is where to keep the list.
    public func start(skipping: Set<String>, file: URL?) {
        guard !started else { return }
        started = true
        self.skipping = skipping.union([home + "/Library", home + "/.Trash"]); self.file = file
        if let s = load() { store = s.store; event = s.event } else { event = 0 }
        let fresh = event == 0
        if fresh { event = FSEventsGetCurrentEventId() }
        // Listening starts before reading, so nothing that changes meanwhile is missed.
        let e = FolderEvents(root: home, since: event, excluding: Array(self.skipping))
        events = e
        eventTask = Task.detached(priority: .utility) { [weak self] in for await batch in e.batches { await self?.take(batch) } }
        if fresh { readAll() } else { announce() }
    }

    private func readAll() {
        reader?.cancel()
        status.reading = 0
        reader = Task.detached(priority: .utility) { [weak self, home] in
            // Folders near the top first, so Desktop, Documents and Downloads are there within moments.
            await self?.read([home])
            guard !Task.isCancelled else { return }
            await self?.finishedReading()
        }
    }
    private func finishedReading() {
        reader = nil; status.reading = nil; unsaved = true
        announce(); save()
    }

    /// Reads folders, and the unread ones in them.
    private nonisolated func read(_ folders: [String]) async {
        let skipping = await self.skipping
        var todo = folders, at = 0
        while at < todo.count, !Task.isCancelled {
            let batch = todo[at..<min(at + 32, todo.count)]
            at += batch.count
            let unread = await set(batch.map { Self.list($0, skipping: skipping) })
            todo += unread
            // What was read isn't needed again. A home folder can have hundreds of thousands of folders.
            if at > 10_000 { todo.removeFirst(at); at = 0 }
        }
    }
    private func set(_ listings: [RecentStore.Listing]) -> [String] {
        var unread: [String] = [], changed = false
        for l in listings { let r = store.set(l); unread += r.unread; changed = changed || r.changed }
        if status.reading != nil { status.reading = store.folderCount }
        if changed { unsaved = true }
        if changed || status.reading != nil { announce() }
        return unread
    }

    /// One folder's files, and the folders in it to go into. Empty when it can't be read.
    static func list(_ folder: String, skipping: Set<String>) -> RecentStore.Listing {
        autoreleasepool {
            var out = RecentStore.Listing(folder: folder)
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isVolumeKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
            guard let urls = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: Array(keys)) else { return out }
            if urls.contains(where: { $0.lastPathComponent == RecentRules.cacheMark }) { return out }
            let base = folder == "/" ? "/" : folder + "/"
            for u in urls {
                let name = u.lastPathComponent, path = base + name
                guard !skipping.contains(path), let v = try? u.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true, v.isPackage != true {
                    if v.isVolume != true, !RecentRules.skipsFolder(name) { out.folders.append(name) }
                } else if !RecentRules.skipsFile(name) {
                    out.files.append(FileItem(path: path, isDirectory: false, size: v.isPackage == true ? nil : v.fileSize.map(Int64.init),
                                              modified: v.contentModificationDate ?? .distantPast, created: v.creationDate))
                }
            }
            return out
        }
    }

    // MARK: Keeping up

    private func take(_ batch: FolderEvents.Batch) async {
        var again = Set<String>(), everything = batch.lostTrack
        for c in batch.changes {
            if c.deep, home == c.folder || home.hasPrefix(c.folder == "/" ? "/" : c.folder + "/") { everything = true; break }
            if c.deep, store.knows(c.folder) { store.remove(c.folder); again.insert(c.folder) }
            else if store.knows(c.folder) { again.insert(c.folder) }
            else {
                // A document that is really a folder, such as a Pages file: its own date changed, and the folder it is in is what lists it.
                let up = (c.folder as NSString).deletingLastPathComponent
                if store.knows(up), !RecentRules.skipsFolder((c.folder as NSString).lastPathComponent), !skipping.contains(c.folder) { again.insert(up) }
            }
        }
        if everything { startOver() }
        else {
            // Outer folders first, so a new folder is found before the changes in it.
            if !again.isEmpty { await read(again.sorted { $0.count < $1.count }) }
            if reader == nil, store.isThin { startOver() }
        }
        event = max(event, batch.last)
        if unsaved { saveSoon() }
    }
    private func startOver() { store = RecentStore(); readAll() }

    // MARK: Asking

    /// The newest files that match, at once. nil when there is no list to ask, because nothing started it.
    /// `complete` is false when older files, which aren't kept, could belong in the answer too.
    func newest(_ query: SearchQuery, _ matcher: SearchMatcher, limit: Int) -> (hits: [SearchHit], complete: Bool)? {
        guard started, let sort = query.sort else { return nil }
        let r = store.newest(query, sort, matcher, limit: limit)
        // While the home folder is still being read, what is there so far is the answer, and the page asks again as more comes in.
        return (r.hits, r.complete || (status.reading != nil && query.terms.isEmpty))
    }

    /// The status now, and every time it changes.
    public nonisolated func statuses() -> AsyncStream<RecentStatus> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { c in
            let id = UUID()
            Task { await self.add(id, c) }
            c.onTermination = { [weak self] _ in Task { await self?.drop(id) } }
        }
    }
    private func add(_ id: UUID, _ c: AsyncStream<RecentStatus>.Continuation) { listeners[id] = c; c.yield(status) }
    private func drop(_ id: UUID) { listeners[id] = nil }

    /// Tells the listeners, once for all changes within a second.
    private func announce() {
        guard !announcing else { return }
        announcing = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await self?.tell()
        }
    }
    private func tell() {
        announcing = false
        status.version += 1
        for c in listeners.values { c.yield(status) }
    }

    // MARK: Saving

    /// macOS numbers its changes per disk. A restored or replaced disk starts over.
    private var disk: String {
        var s = stat()
        guard stat(home, &s) == 0, let id = FSEventsCopyUUIDForDevice(s.st_dev) else { return "" }
        return CFUUIDCreateString(nil, id) as String
    }

    private func load() -> (store: RecentStore, event: UInt64)? {
        guard let file, let d = try? Data(contentsOf: file), let f = try? PropertyListDecoder().decode(File.self, from: d),
              f.format == Self.format, f.home == home, !f.disk.isEmpty, f.disk == disk, f.event > 0, f.event <= FSEventsGetCurrentEventId(),
              Set(f.skipping) == skipping, abs(f.date.timeIntervalSinceNow) < Self.keepsFor, let s = RecentStore(f.store) else { return nil }
        return (s, f.event)
    }

    /// Changes are saved now and then. What happens after the last save is read again from macOS's record at the next launch.
    private func saveSoon() {
        guard saver == nil, file != nil else { return }
        saver = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }
    /// Never saves a list that is only partly read.
    public func save() {
        saver?.cancel(); saver = nil
        guard let file, unsaved, status.reading == nil else { return }
        unsaved = false
        let e = PropertyListEncoder(); e.outputFormat = .binary
        let f = File(format: Self.format, home: home, disk: disk, event: event, skipping: skipping.sorted(), date: Date(), store: store.saved)
        guard let d = try? e.encode(f) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
        // It has the names of the person's files in it.
        chmod(file.path, 0o600)
    }
}

/// Folders that changed, from macOS's record of changes, from any point in it.
private final class FolderEvents: @unchecked Sendable {
    struct Change: Sendable {
        var folder: String
        /// macOS combined many changes, so everything inside has to be read again.
        var deep: Bool
    }
    struct Batch: Sendable { var changes: [Change], last: UInt64, lostTrack: Bool }

    let batches: AsyncStream<Batch>
    private let out: AsyncStream<Batch>.Continuation
    private var stream: FSEventStreamRef?

    /// What the event stream holds on to, so it never keeps this object or finds it freed.
    private final class Link: @unchecked Sendable { let out: AsyncStream<Batch>.Continuation; init(_ o: AsyncStream<Batch>.Continuation) { out = o } }

    init(root: String, since: UInt64, excluding: [String]) {
        (batches, out) = AsyncStream.makeStream(of: Batch.self)
        let release: CFAllocatorReleaseCallBack = { p in if let p { Unmanaged<Link>.fromOpaque(p).release() } }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(Link(out)).toOpaque(), retain: nil, release: release, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            guard let info, count > 0 else { return }
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var b = Batch(changes: [], last: 0, lostTrack: false)
            for i in 0..<min(count, list.count) {
                let f = Int(flags[i])
                if f & kFSEventStreamEventFlagEventIdsWrapped != 0 { b.lostTrack = true }
                // Only says that the past is over. It has no folder.
                if f & kFSEventStreamEventFlagHistoryDone != 0 { continue }
                b.last = max(b.last, ids[i])
                let p = list[i]
                b.changes.append(Change(folder: p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p, deep: f & kFSEventStreamEventFlagMustScanSubDirs != 0))
            }
            Unmanaged<Link>.fromOpaque(info).takeUnretainedValue().out.yield(b)
        }
        stream = FSEventStreamCreate(nil, heard, &context, [root] as CFArray, since, 1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        // Library changes all the time. macOS takes at most eight of these, and the rest is ignored later.
        if let stream { FSEventStreamSetExclusionPaths(stream, Array(excluding.sorted { $0.count < $1.count }.prefix(8)) as CFArray) }
        if let stream { FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "recent-files", qos: .utility)); FSEventStreamStart(stream) }
    }
    deinit {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        out.finish()
    }
}
