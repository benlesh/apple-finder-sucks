// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Something to do to a repository.
public enum GitAction: Hashable, Sendable {
    public enum Changes: Hashable, Sendable { case bring, stash }
    case addAll, stash, restoreStash, pull, push, fetch
    /// nil asks what to do with uncommitted files.
    case switchTo(GitBranch, Changes?)
    case newBranch(String)
    case discardAll
    case undoDiscard(String)
    case cancel(GitOperation)

    /// Whether someone has to answer a question before anything happens.
    public var asksFirst: Bool {
        switch self {
        case .switchTo(_, nil), .newBranch, .discardAll, .cancel: true
        default: false
        }
    }
    /// While it runs. Only for the ones that can take a while and are safe to stop.
    public var canStop: Bool { self == .fetch || self == .push || self == .pull }
    public var title: String {
        switch self {
        case .addAll: "Adding\u{2026}"
        case .stash: "Stashing\u{2026}"
        case .restoreStash: "Restoring the stash\u{2026}"
        case .pull: "Pulling\u{2026}"
        case .push: "Pushing\u{2026}"
        case .fetch: "Fetching\u{2026}"
        case .switchTo(let b, _): "Switching to \(b.name)\u{2026}"
        case .newBranch: "Making the branch\u{2026}"
        case .discardAll: "Discarding changes\u{2026}"
        case .undoDiscard: "Bringing the changes back\u{2026}"
        case .cancel(let o): "Canceling the \(o.rawValue)\u{2026}"
        }
    }
}

public struct GitCommitRequest: Hashable, Sendable {
    public var files: [GitFile], message: String, amend: Bool
    public init(files: [GitFile], message: String, amend: Bool = false) { self.files = files; self.message = message; self.amend = amend }
}

public struct GitResult: Hashable, Sendable {
    public var message: String
    /// Brings discarded changes back, with `undoDiscard`.
    public var discarded: String?
    public init(_ message: String, discarded: String? = nil) { self.message = message; self.discarded = discarded }
}

/// Changes repositories, the way Git in a terminal would, hooks and all. Only ever because someone clicked something.
/// It never forces a push, and never touches other repositories inside this one.
public struct GitWorker: Sendable {
    let reader: GitReader
    public init(reader: GitReader = GitReader()) { self.reader = reader }

    public func perform(_ action: GitAction, in root: String) async throws -> GitResult {
        let r = try await open(root)
        switch action {
        case .addAll:
            // Adding a file says that its conflict is fixed.
            let unfixed = try await reader.details(root).files.filter { $0.mark == .conflict && Self.hasConflictMarks(r.safe.root + "/" + $0.path) }.map(\.name)
            if !unfixed.isEmpty { throw GitError("There are still conflict marks (<<<<<<<) in " + unfixed.prefix(5).joined(separator: ", ") + (unfixed.count > 5 ? " and \(unfixed.count - 5) more" : "") + ". Nothing was added.") }
            try await r.git(["add", "-u", "--", "."])
            try await r.add(try await r.safe.newFiles().filter { !$0.hasSuffix("/") })
            return GitResult("All changes are staged")
        case .stash:
            guard try await r.stash() != nil else { throw GitError("There is nothing to stash.") }
            return GitResult("Your changes are stashed")
        case .restoreStash:
            try await r.unstash(["pop"])
            return GitResult("The stash is restored")
        case .undoDiscard(let sha):
            try await r.unstash(["apply"], sha)
            return GitResult("Your changes are back")
        case .discardAll:
            guard let sha = try await r.stash() else { throw GitError("There is nothing to discard.") }
            try await r.git(["stash", "drop", "-q", "stash@{0}"])
            return GitResult("Changes discarded. \u{2318}Z brings them back.", discarded: sha)
        case .fetch:
            guard let m = try await reader.details(root).remote else { throw GitError("This repository has no remote to fetch from.") }
            try await r.git(["fetch", m])
            return GitResult("Fetched from \(m)")
        case .pull:
            // Git refuses to choose between merging and rebasing until it is told. Merging is what it always did before.
            let chosen = try await r.run(["config", "--get-regexp", "^(pull\\.(rebase|ff)|branch\\..*\\.rebase)$"]).status == 0
            let o = try await r.git(["pull", "--no-edit"] + (chosen ? [] : ["--no-rebase"]))
            return GitResult(o.text.contains("Already up to date") ? "Already up to date" : "Pulled the latest commits")
        case .push:
            let d = try await reader.details(root)
            guard let b = d.branch else { throw GitError("No branch is checked out, so there is nothing to push.") }
            guard let m = d.remote else { throw GitError("This repository has no remote to push to.") }
            // Always to a branch of the same name, whatever this one was started from.
            let follows = d.upstream.map { d.isNewToRemote && $0.hasPrefix(m + "/") } ?? true
            try await r.git(["push"] + (follows ? ["--set-upstream"] : []) + [m, "refs/heads/\(b):refs/heads/\(b)"])
            return GitResult("Pushed to \(m)/\(b)")
        case .switchTo(let b, let changes):
            let go = b.remote.map { ["switch", "-c", b.name, "--track", "\($0)/\(b.name)"] } ?? ["switch", "--no-guess", b.name]
            guard changes == .stash, try await r.stash() != nil else { try await r.git(go); return GitResult("Switched to \(b.name)") }
            do { try await r.git(go) } catch { try await r.unstash(["pop"]); throw error }
            return GitResult("Switched to \(b.name). Your changes are stashed.")
        case .newBranch(let name):
            guard !name.hasPrefix("-") else { throw GitError("A branch name can\u{2019}t start with a dash.") }
            try await r.git(["switch", "-c", name])
            return GitResult("Switched to \(name), a new branch")
        case .cancel(let o):
            try await r.git([o.rawValue, "--abort"])
            return GitResult("The \(o.rawValue) was canceled")
        }
    }

    /// Commits exactly the chosen files. Everything else stays as it was, staged or not.
    public func commit(_ q: GitCommitRequest, in root: String) async throws -> GitResult {
        let r = try await open(root), now = try await reader.details(root)
        let chosen = Set(q.files.map(\.path)), files = now.files.filter { chosen.contains($0.path) }
        if let gone = q.files.first(where: { f in !files.contains { $0.path == f.path } }) { throw GitError("\u{201C}\(gone.name)\u{201D} has no changes any more. Check the list and try again.") }
        if now.conflicts > 0 { throw GitError("Fix the conflicts first, then choose Add All.") }
        let leftOut = now.files.filter { $0.isStaged && !chosen.contains($0.path) }
        if now.operation != nil, now.files.contains(where: { $0.mark != .untracked && !chosen.contains($0.path) }) { throw GitError("Every changed file has to be in this commit, because it finishes a \(now.operation!.rawValue).") }
        let toAdd = files.filter { !$0.isStaged }
        let args = ["commit", "--cleanup=whitespace", "-F", "-"] + (q.amend ? ["--amend"] : []), message = Data(q.message.utf8)
        func names(_ f: [GitFile]) -> [String] { f.flatMap { [$0.path] + ($0.old.map { [$0] } ?? []) } }

        if leftOut.isEmpty, toAdd.isEmpty { try await r.git(args, input: message) }
        else {
            // Done in a copy of the index, so a commit that fails leaves what is staged alone.
            var new: [String] = []
            if toAdd.contains(where: \.isFolder) {
                let folders = toAdd.filter(\.isFolder).map(\.path)
                new = try await r.safe.newFiles().filter { n in !n.hasSuffix("/") && folders.contains { n.hasPrefix($0) } }
            }
            new += toAdd.filter { !$0.isFolder }.map(\.path)
            let index = r.safe.gitFolder + "/index", copy = index + "-commit-" + UUID().uuidString
            defer { try? FileManager.default.removeItem(atPath: copy) }
            if FileManager.default.fileExists(atPath: index) { try FileManager.default.copyItem(atPath: index, toPath: copy) }
            var c = r; c.env["GIT_INDEX_FILE"] = copy
            try await c.unstage(names(leftOut), hasCommit: now.hasCommit)
            try await c.add(new)
            try await c.git(args, input: message)
            // The commit is made. Stopping now must not leave the real index behind it.
            let done = new + names(files.filter(\.isStaged))
            try await Task.detached { try await r.unstage(done, hasCommit: true) }.value
        }
        return GitResult(now.branch.map { "Committed to \($0)" } ?? "Committed")
    }

    private func open(_ root: String) async throws -> Repository {
        guard let safe = try await reader.safely(DiskFileSource.real(root)) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        var env = GitReader.environment(root: safe.root)
        // Hooks often need Node and the like, and an app opened from the Dock doesn't get a terminal's PATH.
        env["PATH"] = CommandLineTool.searchFolders(home: NSHomeDirectory(), path: env["PATH"] ?? "").joined(separator: ":")
        env["LC_ALL"] = "en_US.UTF-8"
        // There is nobody to type into an editor.
        env["GIT_EDITOR"] = "true"; env["GIT_SEQUENCE_EDITOR"] = "true"; env["GIT_PAGER"] = "cat"
        return Repository(safe: safe, env: env)
    }

    private struct Repository: Sendable {
        let safe: GitReader.Safe
        var env: [String: String]

        func run(_ args: [String], input: Data? = nil) async throws -> GitReader.Output {
            try await GitReader.run(safe.command, ["-C", safe.root] + args, env, input: input, toFiles: true)
        }
        @discardableResult func git(_ args: [String], input: Data? = nil) async throws -> GitReader.Output {
            let o = try await run(args, input: input)
            if o.status != 0 { throw GitError(GitWorker.explain(o.text, o.error, status: o.status)) }
            return o
        }
        private func list(_ paths: [String]) -> Data { Data(paths.joined(separator: "\0").utf8) }
        func add(_ paths: [String]) async throws {
            if !paths.isEmpty { try await git(["--literal-pathspecs", "add", "--pathspec-from-file=-", "--pathspec-file-nul"], input: list(paths)) }
        }
        func unstage(_ paths: [String], hasCommit: Bool) async throws {
            guard !paths.isEmpty else { return }
            try await git(["--literal-pathspecs"] + (hasCommit ? ["reset", "-q"] : ["rm", "--cached", "-q", "-f"]) + ["--pathspec-from-file=-", "--pathspec-file-nul"], input: list(paths))
        }
        private func newestStash() async throws -> String? {
            let o = try await run(["rev-parse", "-q", "--verify", "refs/stash"])
            return o.status == 0 ? o.text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        /// The new stash, or nil when there was nothing to put in one. Git calls that a success too, and then the newest stash is an older one.
        func stash() async throws -> String? {
            let before = try await newestStash()
            try await git(["stash", "push"] + (safe.showsNew ? ["--include-untracked"] : []))
            let after = try await newestStash()
            return after == before ? nil : after
        }
        /// Puts staged files back as staged when that works, and as plain changes when it doesn't.
        func unstash(_ verb: [String], _ which: String? = nil) async throws {
            let name = which.map { [$0] } ?? []
            let o = try await run(["stash"] + verb + ["--index"] + name)
            if o.status == 0 { return }
            if (o.text + o.error).contains("Try without --index") { try await git(["stash"] + verb + name); return }
            throw GitError(GitWorker.explain(o.text, o.error, status: o.status))
        }
    }

    static func hasConflictMarks(_ file: String) -> Bool {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file), options: .mappedIfSafe) else { return false }
        let mark = Data("<<<<<<< ".utf8)
        return d.starts(with: mark) || d.range(of: Data("\n".utf8) + mark) != nil
    }

    /// Git's answer in plain words for the usual problems. Anything else, such as what a hook printed, is shown as it is.
    static func explain(_ text: String, _ error: String, status: Int32) -> String {
        let all = error + "\n" + text
        func has(_ s: String...) -> Bool { s.contains { all.contains($0) } }
        if has("index.lock") { return "Another Git command is busy in this repository. Try again when it is done." }
        if has("(fetch first)", "(non-fast-forward)") { return "The remote has commits that you don\u{2019}t have yet. Pull first, then push." }
        if has("could not read Username", "Authentication failed", "Permission denied (publickey", "terminal prompts disabled") { return "Git couldn\u{2019}t sign in to the remote. Signing in once in Terminal usually fixes this." }
        if has("Could not resolve host") { return "The remote can\u{2019}t be reached. Check your internet connection." }
        if has("would be overwritten by", "already exist, no checkout", "could not restore untracked files from stash") {
            let files = all.components(separatedBy: "\n").compactMap { l in l.hasPrefix("\t") ? l.trimmingCharacters(in: .whitespaces) : l.hasSuffix(" already exists, no checkout") ? String(l.dropLast(28)) : nil }
            let some = files.prefix(5).joined(separator: "\n") + (files.count > 5 ? "\nand \(files.count - 5) more" : "")
            return "That would replace changes you haven\u{2019}t committed, so nothing was replaced. Commit or stash them first." + (files.isEmpty ? "" : "\n\n" + some)
        }
        if has("CONFLICT") {
            return "Some files conflict. Fix the ones marked Conflict, choose Add All, then commit." + (has("stash entry is kept") ? " The stash was kept." : "")
        }
        let lines = all.components(separatedBy: "\n").map { $0.components(separatedBy: "\r").last ?? "" }
            .filter { !$0.hasPrefix("hint:") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { l in ["fatal: ", "error: "].first { l.hasPrefix($0) }.map { String(l.dropFirst($0.count)) } ?? l }
        return lines.isEmpty ? "Git stopped with error \(status)." : lines.suffix(15).joined(separator: "\n")
    }
}
