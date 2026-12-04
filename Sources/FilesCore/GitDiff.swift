// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Some files and folders in a repository. The paths start at the top of the working copy and have no slash at the end.
public struct GitTarget: Hashable, Sendable {
    public var root: String, paths: [String]
    public init(root: String, paths: [String]) { self.root = root; self.paths = paths }
    public func contains(_ p: String) -> Bool { paths.contains { p == $0 || p == $0 + "/" || p.hasPrefix($0 + "/") } }
}

/// What changed since the last commit, staged or not.
public struct GitDiff: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        public enum Kind: Hashable, Sendable { case same, added, removed, hunk, note }
        public var kind: Kind, old: Int?, new: Int?, text: String
        public init(_ kind: Kind, old: Int? = nil, new: Int? = nil, _ text: String) { self.kind = kind; self.old = old; self.new = new; self.text = text }
    }
    public struct File: Hashable, Sendable {
        public var path: String, old: String?
        public var isNew = false
        public var added = 0, removed = 0
        public var lines: [Line] = []
        public init(path: String, old: String? = nil) { self.path = path; self.old = old }
    }
    public var files: [File]
    public init(files: [File]) { self.files = files }
    public var added: Int { files.reduce(0) { $0 + $1.added } }
    public var removed: Int { files.reduce(0) { $0 + $1.removed } }

    static let lineLimit = 5000, fileLimit = 200, widthLimit = 1000

    /// Takes in what `git diff --numstat -z` says.
    static func counts(_ s: String) -> [(file: File, isBinary: Bool)] {
        var out: [(file: File, isBinary: Bool)] = [], records = s.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let r = records.next() {
            let f = r.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 3 else { continue }
            // A rename leaves the path empty, and the old and new ones come next.
            var file: File
            if f[2].isEmpty { let old = records.next().map(String.init); file = File(path: records.next().map(String.init) ?? "", old: old) } else { file = File(path: f[2]) }
            file.added = Int(f[0]) ?? 0; file.removed = Int(f[1]) ?? 0
            out.append((file, f[0] == "-"))
        }
        return out
    }

    /// The lines of each file in a patch, in order. A file that became a link has two parts, which are put together.
    static func patches(_ s: String) -> [[Line]] {
        var out: [[Line]] = [], header = "", inHunk = false, old = 0, new = 0
        for raw in s.utf8.split(separator: 10, omittingEmptySubsequences: false) {
            let l = String(decoding: raw, as: UTF8.self)
            if l.hasPrefix("diff --git ") { if l != header { out.append([]) }; header = l; inHunk = false; continue }
            guard !out.isEmpty else { continue }
            if l.hasPrefix("@@ ") {
                let n = l.split(separator: " ").dropFirst().prefix(2).map { Int($0.dropFirst().prefix { $0 != "," }) ?? 0 }
                if n.count == 2 { old = n[0]; new = n[1]; inHunk = true; out[out.count - 1].append(Line(.hunk, clean(l))) }
                continue
            }
            guard inHunk, let first = raw.first else { continue }
            let text = clean(String(decoding: raw.dropFirst(), as: UTF8.self))
            switch first {
            case UInt8(ascii: "+"): out[out.count - 1].append(Line(.added, new: new, text)); new += 1
            case UInt8(ascii: "-"): out[out.count - 1].append(Line(.removed, old: old, text)); old += 1
            case UInt8(ascii: " "): out[out.count - 1].append(Line(.same, old: old, new: new, text)); old += 1; new += 1
            case UInt8(ascii: "\\"): out[out.count - 1].append(Line(.note, "No line break at the end of the file"))
            default: break
            }
        }
        return out
    }

    /// One line must stay one line on screen, whatever is in it.
    static func clean(_ s: String) -> String {
        var t = s.hasSuffix("\r") ? String(s.dropLast()) : s
        t = t.replacingOccurrences(of: "\t", with: "    ")
        if t.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || $0.value < 32 }) {
            t = String(String.UnicodeScalarView(t.unicodeScalars.map { CharacterSet.newlines.contains($0) || $0.value < 32 ? "\u{FFFD}" : $0 }))
        }
        return t.count > widthLimit ? t.prefix(widthLimit) + "\u{2026}" : t
    }

    /// A file that Git doesn't have yet: every line is new.
    static func newFile(_ path: String, at full: String) -> File {
        var f = File(path: path); f.isNew = true
        func note(_ s: String) -> File { f.lines = [Line(.note, s)]; return f }
        let a = try? FileManager.default.attributesOfItem(atPath: full)
        if a?[.type] as? FileAttributeType == .typeSymbolicLink {
            f.lines = [Line(.added, new: 1, clean((try? FileManager.default.destinationOfSymbolicLink(atPath: full)) ?? ""))]; f.added = 1
            return f
        }
        guard a?[.type] as? FileAttributeType == .typeRegular else { return note("This file can\u{2019}t be read.") }
        guard (a?[.size] as? Int ?? 0) <= 2_000_000 else { return note("This file is too large to show.") }
        guard let d = FileManager.default.contents(atPath: full) else { return note("This file can\u{2019}t be read.") }
        if d.isEmpty { return note("This file is empty.") }
        if d.prefix(8000).contains(0) { return note("This isn\u{2019}t a text file, so there are no lines to compare.") }
        var lines = d.split(separator: 10, omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        f.added = lines.count
        if lines.count > lineLimit { return note("This file has too many lines to show.") }
        f.lines = lines.enumerated().map { Line(.added, new: $0.offset + 1, clean(String(decoding: $0.element, as: UTF8.self))) }
        return f
    }
}

extension GitReader.Safe {
    /// The uncommitted files that were chosen, or are in a chosen folder. New folders are opened up, and other repositories are left out.
    func files(in t: GitTarget) async throws -> [GitFile] {
        guard let s = try await status(ignored: false) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        let all = GitFile.parse(s).files
        var out = all.filter { !$0.isFolder && t.contains($0.path) }
        if all.contains(where: { f in f.isFolder && (t.contains(f.path) || t.paths.contains { $0.hasPrefix(f.path) }) }) {
            let have = Set(out.map(\.path))
            out += try await newFiles().filter { !$0.hasSuffix("/") && t.contains($0) && !have.contains($0) }.map { GitFile(path: $0, mark: .untracked) }
        }
        return out
    }
}

extension GitReader.Safe {
    /// What changed between two commits, or between one and the files on disk.
    /// The repository's settings can name programs to compare files with, or to turn them into text first. Neither is run.
    func compare(_ revisions: [String], _ paths: [String]) async throws -> [GitDiff.File] {
        func run(_ what: String, _ paths: [String]) async throws -> String {
            let o = try await self.run(["--literal-pathspecs", "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=dirty", "--submodule=short", "-M", "-U3", what, "-z"] + revisions + ["--"] + paths)
            guard o.status == 0 else { throw GitError(o.message) }
            return o.text
        }
        var out: [GitDiff.File] = [], shown: [Int] = [], lines = 0
        for (n, c) in GitDiff.counts(try await run("--numstat", paths)).enumerated() {
            out.append(c.file)
            let size = c.file.added + c.file.removed
            if c.isBinary { out[n].lines = [.init(.note, "This isn\u{2019}t a text file, so there are no lines to compare.")] }
            else if lines + size > GitDiff.lineLimit || shown.count >= GitDiff.fileLimit { out[n].lines = [.init(.note, "There are too many changes to show.")] }
            else { lines += size; shown.append(n) }
        }
        if !shown.isEmpty {
            // Binary files in between would shift the order, so only these are asked for.
            let parts = GitDiff.patches(try await run("--patch", shown.flatMap { [out[$0].path] + (out[$0].old.map { [$0] } ?? []) }))
            guard parts.count == shown.count else { throw GitError("The files changed while they were being compared.") }
            for (n, p) in zip(shown, parts) {
                out[n].lines = p
                if p.isEmpty { out[n].lines = [.init(.note, out[n].old == nil ? "No lines changed, only the file itself, such as its permissions." : "No lines changed.")] }
            }
        }
        for n in out.indices { if let old = out[n].old { out[n].lines.insert(.init(.note, "Was \(old)"), at: 0) } }
        return out
    }
}

extension GitReader {
    public func diff(_ t: GitTarget) async throws -> GitDiff {
        guard let r = try await safely(DiskFileSource.real(t.root)) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        let files = try await r.files(in: t), hasCommit = try await r.run(["rev-parse", "-q", "--verify", "HEAD"]).status == 0
        let known = hasCommit ? files.filter { $0.mark != .untracked } : [], new = hasCommit ? files.filter { $0.mark == .untracked } : files
        var out = known.isEmpty ? [] : try await r.compare(["HEAD"], t.paths + known.compactMap(\.old).prefix(1000))
        var lines = out.reduce(0) { $0 + $1.lines.count }
        for f in new {
            if out.count >= GitDiff.fileLimit || lines > GitDiff.lineLimit {
                var more = GitDiff.File(path: f.path); more.isNew = true; more.lines = [.init(.note, "There are too many changes to show.")]
                out.append(more)
                if out.count >= GitDiff.fileLimit * 2 { break }
                continue
            }
            let d = GitDiff.newFile(f.path, at: r.root + "/" + f.path)
            lines += d.lines.count; out.append(d)
        }
        return GitDiff(files: out)
    }
}
