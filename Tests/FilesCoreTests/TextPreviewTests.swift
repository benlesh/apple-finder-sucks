// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private func file(_ bytes: [UInt8]) throws -> String {
    let path = NSTemporaryDirectory() + "rows-\(UUID().uuidString).txt"
    try Data(bytes).write(to: URL(fileURLWithPath: path))
    return path
}

private func allRows(_ r: TextRows) -> [String] {
    let p = r.progress
    return (0..<(p.rows + TextRows.rowsPerBlock - 1) / TextRows.rowsPerBlock).flatMap { r.block($0) ?? ["<missing block \($0)>"] }
}

@Suite struct TextRowsTests {
    @Test func linesBecomeRows() throws {
        let path = try file(Array("one\ntwo\r\n\nfour".utf8))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        #expect(r.progress.done)
        #expect(r.progress.rows == 4)
        #expect(r.progress.lines == 4)
        #expect(allRows(r) == ["one", "two", "", "four"])
        #expect(r.text(1..<3) == "two\r\n\n")
    }

    @Test func longLinesAreCutIntoRowsButNotInsideACharacter() throws {
        // "é" is two bytes, and the "a" puts the first cut inside one.
        let line = "a" + String(repeating: "é", count: TextRows.maxRowBytes)
        let path = try file(Array((line + "\nend\n").utf8))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        let rows = allRows(r)
        #expect(rows.count == 4)
        #expect(rows.dropLast().joined() == line)
        #expect(rows.last == "end")
        #expect(!rows.joined().contains("\u{FFFD}"))
        #expect(r.progress.lines == 2)
        #expect(r.text(0..<4) == line + "\nend\n")
    }

    @Test func manyBlocksAcrossManyChunks() throws {
        // More than one read chunk, so rows cross the chunk edges.
        var bytes: [UInt8] = []
        let count = 60_000
        for i in 0..<count { bytes += Array("row \(i) \(String(repeating: "x", count: i % 50))\n".utf8) }
        #expect(bytes.count > TextRows.chunk)
        let path = try file(bytes)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        r.index()
        #expect(r.progress.rows == count)
        let rows = allRows(r)
        #expect(rows.count == count)
        #expect(rows[0] == "row 0 ")
        #expect(rows[count - 1].hasPrefix("row \(count - 1) "))
        #expect(rows[31_337] == "row 31337 " + String(repeating: "x", count: 31_337 % 50))
    }

    @Test func blocksAreNotReadBeforeTheIndexReachesThem() throws {
        let path = try file(Array("a\nb\n".utf8))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let r = try #require(TextRows(path: path))
        #expect(r.block(0) == nil)
        r.index()
        #expect(r.block(0) == ["a", "b"])
        #expect(r.block(1) == nil)
    }
}

@Suite struct SyntaxTests {
    private func kinds(_ text: String, _ l: Language) -> [String: TokenKind] {
        let u = Array(text.utf16)
        var out: [String: TokenKind] = [:]
        for t in Syntax.tokens(text, l) { out[String(decoding: u[t.start..<t.start + t.length], as: UTF16.self)] = t.kind }
        return out
    }

    @Test func swift() {
        let k = kinds("@MainActor final class A { let s = \"hi // no\" /* note */ func f() { return 42 } } // done", .swift)
        #expect(k["@MainActor"] == .attribute)
        #expect(k["final"] == .keyword)
        #expect(k["A"] == .type)
        #expect(k["\"hi // no\""] == .string)
        #expect(k["/* note */"] == .comment)
        #expect(k["f"] == .function)
        #expect(k["42"] == .number)
        #expect(k["// done"] == .comment)
    }

    @Test func blockCommentsAndLongStringsCarryOver() {
        var s = Syntax.State()
        let a = Syntax.tokens(Array("x /* open".utf16), .swift, &s)
        #expect(a.last?.kind == .comment)
        let b = Syntax.tokens(Array("still */ let".utf16), .swift, &s)
        #expect(b.first == Token(start: 0, length: 8, kind: .comment))
        #expect(b.last?.kind == .keyword)

        var t = Syntax.State()
        _ = Syntax.tokens(Array("const s = `one".utf16), .javaScript, &t)
        let c = Syntax.tokens(Array("two` + 1".utf16), .javaScript, &t)
        #expect(c.first == Token(start: 0, length: 4, kind: .string))
    }

    @Test func jsonKeysAndYamlKeys() {
        let j = kinds(#"{"name": "x", "n": 1, "ok": true}"#, .json)
        #expect(j[#""name""#] == .key)
        #expect(j[#""x""#] == .string)
        #expect(j["true"] == .literal)
        let y = kinds("runs-on: macos-15\n  - name: Build # why\n", .yaml)
        #expect(y["runs-on"] == .key)
        #expect(y["name"] == .key)
        #expect(y["# why"] == .comment)
    }

    @Test func shellVariablesAndComments() {
        let k = kinds("echo \"$HOME\" ${PATH} $# # note", .shell)
        #expect(k["echo"] == .keyword)
        #expect(k["${PATH}"] == .variable)
        #expect(k["$#"] == .variable)
        #expect(k["# note"] == .comment)
    }

    @Test func markup() {
        let k = kinds(#"<!-- c --><a href="x">&amp;</a>"#, .markup)
        #expect(k["<!-- c -->"] == .comment)
        #expect(k["<a"] == .tag)
        #expect(k["href"] == .attribute)
        #expect(k[#""x""#] == .string)
        #expect(k["&amp;"] == .literal)
        #expect(k["</a"] == .tag)
    }

    @Test func markdownSource() {
        let k = kinds("# Title\nSome `code` and [a](b.md)\n```swift\nlet x\n```\n", .markdown)
        #expect(k["# Title"] == .heading)
        #expect(k["`code`"] == .string)
        #expect(k["(b.md)"] == .attribute)
        #expect(k["let x"] == .string)
    }

    @Test func languagesFromNames() {
        #expect(Language.forFile("main.swift")?.name == "Swift")
        #expect(Language.forFile("Makefile")?.name == "Makefile")
        #expect(Language.forFile(".zshrc")?.name == "Shell")
        #expect(Language.forFile("README.md")?.mode == .markdown)
        #expect(Language.forFile("notes.txt") == nil)
        #expect(Language.named("tsx")?.name == "TypeScript")
    }

    @Test func tokensStayInsideTheText() {
        // Unfinished strings, comments and tags at the very end.
        for (text, l) in [("\"abc", Language.swift), ("/*", .swift), ("<a href=\"", .markup), ("${", .shell), ("1.", .python), ("'''x", .python)] {
            let n = text.utf16.count
            for t in Syntax.tokens(text, l) { #expect(t.start >= 0 && t.length > 0 && t.start + t.length <= n, "\(text)") }
        }
    }
}
