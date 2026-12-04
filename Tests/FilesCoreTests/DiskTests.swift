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
    /// Empties the stand-in Trash, never the real one.
    @Test func emptyingTheTrash() async throws {
        #expect(disk.trashPath == root + "/.Trash")
        try write(".Trash/old", "x"); try await disk.emptyTrash()
        #expect(try await names("/.Trash") == [] && read("a/note.txt") != nil)
    }
    @Test func searching() async throws {
        var q = SearchQuery(scope: root); q.text = "needle"
        func find(_ q: SearchQuery) async throws -> [SearchHit] { var out: [SearchHit] = []; for try await b in disk.search(q) { out += b }; return out }
        #expect(try await find(q).map(\.id) == [root + "/a/note.txt"], "Library is skipped from outside")
        #expect(try await find(q).first?.place == .contents)
        q.scope = root + "/Library"; #expect(try await find(q).map(\.id) == [root + "/Library/needle.txt"])
        q.scope = root; q.text = "env"; #expect(try await find(q).map(\.id) == [root + "/a/.env"])
        q.includeHidden = false; #expect(try await find(q).isEmpty)
    }
    @Test func textOnly() async throws {
        try Data([1, 0, 2]).write(to: URL(fileURLWithPath: root + "/bin"))
        #expect(await disk.text(root + "/bin") == nil)
        #expect(await disk.text(root + "/a/note.txt")?.hasPrefix("one") == true)
    }
    @Test func noticesOtherApps() async throws {
        let stream = disk.changes(), folder = root + "/b"
        let seen = Task { for await s in stream where s.contains(folder) { return true }; return false }
        let stop = Task { try await Task.sleep(for: .seconds(10)); seen.cancel() }
        try await Task.sleep(for: .milliseconds(500)); try write("b/new", "x")
        #expect(await seen.value); stop.cancel()
    }
}
