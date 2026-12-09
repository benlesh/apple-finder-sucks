// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

@Suite struct FoldingTests {
    private func folds(_ lines: [String], _ l: Language) -> [Fold] {
        let u = Array(lines.joined(separator: "\n").utf16)
        var state = Syntax.State()
        return Folding.folds(u, l, tokens: Syntax.tokens(u, l, &state))
    }

    @Test func lineStarts() {
        #expect(Folding.lineStarts(Array("a\nb\n".utf16)) == [0, 2])
        #expect(Folding.lineStarts(Array("a\n\nb".utf16)) == [0, 2, 3])
        #expect(Folding.lineStarts([]) == [0])
    }

    @Test func bracesFoldButNotInStrings() {
        let f = folds([
            "func a() {",
            "    if x {",
            "        y()",
            "    } else {",
            "        z()",
            "    }",
            "    let s = \"{\"",
            "}",
        ], .swift)
        #expect(f == [Fold(line: 0, end: 6), Fold(line: 1, end: 2), Fold(line: 3, end: 4)])
    }

    @Test func longCommentsAndArrays() {
        let f = folds(["/*", " note", " */", "let a = [", "  1,", "]"], .swift)
        #expect(f == [Fold(line: 0, end: 2), Fold(line: 3, end: 4)])
    }

    @Test func jsonKeepsTheBiggestFoldForALine() {
        let f = folds([#"{"a{": ["#, "1", "]", "}"], .json)
        #expect(f == [Fold(line: 0, end: 2)])
    }

    @Test func pythonByIndentation() {
        let f = folds(["def f():", "    a = 1", "", "    if a:", "        b()", "", "x = 2"], .python)
        #expect(f == [Fold(line: 0, end: 4), Fold(line: 3, end: 4)])
    }

    @Test func yamlByIndentation() {
        let f = folds(["jobs:", "  test:", "    runs-on: x", "    steps:", "      - a", "      - b", "other: 1"], .yaml)
        #expect(f == [Fold(line: 0, end: 5), Fold(line: 1, end: 5), Fold(line: 3, end: 5)])
    }

    @Test func markdownHeadingsAndFences() {
        let f = folds(["# A", "text", "## B", "more", "```js", "# not a heading", "}", "```", "", "# C", "end"], .markdown)
        #expect(f == [Fold(line: 0, end: 7), Fold(line: 2, end: 7), Fold(line: 4, end: 6), Fold(line: 9, end: 10)])
    }

    @Test func tomlSections() {
        let f = folds(["[a]", "x = 1", "", "[b]", "y = 2"], .toml)
        #expect(f == [Fold(line: 0, end: 1), Fold(line: 3, end: 4)])
    }

    @Test func foldsStayInsideTheText() {
        for (text, l) in [("{", Language.swift), ("}\n{\n", .swift), ("# a\n#", .markdown), ("```\n", .markdown), ("a:\n  b", .yaml)] {
            let n = Folding.lineStarts(Array(text.utf16)).count
            for f in folds([text], l) { #expect(f.line >= 0 && f.line < f.end && f.end < n, "\(text)") }
        }
    }
}

@Suite struct RowNumberTests {
    private func file(_ text: String) throws -> String {
        let path = NSTemporaryDirectory() + "numbers-\(UUID().uuidString).txt"
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    @Test func rowsOfALongLineHaveNoNumber() throws {
        let path = try file("one\n" + String(repeating: "x", count: TextRows.maxRowBytes * 2 + 10) + "\nthree\n")
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        #expect(r.numbered(0)?.numbers == [1, 2, 0, 0, 3])
    }

    @Test func numbersCarryAcrossBlocks() throws {
        let path = try file((1...300).map { "line \($0)\n" }.joined())
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        #expect(r.numbered(1)?.numbers.first == TextRows.rowsPerBlock + 1)
        #expect(r.numbered(1)?.numbers.last == 300)
    }
}
