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

/// Terminal commands and the query line. These build SearchQuery field by field, so they follow its shape.
@Suite struct SearchCommands {
    let home = "/Users/me"

    @Test func namesOnly() {
        var q = SearchQuery(scope: home); q.text = "readme"; q.target = .names; q.includeHidden = false
        #expect(SearchCommand.fd(q, home: home) == "fd --no-ignore --ignore-case --fixed-strings readme ~")
        #expect(SearchCommand.find(q, home: home) == "find ~ -mindepth 1 -name '.*' -prune -o -iname '*readme*' -print")
    }

    @Test func contentsWithFilters() {
        var q = SearchQuery(scope: "/tmp/x"); q.text = "TODO"; q.target = .contents; q.matchCase = true; q.minimumSize = 1000
        #expect(SearchCommand.fd(q, home: home) == "fd --type f --hidden --no-ignore --size +1000b . /tmp/x -X rg -l -s -F -e TODO")
        #expect(SearchCommand.find(q, home: home) == #"find /tmp/x -size +999c -type f -exec grep -q -F -e TODO {} \; -print"#)
    }

    @Test func bothWithSeveralWords() {
        var q = SearchQuery(scope: home + "/Client Work"); q.text = "invoice acme"; q.kind = .pdf; q.age = .month
        #expect(SearchCommand.fd(q, home: home) == #"{ fd --hidden --no-ignore -e pdf --changed-within 30d --ignore-case --fixed-strings invoice ~/'Client Work' | rg -i '[^/]*acme[^/]*$'; fd --type f --hidden --no-ignore -e pdf --changed-within 30d . ~/'Client Work' -X rg -l -i -F -e invoice | tr '\n' '\0' | xargs -0 rg -l -i -F -e acme; } | sort -u"#)
        #expect(SearchCommand.find(q, home: home) == #"find ~/'Client Work' -type f \( -iname '*.pdf' \) -mtime -30 \( -iname '*invoice*' -iname '*acme*' -o -type f -exec grep -q -i -F -e invoice {} \; -exec grep -q -i -F -e acme {} \; \) -print"#)
    }

    @Test func regexAndQuoting() {
        var q = SearchQuery(scope: "/"); q.text = #"^App.*\.swift$"#; q.regex = true; q.target = .names
        #expect(SearchCommand.find(q, home: home) == #"find -E / -iregex '.*/(App.*\.swift)' -print"#)
        #expect(SearchCommand.quote("it's") == #"'it'\''s'"#)
        #expect(SearchCommand.glob("a*b?[c]") == #"a\*b\?\[c\]"#)
    }

    @Test func foldersHaveNoContents() {
        var q = SearchQuery(scope: home); q.text = "src"; q.kind = .folder
        #expect(SearchCommand.fd(q, home: home) == "fd --type d --hidden --no-ignore --ignore-case --fixed-strings src ~")
    }

    @Test func savedLineRoundTrips() {
        var q = SearchQuery(scope: home + "/Client Work"); q.text = "tax return"; q.kind = .pdf; q.age = .week; q.minimumSize = 10_000_000
        q.includeHidden = false; q.matchCase = true
        let line = q.formatted(home: home, currentFolder: nil)
        #expect(line.contains(#"in:"~/Client Work""#))
        #expect(SearchQuery.parse(line, currentFolder: "/elsewhere", home: home) == q)
        #expect(!q.formatted(home: home, currentFolder: home + "/Client Work").contains("in:"))
    }
}
