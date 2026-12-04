// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

public struct GitBranch: Hashable, Sendable, Identifiable {
    public var name: String
    /// Set when the branch is only on a remote.
    public var remote: String?
    public var date: Date
    /// The other folder that has it checked out. Git allows only one.
    public var elsewhere: String?
    public var id: String { (remote.map { $0 + "/" } ?? "") + name }
    public init(name: String, remote: String? = nil, date: Date, elsewhere: String? = nil) { self.name = name; self.remote = remote; self.date = date; self.elsewhere = elsewhere }
}

/// Something Git has stopped in the middle of.
public enum GitOperation: String, Hashable, Sendable, CaseIterable {
    case merge, rebase, cherryPick = "cherry-pick", revert
}

/// What the Git menu and the commit window need on top of `GitInfo`. Read when one of them opens.
public struct GitDetails: Hashable, Sendable {
    public var root: String
    public var branch: String?
    public var hasCommit = true
    public var files: [GitFile] = []
    public var stashes = 0
    /// The remote that Fetch asks, and that Push sends to. nil when there are none.
    public var remote: String?
    /// Where Pull gets its commits, such as `origin/main`. nil when the branch is only on this Mac.
    public var upstream: String?
    /// The upstream branch was deleted.
    public var upstreamGone = false
    /// The branch was never pushed under its own name.
    public var isNewToRemote = false
    public var ahead = 0, behind = 0
    public var fetched: Date?
    /// The current one is first, then the newest. Ones checked out in another folder come after those, and ones that are only on a remote come last.
    public var branches: [GitBranch] = []
    public var operation: GitOperation?
    /// Git's own message for a merge that is being finished.
    public var suggestedMessage = ""
    public var lastMessage = ""

    public init(root: String) { self.root = root }
    public var conflicts: Int { files.count { $0.mark == .conflict } }
    /// Files that Add All would add something from.
    public var notStaged: Int { files.count { !$0.isRepository && $0.mark != .staged } }
    /// Changes that Git can commit, stash or discard. Other repositories in this one are left alone.
    public var usable: Int { files.count { !$0.isRepository } }
}

extension GitReader {
    /// `opening` are paths that have to be in the list by themselves. A new folder around one is listed file by file.
    public func details(_ root: String, opening: [String] = []) async throws -> GitDetails {
        guard let r = try await safely(DiskFileSource.real(root)), let status = try await r.status(ignored: false) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        var d = GitDetails(root: r.root)
        (d.branch, d.files) = GitFile.parse(status)
        if d.files.contains(where: \.isFolder) {
            let new = try await r.newFiles().filter { !$0.hasSuffix("/") }
            let split = d.files.filter { f in f.isFolder && opening.contains { $0.hasPrefix(f.path) && $0 != f.path } }.map(\.path)
            if !split.isEmpty {
                d.files.removeAll { split.contains($0.path) }
                d.files += new.filter { n in split.contains { n.hasPrefix($0) } }.map { GitFile(path: $0, mark: .untracked) }
            }
            for n in d.files.indices where d.files[n].isFolder { let p = d.files[n].path; d.files[n].isRepository = !new.contains { $0.hasPrefix(p) } }
        }
        func lines(_ args: [String]) async throws -> [String] {
            let o = try await r.run(args)
            return o.status == 0 ? o.text.split(separator: "\n").map(String.init) : []
        }
        let last = try await r.run(["log", "-1", "--no-show-signature", "--no-color", "--format=%B"])
        d.hasCommit = last.status == 0
        d.lastMessage = last.status == 0 ? last.text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        d.stashes = try await lines(["rev-list", "--walk-reflogs", "--count", "refs/stash", "--"]).first.flatMap { Int($0) } ?? 0

        let remotes = try await lines(["remote"])
        var pushesTo: String?
        if let b = d.branch, let line = try await lines(["for-each-ref", "--format=%(upstream:short)%00%(upstream:track,nobracket)%00%(upstream:remotename)%00%(push:remotename)", "refs/heads/" + b]).first {
            let f = line.components(separatedBy: "\0")
            if f.count == 4 {
                d.upstreamGone = f[1] == "gone"
                if !f[0].isEmpty, !d.upstreamGone { d.upstream = f[0] }
                for part in f[1].components(separatedBy: ", ") {
                    if part.hasPrefix("ahead ") { d.ahead = Int(part.dropFirst(6)) ?? 0 }
                    if part.hasPrefix("behind ") { d.behind = Int(part.dropFirst(7)) ?? 0 }
                }
                pushesTo = [f[3], f[2]].first { remotes.contains($0) }
            }
        }
        d.remote = pushesTo ?? (remotes.contains("origin") ? "origin" : remotes.first)

        var here: [GitBranch] = [], there: [GitBranch] = [], onRemotes: Set<String> = []
        for line in try await lines(["for-each-ref", "--sort=-committerdate", "--format=%(refname)%00%(committerdate:unix)%00%(worktreepath)%00%(HEAD)%00%(symref)", "refs/heads", "refs/remotes"]) {
            let f = line.components(separatedBy: "\0")
            guard f.count == 5, f[4].isEmpty else { continue }
            let date = Date(timeIntervalSince1970: Double(f[1]) ?? 0)
            if f[0].hasPrefix("refs/heads/") {
                let b = GitBranch(name: String(f[0].dropFirst(11)), date: date, elsewhere: f[3] == "*" || f[2].isEmpty ? nil : f[2])
                if b.name == d.branch { here.insert(b, at: 0) } else { here.append(b) }
            } else {
                let full = f[0].dropFirst(13)
                onRemotes.insert(String(full))
                // A remote's name can have a slash in it too.
                if let m = remotes.filter({ full.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) { there.append(GitBranch(name: String(full.dropFirst(m.count + 1)), remote: m, date: date)) }
            }
        }
        let names = Set(here.map(\.name))
        d.branches = here.filter { $0.elsewhere == nil } + here.filter { $0.elsewhere != nil } + there.filter { !names.contains($0.name) }
        if let b = d.branch, let m = d.remote { d.isNewToRemote = !onRemotes.contains(m + "/" + b) }

        let fm = FileManager.default, common = Self.commonFolder(r.gitFolder)
        d.fetched = Set([r.gitFolder, common]).compactMap { try? fm.attributesOfItem(atPath: $0 + "/FETCH_HEAD")[.modificationDate] as? Date }.max()
        d.operation = Self.operation(r.gitFolder)
        if d.operation != nil, let m = try? String(contentsOfFile: r.gitFolder + "/MERGE_MSG", encoding: .utf8) {
            d.suggestedMessage = m.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return d
    }

    /// Where a worktree's branches and remotes are. The same folder for an ordinary repository.
    static func commonFolder(_ gitFolder: String) -> String {
        guard let s = try? String(contentsOfFile: gitFolder + "/commondir", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else { return gitFolder }
        return DiskFileSource.real(s.hasPrefix("/") ? s : ((gitFolder as NSString).appendingPathComponent(s) as NSString).standardizingPath)
    }
    static func operation(_ gitFolder: String) -> GitOperation? {
        func has(_ n: String) -> Bool { FileManager.default.fileExists(atPath: gitFolder + "/" + n) }
        return has("rebase-merge") || has("rebase-apply") ? .rebase : has("MERGE_HEAD") ? .merge : has("CHERRY_PICK_HEAD") ? .cherryPick : has("REVERT_HEAD") ? .revert : nil
    }
}
