// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A made-up disk held in memory. It never touches real files.
public actor SampleFileSource: FileSource {
    public nonisolated let home = "/Users/sample"
    public nonisolated let isSample = true
    public static let bigFolderName = "100,000 files"

    private var items: [String: FileItem] = [:]
    private var children: [String: Set<String>] = [:]
    private var texts: [String: String] = [:]
    private var places: [Location] = []
    private var listeners: [UUID: AsyncStream<Set<String>>.Continuation] = [:]
    private var bigFolderReady = false
    /// What went into the archives made here, so they can be extracted again.
    private var packed: [String: [(FileItem, String?)]] = [:]
    /// The password of any sample archive with "locked" in its name.
    public static let password = "sample"
    private let now: Date

    public init(now: Date = Date()) {
        self.now = now
        var b = Builder(home: "/Users/sample", now: now)
        b.build()
        items = b.items; children = b.children; texts = b.texts; places = b.places
    }

    // MARK: Reading

    public func list(_ folder: String) throws -> [FileItem] {
        guard let f = items[folder] else { throw FileSourceError.notFound(folder) }
        guard f.isDirectory else { throw FileSourceError.notAFolder(folder) }
        if !bigFolderReady, folder == home + "/" + Self.bigFolderName { fillBigFolder(folder) }
        return (children[folder] ?? []).compactMap { items[$0] }
    }

    public func item(_ path: String) -> FileItem? { items[path] }
    public func text(_ path: String) -> String? { texts[path] }
    public nonisolated func isText(_ item: FileItem) -> Bool { item.hasTextName }
    public func wholeText(_ path: String) throws -> String {
        guard let t = texts[path] else { throw FileSourceError.notText((path as NSString).lastPathComponent) }
        return t
    }
    public func locations() -> [Location] { places }
    public func freeSpace(_ path: String) -> Int64? { path.hasPrefix("/Volumes/SanDisk") ? 21_400_000_000 : 212_000_000_000 }

    /// One made-up repository, in Projects/website.
    public func git(_ folder: String) -> GitInfo? {
        let root = home + "/Projects/website"
        guard folder == root || folder.hasPrefix(root + "/") else { return nil }
        var g = GitInfo(root: root, gitFolder: root + "/.git", commit: GitCommit(sha: "4f2c91a" + String(repeating: "0", count: 33), shortSHA: "4f2c91a", subject: "Tidy the cards", date: now.addingTimeInterval(-7200)))
        g.web = Self.gitWeb; g.webs = [Self.gitWeb]
        g.read(status: Self.gitStatus, folder: String(folder.dropFirst(root.count + 1)))
        return g
    }
    private static let gitStatus: String = {
        let same = "N... 100644 100644 100644 0 0"
        return ["# branch.head master", "1 .M \(same) README.md", "1 M. \(same) package.json", "1 .M \(same) src/components/Button.tsx", "1 .M \(same) src/index.ts", "? launch-notes.md", "! node_modules/"].joined(separator: "\0")
    }()
    private static let gitWeb = GitWeb(remote: "git@github.com:sample/website.git")!
    public func gitDiff(_ t: GitTarget) -> GitDiff {
        GitDiff(files: GitFile.parse(Self.gitStatus).files.filter { $0.mark != .ignored && t.contains($0.path) }.map { f in
            var d = GitDiff.File(path: f.path); d.isNew = f.mark == .untracked
            let lines = f.name == "README.md" ? ["@@ -1,9 +1,11 @@", " # Website", " ", "-Run npm start to open the site.", "+Run npm run dev to open the site.", "+It reloads when you save a file.", " ", " ## Requirements", " ", "-- Node 24", "+- Node 26", "+- pnpm 11", " ", " ## Deploying"]
                : d.isNew ? ["@@ -0,0 +1,2 @@", "+# Launch notes", "+Sample contents of \(f.path)"] : ["@@ -1 +1 @@", "-Older contents of \(f.path)", "+Sample contents of \(f.path)"]
            d.lines = GitDiff.patches("diff --git\u{20}\n" + lines.joined(separator: "\n"))[0]
            if d.isNew { d.lines.removeFirst() }
            d.added = d.lines.count { $0.kind == .added }; d.removed = d.lines.count { $0.kind == .removed }
            return d
        })
    }
    private func commits(_ path: String) -> [GitHistory.Entry] {
        [("8c1e07d", "Fix footer links", "Ana Ruiz", 0.125), ("41d9c02", "Explain how to deploy", "Ben Lesh", 5), ("b02f6ae", "Move to Node 24", "Ana Ruiz", 21), ("77e15d3", "Add requirements", "Sam Okoro", 34), ("0a4be91", "First commit", "Ben Lesh", 62)]
            .map { .init(sha: $0.0 + String(repeating: "0", count: 33), subject: $0.1, author: $0.2, date: now.addingTimeInterval(-$0.3 * 86400), path: path) }
    }
    public func gitHistory(_ t: GitTarget, isFolder: Bool) -> GitHistory {
        let path = t.paths.first ?? "", changed = !gitDiff(t).files.isEmpty
        return GitHistory(entries: (changed ? [.uncommitted(path, date: now)] : []) + commits(path))
    }
    public func gitDiff(_ e: GitHistory.Entry, of t: GitTarget) -> GitDiff {
        guard e.isCommitted else { return gitDiff(t) }
        var d = GitDiff.File(path: e.path)
        let lines = e.shortSHA == "41d9c02" ? ["@@ -8,3 +8,6 @@", " ", " ## Deploying", "-Ask Ana.", "+Push to master. The site updates", "+in about two minutes.", "+", "+To undo it, revert the commit."] : ["@@ -1 +1 @@", "-Before", "+\(e.subject)"]
        d.lines = GitDiff.patches("diff --git\u{20}\n" + lines.joined(separator: "\n"))[0]
        d.added = d.lines.count { $0.kind == .added }; d.removed = d.lines.count { $0.kind == .removed }
        return GitDiff(files: [d])
    }
    public func gitBlame(_ root: String, path: String) -> GitBlame {
        let c = commits(path); var b = GitBlame()
        b.commits = Dictionary(uniqueKeysWithValues: ([.uncommitted(path)] + c).map { ($0.sha, $0) })
        for (n, lines) in [(4, ["# Website", ""]), (-1, ["Run npm run dev to open the site.", "It reloads when you save a file."]), (4, [""]), (3, ["## Requirements", ""]), (-1, ["- Node 26", "- pnpm 11"]), (3, [""]),
                           (1, ["## Deploying", "Push to master. The site updates", "in about two minutes.", "", "To undo it, revert the commit."]), (0, ["", "[Footer links](docs/footer.md)"])] { b.lines += lines.map { .init(sha: n < 0 ? "" : c[n].sha, $0) } }
        return b
    }
    public func gitPage(_ root: String, commit: String) -> URL { Self.gitWeb.page(commit: commit) }
    public func gitPage(_ root: String, path: String?) -> URL { Self.gitWeb.page(at: "master", path: path ?? "") }
    public func gitPullRequest(_ info: GitInfo) -> GitPullRequest? { GitPullRequest(web: Self.gitWeb, number: 128) }
    public func gitPage(_ request: GitPullRequest, root: String, path: String) -> URL { request.changes(to: path) }
    public func gitDetails(_ root: String, opening: [String]) -> GitDetails {
        var d = GitDetails(root: root)
        (d.branch, d.files) = GitFile.parse(Self.gitStatus); d.files.removeAll { $0.mark == .ignored }
        d.stashes = 1; d.remote = "origin"; d.upstream = "origin/master"; d.ahead = 2; d.behind = 1; d.fetched = now.addingTimeInterval(-720); d.lastMessage = "Tidy the cards"
        d.branches = [GitBranch(name: "master", date: now.addingTimeInterval(-7200)), GitBranch(name: "dark-mode", date: now.addingTimeInterval(-90_000)),
                      GitBranch(name: "fix/nav-overflow", date: now.addingTimeInterval(-600_000), elsewhere: home + "/Projects/website-nav"), GitBranch(name: "release/2.4", remote: "origin", date: now.addingTimeInterval(-900_000))]
        return d
    }
    public func git(_ action: GitAction, in root: String) throws -> GitResult { throw GitError("That is a sample folder, so Git can\u{2019}t change it.") }
    public func commit(_ request: GitCommitRequest, in root: String) throws -> GitResult { throw GitError("That is a sample folder, so Git can\u{2019}t change it.") }

    public func eject(_ location: Location) {
        places.removeAll { $0.id == location.id }
        notify([location.path, "/Volumes"])
    }

    private func fillBigFolder(_ folder: String) {
        bigFolderReady = true
        let exts = ["jpg", "txt", "pdf", "json", "mov", "md"]
        var kids = Set<String>(minimumCapacity: 100_000)
        for i in 1...100_000 {
            let p = "\(folder)/item \(i).\(exts[i % exts.count])"
            items[p] = FileItem(path: p, isDirectory: false, size: Int64((i &* 7919) % 9_000_000 + 400),
                                modified: now.addingTimeInterval(-Double((i &* 104_729) % 60_000_000)))
            kids.insert(p)
        }
        children[folder] = kids
    }

    public nonisolated func search(_ query: SearchQuery) -> AsyncThrowingStream<[SearchHit], Error> {
        AsyncThrowingStream { c in
            let task = Task {
                do {
                    let matcher = try SearchMatcher(query)
                    for hits in await self.find(query, matcher) {
                        try Task.checkCancellation()
                        c.yield(hits)
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func measure(_ root: String, skipping: Set<String>) -> AsyncThrowingStream<[UsageEntry], Error> {
        AsyncThrowingStream { c in
            let task = Task {
                do {
                    let all = try await self.usage(root, skipping: skipping)
                    // In pieces, as the real disk sends them, so the window fills as it goes.
                    for start in stride(from: 0, to: all.count, by: 5000) {
                        try Task.checkCancellation()
                        c.yield(Array(all[start..<min(start + 5000, all.count)]))
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    private func usage(_ root: String, skipping: Set<String>) throws -> [UsageEntry] {
        guard let r = items[root] else { throw FileSourceError.notFound(root) }
        guard r.isDirectory else { throw FileSourceError.notAFolder(root) }
        let prefix = root == "/" ? "/" : root + "/", big = home + "/" + Self.bigFolderName
        if !bigFolderReady, big.hasPrefix(prefix) { fillBigFolder(big) }
        func skipped(_ p: String) -> Bool { skipping.contains { p == $0 || p.hasPrefix($0 + "/") } }
        return items.values.filter { $0.path.hasPrefix(prefix) && !skipped($0.path) }.sorted { $0.path < $1.path }.map {
            UsageEntry(path: $0.path, kind: $0.isDirectory ? .folder : $0.path.hasSuffix(".app") ? .package : .file, bytes: $0.isDirectory ? 0 : $0.size ?? 0, modified: $0.modified)
        }
    }

    private func find(_ query: SearchQuery, _ matcher: SearchMatcher) -> [[SearchHit]] {
        let prefix = matcher.root == "/" ? "/" : matcher.root + "/"
        var names: [SearchHit] = [], contents: [SearchHit] = []
        let inTrash = trashPath + "/"
        for (path, item) in items where path.hasPrefix(prefix) && path != "/" && !path.hasPrefix(inTrash) {
            guard let hit = matcher.match(item, text: texts[path]) else { continue }
            if hit.place == .name { names.append(hit) } else { contents.append(hit) }
        }
        if let sort = query.sort {
            var top = NewestHits(sort)
            // As on a real disk, the Library is only looked into when the search starts there.
            let library = home + "/Library/", inside = prefix.hasPrefix(library)
            for h in names + contents where inside || !h.id.hasPrefix(library) { top.add(h) }
            return [top.hits]
        }
        let newest: (SearchHit, SearchHit) -> Bool = { ($0.item.modified, $1.item.path) > ($1.item.modified, $0.item.path) }
        return [Array(names.sorted(by: newest).prefix(1000)), Array(contents.sorted(by: newest).prefix(1000))]
    }

    // MARK: Changing

    private func requireFolder(_ path: String) throws {
        guard let f = items[path] else { throw FileSourceError.notFound(path) }
        guard f.isDirectory else { throw FileSourceError.notAFolder(path) }
    }

    /// "Notes.txt" becomes "Notes 2.txt" when the name is taken.
    private func freeName(_ name: String, in folder: String) -> String {
        guard items[folder + "/" + name] != nil else { return name }
        let (base, ext) = Archive.split(name)
        var n = 2
        while items["\(folder)/\(base) \(n)\(ext)"] != nil { n += 1 }
        return "\(base) \(n)\(ext)"
    }

    private func subtree(_ path: String) -> [String] {
        var out = [path], i = 0
        while i < out.count { out.append(contentsOf: children[out[i]] ?? []); i += 1 }
        return out
    }

    private func relocate(_ from: String, to: String, copy: Bool) {
        let paths = subtree(from)
        let moved = paths.map { p in (p, to + p.dropFirst(from.count)) }
        var newItems: [(String, FileItem, Set<String>?, String?)] = []
        for (old, new) in moved {
            guard var item = items[old] else { continue }
            item.path = new
            newItems.append((new, item, children[old].map { Set($0.map { to + $0.dropFirst(from.count) }) }, texts[old]))
        }
        if !copy { remove(from) }
        for (new, item, kids, text) in newItems { items[new] = item; children[new] = kids; texts[new] = text }
        children[(to as NSString).deletingLastPathComponent, default: []].insert(to)
    }

    private func remove(_ path: String) {
        for p in subtree(path) { items[p] = nil; children[p] = nil; texts[p] = nil }
        children[(path as NSString).deletingLastPathComponent]?.remove(path)
    }

    public func newFolder(in folder: String) throws -> String {
        try requireFolder(folder)
        let path = folder + "/" + freeName("New Folder", in: folder)
        items[path] = FileItem(path: path, isDirectory: true, size: 0, modified: Date())
        children[path] = []
        children[folder, default: []].insert(path)
        notify([folder])
        return path
    }

    public func rename(_ path: String, to name: String) throws -> String {
        guard let item = items[path] else { throw FileSourceError.notFound(path) }
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw FileSourceError.badName(name) }
        guard name != item.name else { return path }
        let new = item.parent + "/" + name
        guard items[new] == nil else { throw FileSourceError.nameTaken(name) }
        relocate(path, to: new, copy: false)
        if !item.isDirectory { items[new]?.kind = .from(extension: (name as NSString).pathExtension) }
        notify([item.parent, path])
        return new
    }

    public func duplicate(_ paths: [String]) throws -> [String] {
        var out: [String] = []
        for p in paths {
            guard let item = items[p] else { throw FileSourceError.notFound(p) }
            let new = item.parent + "/" + freeName(item.name, in: item.parent)
            relocate(p, to: new, copy: true)
            out.append(new)
        }
        notify(Set(paths.map { ($0 as NSString).deletingLastPathComponent }))
        return out
    }

    public func transfer(_ paths: [String], to folder: String, copy: Bool) throws -> [Transfer] {
        try requireFolder(folder)
        // Check everything first, so a bad item does not leave the job half done.
        for p in paths {
            guard let item = items[p] else { throw FileSourceError.notFound(p) }
            if folder == p || folder.hasPrefix(p + "/") { throw FileSourceError.intoItself(item.name) }
        }
        var out: [Transfer] = []
        for p in paths {
            let item = items[p]!
            if !copy, item.parent == folder { continue }
            let new = folder + "/" + freeName(item.name, in: folder)
            relocate(p, to: new, copy: copy)
            out.append(Transfer(from: p, to: new))
        }
        notify(Set(paths.map { ($0 as NSString).deletingLastPathComponent } + [folder]))
        return out
    }

    /// Pretends to work for a second, so there is some progress to see.
    private func pretend(_ progress: ArchiveTool.Progress) async throws {
        for n in 1...20 { try await Task.sleep(for: .milliseconds(50)); progress(Double(n) / 20) }
    }
    public func extract(_ path: String, password: String?, progress: @escaping ArchiveTool.Progress) async throws -> String {
        guard let archive = items[path] else { throw FileSourceError.notFound(path) }
        if archive.name.contains("locked"), password != Self.password { throw ArchiveError.needsPassword(wrong: password != nil) }
        try await pretend(progress)
        let folder = archive.parent, base = Archive.split(archive.name).base
        // Archives that came with the sample disk hold a few made-up files.
        let inside = packed[path] ?? (1...4).map { n in (FileItem(path: "photo-\(n).jpg", isDirectory: false, size: 2_400_000, modified: archive.modified, details: ["art": String(n)]), nil) }
        let tops = Set(inside.map { ($0.0.path as NSString).pathComponents[0] }), alone = tops.count == 1 ? tops.first : nil
        let made = folder + "/" + freeName(alone ?? base, in: folder)
        if alone == nil { items[made] = FileItem(path: made, isDirectory: true, size: inside.compactMap(\.0.size).reduce(0, +), modified: Date()); children[made] = []; children[folder, default: []].insert(made) }
        for (item, text) in inside {
            var i = item; i.path = alone.map { made + item.path.dropFirst($0.count) } ?? made + "/" + item.path
            items[i.path] = i; texts[i.path] = text
            if i.isDirectory { children[i.path] = children[i.path] ?? [] }
            children[i.parent, default: []].insert(i.path)
        }
        notify([folder])
        return made
    }
    public func compress(_ paths: [String], in folder: String, as format: ArchiveFormat, progress: @escaping ArchiveTool.Progress) async throws -> String {
        try requireFolder(folder)
        for p in paths where items[p] == nil { throw FileSourceError.notFound(p) }
        try await pretend(progress)
        let (top, inside) = Archive.layout(paths), skip = top == "/" ? 1 : top.count + 1
        let all = inside.flatMap { subtree(top == "/" ? "/" + $0 : top + "/" + $0) }.compactMap { items[$0] }
        let made = folder + "/" + freeName(Archive.name(for: paths, as: format), in: folder)
        packed[made] = all.map { var i = $0; i.path = String($0.path.dropFirst(skip)); return (i, texts[$0.path]) }
        items[made] = FileItem(path: made, isDirectory: false, size: all.filter { !$0.isDirectory }.compactMap(\.size).reduce(0, +) * 7 / 10, modified: Date())
        children[folder, default: []].insert(made)
        notify([folder])
        return made
    }

    public func trash(_ paths: [String]) throws -> [TrashedItem] {
        for p in paths where items[p] == nil { throw FileSourceError.notFound(p) }
        var out: [TrashedItem] = []
        for p in paths {
            let dest = trashPath + "/" + freeName(items[p]!.name, in: trashPath)
            relocate(p, to: dest, copy: false)
            out.append(TrashedItem(original: p, inTrash: dest))
        }
        notify(Set(paths.map { ($0 as NSString).deletingLastPathComponent } + [trashPath]))
        return out
    }

    public func restore(_ trashed: [TrashedItem]) throws {
        for t in trashed {
            guard items[t.inTrash] != nil else { throw FileSourceError.notFound(t.original) }
            let parent = (t.original as NSString).deletingLastPathComponent
            try requireFolder(parent)
            relocate(t.inTrash, to: parent + "/" + freeName((t.original as NSString).lastPathComponent, in: parent), copy: false)
        }
        notify(Set(trashed.map { ($0.original as NSString).deletingLastPathComponent } + [trashPath]))
    }

    public func emptyTrash() {
        for p in children[trashPath] ?? [] { remove(p) }
        notify([trashPath])
    }

    // MARK: Change notices

    /// Everything is in memory, so there is nothing to get ready.
    public nonisolated func startRecents(skipping: Set<String>, file: URL?) {}
    public nonisolated func recents() -> AsyncStream<RecentStatus> {
        let changes = changes()
        return AsyncStream { c in
            let task = Task {
                var s = RecentStatus()
                c.yield(s)
                for await _ in changes { s.version += 1; c.yield(s) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func changes() -> AsyncStream<Set<String>> {
        AsyncStream { c in
            let id = UUID()
            Task { await self.add(id, c) }
            c.onTermination = { _ in Task { await self.drop(id) } }
        }
    }
    private func add(_ id: UUID, _ c: AsyncStream<Set<String>>.Continuation) { listeners[id] = c }
    private func drop(_ id: UUID) { listeners[id] = nil }
    private func notify(_ folders: Set<String>) { for c in listeners.values { c.yield(folders) } }
}

// MARK: - Sample content

private struct Builder {
    let home: String, now: Date
    var items: [String: FileItem] = [:], children: [String: Set<String>] = [:], texts: [String: String] = [:], places: [Location] = []

    init(home: String, now: Date) { self.home = home; self.now = now }

    mutating func folder(_ path: String, days: Double = 3, bytes: Int64 = 0) {
        guard items[path] == nil else { return }
        if path != "/" {
            let parent = (path as NSString).deletingLastPathComponent
            folder(parent, days: days)
            children[parent, default: []].insert(path)
        }
        items[path] = FileItem(path: path, isDirectory: true, size: bytes, modified: ago(days), created: ago(days + 200))
        children[path] = children[path] ?? []
    }

    /// Folder sizes add up from their contents, unless a bigger made-up size was given.
    mutating func total(_ path: String) -> Int64 {
        guard let i = items[path] else { return 0 }
        guard i.isDirectory else { return i.size ?? 0 }
        var sum: Int64 = 0
        for c in children[path] ?? [] { sum += total(c) }
        items[path]!.size = max(sum, i.size ?? 0)
        return items[path]!.size!
    }

    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }

    mutating func file(_ path: String, _ kb: Double, _ days: Double, art: Int? = nil, text: String? = nil, _ details: [String: String] = [:], madeBefore: Double = 2) {
        folder((path as NSString).deletingLastPathComponent, days: days)
        var d = details
        if let art { d["art"] = String(art) }
        items[path] = FileItem(path: path, isDirectory: false, size: Int64(kb * 1000), modified: ago(days), created: ago(days + madeBefore), details: d)
        children[(path as NSString).deletingLastPathComponent, default: []].insert(path)
        if let text { texts[path] = text }
    }

    mutating func build() {
        folder("/")
        for p in ["/Applications", "/Library", "/System", "/Users", home] { folder(p, days: 40) }
        for p in ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Projects", ".Trash"] { folder(home + "/" + p) }
        folder(home + "/" + SampleFileSource.bigFolderName, days: 1, bytes: 450_000_000_000)

        let photo = ["Dimensions": "4032 × 3024", "Camera": "iPhone 17 Pro"]
        let d = home + "/Downloads"
        file("\(d)/ridge-sunset.heic", 3800, 0.1, art: 1, photo, madeBefore: 0)
        file("\(d)/lease-renewal-2027.pdf", 412, 0.15, text: "Lease Renewal\nThis renewal extends the current lease for twelve months, beginning January 1, 2027.\n1. Rent. Rent is due on the first day of each month.\n2. Notice. Either party may end the lease with sixty days of written notice.\n3. Repairs. The landlord will handle repairs to heating and plumbing.", ["Pages": "6"], madeBefore: 0)
        file("\(d)/node-v26.2.0.dmg", 84100, 0.8, madeBefore: 0)
        file("\(d)/harbor.jpg", 2400, 1.0, art: 4, photo)
        file("\(d)/.env.example", 1, 2, text: "API_URL=http://localhost:3000\nLOG_LEVEL=info")
        folder("\(d)/.cache", days: 2, bytes: 340_000_000)
        file("\(d)/.cache/thumbnails.db", 340_000, 2)
        file("\(d)/standup-notes.md", 6, 2.3, text: "# Standup\n- Search filters are done\n- Path bar needs tab completion\n- Ask about the invoice for Acme", madeBefore: 40)
        file("\(d)/budget-2027.xlsx", 58, 3, madeBefore: 25)
        file("\(d)/voice-memo-14.m4a", 5200, 3.2, ["Duration": "3:05", "Sample rate": "48 kHz, mono", "Bit rate": "224 kbps"])
        folder("\(d)/fonts", days: 4, bytes: 18_600_000)
        for (i, n) in ["Inter.ttf", "Inter-Bold.ttf", "JetBrainsMono.ttf"].enumerated() { file("\(d)/fonts/\(n)", 6200, 4 + Double(i)) }
        file("\(d)/aurora.jpg", 4400, 5, art: 3, photo)
        file("\(d)/photo-export.zip", 1_200_000, 5.1)
        file("\(d)/resume-draft.docx", 34, 7, text: "Resume draft. Ten years of building interfaces.")
        file("\(d)/deploy.sh", 2, 8, text: "#!/bin/bash\nset -euo pipefail\n\n# Build, then upload\nTARGET=\"$1\"\n\nnpm ci\nnpm run build\n\nif [ -z \"$TARGET\" ]; then\n  echo \"No target given\"\n  exit 1\nfi\n\nrsync -az dist/ \"$TARGET\"", ["Permissions": "rwxr-xr-x"])
        file("\(d)/.DS_Store", 6, 8)
        file("\(d)/old-street.png", 3100, 11, art: 6, ["Dimensions": "2400 × 1600"])
        folder("\(d)/receipts", days: 13, bytes: 7_900_000)
        for i in 1...12 { file("\(d)/receipts/receipt-\(i).pdf", 640, 13 + Double(i), text: "Receipt \(i). Thank you for your purchase.", ["Pages": "1"]) }

        let ice = home + "/Pictures/Iceland 2025"
        folder("\(ice)/Drone clips", days: 60, bytes: 2_100_000_000)
        file("\(ice)/Drone clips/glacier-pass.mov", 1_100_000, 60, art: 2, ["Duration": "1:32", "Dimensions": "3840 × 2160", "Codec": "HEVC, 30 fps"])
        for (n, a, k, dy) in [("ridge-sunset.heic", 1, 3800.0, 50.0), ("glacier.jpg", 2, 3000, 51), ("aurora.jpg", 3, 4400, 52), ("harbor.jpg", 4, 2400, 53), ("old-street.png", 6, 3100, 54), ("beach-tent.jpg", 4, 2900, 55), ("evening.heic", 1, 3600, 56), ("trees.jpg", 5, 4100, 57), ("town.jpg", 6, 2700, 58)] { file("\(ice)/\(n)", k, dy, art: a, photo) }
        for (n, a, l) in [("forest-walk.mov", 5, "0:48"), ("aurora-timelapse.mp4", 3, "2:16"), ("coast-drive.mov", 2, "1:05")] { file("\(ice)/\(n)", 148_000, 52, art: a, ["Duration": l, "Dimensions": "3840 × 2160", "Codec": "HEVC, 30 fps"]) }
        file("\(ice)/itinerary.pdf", 220, 90, text: "Iceland itinerary\nDay 1. Arrive and rest.\nDay 2. Drive the coast.\nDay 3. Glacier walk at 9 AM.", ["Pages": "4"])
        file("\(ice)/packing-list.md", 2, 92, text: "# Packing\n- Boots\n- Rain shell\n- Camera batteries")
        file(home + "/Pictures/Scans/scan-0087.jpg", 1900, 104, art: 6, text: "ACME SUPPLY CO. INVOICE 1029, paid in full", ["Dimensions": "2550 × 3300"])

        let doc = home + "/Documents"
        file("\(doc)/Clients/Acme/acme-invoice-1042.pdf", 96, 50, text: "Invoice No. 1042\nBill to: Acme Supply Co.\nSite maintenance, September  $1,200.00\nHosting  $45.00\nTotal due  $1,245.00", ["Pages": "1"])
        file("\(doc)/Clients/Acme/acme-invoice-1038.pdf", 94, 82, text: "Invoice No. 1038\nBill to: Acme Supply Co.\nTotal due  $1,245.00", ["Pages": "1"])
        file("\(doc)/Clients/Acme/contract-2026.docx", 44, 329, text: "Acme will pay each invoice within thirty days of receipt.")
        file("\(doc)/Clients/client-notes.md", 8, 14, text: "# Clients\nSent the October invoice to Acme on the 14th, net 30.\nCall the printer about the new signs.")
        file("\(doc)/Templates/invoice-template-acme.xlsx", 31, 303)
        file("\(doc)/Family/swim-registration.pdf", 120, 180, text: "Swim registration\nParticipant: Maya\nSession: Saturdays at 10 AM", ["Pages": "2"])
        file("\(doc)/Family/letter-to-bug.docx", 14, 210, text: "Dear Bug, happy birthday. Love, Dad and Mom")
        file("\(doc)/Taxes/2025-return.pdf", 900, 236, text: "Federal return 2025\nDependents: Maya", ["Pages": "28"])
        file("\(doc)/Manuals/dishwasher.pdf", 5100, 274, text: "Dishwasher manual", ["Pages": "40"])
        file("\(doc)/bug-triage.md", 14, 1, text: "# Bug triage\n- Bug 14: crash when a drive is ejected\n- Bug 19: wrong sort order for dates", madeBefore: 90)
        file("\(doc)/car-insurance.pdf", 310, 155, text: "Auto policy", ["Pages": "12"])
        file("\(doc)/holiday-list.txt", 1, 3, text: "Maya: art set, new boots\nDad: coffee grinder\nMom: garden gloves")
        file("\(doc)/house-measurements.xlsx", 22, 195)
        file("\(doc)/reading-list.md", 4, 21, text: "# Reading list\n- A book about maps\n- A book about bread")
        file("\(doc)/wifi-setup.docx", 18, 321, text: "Restart the router, then wait two minutes.")

        let pr = home + "/Projects"
        for (n, b) in [("api-server", 214), ("design-tokens", 1), ("photo-sorter", 38), ("scratch", 1), ("website", 402), (".config", 1)] { folder("\(pr)/\(n)", days: 2, bytes: Int64(b) * 1_000_000) }
        file("\(pr)/api-server/.config/.billing.json", 1, 34, text: "{\n  \"customer\": \"acme\", \"last_invoice\": 1042, \"currency\": \"USD\"\n}")
        file("\(pr)/api-server/server.ts", 12, 1, text: "import { createServer } from 'node:http'\n\ncreateServer((_, res) => res.end('ok')).listen(3000)")
        file("\(pr)/api-server/package.json", 2, 6, text: "{\n  \"name\": \"api-server\",\n  \"type\": \"module\"\n}")
        for p in [".git/HEAD", ".git/config", ".github/workflows/ci.yml", ".gitignore", "node_modules/left-pad/index.js", "launch-notes.md", "package.json", "README.md", "src/index.ts", "src/components/Button.tsx", "src/components/Card.tsx"] { file("\(pr)/website/\(p)", 3, 1, text: "Sample contents of \(p)") }
        file("\(pr)/photo-sorter/sort.py", 5, 4, text: "def sort_photos(paths):\n    return sorted(paths)")
        file("\(pr)/.editorconfig", 1, 124, text: "root = true\nindent_style = space")
        file("\(pr)/ideas.md", 9, 1, text: "# Ideas\n- A file browser that can find things")
        file("\(pr)/setup.sh", 3, 54, text: "#!/bin/bash\nbrew install ripgrep")
        file("\(pr)/todo.txt", 2, 0.2, text: "Buy stamps\nBack up the laptop")

        file(home + "/Movies/garden-tour.mov", 890_000, 33, art: 5, ["Duration": "4:10", "Dimensions": "1920 × 1080", "Codec": "H.264, 60 fps"])
        for i in 1...12 { file(home + "/Music/Field recordings/track \(i).m4a", 4800 + Double(i) * 90, 300, ["Duration": "\(2 + i % 4):\(10 + i)", "Sample rate": "48 kHz, stereo"]) }
        file(home + "/Desktop/screenshot.png", 900, 0.3, art: 2, ["Dimensions": "2880 × 1800"])
        file(home + "/.zshrc", 2, 20, text: "export PATH=\"/opt/homebrew/bin:$PATH\"")
        file(home + "/.gitconfig", 1, 90, text: "[core]\n  editor = vim")
        file("/opt/homebrew/etc/nginx.conf", 3, 60, text: "worker_processes 1;")

        places = [
            Location(name: "Macintosh HD", path: "/", kind: .internalDisk),
            Location(name: "SanDisk 64GB", path: "/Volumes/SanDisk 64GB", kind: .removable),
            Location(name: "Backup Drive", path: "/Volumes/Backup Drive", kind: .external),
            Location(name: "Home NAS", path: "/Volumes/Home NAS", kind: .network),
            Location(name: "iCloud Drive", path: home + "/Library/Mobile Documents/com~apple~CloudDocs", kind: .cloud),
            Location(name: "Google Drive", path: home + "/Library/CloudStorage/GoogleDrive", kind: .cloud),
            Location(name: "Dropbox", path: home + "/Library/CloudStorage/Dropbox", kind: .cloud),
        ]
        file("/Volumes/SanDisk 64GB/slides.pdf", 8200, 9, text: "Slides", ["Pages": "32"])
        file("/Volumes/SanDisk 64GB/boot-image.iso", 2_400_000, 70)
        file("/Volumes/Backup Drive/Backups/laptop-november.zip", 88_000_000, 12)
        // A drive with a bit of everything on it, for Disk Space. Sizes in MB.
        let old = "/Volumes/Backup Drive"
        for (p, mb, days) in [
            ("Movies/wedding-raw.mov", 41_000, 610), ("Movies/wedding-final.mov", 9_400, 590), ("Movies/school-play.mov", 14_200, 420), ("Movies/road-trip.mp4", 6_800, 700), ("Movies/puppy.mov", 3_100, 380),
            ("Photos/2023/export.zip", 18_500, 800), ("Photos/2023/panorama.tiff", 2_900, 810), ("Photos/2024/export.zip", 12_100, 450), ("Photos/2024/album.tiff", 1_700, 455),
            ("Backups/laptop-june.zip", 52_000, 190), ("Backups/phone/phone-spring.tar", 21_000, 270), ("Backups/phone/phone-winter.tar", 17_500, 360),
            ("Old Applications/Photo Studio.app", 5_200, 900), ("Old Applications/Video Cutter.app", 7_900, 760), ("Old Applications/Space Racer.app", 24_000, 520), ("Old Applications/Music Maker.app", 3_600, 980),
            ("Installers/system-restore.dmg", 13_800, 480), ("Installers/dev-tools.dmg", 8_300, 330), ("Installers/printer-driver.dmg", 420, 1100),
            ("Projects/web-shop/node_modules/bundle.js", 2_700, 400), ("Projects/web-shop/dist/site.tar", 1_900, 400), ("Projects/map-tiles/tiles.db", 16_400, 640), ("Projects/map-tiles/index.db", 3_300, 640), ("Projects/train-timetable/history.csv", 4_800, 300),
            ("Virtual Machines/linux-test.img", 32_000, 560), ("Virtual Machines/old-windows.img", 27_000, 1020),
        ] as [(String, Double, Double)] { file("\(old)/\(p)", mb * 1000, days) }
        for i in 1...40 { file("\(old)/Music/Live sets/set \(i).flac", 260_000 + Double(i * 7919 % 400) * 1000, 640 + Double(i)) }
        for i in 1...60 { file("\(old)/Photos/2024/raw/shot \(i).tiff", 70_000 + Double(i * 104_729 % 150) * 1000, 460) }
        file("/Volumes/Home NAS/Media/family-dinner.mov", 2_100_000, 25, art: 1, ["Duration": "9:40", "Dimensions": "3840 × 2160"])
        file(places[4].path + "/Notes/trip-ideas.md", 3, 18, text: "# Trip ideas\n- Norway in June")
        file(places[5].path + "/Shared with me/team-plan.docx", 40, 5, text: "Plan for the next quarter")
        file(places[6].path + "/Camera Uploads/lake.jpg", 3300, 17, art: 2, photo)
        _ = total("/")
    }
}
