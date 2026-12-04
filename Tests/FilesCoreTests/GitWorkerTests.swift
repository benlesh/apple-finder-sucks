// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// Changes real repositories, in a throwaway folder.
@Suite final class GitWork {
    let top: String, root: String, reader = GitReader(), worker = GitWorker()
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        top = String(cString: p) + "/git-work-" + UUID().uuidString; root = top + "/repo"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main"); try settle(root)
    }
    deinit { try? FileManager.default.removeItem(atPath: top) }

    private func settle(_ folder: String) throws {
        for (k, v) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false"), ("core.hooksPath", ".git/hooks")] { try git("config", k, v, in: folder) }
    }
    @discardableResult private func git(_ args: String..., in folder: String? = nil, mayFail: Bool = false) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: try #require(reader.command)); p.arguments = ["-C", folder ?? root] + args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        if !mayFail { try #require(p.terminationStatus == 0, "git \(args)") }
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    private func write(_ p: String, _ s: String = "x\n", in folder: String? = nil) throws {
        let f = (folder ?? root) + "/" + p
        try FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try s.write(toFile: f, atomically: false, encoding: .utf8)
    }
    private func read(_ p: String) -> String? { try? String(contentsOfFile: root + "/" + p, encoding: .utf8) }
    private func save(_ m: String = "First", in folder: String? = nil) throws { try git("add", "-A", in: folder); try git("commit", "-q", "-m", m, in: folder) }
    private func details() async throws -> GitDetails { try await reader.details(root) }
    private func status() throws -> Set<String> { Set(try git("status", "--porcelain").split(separator: "\n").map(String.init)) }
    private func commit(_ paths: [String], _ m: String = "Message", amend: Bool = false) async throws {
        let f = try await details().files.filter { paths.contains($0.path) }
        try #require(f.count == paths.count)
        _ = try await worker.commit(GitCommitRequest(files: f, message: m, amend: amend), in: root)
    }
    private func committed() throws -> Set<String> { Set(try git("show", "--format=", "--name-status", "--no-renames", "HEAD").split(separator: "\n").map(String.init)) }
    /// A bare repository as `origin`, and someone else's copy of it.
    private func share() throws -> String {
        try git("init", "-q", "--bare", "-b", "main", top + "/origin.git"); try git("remote", "add", "origin", top + "/origin.git"); try git("push", "-q", "-u", "origin", "main")
        let other = top + "/other"; try git("clone", "-q", top + "/origin.git", other); try settle(other)
        return other
    }

    @Test func commitsOnlyWhatIsChosen() async throws {
        for f in ["a", "b", "staged", "left staged", "gone", "old"] { try write(f, f + "\n") }
        try save()
        for f in ["a", "b", "staged", "left staged"] { try write(f, "2") }
        try git("add", "staged", "left staged"); try git("mv", "old", "new"); try FileManager.default.removeItem(atPath: root + "/gone")
        try write("folder/one"); try write("folder/*"); try write("other")
        try await commit(["a", "staged", "gone", "new", "folder/"], "One\n\n# not a comment")
        #expect(try committed() == ["M\ta", "M\tstaged", "D\tgone", "D\told", "A\tnew", "A\tfolder/one", "A\tfolder/*"])
        #expect(try status() == [" M b", "M  \"left staged\"", "?? other"])
        #expect(try git("log", "-1", "--format=%B") == "One\n\n# not a comment")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root + "/.git").filter { $0.hasPrefix("index") } == ["index"])
    }

    @Test func partlyStaged() async throws {
        try write("a", "1\n"); try write("b"); try save(); try write("a", "2\n"); try git("add", "a"); try write("a", "3\n"); try write("b", "2")
        try await commit(["a", "b"])
        #expect(try git("show", "HEAD:a") == "2" && read("a") == "3\n")
        #expect(try status() == [" M a"])
    }

    @Test func firstCommitAndAmend() async throws {
        try write("a"); try write("b"); try write("c"); try git("add", "a", "b")
        #expect(try await !details().hasCommit)
        try await commit(["a", "c"], "First")
        #expect(try committed() == ["A\ta", "A\tc"]); #expect(try status() == ["A  b"])
        try await commit(["b"], "Better", amend: true)
        #expect(try git("rev-list", "--count", "HEAD") == "1" && git("log", "-1", "--format=%s") == "Better")
        try await commit([], "Best", amend: true); #expect(try git("log", "-1", "--format=%s") == "Best")
    }

    @Test func aHookThatSaysNoChangesNothing() async throws {
        try write("a"); try write("b"); try save(); try write("a", "2"); try write("b", "2"); try git("add", "b")
        let hook = root + "/.git/hooks/pre-commit"
        try "#!/bin/sh\necho 'Line 3 is ugly' >&2\nexit 1\n".write(toFile: hook, atomically: false, encoding: .utf8); chmod(hook, 0o755)
        await #expect(throws: GitError("Line 3 is ugly")) { try await self.commit(["a"]) }
        #expect(try status() == [" M a", "M  b"])
        // One that leaves something running must not keep the app waiting.
        try "#!/bin/sh\nsleep 20 &\n".write(toFile: hook, atomically: false, encoding: .utf8)
        let start = Date(); try await commit(["a"]); #expect(Date().timeIntervalSince(start) < 10)
    }

    /// Adding them would put a link to a commit in this repository, and stashing would be worse.
    @Test func leavesOtherRepositoriesAlone() async throws {
        try write("a"); try save(); try write("a", "2")
        try git("worktree", "add", "-q", "-b", "side", root + "/.worktrees/side"); try write(".worktrees/side/mine"); try write("both/x"); try git("init", "-q", root + "/both/inner"); try write("both/inner/mine")
        try git("branch", "usable")
        let d = try await details()
        #expect(d.branches.map(\.name) == ["main", "usable", "side"])
        #expect(d.files.filter(\.isRepository).map(\.path) == [".worktrees/"] && d.notStaged == 2 && d.usable == 2)
        #expect(d.branches.first { $0.name == "side" }?.elsewhere == root + "/.worktrees/side")
        _ = try await worker.perform(.addAll, in: root)
        #expect(try git("diff", "--cached", "--name-only") == "a\nboth/x")
        let r = try await worker.perform(.discardAll, in: root)
        #expect(read("a") == "x\n" && read("both/x") == nil && read(".worktrees/side/mine") == "x\n" && read("both/inner/mine") == "x\n")
        _ = try await worker.perform(.undoDiscard(try #require(r.discarded)), in: root)
        #expect(read("a") == "2" && read("both/x") == "x\n")
        #expect(try await details().stashes == 0)
    }

    @Test func discardingNothingKeepsOlderStashes() async throws {
        try write("a"); try save(); try write("a", "precious"); _ = try await worker.perform(.stash, in: root)
        await #expect(throws: GitError.self) { try await self.worker.perform(.discardAll, in: self.root) }
        await #expect(throws: GitError.self) { try await self.worker.perform(.stash, in: self.root) }
        #expect(try await details().stashes == 1)
        _ = try await worker.perform(.restoreStash, in: root)
        #expect(read("a") == "precious"); #expect(try await details().stashes == 0)
    }

    /// A home folder that is a repository. Its other files are none of Git's business.
    @Test func newFilesTurnedOff() async throws {
        try write("a"); try save(); try git("config", "status.showUntrackedFiles", "no"); try write("a", "2"); try write("photo")
        _ = try await worker.perform(.addAll, in: root); #expect(try git("diff", "--cached", "--name-only") == "a")
        _ = try await worker.perform(.discardAll, in: root); #expect(read("photo") == "x\n" && read("a") == "x\n")
    }

    @Test func switching() async throws {
        try write("a"); try write("b"); try save(); try git("branch", "other"); try write("a", "main\n"); try save("Two"); try write("b", "mine"); try write("new")
        let other = GitBranch(name: "other", date: .now)
        _ = try await worker.perform(.switchTo(other, .bring), in: root)
        #expect(try await details().branch == "other" && read("b") == "mine" && read("new") == "x\n")
        _ = try await worker.perform(.switchTo(GitBranch(name: "main", date: .now), .stash), in: root)
        let stashed = try await details()
        #expect(stashed.branch == "main" && stashed.stashes == 1 && read("b") == "x\n" && read("new") == nil)
        _ = try await worker.perform(.restoreStash, in: root); #expect(read("b") == "mine" && read("new") == "x\n")
        // Bringing a file that differs between the branches is refused, and a switch that fails puts the stash back.
        try write("a", "mine")
        do { _ = try await worker.perform(.switchTo(other, .bring), in: root); Issue.record("should fail") } catch { #expect(error.localizedDescription.hasSuffix("\n\na")) }
        await #expect(throws: GitError.self) { try await self.worker.perform(.switchTo(GitBranch(name: "missing", date: .now), .stash), in: self.root) }
        #expect(try await details().stashes == 0 && read("a") == "mine" && read("new") == "x\n")
        _ = try await worker.perform(.newBranch("fresh"), in: root); let fresh = try await details(); #expect(fresh.branches.first?.name == "fresh" && read("a") == "mine")
        for bad in ["two words", "--force", ""] { await #expect(throws: GitError.self) { try await self.worker.perform(.newBranch(bad), in: self.root) } }
    }

    @Test func remotes() async throws {
        try write("a"); try save()
        #expect(try await details().remote == nil)
        let other = try share()
        try write("b", in: other); try save("Theirs", in: other); try git("push", "-q", in: other); try git("push", "-q", "origin", "main:release/2.4", in: other)
        try write("c"); try save("Mine")
        _ = try await worker.perform(.fetch, in: root)
        var d = try await details()
        #expect(d.upstream == "origin/main" && d.ahead == 1 && d.behind == 1 && !d.isNewToRemote && d.fetched != nil)
        #expect(d.branches.map(\.id) == ["main", "origin/release/2.4"])
        await #expect(throws: GitError("The remote has commits that you don\u{2019}t have yet. Pull first, then push.")) { try await self.worker.perform(.push, in: self.root) }
        _ = try await worker.perform(.pull, in: root); _ = try await worker.perform(.push, in: root)
        d = try await details(); #expect(d.ahead == 0 && d.behind == 0 && read("b") == "x\n")
        #expect(try await worker.perform(.pull, in: root).message == "Already up to date")
        _ = try await worker.perform(.switchTo(d.branches[1], .bring), in: root)
        d = try await details(); #expect(d.branch == "release/2.4" && d.upstream == "origin/release/2.4")
        // Started from origin/main, so that is its upstream. Pushing must still not go to main.
        try git("switch", "-q", "-c", "feature", "--track", "origin/main"); try write("f"); try save("Feature")
        d = try await details(); #expect(d.upstream == "origin/main" && d.isNewToRemote)
        let main = try git("rev-parse", "main", in: top + "/origin.git")
        #expect(try await worker.perform(.push, in: root).message == "Pushed to origin/feature")
        #expect(try git("rev-parse", "main", in: top + "/origin.git") == main)
        d = try await details(); #expect(d.upstream == "origin/feature" && d.ahead == 0)
    }

    @Test func pullThatConflicts() async throws {
        try write("a", "1\n"); try write("z"); try save(); let other = try share()
        try write("a", "theirs\n", in: other); try save("Theirs", in: other); try git("push", "-q", in: other)
        try write("a", "mine\n"); try write("z", "mine"); try save("Mine")
        await #expect(throws: GitError("Some files conflict. Fix the ones marked Conflict, choose Add All, then commit.")) { try await self.worker.perform(.pull, in: self.root) }
        var d = try await details(); #expect(d.operation == .merge && d.conflicts == 1 && d.suggestedMessage.hasPrefix("Merge branch"))
        do { _ = try await worker.perform(.addAll, in: root); Issue.record("should fail") } catch { #expect(error.localizedDescription.contains("in a.")) }
        _ = try await worker.perform(.cancel(.merge), in: root)
        d = try await details(); #expect(d.operation == nil && d.files.isEmpty && read("a") == "mine\n")
        await #expect(throws: GitError.self) { try await self.worker.perform(.pull, in: self.root) }
        try write("a", "both\n"); try write("z", "more"); _ = try await worker.perform(.addAll, in: root)
        await #expect(throws: GitError.self) { try await self.commit(["a"]) } // half a merge would undo the rest of it
        try await commit(["a", "z"], "Merged")
        d = try await details(); #expect(d.operation == nil && d.files.isEmpty && d.behind == 0)
        #expect(try git("rev-list", "--parents", "-1", "HEAD").split(separator: " ").count == 3)
    }

    @Test func stashThatConflicts() async throws {
        try write("a", "1\n"); try save(); try write("a", "mine\n"); _ = try await worker.perform(.stash, in: root); try write("a", "2\n"); try save("Two")
        do { _ = try await worker.perform(.restoreStash, in: root); Issue.record("should fail") } catch { #expect(error.localizedDescription.hasSuffix("The stash was kept.")) }
        #expect(try await details().stashes == 1)
    }

    private func sample() throws {
        for f in ["a", "other", "work", "src/in", "src/deep/in", "src2/in", "old", "dead"] { try write(f, "1\n") }
        try write("dead", "nothing like the others\n"); try write(".gitignore", "*.log\n"); try save()
        for f in ["a", "other", "work", "src/in", "src/deep/in", "src2/in"] { try write(f, "2\n") }
        try git("add", "a", "other", "src/in"); try write("a", "3\n"); try write("new/one"); try write("new/sub/two"); try write("loose *"); try write("loose x")
    }

    @Test func addsOnlyWhatIsChosen() async throws {
        try sample(); try write("new/x.log"); try git("init", "-q", root + "/new/inner"); try write("new/inner/mine")
        #expect(try await worker.perform(.add(["a"]), in: root).message == "Staged a")
        #expect(try await worker.perform(.add(["other"]), in: root).message == "Already staged")
        _ = try await worker.perform(.add(["src", "new", "loose *"]), in: root)
        #expect(Set(try git("diff", "--cached", "--name-only").split(separator: "\n")) == ["a", "other", "src/in", "src/deep/in", "new/one", "new/sub/two", "loose *"])
        #expect(try await worker.perform(.add(["old"]), in: root).message == "There is nothing to add")
    }

    @Test func discardsOnlyWhatIsChosen() async throws {
        try sample(); let before = try status()
        try git("mv", "old", "renamed"); try git("rm", "-q", "dead")
        let r = try await worker.perform(.discard(["a", "src", "new", "renamed", "dead", "loose *"]), in: root)
        #expect(read("a") == "1\n" && read("src/in") == "1\n" && read("src/deep/in") == "1\n" && read("old") == "1\n" && read("dead")?.hasPrefix("nothing") == true)
        #expect(read("other") == "2\n" && read("work") == "2\n" && read("src2/in") == "2\n" && read("loose x") == "x\n" && read("loose *") == nil)
        #expect(!FileManager.default.fileExists(atPath: root + "/new"), "an empty folder is left")
        #expect(try status() == ["M  other", " M work", " M src2/in", "?? \"loose x\""])
        #expect(try await details().stashes == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root + "/.git").filter { $0.hasPrefix("index") } == ["index"])
        // Changes made since then stay.
        try write("work", "4\n")
        _ = try await worker.perform(.undoDiscard(try #require(r.discarded)), in: root)
        #expect(read("a") == "3\n" && read("src/in") == "2\n" && read("new/sub/two") == "x\n" && read("renamed") == "1\n" && read("old") == nil && read("dead") == nil && read("loose *") == "x\n" && read("work") == "4\n")
        let after = try status(); #expect(after.contains("M  other"), "another file was unstaged"); #expect(after.count >= before.count)
        await #expect(throws: GitError.self) { try await self.worker.perform(.discard(["src2/nothing"]), in: self.root) }
    }

    @Test func stashesOnlyWhatIsChosen() async throws {
        try sample(); try git("init", "-q", root + "/new/inner"); try write("new/inner/mine")
        #expect(try await worker.perform(.stashFiles(["work", "new"]), in: root).message == "3 files are stashed")
        #expect(read("work") == "1\n" && read("new/one") == nil && read("new/inner/mine") == "x\n" && read("a") == "3\n")
        #expect(try git("diff", "--name-only", "stash^1", "stash") == "work", "other staged files are in the stash")
        // With other files staged.
        _ = try await worker.perform(.restoreStash, in: root)
        #expect(read("work") == "2\n" && read("new/one") == "x\n"); #expect(try status().isSuperset(of: ["M  other", "MM a", "M  src/in"]))
        #expect(try await details().stashes == 0)
        // Nothing chosen has changes, and an older stash must stay.
        _ = try await worker.perform(.stashFiles(["work"]), in: root)
        await #expect(throws: GitError.self) { try await self.worker.perform(.discard(["work"]), in: self.root) }
        #expect(try await details().stashes == 1)
    }

    @Test func commitsOneFileOfANewFolder() async throws {
        try sample()
        let d = try await reader.details(root, opening: ["new/one"]), f = try #require(d.files.first { $0.path == "new/one" })
        #expect(d.files.contains { $0.path == "new/sub/two" } && !d.files.contains { $0.path == "new/" })
        _ = try await worker.commit(GitCommitRequest(files: [f], message: "One"), in: root)
        #expect(try committed() == ["A\tnew/one"]); #expect(try status().isSuperset(of: ["M  other", "?? new/sub/"]))
    }

    @Test func ignoring() async throws {
        try write("a"); try write(".gitignore", "*.log"); try save()
        let names = ["odd [1] * ?.txt", "back\\slash", "#hash", "!bang", "space ", "dir", "sub/dir"]
        for n in names { try write(n.hasSuffix("dir") ? n + "/x" : n); try write("keep/" + n) }
        _ = try await worker.perform(.ignore(names.map { GitIgnored(path: $0, isFolder: $0.hasSuffix("dir")) }), in: root)
        #expect(read(".gitignore")?.hasPrefix("*.log\n/odd ") == true)
        let left = Set(try git("ls-files", "--others", "--exclude-standard", "-z").split(separator: "\0").map(String.init))
        #expect(left == Set(names.map { "keep/" + $0 }), "only the ones at that exact place")
        let once = read(".gitignore"); _ = try await worker.perform(.ignore([GitIgnored(path: "dir", isFolder: true)]), in: root); #expect(read(".gitignore") == once)
        try FileManager.default.removeItem(atPath: root + "/.gitignore"); try "mine".write(toFile: top + "/outside", atomically: false, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: root + "/.gitignore", withDestinationPath: top + "/outside")
        await #expect(throws: GitError.self) { try await self.worker.perform(.ignore([GitIgnored(path: "dir", isFolder: true)]), in: self.root) }
        #expect(try String(contentsOfFile: top + "/outside", encoding: .utf8) == "mine")
    }

    @Test func midMergeNothingIsStashed() async throws {
        try write("a", "1\n"); try write("b"); try save(); try git("switch", "-q", "-c", "o"); try write("a", "2\n"); try save("2"); try git("switch", "-q", "main"); try write("a", "3\n"); try save("3")
        try git("merge", "o", mayFail: true); try write("b", "mine")
        for x in [GitAction.discard(["b"]), .stashFiles(["b"]), .add(["a"])] { await #expect(throws: GitError.self) { try await self.worker.perform(x, in: self.root) } }
        #expect(read("b") == "mine"); #expect(try await details().operation == .merge)
    }

    /// Opening the menu is only looking.
    @Test func detailsRunNothing() async throws {
        let ran = top + "/ran", trap = top + "/trap.sh"
        try "#!/bin/sh\necho x >> '\(ran)'\ncat\n".write(toFile: trap, atomically: false, encoding: .utf8); chmod(trap, 0o755)
        try write("a", "1234"); try write(".gitattributes", "* filter=x\n"); try save(); try write("folder/new")
        for k in ["core.fsmonitor", "filter.x.clean", "gpg.program", "core.pager", "core.sshCommand"] { try git("config", "--local", k, trap) }
        try git("config", "log.showSignature", "true"); try git("remote", "add", "origin", "ssh://nowhere/x")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: root + "/a")
        try? FileManager.default.removeItem(atPath: ran)
        _ = try await details()
        #expect(!FileManager.default.fileExists(atPath: ran))
    }
}
