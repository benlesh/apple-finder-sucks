// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private let start = Date(timeIntervalSince1970: 1_780_000_000)
/// A file changed `m` and made `c` hours after the start.
private func file(_ path: String, _ m: Double, _ c: Double? = nil) -> FileItem {
    FileItem(path: path, isDirectory: false, size: 10, modified: start.addingTimeInterval(m * 3600), created: start.addingTimeInterval((c ?? m) * 3600))
}
/// Folder number `d` of many, with 40 files, each changed an hour after the one before. `backwards`: and made an hour before it.
private func swiftFiles(_ d: Int, backwards: Bool = false) -> RecentStore.Listing {
    var out = RecentStore.Listing(folder: "/h/\(d)")
    for n in (d * 40)..<(d * 40 + 40) {
        let changed = Double(n), made: Double = backwards ? 5000 - changed : changed
        out.files.append(file("/h/\(d)/\(n).swift", changed, made))
    }
    return out
}
/// What a list says. Changes are made before `#expect`, which can't make them.
private struct Answer: Equatable { var names: [String], complete: Bool; init(_ n: [String], _ c: Bool) { names = n; complete = c } }
private func ask(_ s: RecentStore, _ line: String = "", _ sort: SearchQuery.Sort = .modified, limit: Int = 1000) throws -> Answer {
    var q = SearchQuery.parse(line, currentFolder: "/h", home: "/h", dates: .none); q.sort = sort
    let r = s.newest(q, sort, try SearchMatcher(q, root: "/h"), limit: limit)
    return Answer(r.hits.map(\.item.name), r.complete)
}

@Suite struct Recents {
    @Test func rules() {
        for p in ["/h/a.txt", "/h/.env", "/h/Projects/app/.gitignore", "/h/build/x.o"] { #expect(RecentRules.allows(p, under: "/h"), "\(p)") }
        for p in ["/h/.git/index", "/h/app/node_modules/x/i.js", "/h/.DS_Store", "/h/~$Report.docx", "/h/film.mp4.crdownload"] { #expect(!RecentRules.allows(p, under: "/h"), "\(p)") }
        #expect(RecentRules.allows("/h/.config/fish/config.fish", under: "/h/.config/fish"), "inside a dot folder when that is where the search is")
        #expect(RecentRules.allows("/a.txt", under: "/") && !RecentRules.allows("/.x/a.txt", under: "/"))
    }

    @Test func bothOrders() throws {
        var s = RecentStore()
        _ = s.set(.init(folder: "/h", files: [file("/h/old-but-edited.txt", 9, 1), file("/h/new.pdf", 5, 5)], folders: ["d"]))
        _ = s.set(.init(folder: "/h/d", files: [file("/h/d/mid.txt", 7, 3)]))
        #expect(try ask(s).names == ["old-but-edited.txt", "mid.txt", "new.pdf"])
        #expect(try ask(s, "", .created).names == ["new.pdf", "mid.txt", "old-but-edited.txt"])
        #expect(try ask(s, "kind:pdf").names == ["new.pdf"])
        #expect(try ask(s, "name:mid in:/h").names == ["mid.txt"])
        #expect(try ask(s, "", limit: 2) == Answer(["old-but-edited.txt", "mid.txt"], true))
    }

    @Test func foldersComeAndGo() throws {
        var s = RecentStore()
        var r = s.set(.init(folder: "/h", folders: ["a", "ab"])); #expect(r.unread == ["/h/a", "/h/ab"])
        r = s.set(.init(folder: "/h/a", files: [file("/h/a/1.txt", 1)], folders: ["deep"])); #expect(r.unread == ["/h/a/deep"])
        _ = s.set(.init(folder: "/h/a/deep", files: [file("/h/a/deep/2.txt", 2)]))
        _ = s.set(.init(folder: "/h/ab", files: [file("/h/ab/3.txt", 3)]))
        r = s.set(.init(folder: "/h", folders: ["a", "ab"])); #expect(r.unread.isEmpty && !r.changed, "nothing new")
        // Renamed: a is gone, and the new name has to be read, all the way down.
        r = s.set(.init(folder: "/h", folders: ["ab", "b"])); #expect(r.unread == ["/h/b"] && r.changed)
        #expect(try ask(s).names == ["3.txt"], "only what was in a is gone, not in ab")
        #expect(!s.knows("/h/a/deep"))
        _ = s.set(.init(folder: "/h/b"))
        r = s.set(.init(folder: "/h", folders: ["a", "ab", "b"])); #expect(r.unread == ["/h/a"], "and read again when it comes back")
        s.remove("/h/ab"); #expect(try ask(s).names.isEmpty && !s.knows("/h/ab") && s.count == 0)
    }

    /// Code piles up fast. It must not push out the few PDFs, and nothing newest may be missing.
    @Test func keepsTheNewestOfEachKind() throws {
        var s = RecentStore(cap: 100)
        _ = s.set(.init(folder: "/h", files: [file("/h/ancient.pdf", -5000)]))
        // Made in the opposite order they were changed in.
        for d in 0..<50 { _ = s.set(swiftFiles(d, backwards: true)) }
        #expect(s.count <= 301 && s.count >= 201, "\(s.count)")
        #expect(try ask(s, "kind:pdf") == Answer(["ancient.pdf"], true))
        let last: [String] = (1900..<2000).reversed().map { "\($0).swift" }, first: [String] = (0..<100).map { "\($0).swift" }
        #expect(try ask(s, limit: 100) == Answer(last, true))
        #expect(try ask(s, "", .created, limit: 100) == Answer(first, true))
        #expect(try !ask(s, "name:1 kind:code").complete, "older ones that match may have been dropped")
        #expect(try !ask(s).complete)
    }

    @Test func noticesWhenItRunsThin() {
        var s = RecentStore(cap: 100)
        for d in 0..<10 { _ = s.set(swiftFiles(d)) }
        #expect(!s.isThin)
        _ = s.set(.init(folder: "/h/9")); #expect(!s.isThin)
        // What came in after the last trim is a reserve. Losing it leaves the newest 100, as many as it promises.
        _ = s.set(.init(folder: "/h/8")); #expect(!s.isThin && s.count == 100)
        _ = s.set(.init(folder: "/h/7")); #expect(!s.isThin)
        _ = s.set(.init(folder: "/h/6")); #expect(s.isThin, "more than half of the newest are gone")
    }

    @Test func survivesSaving() throws {
        var s = RecentStore(cap: 100)
        _ = s.set(.init(folder: "/h", files: [file("/h/a.pdf", 1)], folders: ["0", "1"]))
        for d in 0..<10 { _ = s.set(swiftFiles(d)) }
        let d = try PropertyListEncoder().encode(s.saved)
        var back = try #require(RecentStore(PropertyListDecoder().decode(RecentStore.Saved.self, from: d)))
        #expect(back.count == s.count && back.folderCount == s.folderCount && back.floors == s.floors)
        #expect(try ask(back) == ask(s))
        let r = back.set(.init(folder: "/h", files: [file("/h/a.pdf", 1)], folders: ["0", "1"])); #expect(r.unread.isEmpty && !r.changed)
        var bad = s.saved; bad.tree = bad.tree.prefix(12) + Data(repeating: 255, count: 12); #expect(RecentStore(bad) == nil)
    }

    @Test func newestHits() {
        var n = NewestHits(.modified, limit: 10)
        for i in 0..<100 { n.add(SearchHit(item: file("/h/\(i)", Double((i * 37) % 100)), place: .name, pieces: [])) }
        let newest: [Date] = (90..<100).reversed().map { (h: Int) -> Date in start.addingTimeInterval(Double(h) * 3600) }
        #expect(n.hits.map(\.item.modified) == newest)
        n.add(SearchHit(item: file("/h/0", 500), place: .name, pieces: []))
        #expect(n.hits.first?.id == "/h/0" && Set(n.hits.map(\.id)).count == 10, "a file that changed is there once")
        let g = SearchHit.byAge(n.hits, .modified, now: start.addingTimeInterval(500 * 3600))
        #expect(g.first?.title == "Today" && g.first?.hits.count == 1 && g.flatMap(\.hits) == n.hits)
    }

    @Test func sampleFiles() async throws {
        let sample = SampleFileSource()
        var q = SearchQuery(folder: sample.home); q.sort = .modified
        var hits: [SearchHit] = []; for try await b in sample.search(q) { hits += b }
        #expect(hits.count > 20 && hits.allSatisfy { !$0.item.isDirectory && RecentRules.allows($0.id, under: sample.home) && !$0.id.hasPrefix(sample.home + "/Library/") })
        #expect(hits.map(\.item.modified) == hits.map(\.item.modified).sorted(by: >))
    }
}

/// The list kept for a real folder that stands in for the home folder.
@Suite(.serialized) final class RecentDisk {
    let root: String, saved: URL
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        let base = String(cString: p) + "/recent-tests-" + UUID().uuidString
        root = base + "/home"; saved = URL(fileURLWithPath: base + "/recent.plist")
        for d in ["/a/deep", "/.git", "/Library", "/node_modules/x", "/target", "/Doc.app/Contents"] { try FileManager.default.createDirectory(atPath: root + d, withIntermediateDirectories: true) }
        for (n, f) in ["a/deep/1.txt", "a/2.pdf", ".env", ".git/index", "Library/x.txt", "node_modules/x/i.js", "target/CACHEDIR.TAG", "target/out.o", ".DS_Store", "Doc.app/Contents/x"].enumerated() { try write(f, daysAgo: Double(n + 1)) }
    }
    deinit { try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent) }
    private func write(_ p: String, daysAgo: Double = 0) throws {
        try "x".write(toFile: root + "/" + p, atomically: false, encoding: .utf8)
        if daysAgo > 0 { try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: root + "/" + p) }
    }
    private func names(_ i: RecentIndex, _ line: String = "sort:modified") async throws -> [String] {
        let q = SearchQuery.parse(line, currentFolder: root, home: root)
        return await i.newest(q, try SearchMatcher(q), limit: 1000)?.hits.map(\.item.name) ?? []
    }
    /// macOS reports changes about a second later.
    private func eventually(_ ok: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<150 { if try await ok() { return true }; try await Task.sleep(for: .milliseconds(100)) }
        return false
    }
    private func ready(_ i: RecentIndex) async -> Bool { for await s in i.statuses() where s.version > 0 && s.reading == nil { return true }; return false }

    @Test(.timeLimit(.minutes(2))) func readsThenKeepsUp() async throws {
        let i = RecentIndex(home: root)
        #expect(try await names(i).isEmpty, "nothing until it is started")
        await i.start(skipping: [], file: nil); #expect(await ready(i))
        #expect(try await names(i, "sort:modified -ext:app") == ["1.txt", "2.pdf", ".env"])
        #expect(try await names(i, "sort:modified ext:app") == ["Doc.app"], "an app is one file")

        try write("a/deep/new.txt"); #expect(try await eventually { try await self.names(i).first == "new.txt" })
        // A folder that was filled somewhere else and then moved in only shows up as a change to the folder it lands in.
        let outside = (root as NSString).deletingLastPathComponent + "/moved"
        try FileManager.default.createDirectory(atPath: outside + "/in", withIntermediateDirectories: true)
        try "x".write(toFile: outside + "/in/far.txt", atomically: false, encoding: .utf8)
        try FileManager.default.moveItem(atPath: outside, toPath: root + "/moved")
        #expect(try await eventually { try await self.names(i).contains("far.txt") })
        try FileManager.default.removeItem(atPath: root + "/a")
        #expect(try await eventually { let n = try await self.names(i); return !n.contains("1.txt") && !n.contains("2.pdf") && n.contains("far.txt") })
    }

    @Test(.timeLimit(.minutes(2))) func catchesUpAfterALaunch() async throws {
        var first: RecentIndex? = RecentIndex(home: root)
        await first!.start(skipping: [], file: saved); #expect(await ready(first!))
        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as? Int == 0o600, "only this person can read it")
        first = nil
        try write("a/while-closed.txt")
        let second = RecentIndex(home: root)
        await second.start(skipping: [], file: saved)
        #expect(try await names(second).contains("1.txt"), "there at once, before anything is read")
        #expect(try await eventually { try await self.names(second).first == "while-closed.txt" })
    }

    @Test func theDiskAnswersWithoutIt() async throws {
        let disk = DiskFileSource(home: root, watching: root)
        func find(_ line: String) async throws -> [String] { var out: [String] = []; for try await b in disk.search(SearchQuery.parse(line, currentFolder: root, home: root)) { out += b.map(\.item.name) }; return out }
        #expect(try await Set(find("sort:modified -ext:app -ext:o")) == ["1.txt", "2.pdf", ".env"])
        #expect(try await find("sort:created in:a kind:pdf") == ["2.pdf"])
        #expect(try await find("sort:modified kind:folder name:deep") == ["deep"])
    }
}
