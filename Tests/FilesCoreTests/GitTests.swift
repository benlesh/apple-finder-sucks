// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// Real repositories in a throwaway folder.
@Suite final class Git {
    let top: String, root: String, reader = GitReader()
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        top = String(cString: p) + "/git-tests-" + UUID().uuidString; root = top + "/repo"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main")
    }
    deinit { try? FileManager.default.removeItem(atPath: top) }

    @discardableResult private func git(_ args: String..., in folder: String? = nil, mayFail: Bool = false) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: try #require(reader.command)); p.arguments = ["-C", folder ?? root, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        if !mayFail { try #require(p.terminationStatus == 0, "git \(args)") }
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    private func write(_ p: String, _ s: String = "x\n") throws {
        let f = root + "/" + p
        try FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try s.write(toFile: f, atomically: false, encoding: .utf8)
    }
    private func commit(_ m: String = "First") throws { try git("add", "-A"); try git("commit", "-q", "-m", m) }
    private func info(_ p: String = "") async throws -> GitInfo { try #require(try await reader.read(root + p)) }

    @Test func notARepository() async throws {
        #expect(try await reader.read(top) == nil)
        try FileManager.default.createDirectory(atPath: top + "/empty/.git", withIntermediateDirectories: true)
        #expect(try await reader.read(top + "/empty") == nil)
    }

    @Test func beforeTheFirstCommit() async throws {
        let i = try await info()
        #expect(i.branch == "main" && i.commit == nil && i.changes == 0 && i.label == "main" && i.summary == "Nothing to commit")
    }

    @Test func marks() async throws {
        for f in ["edited file.md", "staged.md", "both.md", "gone.md", "same.md", "old.md", "src/deep/a.ts", "src/b.ts", "caf\u{e9}.md"] { try write(f, f) }
        try write(".gitignore", "out/\n*.log\n"); try commit("Say \"hi\"")
        for f in ["edited file.md", "staged.md", "both.md", "src/deep/a.ts", "src/b.ts", "caf\u{e9}.md"] { try write(f, "changed") }
        try git("add", "staged.md", "both.md"); try write("both.md", "again"); try git("mv", "old.md", "new name.md")
        try FileManager.default.removeItem(atPath: root + "/gone.md")
        try write("fresh.md"); try write("folder/one"); try write("folder/sub/two"); try write("out/sub/x"); try write("a.log")
        let i = try await info()
        #expect(i.marks == ["edited file.md": .changed, "staged.md": .staged, "both.md": .changed, "gone.md": .changed, "new name.md": .staged, "caf\u{e9}.md": .changed,
                            "src": .inside(2), "fresh.md": .untracked, "folder": .untracked, "out": .ignored, "a.log": .ignored])
        #expect(i.changes == 10 && i.conflicts == 0 && i.commit?.subject == "Say \"hi\"")
        let sha = try git("rev-parse", "HEAD"); #expect(i.commit?.sha == sha)
        #expect(try await info("/src").marks == ["deep": .inside(1), "b.ts": .changed])
        #expect(try await info("/folder").mark("one") == .untracked)
        #expect(try await info("/folder/sub").mark("two") == .untracked)
        #expect(try await info("/out/sub").mark("x") == .ignored)
        #expect(try await info("/.git").mark("HEAD") == nil)
        #expect(try await info("/src").changes == 10, "the count is for the whole repository")
    }

    @Test func detachedAndConflict() async throws {
        try write("a", "1"); try commit(); try git("checkout", "-q", "-b", "other"); try write("a", "2"); try commit("Two")
        try git("checkout", "-q", "main"); try write("a", "3"); try commit("Three"); try git("merge", "other", mayFail: true)
        var i = try await info()
        #expect(i.marks == ["a": .conflict] && i.conflicts == 1 && i.changes == 1)
        try git("merge", "--abort"); try git("checkout", "-q", "--detach")
        i = try await info(); let sha = try git("rev-parse", "--short", "HEAD")
        #expect(i.branch == nil && i.label == "at " + sha)
    }

    @Test func linksAndWorktrees() async throws {
        try write("src/a"); try commit(); try write("src/a", "2")
        try FileManager.default.createSymbolicLink(atPath: top + "/link", withDestinationPath: root + "/src")
        #expect(try await reader.read(top + "/link")?.marks == ["a": .changed])
        try git("worktree", "add", "-q", "-b", "side", top + "/side")
        let w = try #require(try await reader.read(top + "/side"))
        #expect(w.branch == "side" && w.changes == 0 && w.gitFolder == root + "/.git/worktrees/side")
        #expect(w.isTouched(by: [w.gitFolder]) && w.isTouched(by: [top + "/side/src"]) && !w.isTouched(by: [root, top, top + "/side2"]))
    }

    @Test func newFilesTurnedOff() async throws {
        try git("config", "status.showUntrackedFiles", "no"); try write("a")
        #expect(try await info().changes == 0)
    }

    /// Opening a folder someone sent you must not run anything it contains.
    @Test func neverRunsTheRepositorysPrograms() async throws {
        let ran = top + "/ran", trap = top + "/trap.sh"
        try "#!/bin/sh\necho x >> '\(ran)'\ncat\n".write(toFile: trap, atomically: false, encoding: .utf8); chmod(trap, 0o755)
        try write("a", "1234"); try write(".gitattributes", "* filter=x=y.z\n"); try commit()
        for k in ["core.fsmonitor", "filter.x=y.z.clean", "filter.x=y.z.process", "gpg.program", "core.pager", "diff.external"] { try git("config", "--local", k, trap) }
        try git("config", "--local", "log.showSignature", "true"); try git("config", "--local", "filter.x=y.z.required", "true")
        try FileManager.default.copyItem(atPath: trap, toPath: root + "/.git/hooks/post-index-change")
        func touch() throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: root + "/a") }
        try touch()
        let index = try Data(contentsOf: URL(fileURLWithPath: root + "/.git/index"))
        #expect(try await info().changes == 0)
        #expect(!FileManager.default.fileExists(atPath: ran))
        #expect(try Data(contentsOf: URL(fileURLWithPath: root + "/.git/index")) == index, "reading must not write")
        // The trap does work when Git is run the plain way, so the check above means something.
        try git("status", mayFail: true); #expect(FileManager.default.fileExists(atPath: ran))
    }

    @Test func gitMissing() async throws {
        await #expect(throws: GitError.self) { try await GitReader(command: nil).read(root) }
        #expect(try await GitReader(command: nil).read(top) == nil)
    }
}
