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
        // A diff has more ways to run something.
        for k in ["diff.y.command", "diff.y.textconv", "core.sshCommand", "credential.helper"] { try git("config", "--local", k, trap) }
        try write(".git/info/attributes", "* diff=y\n"); try git("remote", "add", "origin", "git@github.com:o/r.git"); try write("a", "other"); try write("new")
        let index2 = try Data(contentsOf: URL(fileURLWithPath: root + "/.git/index"))
        #expect(try await reader.diff(GitTarget(root: root, paths: ["a", "new"])).files.map(\.added) == [1, 1])
        _ = try? await reader.page(root, path: "a"); _ = await reader.page(GitPullRequest(web: GitWeb(remote: "git@github.com:o/r.git")!, number: 1, base: "HEAD"), root: root, path: "a")
        let t = GitTarget(root: root, paths: ["a"]), h = try await reader.history(t, isFolder: false)
        #expect(h.entries.count == 2); for e in h.entries { #expect(try await reader.diff(e, of: t).files.count == 1) }
        #expect(try await reader.blame(root, path: "a").lines.count == 1); _ = try? await reader.page(root, commit: h.entries[1].sha)
        #expect(!FileManager.default.fileExists(atPath: ran)); #expect(try Data(contentsOf: URL(fileURLWithPath: root + "/.git/index")) == index2)
        try write("a", "1234"); try touch()
        #expect(try Data(contentsOf: URL(fileURLWithPath: root + "/.git/index")) == index, "reading must not write")
        // The trap does work when Git is run the plain way, so the check above means something.
        try git("status", mayFail: true); #expect(FileManager.default.fileExists(atPath: ran))
    }

    private func diff(_ p: String...) async throws -> GitDiff { try await reader.diff(GitTarget(root: root, paths: p)) }

    @Test func diffs() async throws {
        try write("a", "1\n2\n3"); try write("old", "x\ny\nz\nw\n"); try write("run"); try write("d/gone", "q\n"); try write("d/crlf", "1\r\n2\r\n"); try write("dd"); try write("link"); try commit()
        try write("a", "1\n2b\n3\n"); try git("add", "a"); try write("a", "1\n2c\n3\n"); try git("mv", "old", "new \u{e9}"); chmod(root + "/run", 0o755)
        try FileManager.default.removeItem(atPath: root + "/d/gone"); try write("d/crlf", "1\r\n2 \u{2028}\tx\r\n"); try write("d/new/x", "one\ntwo"); try write("empty", "")
        try FileManager.default.removeItem(atPath: root + "/link"); try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: "a")
        try Data([0, 1]).write(to: URL(fileURLWithPath: root + "/bin"))
        var d = try await diff("a")
        #expect(d.added == 2 && d.removed == 2 && d.files[0].lines == [.init(.hunk, "@@ -1,3 +1,3 @@"), .init(.same, old: 1, new: 1, "1"), .init(.removed, old: 2, "2"), .init(.removed, old: 3, "3"),
            .init(.note, "No line break at the end of the file"), .init(.added, new: 2, "2c"), .init(.added, new: 3, "3")], "staged and later changes together")
        #expect(try await diff("new \u{e9}").files.map(\.lines) == [[.init(.note, "Was old"), .init(.note, "No lines changed.")]])
        #expect(try await diff("run").files[0].lines.map(\.kind) == [.note])
        d = try await diff("d")
        #expect(d.files.map(\.path) == ["d/crlf", "d/gone", "d/new/x"] && d.files[0].lines.last?.text == "2 \u{FFFD}    x" && d.files[2].isNew && d.files[2].added == 2)
        d = try await diff("link", "run", "a")
        #expect(d.files.map(\.path) == ["a", "link", "run"] && d.files[1].lines.contains(.init(.added, new: 1, "a")) && d.files[2].lines.map(\.kind) == [.note], "a file that became a link has two parts")
        #expect(try await diff("empty", "bin").files.allSatisfy { $0.lines.map(\.kind) == [.note] })
        #expect(try await diff("dd").files.isEmpty)
        try write("a", String(repeating: "x\n", count: 6000)); d = try await diff("a", "run")
        #expect(d.added == 6000 && d.files[0].lines == [.init(.note, "There are too many changes to show.")] && d.files.count == 2)
    }

    @Test func history() async throws {
        try write("old \u{e9}", "1\n2\n3\n4\n"); try write("other"); try write("d/x"); try commit("One\ttab"); try git("mv", "old \u{e9}", "new"); try commit("Two")
        try write("new", "1\n2b\n3\n4\n"); try commit("Three"); try write("other", "2"); try write("d/y"); try commit("Elsewhere")
        func read(_ p: String, folder: Bool = false) async throws -> GitHistory { try await reader.history(GitTarget(root: root, paths: [p]), isFolder: folder) }
        var h = try await read("new"); let t = GitTarget(root: root, paths: ["new"])
        #expect(h.entries.map(\.subject) == ["Three", "Two", "One\ttab"] && h.entries.map(\.path) == ["new", "new", "old \u{e9}"] && h.entries[1].old == "old \u{e9}" && h.entries[0].author == "Test" && !h.hasMore)
        let d0 = try await reader.diff(h.entries[0], of: t), d1 = try await reader.diff(h.entries[1], of: t), d2 = try await reader.diff(h.entries[2], of: t)
        #expect(d0.added == 1 && d0.removed == 1 && d0.files.count == 1); #expect(d1.files.count == 1 && d1.files[0].old == "old \u{e9}"); #expect(d2.added == 4 && d2.files.map(\.path) == ["old \u{e9}"])
        // Renamed and changed, and not committed.
        try git("mv", "new", "newer"); try write("newer", "1\n2b\n3c\n4\n"); h = try await read("newer")
        #expect(h.entries.map(\.isCommitted) == [false, true, true, true] && h.commits == 3)
        #expect(try await reader.diff(h.entries[0], of: GitTarget(root: root, paths: ["newer"])).added == 1)
        h = try await read("d", folder: true)
        #expect(h.entries.map(\.subject) == ["Elsewhere", "One\ttab"]); #expect(try await reader.diff(h.entries[0], of: GitTarget(root: root, paths: ["d"])).files.map(\.path) == ["d/y"])
        try write("fresh"); try git("add", "fresh"); #expect(try await read("fresh").entries.map(\.isCommitted) == [false])
    }

    @Test func blame() async throws {
        try write("a b", "1\n2\n3\r\n"); try commit("One"); let one = try git("rev-parse", "HEAD"); try write("a b", "1\n2b\n3\r\n"); try commit("Two"); try git("mv", "a b", "c"); try commit("Moved")
        try write("c", "1\n2b\n3\r\nsummary x\n")
        let b = try await reader.blame(root, path: "c")
        #expect(b.lines.map(\.text) == ["1", "2b", "3", "summary x"] && b.lines.map { b.commits[$0.sha]?.subject } == ["One", "Two", "One", "Uncommitted changes"])
        #expect(b.commits[one]?.path == "a b" && b.commits[one]?.author == "Test" && b.lines[3].sha == "")
        try git("config", "blame.ignoreRevsFile", ".not-there"); await #expect(throws: GitError.self) { try await self.reader.blame(self.root, path: "c") }; try git("config", "--unset", "blame.ignoreRevsFile")
        try Data([0, 1]).write(to: URL(fileURLWithPath: root + "/bin")); try write("empty", ""); try write("fresh"); try git("add", ".")
        for p in ["bin", "empty"] { let n = try await reader.blame(root, path: p); #expect(n.note != nil && n.lines.isEmpty) }
        #expect(try await reader.blame(root, path: "fresh").lines.map(\.sha) == [""])
    }

    @Test func diffBeforeTheFirstCommit() async throws {
        try write("a", "1\n"); try git("add", "a"); try write("b", "1\n")
        #expect(try await diff("a", "b").files.map(\.added) == [1, 1])
    }

    @Test func webAddresses() {
        func page(_ s: String) -> String? { GitWeb(remote: s)?.page.absoluteString }
        let gh = "https://github.com/o/r.x"
        for s in ["https://github.com/o/r.x.git", "https://me:secret@github.com/o/r.x/", "git@github.com:o/r.x.git", "github.com:o/r.x", "ssh://git@github.com:22/o/r.x.git", "ssh://git@ssh.github.com:443/o/r.x.git", "git://GitHub.com/o/r.x"] { #expect(page(s) == gh, "\(s)"); #expect(GitWeb(remote: s)?.kind == .gitHub) }
        #expect(page("git@gitlab.com:a/b/c.git") == "https://gitlab.com/a/b/c" && GitWeb(remote: "git@gitlab.example.com:a/b")?.name == "GitLab")
        #expect(page("http://git.example.com:3000/a/b.git") == "http://git.example.com:3000/a/b" && GitWeb(remote: "http://git.example.com:3000/a/b.git")?.name == "git.example.com:3000")
        for s in ["", "/Users/me/repo", "../repo", "file:///tmp/x", "javascript://github.com/o/r", "git@work:o/r.git", "C:\\repo", "https://github.com", "ext::sh -c x", "https://github.com/../r", "git@git hub.com:o/r", "-oProxy=x:o/r"] { #expect(GitWeb(remote: s) == nil, "\(s)") }
        #expect(GitWeb(remote: "https://github.com/o/r/../../x y")?.kind != .gitHub && GitWeb(remote: "https://github.com/o/r?a=b")?.page.absoluteString == "https://github.com/o/r")
        let w = GitWeb(remote: "git@github.com:o/r")!
        #expect(w.page(at: "abc", path: "a b/#1?.md", isFolder: false).absoluteString == "https://github.com/o/r/blob/abc/a%20b/%231%3F.md")
        #expect(GitWeb(remote: "git@gitlab.com:o/r")!.page(at: "fix/x").absoluteString == "https://gitlab.com/o/r/-/tree/fix/x")
    }

    @Test func pullRequests() {
        let w = GitWeb(remote: "git@github.com:o/r")!, l = GitWeb(remote: "git@gitlab.com:g/o/r")!
        func find(_ s: String, _ web: GitWeb) -> GitPullRequest? { GitPullRequest.find("abc", in: Data(s.utf8), web: web) }
        #expect(find(#"[{"number":1,"state":"closed","head":{"sha":"abc"}},{"number":2,"state":"open","head":{"sha":"abd"}},{"number":3,"state":"open","head":{"sha":"abc"},"base":{"sha":"f"}}]"#, w) == GitPullRequest(web: w, number: 3, base: "f"))
        #expect(find(#"{"message":"Not Found"}"#, w) == nil && find("", w) == nil)
        let m = find(#"[{"iid":7,"state":"opened","sha":"abc"}]"#, l)
        #expect(m?.title == "Merge Request !7" && m?.page.absoluteString == "https://gitlab.com/g/o/r/-/merge_requests/7")
        #expect(GitPullRequest(web: w, number: 3).changes(to: "README.md").absoluteString == "https://github.com/o/r/pull/3/files#diff-b335630551682c19a781afebcf4d07bf978fb1f8ac04c6bf87428ed5106870f5")
    }

    @Test func webPages() async throws {
        try write("a"); try write("src/b"); try commit()
        #expect(try await info().web == nil); await #expect(throws: GitError.self) { try await self.reader.page(self.root, path: "a") }
        try git("init", "-q", "--bare", top + "/hub.git"); try git("remote", "add", "fork", "git@github.com:me/r.git"); try git("remote", "add", "origin", "git@github.com:o/r.git")
        let i = try await info("/src"); #expect(i.web?.repository == "o/r" && i.webs.map(\.repository) == ["o/r", "me/r"] && i.path("b") == "src/b")
        func page(_ p: String? = nil) async throws -> String { try await reader.page(root, path: p).absoluteString }
        #expect(try await page() == "https://github.com/o/r", "the branch was never pushed")
        await #expect(throws: GitError("This branch isn\u{2019}t on GitHub yet. Push it first.")) { try await page("a") }
        let first = try git("rev-parse", "HEAD"); try git("update-ref", "refs/remotes/origin/main", "HEAD")
        #expect(try await page() == "https://github.com/o/r/tree/main"); #expect(try await page("a") == "https://github.com/o/r/blob/\(first)/a"); #expect(try await page("src") == "https://github.com/o/r/tree/\(first)/src")
        try write("c"); try commit("Two"); try write("a", "3"); try commit("Three")
        #expect(try await page("a") == "https://github.com/o/r/blob/\(first)/a", "the newest commit that was pushed")
        await #expect(throws: GitError("\u{201C}c\u{201D} isn\u{2019}t on GitHub yet.")) { try await page("c") }
        #expect(try await reader.page(root, commit: first).absoluteString == "https://github.com/o/r/commit/\(first)")
        let unpushed = try git("rev-parse", "HEAD"); await #expect(throws: GitError.self) { try await self.reader.page(self.root, commit: unpushed) }
        let p = GitPullRequest(web: i.web!, number: 5, base: first)
        #expect(await reader.page(p, root: root, path: "a") == p.changes(to: "a")); #expect(await reader.page(p, root: root, path: "src") == p.page)
        try git("remote", "set-url", "origin", root); #expect(try await info().web == nil)
    }

    @Test func gitMissing() async throws {
        await #expect(throws: GitError.self) { try await GitReader(command: nil).read(root) }
        #expect(try await GitReader(command: nil).read(top) == nil)
    }
}
