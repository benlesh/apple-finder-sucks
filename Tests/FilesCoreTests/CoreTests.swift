// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private let home = "/Users/sample"
private func f(_ name: String, dir: Bool = false, size: Int64 = 1, days: Double = 0) -> FileItem {
    FileItem(path: "/t/\(name)", isDirectory: dir, size: size, modified: Date().addingTimeInterval(-days * 86400))
}
private func names(_ items: [FileItem], _ change: (inout SortSpec) -> Void = { _ in }) -> [String] {
    var s = SortSpec(); change(&s)
    return Sorter.arrange(items, spec: s).flatMap(\.items).map(\.name)
}

@Suite struct Sorting {
    @Test func naturalNumbers() {
        let items = ["item 10", "item 2", "Item 1", "item 02b", "item 100"].map { f($0) }
        #expect(names(items) == ["Item 1", "item 2", "item 02b", "item 10", "item 100"])
        #expect(names(items) { $0.naturalNumbers = false } == ["item 02b", "Item 1", "item 10", "item 100", "item 2"])
    }
    @Test func severalLevels() {
        let items = [f("b", size: 5), f("a", size: 5), f("c", size: 9)]
        #expect(names(items) { $0.levels = [SortLevel(.size), SortLevel(.name)] } == ["c", "a", "b"])
        #expect(names(items) { $0.levels = [SortLevel(.size), SortLevel(.name, ascending: false)] } == ["c", "b", "a"])
    }
    @Test func foldersFirstAndDotFilesLast() {
        let items = [f("a"), f(".b"), f("z", dir: true), f(".c", dir: true)]
        #expect(names(items) { $0.foldersFirst = true; $0.dotFilesLast = true } == ["z", ".c", "a", ".b"])
    }
    @Test func folderSizesCanBeIgnored() {
        let items = [f("big", dir: true, size: 900), f("small", size: 10)]
        #expect(names(items) { $0.levels = [SortLevel(.size)] } == ["big", "small"])
        #expect(names(items) { $0.levels = [SortLevel(.size)]; $0.folderSizes = false } == ["small", "big"])
    }
    @Test func grouping() {
        var s = SortSpec(); s.group = .kind
        let g = Sorter.arrange([f("a.zip"), f("b.jpg"), f("c", dir: true), f("d.pdf")], spec: s)
        #expect(g.map(\.title) == ["Folders", "Images", "Documents", "Archives and disk images"])
    }
    @Test func headerClicks() {
        var s = SortSpec()
        s.clicked(.size); #expect(s.levels == [SortLevel(.size, ascending: false)])
        s.clicked(.size); #expect(s.levels == [SortLevel(.size, ascending: true)])
    }
    @Test func hundredThousandIsQuick() async throws {
        let src = SampleFileSource()
        let items = try await src.list(home + "/" + SampleFileSource.bigFolderName)
        #expect(items.count == 100_000)
        // This thread's processor time, not the time on the clock: the other tests run alongside and can hold this one up for seconds.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        #expect(Sorter.arrange(items, spec: SortSpec())[0].items[1].name.hasPrefix("item 2."))
        let t = Duration.nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
        print("sorted 100,000 items in \(t)")
        #expect(t < .seconds(6)) // generous: tests are unoptimized builds
    }
}

@Suite struct Paths {
    func r(_ s: String) -> String? { PathInput.resolve(s, home: home, current: "/a/b") }
    @Test func forms() {
        #expect(r("~") == home)
        #expect(r("~/Downloads/") == home + "/Downloads")
        #expect(r("  /opt//homebrew/./etc \n") == "/opt/homebrew/etc")
        #expect(r("../c") == "/a/c")
        #expect(r("\"/My Files/x\"") == "/My Files/x")
        #expect(r("/My\\ Files/x") == "/My Files/x")
        #expect(r("file:///My%20Files/x") == "/My Files/x")
        #expect(r("file://server/x") == nil)
        #expect(r("   ") == nil)
        #expect(r("/../..") == "/")
    }
    @Test func completion() {
        let c = PathInput.completionParts("~/Projects/website/.gi", home: home, current: "/")
        #expect(c?.folder == home + "/Projects/website"); #expect(c?.prefix == ".gi")
        #expect(PathInput.completionParts("Doc", home: home, current: home)?.folder == home)
    }
    @Test func crumbs() {
        let usb = [Location(name: "USB", path: "/Volumes/USB", kind: .removable)]
        #expect(PathInput.crumbs(home + "/A/B", home: home, locations: usb).map(\.label) == ["Home", "A", "B"])
        #expect(PathInput.crumbs("/Volumes/USB/x", home: home, locations: usb).map(\.label) == ["USB", "x"])
        #expect(PathInput.crumbs("/opt/x", home: home, locations: usb).map(\.path) == ["/", "/opt", "/opt/x"])
    }
}

@Suite struct Searching {
    func run(_ line: String) async throws -> [SearchHit] {
        let q = SearchQuery.parse(line, currentFolder: home, home: home, dates: .none)
        var out: [SearchHit] = []
        for try await hits in SampleFileSource().search(q) { out += hits }
        return out
    }
    @Test func namesAndContentsIncludingDotFiles() async throws {
        let hits = try await run("invoice acme")
        let n = Set(hits.map(\.item.name))
        #expect(n.isSuperset(of: ["acme-invoice-1042.pdf", "client-notes.md", ".billing.json", "scan-0087.jpg"]))
        #expect(hits.first { $0.item.name == ".billing.json" }?.place == .contents)
        #expect(!(try await run("invoice acme hidden:no")).contains { $0.item.name == ".billing.json" })
    }
    @Test func filtersAloneWork() async throws {
        let hits = try await run("kind:movie")
        #expect(!hits.isEmpty && hits.allSatisfy { $0.item.kind == .movie })
        #expect(try await run("").isEmpty)
    }
    @Test func caseAndRegex() async throws {
        #expect(try await run("MAYA case:yes").isEmpty)
        #expect(try await run(#"regex:"^receipt-\d\.pdf$""#).count == 9)
        await #expect(throws: (any Error).self) { try await run("regex:(") }
    }
    @Test func highlightPieces() throws {
        var q = SearchQuery(folder: "/"); q.terms = [.init("b")]
        #expect(try SearchMatcher(q).pieces("abcB").map(\.text) == ["a", "b", "c", "B"])
    }
    @Test func exactNamesRankFirst() {
        func hit(_ p: String, dir: Bool = false, _ place: SearchHit.Place = .name) -> SearchHit {
            SearchHit(item: FileItem(path: p, isDirectory: dir, size: 1, modified: Date()), place: place, pieces: [])
        }
        let found = [hit("/a/old-docs"), hit("/a/notes.txt", .contents), hit("/a/docs.md"), hit("/b/docs-site", dir: true), hit("/b/Docs", dir: true), hit("/c/my-docs", dir: true)]
        #expect(SearchHit.ranked(found, words: " docs ").map(\.item.path) == ["/b/Docs", "/a/docs.md", "/b/docs-site", "/a/old-docs", "/c/my-docs", "/a/notes.txt"])
        #expect(SearchHit.ranked(found, words: "").map(\.item.path) == ["/a/old-docs", "/a/docs.md", "/b/docs-site", "/b/Docs", "/c/my-docs", "/a/notes.txt"])
    }
}

@Suite struct Changing {
    let src = SampleFileSource()
    var d: String { home + "/Downloads" }
    func has(_ p: String) async -> Bool { await src.item(p) != nil }

    @Test func trashAndRestore() async throws {
        let t = try await src.trash([d + "/receipts", d + "/deploy.sh"])
        #expect(await !has(d + "/receipts/receipt-3.pdf"))
        #expect(await has(home + "/.Trash/receipts/receipt-3.pdf"))
        try await src.restore(t)
        #expect(await has(d + "/receipts/receipt-3.pdf"))
        #expect(await src.text(d + "/deploy.sh") != nil)
        #expect(try await src.list(home + "/.Trash").isEmpty)
    }
    @Test func renameRules() async throws {
        #expect(try await src.rename(d + "/fonts", to: "type") == d + "/type")
        #expect(await has(d + "/type/Inter.ttf"))
        await #expect(throws: FileSourceError.nameTaken("aurora.jpg")) { try await src.rename(d + "/harbor.jpg", to: "aurora.jpg") }
        await #expect(throws: FileSourceError.badName("a/b")) { try await src.rename(d + "/harbor.jpg", to: "a/b") }
    }
    @Test func moveCopyDuplicate() async throws {
        let moved = try await src.transfer([d + "/harbor.jpg"], to: home + "/Desktop", copy: false)
        #expect(moved == [Transfer(from: d + "/harbor.jpg", to: home + "/Desktop/harbor.jpg")])
        #expect(await !has(d + "/harbor.jpg"))
        let copied = try await src.transfer([home + "/Desktop/harbor.jpg"], to: home + "/Desktop", copy: true)
        #expect(copied[0].to.hasSuffix("harbor 2.jpg"))
        #expect(try await src.duplicate([d + "/.env.example"]) == [d + "/.env 2.example"])
        await #expect(throws: FileSourceError.intoItself("receipts")) { try await src.transfer([d + "/aurora.jpg", d + "/receipts"], to: d + "/receipts", copy: false) }
        #expect(await has(d + "/aurora.jpg"), "a rejected move must not move anything")
    }
}

@Suite struct CommandLineTools {
    private func folder() throws -> String {
        let d = FileManager.default.temporaryDirectory.appending(path: "tools-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }
    private func write(_ text: String, _ path: String, mode: Int) throws {
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    }

    @Test func findsOnlyWhatCanRun() throws {
        let a = try folder(), b = try folder()
        defer { for d in [a, b] { try? FileManager.default.removeItem(atPath: d) } }
        try write("", a + "/claude", mode: 0o644)
        try write("", b + "/claude", mode: 0o755)
        try FileManager.default.createDirectory(atPath: b + "/codex", withIntermediateDirectories: true)
        #expect(CommandLineTool.claude.find(in: [a, b]) == b + "/claude")
        #expect(CommandLineTool.claude.find(in: [a]) == nil)
        #expect(CommandLineTool.codex.find(in: [a, b]) == nil, "a folder is not a command")
    }

    @Test func scriptPassesTheQuestionAsOneArgument() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(atPath: d) }
        let question = "Is \"it's $(touch oops)\" safe?\n`touch oops`; touch oops \\ && *\n"
        try write("#!/bin/sh\nprintf '%s|' \"$@\" > ran\n", d + "/claude", mode: 0o755)
        try write(CommandLineTool.script(command: d + "/claude", folder: d, arguments: CommandLineTool.claude.asking(question)), d + "/go.command", mode: 0o700)
        let p = Process(); p.executableURL = URL(fileURLWithPath: d + "/go.command"); p.currentDirectoryURL = URL(fileURLWithPath: d)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(try String(contentsOfFile: d + "/ran", encoding: .utf8) == "--permission-mode|plan|\(question)|")
        #expect(!FileManager.default.fileExists(atPath: d + "/oops"))
        #expect(CommandLineTool.codex.asking("--help") == ["--sandbox", "read-only", " --help"], "a question is never an option")
    }

    @Test func scriptRunsTheCommandInTheFolder() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(atPath: d) }
        let odd = d + "/it's $(touch oops) \"here\"; `x`"
        try FileManager.default.createDirectory(atPath: odd, withIntermediateDirectories: true)
        try write("#!/bin/sh\npwd > ran\n", odd + "/claude", mode: 0o755)
        try write(CommandLineTool.script(command: odd + "/claude", folder: odd), d + "/go.command", mode: 0o700)
        let p = Process(); p.executableURL = URL(fileURLWithPath: d + "/go.command"); p.currentDirectoryURL = URL(fileURLWithPath: d)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(try String(contentsOfFile: odd + "/ran", encoding: .utf8).hasSuffix((odd as NSString).lastPathComponent + "\n"))
        #expect(!FileManager.default.fileExists(atPath: d + "/oops") && !FileManager.default.fileExists(atPath: d + "/go.command"))
    }
}

@Suite struct Updates {
    @Test func versionsCompareAsNumbers() {
        func v(_ s: String) -> AppVersion { AppVersion(s)! }
        #expect(v("0.10.0") > v("0.9.9") && v("1") > v("0.99") && v("0.1.1") > v("0.1") && v("v0.2") == v("0.2.0") && !(v("0.2") < v("0.2.0")))
        #expect(v("v0.2").description == "0.2.0" && v("0").description == "0.0.0")
        for bad in ["", "v", "1.", "1..2", "1.2-beta", "latest", "-1", "+1"] { #expect(AppVersion(bad) == nil, "\(bad)") }
    }

    private func answer(tag: String = "v0.2.0", file: String = "Apple-Finder-Sucks-0.2.0.zip", digest: String = "\"sha256:ABC\"") -> Data {
        Data("""
        {"tag_name":"\(tag)","body":" Faster \\n","html_url":"https://github.com/o/r/releases/tag/v0.2.0","draft":false,
         "assets":[{"name":"notes.txt","browser_download_url":"https://github.com/n","digest":null},{"name":"\(file)","browser_download_url":"https://github.com/d.zip","digest":\(digest)}]}
        """.utf8)
    }

    @Test func readsAGitHubRelease() throws {
        let r = try Release(github: answer())
        #expect(r.version == AppVersion("0.2") && r.notes == "Faster" && r.download.absoluteString == "https://github.com/d.zip" && r.sha256 == "abc")
        for bad in [answer(tag: "nightly"), answer(file: "Other.zip"), answer(digest: "null"), Data("{}".utf8)] { #expect(throws: UpdateError.self) { try Release(github: bad) } }
    }

    @Test func onlyDownloadsFromGitHub() {
        func r(_ d: String, _ p: String = "https://github.com/o/r/releases/tag/v1") -> Release { Release(version: AppVersion("1")!, notes: "", page: URL(string: p)!, download: URL(string: d)!, sha256: "") }
        #expect(r("https://github.com/o/r/releases/download/v1/a.zip").isOnGitHub)
        for bad in [r("http://github.com/a.zip"), r("https://github.com.evil.example/a.zip"), r("file:///tmp/a.zip"), r("https://github.com/a.zip", "javascript:alert(1)")] { #expect(!bad.isOnGitHub, "\(bad.download)") }
    }
}

@Suite struct ShellQuoting {
    @Test func leavesPlainPathsBare() {
        #expect(ShellQuote.word("/Users/sample/Documents/report-2026_v2.pdf") == "/Users/sample/Documents/report-2026_v2.pdf")
    }
    @Test func quotesWhatAShellWouldRead() {
        #expect(ShellQuote.word("/Users/sample/My Files/a.txt") == "'/Users/sample/My Files/a.txt'")
        #expect(ShellQuote.word("/tmp/it's") == "'/tmp/it'\\''s'")
        #expect(ShellQuote.word("/tmp/$HOME*?[x]&;|<>()!#~=`\"") == "'/tmp/$HOME*?[x]&;|<>()!#~=`\"'")
        #expect(ShellQuote.word("/tmp/caf\u{E9}") == "'/tmp/caf\u{E9}'")
        #expect(ShellQuote.word("/tmp/a\nb") == "'/tmp/a\nb'")
        #expect(ShellQuote.word("") == "''")
    }
    @Test func joinsWithSpaces() {
        #expect(ShellQuote.line(["/a/b", "/a/c d", "/a/e"]) == "/a/b '/a/c d' /a/e")
    }
}
