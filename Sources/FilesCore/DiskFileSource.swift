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
    private let recentIndex: RecentIndex
    private var fm: FileManager { .default }

    /// `watching` is the folder whose changes are reported, with everything inside it.
    public init(home: String = NSHomeDirectory(), watching root: String = "/") {
        self.home = home
        watcher = DiskWatcher(root: root)
        recentIndex = RecentIndex(home: home)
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

    public func startRecents(skipping: Set<String>, file: URL?) { Task { await recentIndex.start(skipping: skipping, file: file) } }
    public func recents() -> AsyncStream<RecentStatus> { recentIndex.statuses() }

    /// Reads the disk as it goes. Matches arrive in batches. Only the newest files of the home folder are known beforehand, for `sort:`.
    public func search(_ query: SearchQuery) -> AsyncThrowingStream<[SearchHit], Error> {
        AsyncThrowingStream { c in
            let task = Task.detached(priority: .userInitiated) { [self] in
                do {
                    let matcher = try SearchMatcher(query)
                    if query.sort != nil, matcher.root == home, !query.kinds.contains(.folder), !matcher.needsTextForNames,
                       let known = await recentIndex.newest(query, matcher, limit: Self.searchLimit) {
                        if !known.hits.isEmpty { c.yield(known.hits) }
                        // Words can also be inside files, and older files aren't kept. Then the disk has the rest.
                        if known.complete, !query.needsContents { c.finish(); return }
                    }
                    try walk(query, matcher) { c.yield($0) }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    private func walk(_ query: SearchQuery, _ matcher: SearchMatcher, found: ([SearchHit]) -> Void) throws {
        let scope = matcher.root, root = Self.real(scope)
        // Skipped unless the search starts inside them: other apps' data, which macOS asks about, and second views of the same disk.
        let skipped = Set([trashPath, home + "/Library", "/System/Volumes", "/Volumes", "/dev", "/net", "/Network"].filter { scope != $0 && !scope.hasPrefix($0 + "/") })
        let wantsText = query.needsContents
        guard let walker = fm.enumerator(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: wantsText || query.hasFilters ? Array(Self.keys) : [.isPackageKey],
                                         options: .skipsPackageDescendants, errorHandler: { _, _ in true }) else { return }
        var batch: [SearchHit] = [], names = 0, contents = 0, sent = Date()
        var more = true
        // The newest can be anywhere, so then every file is looked at, however many match.
        var top = query.sort.map { NewestHits($0, limit: Self.searchLimit) }
        while more {
            try Task.checkCancellation()
            more = autoreleasepool {
                guard let url = walker.nextObject() as? URL else { return false }
                let path = root == scope ? url.path : scope + url.path.dropFirst(root.count)
                if skipped.contains(path) { walker.skipDescendants(); return true }
                if !query.includeHidden, url.lastPathComponent.hasPrefix(".") { walker.skipDescendants(); return true }
                if top != nil, RecentRules.skipsFolder(url.lastPathComponent) {
                    // A dot file can be listed. What is in a dot folder can't.
                    walker.skipDescendants()
                }
                // Reading a file's details is the slow part, so skip it when nothing could match.
                let byName = names < Self.searchLimit && matcher.couldMatch(name: url.lastPathComponent)
                guard byName || (wantsText && contents < Self.searchLimit), let item = Self.read(url, as: path) else { return true }
                let readable = wantsText && !item.isDirectory && [.code, .document, .spreadsheet, .other].contains(item.kind) && (item.size ?? .max) <= 2_000_000
                // A name match stands on its own unless something inside the file could still rule it out.
                let mustRead = readable && matcher.needsTextForNames
                var hit = byName && !mustRead ? matcher.match(item, text: nil) : nil
                if hit == nil, readable, contents < Self.searchLimit || (byName && mustRead), let text = Self.text(path, limit: 2_000_000) {
                    hit = matcher.match(item, text: text)
                }
                if let h = hit, top != nil { if top?.add(h) == true { batch.append(h) }; return true }
                if let h = hit, (h.place == .name ? names : contents) >= Self.searchLimit { hit = nil }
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
        let (base, ext) = Archive.split(name)
        var n = 2
        while exists(join(folder, "\(base) \(n)\(ext)")) { n += 1 }
        return join(folder, "\(base) \(n)\(ext)")
    }

    public func newFolder(in folder: String) async throws -> String {
        try requireFolder(folder)
        // mkdir never replaces anything, so a name taken at the last moment just moves on to the next one.
        for _ in 0..<5 {
            let p = freePath("New Folder", in: folder)
            guard mkdir(p, 0o777) != 0 else { watcher.notify([folder]); return p }
            guard errno == EEXIST else { throw Self.posix(errno, p) }
        }
        throw FileSourceError.nameTaken("New Folder")
    }

    public func rename(_ path: String, to new: String) async throws -> String {
        guard exists(path) else { throw FileSourceError.notFound(path) }
        guard !new.isEmpty, !new.contains("/"), new != ".", new != "..", !new.contains("\0") else { throw FileSourceError.badName(new) }
        guard new != name(path) else { return path }
        let to = join(parent(path), new)
        // On most Macs "notes" and "Notes" are the same file, and changing only the capitals is fine.
        var a = stat(), b = stat()
        if lstat(to, &b) == 0, lstat(path, &a) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev, new.lowercased() == name(path).lowercased() {
            try fm.moveItem(atPath: path, toPath: to)
        } else {
            // Checked and done in one step, so a file that appears meanwhile is never replaced.
            try place(path, at: to)
        }
        watcher.notify([parent(path), path])
        return to
    }

    public func duplicate(_ paths: [String]) async throws -> [String] {
        for p in paths where !exists(p) { throw FileSourceError.notFound(p) }
        defer { watcher.notify(Set(paths.map(parent))) }
        var made: [String] = []
        do {
            for p in paths { made.append(try copyWhole(p, as: name(p), in: parent(p))) }
        } catch {
            // Copies this job made, and nothing else. The originals are untouched.
            for m in made { try? fm.removeItem(atPath: m) }
            throw error
        }
        return made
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
            // The same folder by another path, such as through a link, is still the same folder: moving there does nothing.
            for p in paths where copy || Self.real(parent(p)) != inside {
                let to = try copy ? copyWhole(p, as: name(p), in: folder) : move(p, as: name(p), in: folder)
                out.append(Transfer(from: p, to: to))
            }
        } catch {
            if copy { for t in out { try? fm.removeItem(atPath: t.to) } } else { putBack(out.map { ($0.to, $0.from) }) }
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

    /// After a failure part way, so a job either happens or doesn't. Never replaces anything that is back in an old place.
    private func putBack(_ moves: [(from: String, to: String)]) {
        for m in moves.reversed() where !exists(m.to) { _ = try? move(m.from, as: name(m.to), in: parent(m.to)) }
    }

    public func restore(_ items: [TrashedItem]) async throws {
        for t in items {
            try requireFolder(parent(t.original))
            guard exists(t.inTrash) else { throw FileSourceError.notFound(t.inTrash) }
        }
        defer { watcher.notify(Set(items.map { parent($0.original) } + [trashPath])) }
        var back: [(from: String, to: String)] = []
        do {
            for t in items {
                let at = try move(t.inTrash, as: name(t.original), in: parent(t.original))
                back.append((at, t.inTrash))
            }
        } catch { putBack(back); throw error }
    }

    /// Deletes for good. The app asks first.
    public func emptyTrash() async throws {
        defer { watcher.notify([trashPath]) }
        // Only the real folder. Through a link, this would delete whatever it points at.
        var s = stat()
        guard lstat(trashPath, &s) == 0 else { return }
        guard s.st_mode & S_IFMT == S_IFDIR else { throw FileSourceError.notAFolder(trashPath) }
        let inside: [String]
        do { inside = try fm.contentsOfDirectory(atPath: trashPath) }
        catch let e as CocoaError where e.code == .fileReadNoPermission { throw FileSourceError.noPermission(trashPath) }
        // One item that won't go doesn't keep the rest. Finder also goes on and says what was left.
        var left: [String] = [], why = ""
        for n in inside {
            do { try removeForGood(join(trashPath, n)) }
            catch { left.append(n); if why.isEmpty { why = error.localizedDescription } }
        }
        if !left.isEmpty { throw FileSourceError.notAllDeleted(left.sorted(), reason: why) }
    }

    /// Locked items, and folders without write permission (Go's module cache, some installers and archives), stop a
    /// plain remove. Finder deletes those when it empties the Trash, so this does too, but only after a plain remove failed.
    private func removeForGood(_ p: String) throws {
        do { try fm.removeItem(atPath: p) } catch let first {
            unlock(p)
            do { try fm.removeItem(atPath: p) } catch { throw first }
        }
    }

    /// Clears the person's own lock flags, and gives the owner back read, write and search on folders, all the way down.
    /// Never follows a link, so nothing outside the item changes.
    private func unlock(_ p: String) {
        var s = stat()
        guard lstat(p, &s) == 0 else { return }
        let locks = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)
        if s.st_flags & locks != 0 { _ = lchflags(p, s.st_flags & ~locks) }
        guard s.st_mode & S_IFMT == S_IFDIR else { return }
        if s.st_mode & S_IRWXU != S_IRWXU { _ = chmod(p, (s.st_mode & 0o7777) | S_IRWXU) }
        for n in (try? fm.contentsOfDirectory(atPath: p)) ?? [] { unlock(join(p, n)) }
    }

    // MARK: Archives

    /// Extracts next to the archive, out of sight until it is whole. One item comes out as itself; several go in a folder named after the archive.
    public func extract(_ path: String, password: String?, progress: @escaping ArchiveTool.Progress) async throws -> String {
        guard exists(path) else { throw FileSourceError.notFound(path) }
        let folder = parent(path)
        if Archive.isPiece(name(path), exists: { exists(join(folder, $0)) }) { throw ArchiveError.piece(name(path)) }
        let temp = try workFolder(for: folder), out = join(temp, "out")
        defer { try? removeForGood(temp) }
        try fm.createDirectory(atPath: out, withIntermediateDirectories: false)
        try await ArchiveTool.extract(path, into: out, password: password, progress: progress)
        try passOnQuarantine(from: path, to: out)
        try Task.checkCancellation()
        let inside = try fm.contentsOfDirectory(atPath: out)
        guard let first = inside.first else { throw ArchiveError.nothingInside(name(path)) }
        let alone = inside.count == 1, from = alone ? join(out, first) : out
        // A folder has to be writable to be moved.
        var s = stat()
        if lstat(from, &s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_mode & S_IRWXU != S_IRWXU { _ = chmod(from, (s.st_mode & 0o777) | S_IRWXU) }
        let made = try move(from, as: alone ? first : Archive.split(name(path)).base, in: folder)
        watcher.notify([folder])
        return made
    }

    public func compress(_ paths: [String], in folder: String, as format: ArchiveFormat, progress: @escaping ArchiveTool.Progress) async throws -> String {
        for p in paths where !exists(p) { throw FileSourceError.notFound(p) }
        try requireFolder(folder)
        let temp = try workFolder(for: folder), archive = join(temp, "archive"), (top, inside) = Archive.layout(paths)
        defer { try? fm.removeItem(atPath: temp) }
        try await ArchiveTool.compress(inside, in: top, as: format, to: archive, list: join(temp, "names"), progress: progress)
        let made = try move(archive, as: Archive.name(for: paths, as: format), in: folder)
        watcher.notify([folder])
        return made
    }

    /// An empty folder on the same drive, kept by macOS away from the person's own. Drives without such a place get a hidden one.
    private func workFolder(for folder: String) throws -> String {
        guard access(folder, W_OK) == 0 else { throw ArchiveError.cantWrite(name(folder)) }
        if let u = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: URL(fileURLWithPath: folder, isDirectory: true), create: true) { return u.path }
        let p = join(folder, ".archiving-" + UUID().uuidString)
        guard mkdir(p, 0o700) == 0 else { throw Self.posix(errno, p) }
        return p
    }

    /// macOS checks downloaded apps because of a mark on them. What comes out of a downloaded archive needs the same mark, as Finder gives it.
    private func passOnQuarantine(from archive: String, to folder: String) throws {
        let mark = "com.apple.quarantine", size = getxattr(archive, mark, nil, 0, 0, 0)
        guard size > 0 else { return }
        var value = [UInt8](repeating: 0, count: size)
        let read = getxattr(archive, mark, &value, size, 0, 0)
        guard read > 0 else { throw Self.posix(errno, archive) }
        guard let walk = fm.enumerator(atPath: folder) else { return }
        while let n = walk.nextObject() as? String {
            try Task.checkCancellation()
            let p = join(folder, n)
            var s = stat()
            guard lstat(p, &s) == 0, s.st_mode & S_IFMT != S_IFLNK else { continue }
            if setxattr(p, mark, value, read, 0, XATTR_NOFOLLOW) == 0 { continue }
            // A read-only file takes no marks, so it is writable for a moment.
            _ = chmod(p, (s.st_mode & 0o777) | S_IWUSR); defer { _ = chmod(p, s.st_mode & 0o777) }
            guard setxattr(p, mark, value, read, 0, XATTR_NOFOLLOW) == 0 else { throw Self.posix(errno, p) }
        }
    }

    // MARK: Never replacing anything

    /// Renames in one step that fails when `to` exists, even if it appeared a moment ago. FileManager looks first and renames after.
    private func place(_ from: String, at to: String) throws {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return }
        let e = errno
        // Some network and Windows drives can't do it in one step. FileManager still refuses a name that is taken.
        if e == ENOTSUP || e == EINVAL { try fm.moveItem(atPath: from, toPath: to); return }
        throw e == EEXIST ? FileSourceError.nameTaken(name(to)) : Self.posix(e, from)
    }

    /// Moves to the first free name. Between drives the copy is finished under a hidden name before it gets its own,
    /// and the original is removed only after that, so a failure never leaves a half copy that looks whole.
    private func move(_ from: String, as n: String, in folder: String) throws -> String {
        do { return try placeFree(from, as: n, in: folder) }
        catch let e as NSError where e.domain == NSPOSIXErrorDomain && e.code == Int(EXDEV) {
            let to = try copyWhole(from, as: n, in: folder)
            do { try fm.removeItem(atPath: from) } catch {
                throw FileSourceError.copiedNotRemoved(name(from), folder: (folder as NSString).lastPathComponent)
            }
            return to
        }
    }

    /// Copies under a hidden name, then gives it the first free name, so a copy that fails half way never looks like a whole one.
    private func copyWhole(_ from: String, as n: String, in folder: String) throws -> String {
        let temp = join(folder, ".copying-" + UUID().uuidString)
        do {
            try fm.copyItem(atPath: from, toPath: temp)
            return try placeFree(temp, as: n, in: folder)
        } catch {
            try? fm.removeItem(atPath: temp)
            // The hidden name means nothing to the person, so the error names the copy they asked for.
            let e = error as NSError
            if e.userInfo[NSFilePathErrorKey] as? String == temp { throw NSError(domain: e.domain, code: e.code, userInfo: [NSFilePathErrorKey: join(folder, n)]) }
            throw error
        }
    }

    private func placeFree(_ from: String, as n: String, in folder: String) throws -> String {
        for _ in 0..<5 {
            let to = freePath(n, in: folder)
            do { try place(from, at: to); return to } catch FileSourceError.nameTaken { continue }
        }
        throw FileSourceError.nameTaken(n)
    }

    private static func posix(_ code: Int32, _ path: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
    }

    public func changes() -> AsyncStream<Set<String>> { watcher.stream() }
}

/// Reports folders whose contents changed, from this app or any other.
private final class DiskWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [UUID: AsyncStream<Set<String>>.Continuation] = [:]
    private var events: FSEventStreamRef?
    private let queue = DispatchQueue(label: "disk-changes")

    /// What the event stream holds on to. It outlives the watcher until the stream lets go of it, so a late event finds nil instead of freed memory.
    private final class Link: @unchecked Sendable { weak var watcher: DiskWatcher?; init(_ w: DiskWatcher) { watcher = w } }

    init(root: String) {
        let release: CFAllocatorReleaseCallBack = { p in if let p { Unmanaged<Link>.fromOpaque(p).release() } }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(Link(self)).toOpaque(), retain: nil, release: release, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let watcher = Unmanaged<Link>.fromOpaque(info).takeUnretainedValue().watcher else { return }
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            watcher.notify(Set(list.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }))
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
