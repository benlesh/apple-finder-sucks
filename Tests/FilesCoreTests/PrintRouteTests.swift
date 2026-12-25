// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

@Suite struct PrintRouteTests {
    private func item(_ name: String, folder: Bool = false) -> FileItem { FileItem(path: "/" + name, isDirectory: folder, size: 1, modified: .now) }
    private func route(_ name: String, folder: Bool = false, text: Bool = false) -> PrintRoute? { PrintRoute.of(item(name, folder: folder)) { _ in text } }

    @Test func pagesMadeHere() {
        for n in ["a.pdf", "a.PDF", "a.jpg", "a.heic", "a.svg", "a.rtf"] { #expect(route(n) == .here, "\(n)") }
        // What is in the file decides, not its name.
        for n in ["Makefile", ".env", "a.md", "a.swift", "a.log"] { #expect(route(n, text: true) == .here, "\(n)") }
    }
    @Test func pagesMadeByTheirApp() {
        for n in ["a.docx", "a.XLSX", "a.numbers", "a.pptx"] { #expect(route(n) == .itsApp, "\(n)") }
        #expect(route("a.csv", text: true) == .itsApp)
    }
    @Test func notPrintable() {
        for n in ["a.mov", "a.mp3", "a.zip", "a.dmg", "a.glb", "a.bin"] { #expect(route(n) == nil, "\(n)") }
        #expect(route("a.pdf", folder: true) == nil)
        #expect(route("folder", folder: true, text: true) == nil)
    }
    @Test func selections() {
        func can(_ items: [FileItem]) -> Bool { PrintRoute.canPrint(items) { _ in false } }
        #expect(!can([]))
        #expect(can([item("a.pdf"), item("b.jpg"), item("c.docx")]))
        #expect(!can([item("a.pdf"), item("b.mov")]), "all of them, or it isn't offered")
        let many = (0..<PrintRoute.mostFiles).map { item("\($0).pdf") }
        #expect(can(many) && !can(many + [item("one more.pdf")]))
    }
    @Test func looksIntoFilesOnlyWhenItHasTo() {
        var asked: [String] = []
        for n in ["a.pdf", "a.jpg", "a.docx", "notes"] { _ = PrintRoute.of(item(n)) { asked.append($0.name); return true } }
        #expect(asked == ["notes"])
    }
}
