// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private func found(_ q: TextQuery, _ text: String) throws -> [String] {
    let ns = text as NSString
    return TextFind.ranges(try q.expression(), in: text, limit: 100).map { ns.substring(with: $0) }
}

@Suite struct TextFindTests {
    @Test func plainTextIgnoresCaseUnlessAsked() throws {
        #expect(try found(TextQuery("cat"), "Cat cat CAT dog") == ["Cat", "cat", "CAT"])
        #expect(try found(TextQuery("cat", matchCase: true), "Cat cat CAT dog") == ["cat"])
    }

    @Test func plainTextIsTakenLiterally() throws {
        #expect(try found(TextQuery("a.b(c)"), "axb(c) a.b(c)") == ["a.b(c)"])
    }

    @Test func regularExpressions() throws {
        #expect(try found(TextQuery("\\d+", regex: true), "a1 b22 c333") == ["1", "22", "333"])
        // ^ and $ are per line.
        #expect(try found(TextQuery("^b\\w*", regex: true), "alpha\nbeta\nbravo") == ["beta", "bravo"])
        #expect(throws: (any Error).self) { try TextQuery("(", regex: true).expression() }
    }

    @Test func emptyMatchesAreSkippedAndTheLimitHolds() throws {
        #expect(try found(TextQuery("x*", regex: true), "axxbx") == ["xx", "x"])
        let re = try TextQuery("a").expression()
        #expect(TextFind.ranges(re, in: String(repeating: "a", count: 50), limit: 7).count == 7)
    }

    @Test func fromAFileSearch() {
        var s = SearchQuery(folder: "/")
        s.terms = [.init("hello")]
        #expect(TextQuery(s) == TextQuery("hello"))
        // Words are found apart, as the file search found them.
        s.terms = [.init("hello"), .init("wor.ld")]
        s.matchCase = true
        #expect(TextQuery(s) == TextQuery("hello|wor\\.ld", matchCase: true, regex: true))
        s.terms = [.init("wor.ld", isRegex: true)]
        #expect(TextQuery(s) == TextQuery("(?:wor.ld)", matchCase: true, regex: true))
        // Only names, or only things to leave out: nothing to find in the text.
        s.terms = [.init("hello", field: .name)]
        #expect(TextQuery(s) == nil)
        s.terms = [.init("hello", excluded: true)]
        #expect(TextQuery(s) == nil)
    }

    @Test func matchesInRowsAcrossBlocks() throws {
        var text = ""
        let count = TextRows.rowsPerBlock * 3 + 10
        for i in 0..<count { text += i % 100 == 0 ? "\tneedle \(i) Needle\n" : "hay \(i)\n" }
        let path = NSTemporaryDirectory() + "find-\(UUID().uuidString).txt"
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        #expect(r.progress.readyBlocks == 4)
        let all = r.matches(try TextQuery("needle").expression(), blocks: 0..<4, limit: 1000)
        #expect(all.count == 2 * ((count + 99) / 100))
        #expect(all == all.sorted())
        // Positions are in the row as shown, with the tab as four spaces.
        #expect(all[0] == RowMatch(row: 0, location: 4, length: 6))
        #expect(all[2].row == 100)
        // Blocks can be searched a few at a time.
        let parts = r.matches(try TextQuery("needle").expression(), blocks: 0..<2, limit: 1000)
            + r.matches(try TextQuery("needle").expression(), blocks: 2..<4, limit: 1000)
        #expect(parts == all)
        #expect(r.matches(try TextQuery("needle", matchCase: true).expression(), blocks: 0..<4, limit: 3).count == 3)
    }

    @Test func readyBlocksWhileReading() {
        var p = TextRows.Progress()
        p.rows = TextRows.rowsPerBlock * 2 + 5
        #expect(p.readyBlocks == 2)
        p.done = true
        #expect(p.readyBlocks == 3)
    }
}
