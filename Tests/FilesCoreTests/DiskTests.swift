// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// The real file source, in a throwaway folder that stands in for the home folder.
@Suite final class Disk {
    let root: String, disk: DiskFileSource
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        root = String(cString: p) + "/disk-tests-" + UUID().uuidString
        for d in ["", "/a", "/b", "/.Trash", "/Library", "/Tool.app/Contents"] { try FileManager.default.createDirectory(atPath: root + d, withIntermediateDirectories: true) }
        disk = DiskFileSource(home: root, watching: root)
        try write("a/note.txt", "one\nthe needle is here\n"); try write("a/.env", "x"); try write("Library/needle.txt", "x")
    }
    deinit { try? FileManager.default.removeItem(atPath: root) }
    private func write(_ p: String, _ s: String) throws { try s.write(toFile: root + "/" + p, atomically: false, encoding: .utf8) }
    private func read(_ p: String) -> String? { try? String(contentsOfFile: root + "/" + p, encoding: .utf8) }
    private func names(_ p: String) async throws -> [String] { try await disk.list(root + p).map(\.name).sorted() }

    @Test func realHome() { #expect(DiskFileSource().home == NSHomeDirectory() && !DiskFileSource().isSample) }

    @Test func listing() async throws {
        #expect(try await names("") == [".Trash", "Library", "Tool.app", "a", "b"])
        #expect(try await names("/a") == [".env", "note.txt"])
        #expect(await disk.item(root + "/a")?.isDirectory == true)
        #expect(await disk.item(root + "/Tool.app")?.isDirectory == false)
        #expect(await disk.item(root + "/a/note.txt")?.size == 23)
        #expect(await disk.item(root + "/nope") == nil)
        await #expect(throws: FileSourceError.notFound(root + "/nope")) { try await disk.list(root + "/nope") }
        #expect(try await disk.list("/").contains { $0.path == "/Users" })
    }
    @Test func links() async throws {
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/a")
        try FileManager.default.createSymbolicLink(atPath: root + "/broken", withDestinationPath: root + "/nope")
        #expect(await disk.item(root + "/link")?.isDirectory == true)
        #expect(try await disk.list(root + "/link").map(\.path).sorted() == [root + "/link/.env", root + "/link/note.txt"])
        #expect(try await names("").contains("broken"))
        await #expect(throws: FileSourceError.nameTaken("broken")) { try await disk.rename(root + "/b", to: "broken") }
    }
    @Test func noPermission() async throws {
        chmod(root + "/b", 0); defer { chmod(root + "/b", 0o700) }
        await #expect(throws: FileSourceError.noPermission(root + "/b")) { try await disk.list(root + "/b") }
    }
    @Test func renaming() async throws {
        #expect(try await disk.rename(root + "/a/note.txt", to: "Note.txt") == root + "/a/Note.txt")
        #expect(try await names("/a") == [".env", "Note.txt"])
        await #expect(throws: FileSourceError.nameTaken(".env")) { try await disk.rename(root + "/a/Note.txt", to: ".env") }
        await #expect(throws: FileSourceError.badName("x/y")) { try await disk.rename(root + "/a/Note.txt", to: "x/y") }
        #expect(read("a/.env") == "x")
    }
    @Test func movingNeverReplaces() async throws {
        try write("b/note.txt", "other")
        let t = try await disk.transfer([root + "/a/note.txt"], to: root + "/b", copy: false)
        #expect(t == [Transfer(from: root + "/a/note.txt", to: root + "/b/note 2.txt")])
        #expect(read("b/note.txt") == "other" && read("b/note 2.txt")?.hasPrefix("one") == true && read("a/note.txt") == nil)
        _ = try await disk.transfer([root + "/b/note.txt"], to: root + "/a", copy: true)
        #expect(read("a/note.txt") == "other" && read("b/note.txt") == "other")
        await #expect(throws: FileSourceError.intoItself("a")) { try await disk.transfer([root + "/b/note.txt", root + "/a"], to: root + "/a", copy: false) }
        #expect(read("b/note.txt") == "other", "nothing moves when one item can't")
    }
    @Test func aFailedMoveIsPutBack() async throws {
        try FileManager.default.createDirectory(atPath: root + "/locked", withIntermediateDirectories: false); try write("locked/x", "x")
        chmod(root + "/locked", 0o500); defer { chmod(root + "/locked", 0o700) }
        await #expect(throws: (any Error).self) { try await disk.transfer([root + "/a/note.txt", root + "/locked/x"], to: root + "/b", copy: false) }
        #expect(read("a/note.txt") != nil && read("locked/x") == "x")
        #expect(try await names("/b") == [])
    }
    @Test func newFoldersAndDuplicates() async throws {
        #expect(try await disk.newFolder(in: root + "/b") == root + "/b/New Folder")
        #expect(try await disk.newFolder(in: root + "/b") == root + "/b/New Folder 2")
        #expect(try await disk.duplicate([root + "/a/note.txt", root + "/a/.env"]) == [root + "/a/note 2.txt", root + "/a/.env 2"])
    }
    @Test func aFailedCopyLeavesNothing() async throws {
        try FileManager.default.createDirectory(atPath: root + "/a/sub", withIntermediateDirectories: false)
        try write("a/sub/ok", "x"); try write("a/sub/secret", "x")
        chmod(root + "/a/sub/secret", 0); defer { chmod(root + "/a/sub/secret", 0o600) }
        await #expect(throws: (any Error).self) { try await disk.transfer([root + "/a/note.txt", root + "/a/sub"], to: root + "/b", copy: true) }
        #expect(try await names("/b") == [], "no half copy, and the copies made before it are taken back")
        await #expect(throws: (any Error).self) { try await disk.duplicate([root + "/a/note.txt", root + "/a/sub"]) }
        #expect(try await names("/a") == [".env", "note.txt", "sub"])
    }
    @Test func copiesLeaveNoHiddenLeftovers() async throws {
        _ = try await disk.duplicate([root + "/a/note.txt"])
        _ = try await disk.transfer([root + "/a"], to: root + "/b", copy: true)
        #expect(try await names("/a") == [".env", "note 2.txt", "note.txt"])
        #expect(try await names("/b") == ["a"])
    }
    @Test func movingWithinTheSameFolderThroughALinkDoesNothing() async throws {
        try FileManager.default.createSymbolicLink(atPath: root + "/same", withDestinationPath: root + "/a")
        #expect(try await disk.transfer([root + "/a/note.txt"], to: root + "/same", copy: false).isEmpty)
        #expect(try await names("/a") == [".env", "note.txt"])
    }
    @Test func restoringNeverReplaces() async throws {
        // Not trash(), which would use the real Trash of whoever runs the tests.
        try FileManager.default.moveItem(atPath: root + "/a/note.txt", toPath: root + "/.Trash/note.txt")
        try write("a/note.txt", "new")
        try await disk.restore([TrashedItem(original: root + "/a/note.txt", inTrash: root + "/.Trash/note.txt")])
        #expect(read("a/note.txt") == "new" && read("a/note 2.txt")?.hasPrefix("one") == true)
    }
    @Test func aTrashThatIsALinkIsNotEmptied() async throws {
        let home = root + "/fakehome"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: home + "/.Trash", withDestinationPath: root + "/a")
        await #expect(throws: FileSourceError.notAFolder(home + "/.Trash")) { try await DiskFileSource(home: home, watching: root).emptyTrash() }
        #expect(read("a/note.txt") != nil)
    }
    /// Empties the stand-in Trash, never the real one.
    @Test func emptyingTheTrash() async throws {
        #expect(disk.trashPath == root + "/.Trash")
        try write(".Trash/old", "x"); try await disk.emptyTrash()
        #expect(try await names("/.Trash") == [] && read("a/note.txt") != nil)
    }
    /// Finder empties locked items and read-only folders (Go's module cache is one), and so does this.
    @Test func emptyingTheTrashDeletesLockedAndReadOnlyItems() async throws {
        let fm = FileManager.default, t = root + "/.Trash"
        try write(".Trash/locked.txt", "x"); try fm.setAttributes([.immutable: true], ofItemAtPath: t + "/locked.txt")
        try fm.createDirectory(atPath: t + "/cache/pkg", withIntermediateDirectories: true)
        try write(".Trash/cache/pkg/mod.go", "x")
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: t + "/cache/pkg/mod.go")
        for d in ["/cache/pkg", "/cache"] { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: t + d) }
        // A link in the Trash is deleted, but what it points at is left exactly as it was.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root + "/b")
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root + "/b") }
        try fm.createSymbolicLink(atPath: t + "/link", withDestinationPath: root + "/b")
        try await disk.emptyTrash()
        #expect(try await names("/.Trash") == [])
        #expect((try fm.attributesOfItem(atPath: root + "/b")[.posixPermissions] as? Int) == 0o555)
    }
    /// An item only root could delete can't be made here, so this checks the message that names what was left.
    @Test func notAllDeletedNamesWhatWasLeft() {
        #expect(FileSourceError.notAllDeleted(["one"], reason: "Why.").errorDescription == "\u{201C}one\u{201D} couldn\u{2019}t be deleted, so it is still in the Trash. Everything else was deleted. Why.")
        let many = FileSourceError.notAllDeleted((1...7).map { "f\($0)" }, reason: "Why.").errorDescription ?? ""
        #expect(many.hasPrefix("7 items couldn\u{2019}t be deleted") && many.contains("\u{201C}f5\u{201D}, and more.") && !many.contains("f6"))
    }
    @Test func searching() async throws {
        var q = SearchQuery(folder: root); q.terms = [.init("needle")]
        func find(_ q: SearchQuery) async throws -> [SearchHit] { var out: [SearchHit] = []; for try await b in disk.search(q) { out += b }; return out }
        #expect(try await find(q).map(\.id) == [root + "/a/note.txt"], "Library is skipped from outside")
        #expect(try await find(q).first?.place == .contents)
        q.folder = root + "/Library"; #expect(try await find(q).map(\.id) == [root + "/Library/needle.txt"])
        q.folder = root; q.terms = [.init("env")]; #expect(try await find(q).map(\.id) == [root + "/a/.env"])
        q.includeHidden = false; #expect(try await find(q).isEmpty)
    }
    @Test func textOnly() async throws {
        try Data([1, 0, 2]).write(to: URL(fileURLWithPath: root + "/bin"))
        #expect(await disk.text(root + "/bin") == nil)
        #expect(await disk.text(root + "/a/note.txt")?.hasPrefix("one") == true)
    }
    @Test func copyingContent() async throws {
        func put(_ n: String, _ d: Data) throws { try d.write(to: URL(fileURLWithPath: root + "/b/" + n)) }
        func offered(_ n: String) async -> Bool { if let i = await disk.item(root + "/b/" + n) { disk.isText(i) } else { false } }
        let long = String(repeating: "caf\u{E9} \u{1F600}\n", count: 40_000) // longer than the preview reads
        for n in ["long.md", "Makefile", ".env", "app.ts", "odd.zzz"] { try put(n, Data(long.utf8)); #expect(await offered(n), "\(n)") }
        #expect(try await disk.wholeText(root + "/b/long.md") == long)
        try put("mark.txt", Data([0xEF, 0xBB, 0xBF] + "hi".utf8)); #expect(Array(try await disk.wholeText(root + "/b/mark.txt").utf8) == Array("hi".utf8))

        try put("empty.txt", Data()); try put("photo.txt", Data([0x89, 0x50, 0, 1])); try put("a.rtf", Data("{\\rtf1 hi}".utf8)); try put("a.pdf", Data("%PDF-1.4".utf8))
        for n in ["empty.txt", "photo.txt", "a.rtf", "a.pdf"] { #expect(await !offered(n), "\(n)") }
        for p in ["/b", "/Tool.app"] { let i = try #require(await disk.item(root + p)); #expect(!disk.isText(i)) }
        await #expect(throws: FileSourceError.notText("photo.txt")) { try await disk.wholeText(root + "/b/photo.txt") }
        await #expect(throws: FileSourceError.notFound(root + "/b/gone")) { try await disk.wholeText(root + "/b/gone") }
        try put("huge.log", Data("x".utf8)); #expect(truncate(root + "/b/huge.log", 50_000_001) == 0)
        await #expect(throws: FileSourceError.tooBigToCopy("huge.log")) { try await disk.wholeText(root + "/b/huge.log") }
    }
    @Test func textNames() {
        func text(_ n: String) -> Bool { FileItem(path: "/" + n, isDirectory: false, size: 1, modified: .now).hasTextName }
        for n in ["a.txt", "a.md", "a.ts", "a.swift", "a.csv", "a.c", "a.xml"] { #expect(text(n), "\(n)") }
        for n in ["a.rtf", "a.pdf", "a.docx", "a.jpg", "a.zip", "a"] { #expect(!text(n), "\(n)") }
    }
    @Test func noticesOtherApps() async throws {
        let stream = disk.changes(), folder = root + "/b"
        let seen = Task { for await s in stream where s.contains(folder) { return true }; return false }
        let stop = Task { try await Task.sleep(for: .seconds(10)); seen.cancel() }
        try await Task.sleep(for: .milliseconds(500)); try write("b/new", "x")
        #expect(await seen.value); stop.cancel()
    }
}
