// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import CoreServices
import Foundation

/// The files on this Mac.
public final class DiskFileSource: FileSource, @unchecked Sendable {
    public let home: String
    public let isSample = false
    private let watcher: DiskWatcher
    private let gitReader = GitReader()
    private var fm: FileManager { .default }

    /// `watching` is the folder whose changes are reported, with everything inside it.
    public init(home: String = NSHomeDirectory(), watching root: String = "/") {
        self.home = home
        watcher = DiskWatcher(root: root)
    }

    // MARK: Reading

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]

    public func list(_ folder: String) async throws -> [FileItem] {
        guard let i = read(folder) else { throw FileSourceError.notFound(folder) }
        guard i.isDirectory else { throw FileSourceError.notAFolder(folder) }
        let urls: [URL]
        do { urls = try fm.contentsOfDirectory(at: URL(fileURLWithPath: Self.real(folder), isDirectory: true), includingPropertiesForKeys: Array(Self.keys)) }
        catch let e as CocoaError where e.code == .fileReadNoPermission { throw FileSourceError.noPermission(folder) }
        let base = folder == "/" ? "/" : folder + "/"
        return urls.compactMap { u in autoreleasepool { Self.read(u, as: base + u.lastPathComponent) } }
    }

    public func item(_ path: String) async -> FileItem? { read(path) }
    private func read(_ path: String) -> FileItem? { Self.read(URL(fileURLWithPath: path), as: path) }

    private static func read(_ url: URL, as path: String) -> FileItem? {
        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
        var folder = v.isDirectory == true && v.isPackage != true, size = v.fileSize
        if v.isSymbolicLink == true, let t = try? URL(fileURLWithPath: real(path)).resourceValues(forKeys: keys) {
            folder = t.isDirectory == true && t.isPackage != true; size = t.fileSize
        }
        let modified = v.contentModificationDate ?? .distantPast
        return FileItem(path: path, isDirectory: folder, size: folder || v.isPackage == true ? nil : size.map(Int64.init), modified: modified, created: v.creationDate)
    }

    /// The path with links followed. `contentsOfDirectory` does not open a link to a folder by itself.
    static func real(_ path: String) -> String {
        guard let p = realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }

    public func text(_ path: String) async -> String? { Self.text(path, limit: 200_000) }

    public func isText(_ item: FileItem) -> Bool {
        guard !item.isDirectory, !item.isFormatted else { return false }
        var s = stat()
        guard stat(item.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size > 0 else { return false }
        // Looking into a file that is only in the cloud would download it just to show a menu.
        return s.st_flags & UInt32(SF_DATALESS) != 0 ? item.hasTextName : Self.text(item.path, limit: 8000) != nil
    }
    public func wholeText(_ path: String) async throws -> String {
        let name = (path as NSString).lastPathComponent
        var s = stat()
        guard stat(path, &s) == 0 else { throw FileSourceError.notFound(path) }
        guard s.st_mode & S_IFMT == S_IFREG else { throw FileSourceError.notText(name) }
        guard s.st_size <= 50_000_000 else { throw FileSourceError.tooBigToCopy(name) }
        var d = try Data(contentsOf: URL(fileURLWithPath: path))
        // The mark some Windows apps put first would be pasted as an invisible character.
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        guard !d.prefix(8000).contains(0), let t = String(data: d, encoding: .utf8) else { throw FileSourceError.notText(name) }
        return t
    }

    /// The start of a file, if it is text. Files that are only in the cloud are left there.
    private static func text(_ path: String, limit: Int) -> String? {
        var s = stat()
        guard stat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, s.st_flags & UInt32(SF_DATALESS) == 0,
              let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        guard var d = try? h.read(upToCount: limit), !d.prefix(8000).contains(0) else { return nil }
        // The cut can land inside a character.
        for _ in 0..<4 { if let t = String(data: d, encoding: .utf8) { return t }; if d.isEmpty { break }; d.removeLast() }
        return nil
    }

    public func locations() async -> [Location] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsLocalKey]
        var out: [Location] = (fm.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []).map { u in
            let v = try? u.resourceValues(forKeys: keys)
            let kind: Location.Kind = u.path == "/" ? .internalDisk : v?.volumeIsLocal == false ? .network : v?.volumeIsRemovable == true ? .removable : v?.volumeIsInternal == true ? .internalDisk : .external
            return Location(name: v?.volumeName ?? u.lastPathComponent, path: u.path, kind: kind)
        }
        let iCloud = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        if fm.fileExists(atPath: iCloud) { out.append(Location(name: "iCloud Drive", path: iCloud, kind: .cloud)) }
        // Google Drive, Dropbox, OneDrive and others, in folders such as "GoogleDrive-someone@example.com".
        let clouds = home + "/Library/CloudStorage"
        for n in ((try? fm.contentsOfDirectory(atPath: clouds)) ?? []).sorted() where !n.hasPrefix(".") {
            let name = n.hasPrefix("GoogleDrive") ? "Google Drive" : String(n.prefix { $0 != "-" })
            out.append(Location(name: name, path: clouds + "/" + n, kind: .cloud))
        }
        return out
    }

    public func eject(_ location: Location) async throws {
        try await fm.unmountVolume(at: URL(fileURLWithPath: location.path), options: [.allPartitionsAndEjectDisk, .withoutUI])
    }

    public func freeSpace(_ path: String) async -> Int64? {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return v?.volumeAvailableCapacity.map(Int64.init)
    }

    public func git(_ folder: String) async throws -> GitInfo? { try await gitReader.read(folder) }
    public func gitDetails(_ root: String, opening: [String]) async throws -> GitDetails { try await gitReader.details(root, opening: opening) }
    public func gitDiff(_ target: GitTarget) async throws -> GitDiff { try await gitReader.diff(target) }
    public func gitHistory(_ target: GitTarget, isFolder: Bool) async throws -> GitHistory { try await gitReader.history(target, isFolder: isFolder) }
    public func gitDiff(_ entry: GitHistory.Entry, of target: GitTarget) async throws -> GitDiff { try await gitReader.diff(entry, of: target) }
    public func gitBlame(_ root: String, path: String) async throws -> GitBlame { try await gitReader.blame(root, path: path) }
    public func gitPage(_ root: String, commit: String) async throws -> URL { try await gitReader.page(root, commit: commit) }
    public func gitPage(_ root: String, path: String?) async throws -> URL { try await gitReader.page(root, path: path) }
    public func gitPullRequest(_ info: GitInfo) async -> GitPullRequest? { await gitReader.pullRequest(info) }
    public func gitPage(_ request: GitPullRequest, root: String, path: String) async -> URL { await gitReader.page(request, root: root, path: path) }
    public func git(_ action: GitAction, in root: String) async throws -> GitResult { try await GitWorker(reader: gitReader).perform(action, in: root) }
    public func commit(_ request: GitCommitRequest, in root: String) async throws -> GitResult { try await GitWorker(reader: gitReader).commit(request, in: root) }

    // MARK: Searching

    private static let searchLimit = 1000

    /// Reads the disk as it goes; there is no index yet. Matches arrive in batches.
    public func search(_ query: SearchQuery) -> AsyncThrowingStream<[SearchHit], Error> {
        AsyncThrowingStream { c in
            let task = Task.detached(priority: .userInitiated) { [self] in
                do { try walk(query, SearchMatcher(query)) { c.yield($0) }; c.finish() } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    private func walk(_ query: SearchQuery, _ matcher: SearchMatcher, found: ([SearchHit]) -> Void) throws {
        let scope = query.scope, root = Self.real(scope)
        // Skipped unless the search starts inside them: other apps' data, which macOS asks about, and second views of the same disk.
        let skipped = Set([trashPath, home + "/Library", "/System/Volumes", "/Volumes", "/dev"].filter { scope != $0 && !scope.hasPrefix($0 + "/") })
        let wantsText = query.target != .names && !query.text.trimmingCharacters(in: .whitespaces).isEmpty
        guard let walker = fm.enumerator(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: wantsText || query.hasFilters ? Array(Self.keys) : [.isPackageKey],
                                         options: .skipsPackageDescendants, errorHandler: { _, _ in true }) else { return }
        var batch: [SearchHit] = [], names = 0, contents = 0, sent = Date()
        var more = true
        while more {
            try Task.checkCancellation()
            more = autoreleasepool {
                guard let url = walker.nextObject() as? URL else { return false }
                let path = root == scope ? url.path : scope + url.path.dropFirst(root.count)
                if skipped.contains(path) { walker.skipDescendants(); return true }
                if !query.includeHidden, url.lastPathComponent.hasPrefix(".") { walker.skipDescendants(); return true }
                // Reading a file's details is the slow part, so skip it when nothing could match.
                let byName = names < Self.searchLimit && matcher.couldMatch(name: url.lastPathComponent)
                guard byName || (wantsText && contents < Self.searchLimit), let item = Self.read(url, as: path) else { return true }
                var hit = byName ? matcher.match(item, text: nil) : nil
                if hit == nil, wantsText, contents < Self.searchLimit, !item.isDirectory, [.code, .document, .spreadsheet, .other].contains(item.kind),
                   (item.size ?? .max) <= 2_000_000, let text = Self.text(path, limit: 2_000_000) {
                    hit = matcher.match(item, text: text)
                    if hit?.place == .name { hit = nil } // past the limit for names
                }
                if let hit { batch.append(hit); if hit.place == .name { names += 1 } else { contents += 1 } }
                return names < Self.searchLimit || (wantsText && contents < Self.searchLimit)
            }
            if !batch.isEmpty, Date().timeIntervalSince(sent) > 0.25 { found(batch); batch = []; sent = Date() }
        }
        if !batch.isEmpty { found(batch) }
    }

    // MARK: Changing

    /// True for a link that points nowhere too, so nothing is ever written over.
    private func exists(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) == 0 }
    private func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    private func name(_ p: String) -> String { (p as NSString).lastPathComponent }
    private func join(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }

    private func requireFolder(_ path: String) throws {
        guard let f = read(path) else { throw FileSourceError.notFound(path) }
        guard f.isDirectory else { throw FileSourceError.notAFolder(path) }
    }

    /// "Notes.txt" becomes "Notes 2.txt" when the name is taken.
    private func freePath(_ name: String, in folder: String) -> String {
        guard exists(join(folder, name)) else { return join(folder, name) }
        let ns = name as NSString, hasExt = !ns.pathExtension.isEmpty && !ns.deletingPathExtension.isEmpty
        let base = hasExt ? ns.deletingPathExtension : name, ext = hasExt ? "." + ns.pathExtension : ""
        var n = 2
        while exists(join(folder, "\(base) \(n)\(ext)")) { n += 1 }
        return join(folder, "\(base) \(n)\(ext)")
    }

    public func newFolder(in folder: String) async throws -> String {
        try requireFolder(folder)
        let p = freePath("New Folder", in: folder)
        try fm.createDirectory(atPath: p, withIntermediateDirectories: false)
        watcher.notify([folder])
        return p
    }

    public func rename(_ path: String, to new: String) async throws -> String {
        guard exists(path) else { throw FileSourceError.notFound(path) }
        guard !new.isEmpty, !new.contains("/"), new != ".", new != ".." else { throw FileSourceError.badName(new) }
        guard new != name(path) else { return path }
        let to = join(parent(path), new)
        // On most Macs "notes" and "Notes" are the same file, and changing only the capitals is fine.
        var a = stat(), b = stat()
        if lstat(to, &b) == 0 {
            guard lstat(path, &a) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev, new.lowercased() == name(path).lowercased() else { throw FileSourceError.nameTaken(new) }
        }
        try fm.moveItem(atPath: path, toPath: to)
        watcher.notify([parent(path), path])
        return to
    }

    public func duplicate(_ paths: [String]) async throws -> [String] {
        for p in paths where !exists(p) { throw FileSourceError.notFound(p) }
        defer { watcher.notify(Set(paths.map(parent))) }
        return try paths.map { p in
            let to = freePath(name(p), in: parent(p))
            try fm.copyItem(atPath: p, toPath: to)
            return to
        }
    }

    public func transfer(_ paths: [String], to folder: String, copy: Bool) async throws -> [Transfer] {
        try requireFolder(folder)
        // Check everything first, so a bad item does not leave the job half done.
        let inside = Self.real(folder)
        for p in paths {
            guard exists(p) else { throw FileSourceError.notFound(p) }
            // A link to a folder is moved as a link, so only a real folder can end up inside itself.
            let from = join(Self.real(parent(p)), name(p))
            if inside == from || inside.hasPrefix(from + "/") { throw FileSourceError.intoItself(name(p)) }
        }
        defer { watcher.notify(Set(paths.map(parent) + [folder])) }
        var out: [Transfer] = []
        do {
            for p in paths where copy || parent(p) != folder {
                let to = freePath(name(p), in: folder)
                if copy { try fm.copyItem(atPath: p, toPath: to) } else { try fm.moveItem(atPath: p, toPath: to) }
                out.append(Transfer(from: p, to: to))
            }
        } catch {
            if !copy { putBack(out.map { ($0.to, $0.from) }) }
            throw error
        }
        return out
    }

    public func trash(_ paths: [String]) async throws -> [TrashedItem] {
        for p in paths where !exists(p) { throw FileSourceError.notFound(p) }
        defer { watcher.notify(Set(paths.map(parent) + [trashPath])) }
        var out: [TrashedItem] = []
        do {
            for p in paths {
                var to: NSURL?
                try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &to)
                if let t = to?.path { out.append(TrashedItem(original: p, inTrash: t)) }
            }
        } catch { putBack(out.map { ($0.inTrash, $0.original) }); throw error }
        return out
    }

    /// After a failure part way, so a job either happens or doesn't.
    private func putBack(_ moves: [(from: String, to: String)]) {
        for m in moves.reversed() where !exists(m.to) { try? fm.moveItem(atPath: m.from, toPath: m.to) }
    }

    public func restore(_ items: [TrashedItem]) async throws {
        for t in items { try requireFolder(parent(t.original)) }
        defer { watcher.notify(Set(items.map { parent($0.original) } + [trashPath])) }
        for t in items { try fm.moveItem(atPath: t.inTrash, toPath: freePath(name(t.original), in: parent(t.original))) }
    }

    /// Deletes for good. The app asks first.
    public func emptyTrash() async throws {
        defer { watcher.notify([trashPath]) }
        let inside: [String]
        do { inside = try fm.contentsOfDirectory(atPath: trashPath) }
        catch let e as CocoaError where e.code == .fileReadNoPermission { throw FileSourceError.noPermission(trashPath) }
        for n in inside { try fm.removeItem(atPath: join(trashPath, n)) }
    }

    public func changes() -> AsyncStream<Set<String>> { watcher.stream() }
}

/// Reports folders whose contents changed, from this app or any other.
private final class DiskWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [UUID: AsyncStream<Set<String>>.Continuation] = [:]
    private var events: FSEventStreamRef?
    private let queue = DispatchQueue(label: "disk-changes")

    init(root: String) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            Unmanaged<DiskWatcher>.fromOpaque(info).takeUnretainedValue().notify(Set(list.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }))
        }
        events = FSEventStreamCreate(nil, heard, &context, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        if let events { FSEventStreamSetDispatchQueue(events, queue); FSEventStreamStart(events) }
    }
    deinit { if let events { FSEventStreamStop(events); FSEventStreamInvalidate(events); FSEventStreamRelease(events) } }

    func stream() -> AsyncStream<Set<String>> {
        AsyncStream { c in
            let id = UUID()
            lock.withLock { listeners[id] = c }
            c.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.listeners.removeValue(forKey: id) } }
        }
    }
    func notify(_ folders: Set<String>) { for c in lock.withLock({ Array(listeners.values) }) { c.yield(folders) } }
}
