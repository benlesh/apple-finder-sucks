// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// The .afsearch file, the afs: link, the Searches folder, and results exports.
@Suite final class SavedSearchFiles {
    let folder: URL
    init() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("searches-" + UUID().uuidString, isDirectory: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func fileRoundTrips() throws {
        let f = SearchFile(name: "Invoices", query: "invoice kind:pdf in:~/Documents", view: ["sort": "modified"])
        let text = String(decoding: try f.data(), as: UTF8.self)
        #expect(text == """
        {
          "afsearch" : 1,
          "name" : "Invoices",
          "query" : "invoice kind:pdf in:~/Documents",
          "view" : {
            "sort" : "modified"
          }
        }

        """)
        #expect(try SearchFile.read(f.data()) == f)
    }

    @Test func onlyQueryIsRequired() throws {
        let f = try SearchFile.read(Data(#"{"query": "todo in:~/Projects", "later": true}"#.utf8))
        #expect(f.afsearch == 1 && f.name == nil && f.query == "todo in:~/Projects")
        #expect(f.title(fileName: URL(fileURLWithPath: "/x/My Todos.afsearch")) == "My Todos")
        #expect(throws: (any Error).self) { try SearchFile.read(Data(#"{"name": "no query"}"#.utf8)) }
    }

    @Test func linksRoundTrip() throws {
        let line = #"tax "a&b=c" size:>10MB regex:"^App.*\.swift$" in:"~/Client Work" 1+1 é"#
        let s = SearchLink.string(for: line)
        #expect(s.hasPrefix("afs:search?q=tax%20%22a%26b%3Dc%22"))
        #expect(!s.contains(" ") && !s.contains("+"))
        let url = try #require(SearchLink.url(for: line))
        #expect(SearchLink.query(from: url) == line)
        #expect(SearchLink.query(from: URL(string: "afs://search?q=a%20b")!) == "a b")
        #expect(SearchLink.query(from: URL(string: "AFS:search?q=x")!) == "x")
        #expect(SearchLink.query(from: URL(string: "afs:open?q=x")!) == nil)
        #expect(SearchLink.query(from: URL(string: "https://search?q=x")!) == nil)
    }

    /// Each copy of the app seeded "Big files this month" into the shared folder, so it showed twice.
    @Test func storeDoesNotWriteTheSameSearchTwice() throws {
        let store = SearchStore(folder: folder)
        #expect(store.isEmpty)
        let seed = SearchFile(name: "Big files this month", query: "modified:thismonth size:>=100MB")
        #expect(try store.addIfMissing(seed))
        #expect(!store.isEmpty)
        #expect(try !store.addIfMissing(seed))
        #expect(try !store.addIfMissing(SearchFile(name: "Big files this month ", query: " modified:thismonth size:>=100MB")))
        #expect(try store.addIfMissing(SearchFile(name: "Big files this month", query: "size:>=1GB")))
        #expect(store.load().count == 2)
    }

    @Test func duplicatesKeepTheFirstFileName() throws {
        let store = SearchStore(folder: folder)
        let seed = SearchFile(name: "Big files this month", query: "modified:thismonth size:>=100MB")
        let a = try store.add(seed), b = try store.add(seed), c = try store.add(SearchFile(name: "Big files this month", query: "size:>=1GB"))
        try store.add(SearchFile(name: "Other", query: "x"))
        #expect(b.lastPathComponent == "Big files this month 2.afsearch")
        let extra = SearchStore.duplicates(in: store.load())
        #expect(extra.map(\.url.lastPathComponent) == [b.lastPathComponent])
        #expect(!extra.contains { $0.url.lastPathComponent == a.lastPathComponent || $0.url.lastPathComponent == c.lastPathComponent })
        #expect(SearchStore.duplicates(in: []).isEmpty)
    }

    @Test func storeNamesFilesLikeFinder() throws {
        let store = SearchStore(folder: folder)
        #expect(store.load().isEmpty) // no folder yet
        let a = try store.add(SearchFile(name: "Big files", query: "size:>100MB"))
        let b = try store.add(SearchFile(name: "Big files", query: "size:>1GB"))
        let c = try store.add(SearchFile(name: "a/b: c", query: "x"))
        #expect(a.lastPathComponent == "Big files.afsearch")
        #expect(b.lastPathComponent == "Big files 2.afsearch")
        #expect(c.lastPathComponent == "a-b- c.afsearch")
        try Data("not json".utf8).write(to: folder.appendingPathComponent("broken.afsearch"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("other.json"))
        #expect(store.load().map(\.name) == ["a/b: c", "Big files", "Big files"])

        let first = try #require(store.load().first { $0.url.lastPathComponent == a.lastPathComponent })
        var renamed = first.file; renamed.name = "Huge files"
        let moved = try store.update(first, to: renamed)
        #expect(moved.lastPathComponent == "Huge files.afsearch")
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(try SearchFile.read(moved).name == "Huge files")

        let huge = try #require(store.load().first { $0.url.lastPathComponent == moved.lastPathComponent })
        var capitals = huge.file; capitals.name = "HUGE files"
        #expect(try store.update(huge, to: capitals).lastPathComponent == "HUGE files.afsearch")
    }

    @Test func baseNames() {
        #expect(SearchStore.baseName("  ..hidden ") == "hidden")
        #expect(SearchStore.baseName("") == "Search")
        #expect(SearchStore.baseName("tab\tnew\nline") == "tabnewline")
        #expect(SearchStore.baseName(String(repeating: "x", count: 300)).count == 120)
    }

    @Test func resultsExports() {
        let when = Date(timeIntervalSince1970: 1_765_000_000)
        let items = [FileItem(path: "/a/plain.txt", isDirectory: false, size: 12, modified: when),
                     FileItem(path: "/a/b, \"c\".pdf", isDirectory: false, size: nil, modified: when)]
        #expect(ResultsExport.text(items) == "/a/plain.txt\n/a/b, \"c\".pdf\n")
        #expect(ResultsExport.csv(items) == "name,path,size,modified\r\nplain.txt,/a/plain.txt,12,2025-12-06T05:46:40Z\r\n\"b, \"\"c\"\".pdf\",\"/a/b, \"\"c\"\".pdf\",,2025-12-06T05:46:40Z\r\n")
    }

    @Test func kindsKnowTheirExtensions() {
        for (kind, exts) in FileKind.extensionTable { for e in exts { #expect(FileKind.from(extension: e.uppercased()) == kind) } }
        #expect(FileKind.extensions(of: .pdf) == ["pdf"])
        #expect(FileKind.extensions(of: .folder).isEmpty)
    }
}

/// Copy as fd / find Command.
@Suite struct SearchCommands {
    let home = "/Users/me"
    let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    @Test func namesOnly() {
        var q = SearchQuery(folder: home); q.terms = [.init("readme", field: .name)]; q.includeHidden = false
        #expect(SearchCommand.fd(q, home: home) == "fd --no-ignore --ignore-case --fixed-strings -- readme ~")
        #expect(SearchCommand.find(q, home: home) == "find ~ -mindepth 1 -name '.*' -prune -o -iname '*readme*' -print")
    }

    @Test func contentsWithASize() {
        var q = SearchQuery(folder: "/tmp/x"); q.terms = [.init("TODO", field: .content)]; q.matchCase = true; q.size = .compare(.greaterOrEqual, 1000)
        #expect(SearchCommand.fd(q, home: home) == #"fd --hidden --no-ignore --size +1000b --type f -- . /tmp/x | tr '\n' '\0' | xargs -0 rg -l -s -F -e TODO"#)
        #expect(SearchCommand.find(q, home: home) == #"find /tmp/x -size +999c -type f -exec grep -q -F -e TODO {} \; -print"#)
    }

    @Test func wordsInNameOrContents() {
        var q = SearchQuery(folder: home + "/Client Work"); q.terms = [.init("invoice"), .init("acme")]; q.kinds = [.pdf]
        q.modified = .day(.greaterOrEqual, Day(year: 2026, month: 12, day: 1))
        let fd = SearchCommand.fd(q, home: home, calendar: utc)
        #expect(fd == #"{ fd --hidden --no-ignore --extension=pdf --changed-after '2026-12-01 00:00:00' --ignore-case --fixed-strings -- invoice ~/'Client Work' | rg -i -e '[^/]*acme[^/]*$'; "#
            + #"fd --hidden --no-ignore --extension=pdf --changed-after '2026-12-01 00:00:00' --type f -- . ~/'Client Work' | tr '\n' '\0' | xargs -0 rg -l -i -F -e invoice | tr '\n' '\0' | xargs -0 rg -l -i -F -e acme; } | sort -u"#)
        #expect(SearchCommand.find(q, home: home, calendar: utc) == #"find ~/'Client Work' \( -iname '*.pdf' \) -newermt '2026-12-01 00:00:00' \( -iname '*invoice*' -iname '*acme*' -o -type f -exec grep -q -i -F -e invoice {} \; -exec grep -q -i -F -e acme {} \; \) -print"#)
    }

    @Test func regexAndQuoting() {
        var q = SearchQuery(folder: "/"); q.terms = [.init(#"^App.*\.swift$"#, isRegex: true)]
        #expect(SearchCommand.find(q, home: home) == #"find -E / \( -iregex '.*/(App.*\.swift)' -o -type f -exec grep -q -i -E -e '^App.*\.swift$' {} \; \) -print"#)
        #expect(SearchCommand.quote("it's") == #"'it'\''s'"#)
        #expect(SearchCommand.glob("a*b?[c]") == #"a\*b\?\[c\]"#)
    }

    @Test func foldersHaveNoContents() {
        var q = SearchQuery(folder: home); q.terms = [.init("src")]; q.kinds = [.folder]
        #expect(SearchCommand.fd(q, home: home) == "fd --hidden --no-ignore --type d --ignore-case --fixed-strings -- src ~")
    }

    @Test func exclusions() {
        var q = SearchQuery(folder: home); q.terms = [.init("notes", field: .name), .init("draft", excluded: true)]; q.excludedExtensions = ["log"]
        #expect(SearchCommand.fd(q, home: home) == #"fd --hidden --no-ignore '--exclude=*.log' --ignore-case --fixed-strings -- notes ~ | rg -v -i -e '[^/]*draft[^/]*$' | tr '\n' '\0' | xargs -0 rg --files-without-match -i -F -e draft"#)
        #expect(SearchCommand.find(q, home: home) == #"find ~ ! -iname '*.log' -iname '*notes*' ! -iname '*draft*' ! -exec grep -q -i -F -e draft {} \; -print"#)
    }

    @Test func dashWordsStayPatterns() {
        var q = SearchQuery(folder: home); q.terms = [.init("-xrm", field: .name)]
        #expect(SearchCommand.fd(q, home: home) == "fd --hidden --no-ignore --ignore-case --fixed-strings -- -xrm ~")
        #expect(SearchCommand.find(q, home: home) == "find ~ -iname '*-xrm*' -print")
    }

    @Test func sizesBecomeInclusiveBytes() {
        let over = SearchCommand.bytes(.compare(.greater, 10)), under = SearchCommand.bytes(.compare(.less, 10)), from = SearchCommand.bytes(.range(5, nil))
        #expect(over.atLeast == 11 && over.atMost == nil)
        #expect(under.atLeast == nil && under.atMost == 9)
        #expect(from.atLeast == 5 && from.atMost == nil)
    }
}
