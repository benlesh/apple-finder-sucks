// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// The commits that changed a file or folder, newest first.
public struct GitHistory: Hashable, Sendable {
    public struct Entry: Hashable, Sendable, Identifiable {
        /// "" for changes that aren't committed yet.
        public var sha: String
        public var subject: String, author: String, date: Date?
        /// What the file was called in that commit, and before it when the commit renamed it.
        public var path: String, old: String?
        public init(sha: String, subject: String, author: String, date: Date?, path: String, old: String? = nil) { self.sha = sha; self.subject = subject; self.author = author; self.date = date; self.path = path; self.old = old }
        public var id: String { sha }
        public var isCommitted: Bool { !sha.isEmpty }
        public var shortSHA: String { String(sha.prefix(7)) }
        public static func uncommitted(_ path: String, date: Date? = nil) -> Entry { Entry(sha: "", subject: "Uncommitted changes", author: "", date: date, path: path) }
    }
    public var entries: [Entry]
    /// There are older ones that weren't read.
    public var hasMore = false
    public init(entries: [Entry], hasMore: Bool = false) { self.entries = entries; self.hasMore = hasMore }
    public var commits: Int { entries.count(where: \.isCommitted) }

    static let limit = 500
    static let format = "--format=%x01%H%x00%an%x00%at%x00%s"

    /// Takes in `git log -z`, with or without `--name-status`.
    static func parse(_ s: String, path: String) -> [Entry] {
        var out: [Entry] = [], parts = s.split(separator: "\0", omittingEmptySubsequences: false).map(String.init).makeIterator()
        while let p = parts.next() {
            if p.hasPrefix("\u{1}") {
                let author = parts.next() ?? "", date = parts.next().flatMap { Double($0) }, subject = parts.next() ?? ""
                out.append(Entry(sha: String(p.dropFirst()), subject: subject, author: author, date: date.map { Date(timeIntervalSince1970: $0) }, path: out.last.map { $0.old ?? $0.path } ?? path))
                continue
            }
            // A letter, then one path, or two for a rename.
            let status = p.trimmingCharacters(in: .newlines)
            guard !status.isEmpty, let first = parts.next(), !out.isEmpty else { continue }
            if status.hasPrefix("R") || status.hasPrefix("C") { out[out.count - 1].old = first; out[out.count - 1].path = parts.next() ?? first } else { out[out.count - 1].path = first }
        }
        return out
    }
}

/// Who last changed each line of a file.
public struct GitBlame: Hashable, Sendable {
    public struct Line: Hashable, Sendable { public var sha: String, text: String; public init(sha: String, _ text: String) { self.sha = sha; self.text = text } }
    public var lines: [Line] = []
    /// By `Line.sha`. Uncommitted lines are under "".
    public var commits: [String: GitHistory.Entry] = [:]
    /// Why there are no lines.
    public var note: String?
    public init() {}

    /// Takes in `git blame --porcelain`, which describes each commit the first time it comes up.
    static func parse(_ s: String, path: String) -> GitBlame {
        var b = GitBlame(), sha = ""
        for raw in s.utf8.split(separator: 10, omittingEmptySubsequences: false) {
            if raw.first == 9 { b.lines.append(Line(sha: sha, GitDiff.clean(String(decoding: raw.dropFirst(), as: UTF8.self)))); continue }
            let l = String(decoding: raw, as: UTF8.self), word = l.prefix { $0 != " " }, rest = String(l.dropFirst(word.count + 1))
            switch word {
            case "author": b.commits[sha]?.author = rest
            case "author-time": b.commits[sha]?.date = Double(rest).map { Date(timeIntervalSince1970: $0) }
            case "summary": b.commits[sha]?.subject = rest
            case "filename": if !rest.hasPrefix("\"") { b.commits[sha]?.path = rest }
            default:
                guard word.count >= 40, word.allSatisfy(\.isHexDigit) else { continue }
                sha = word.allSatisfy { $0 == "0" } ? "" : String(word)
                if b.commits[sha] == nil { b.commits[sha] = GitHistory.Entry(sha: sha, subject: "", author: "", date: nil, path: path) }
            }
        }
        if b.commits[""] != nil { b.commits[""] = .uncommitted(path) }
        return b
    }
}

extension GitReader {
    private func repository(_ root: String) async throws -> Safe {
        guard let r = try await safely(DiskFileSource.real(root)) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        return r
    }

    /// For one file or folder. A file is followed through renames; Git can't do that for a folder.
    public func history(_ t: GitTarget, isFolder: Bool) async throws -> GitHistory {
        let r = try await repository(t.root), path = t.paths.first ?? "", changed = try await r.files(in: t)
        // A rename that isn't committed yet: the commits know the old name.
        let known = isFolder ? path : changed.first { $0.path == path }?.old ?? path
        var entries: [GitHistory.Entry] = []
        if try await r.run(["rev-parse", "-q", "--verify", "HEAD"]).status == 0 {
            let o = try await r.run(["--literal-pathspecs", "log", "--no-show-signature", "--no-color", "--no-ext-diff", "--no-textconv", "-z", "-n", String(GitHistory.limit + 1), GitHistory.format] + (isFolder ? [] : ["--follow", "-M", "--name-status"]) + ["HEAD", "--", known])
            guard o.status == 0 else { throw GitError(o.message) }
            entries = GitHistory.parse(o.text, path: known)
        }
        let more = entries.count > GitHistory.limit
        if more { entries.removeLast() }
        if !changed.isEmpty {
            let date = isFolder ? nil : try? FileManager.default.attributesOfItem(atPath: r.root + "/" + path)[.modificationDate] as? Date
            entries.insert(.uncommitted(path, date: date), at: 0)
        }
        return GitHistory(entries: entries, hasMore: more)
    }

    /// What one commit changed in the file or folder.
    public func diff(_ e: GitHistory.Entry, of t: GitTarget) async throws -> GitDiff {
        guard e.isCommitted else { return try await diff(t) }
        let r = try await repository(t.root), parent = try await r.run(["rev-parse", "-q", "--verify", e.sha + "^"])
        // The first commit has nothing before it, so it is compared with an empty folder.
        let before = parent.status == 0 ? parent : try await r.run(["hash-object", "-t", "tree", "/dev/null"])
        return GitDiff(files: try await r.compare([before.text.trimmingCharacters(in: .whitespacesAndNewlines), e.sha], [e.path] + (e.old.map { [$0] } ?? [])))
    }

    public func blame(_ root: String, path: String) async throws -> GitBlame {
        let r = try await repository(root)
        // Blaming something huge takes minutes, and something that isn't text means nothing.
        let look = GitDiff.newFile(path, at: r.root + "/" + path)
        if look.lines.map(\.kind) == [.note] { var b = GitBlame(); b.note = look.lines[0].text; return b }
        let args = ["--literal-pathspecs", "-c", "core.quotePath=false", "blame", "--no-textconv", "--porcelain", "--", path]
        var o = try await r.run(args)
        // People set one file of commits to skip for all their repositories. Git gives up in the ones that don't have it, and nothing but leaving those settings out helps.
        if o.status != 0, o.error.contains("object name list") { o = try await r.run(args, more: ["GIT_CONFIG_GLOBAL": "/dev/null"]) }
        if o.error.contains("object name list") { throw GitError("This repository\u{2019}s settings name a file of commits for Blame to skip, and that file is missing.") }
        guard o.status == 0 else { throw GitError(o.error.contains("no such path") ? "This file isn\u{2019}t in a commit yet." : o.message) }
        return GitBlame.parse(o.text, path: path)
    }

    /// The web page for one commit.
    public func page(_ root: String, commit sha: String) async throws -> URL {
        let r = try await repository(root)
        guard let remote = try await r.remotes().first, let web = remote.web, web.hasFilePages else { throw GitError("This repository has no web page for commits.") }
        let there = try await r.run(["for-each-ref", "--count=1", "--format=x", "--contains", sha, "refs/remotes/" + remote.name])
        guard there.status == 0, !there.text.isEmpty else { throw GitError("This commit isn\u{2019}t on \(web.name) yet. Push it first.") }
        return web.page(commit: sha)
    }
}
