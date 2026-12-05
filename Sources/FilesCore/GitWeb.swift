// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Where a repository is on the web, worked out from its remote.
/// The remote comes from the repository's own settings, so nothing but a plain web address is ever made from it.
public struct GitWeb: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case gitHub, gitLab, bitbucket, other }
    public let kind: Kind
    /// The host, with a port if the remote has one that is for the web.
    public let host: String
    /// `owner/name`, with more parts on GitLab.
    public let repository: String
    private let scheme: String

    /// nil for a folder on this Mac, and for anything else without a web address.
    public init?(remote: String) {
        var r = remote.trimmingCharacters(in: .whitespacesAndNewlines), scheme = "https", port: Int?, host = "", path = ""
        if r.contains("://") {
            guard let u = URLComponents(string: r), let h = u.host, let s = u.scheme?.lowercased() else { return nil }
            guard ["https", "http", "ssh", "git", "git+ssh"].contains(s) else { return nil }
            host = h; path = u.path
            if s == "http" || s == "https" { scheme = s; port = u.port }
        } else {
            // git@github.com:owner/name.git
            guard let colon = r.firstIndex(of: ":"), !r[..<colon].contains("/") else { return nil }
            host = String(r[..<colon]); path = String(r[r.index(after: colon)...])
            if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        }
        r = host.lowercased()
        r = ["ssh.github.com": "github.com", "www.github.com": "github.com", "altssh.gitlab.com": "gitlab.com", "altssh.bitbucket.org": "bitbucket.org"][r] ?? r
        // One word is an SSH nickname or a machine nearby, and says nothing about the web.
        guard r.contains("."), !r.hasPrefix("."), !r.hasSuffix("."), r.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }) else { return nil }
        var parts = path.split(separator: "/").map(String.init)
        if let last = parts.last, last.hasSuffix(".git"), last.count > 4 { parts[parts.count - 1] = String(last.dropLast(4)) }
        guard !parts.isEmpty, !parts.contains("."), !parts.contains(".."), !parts.contains(where: { $0.unicodeScalars.contains { $0.value < 33 } }) else { return nil }
        let plain = parts.allSatisfy { $0.utf8.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) } }
        if r == "github.com" || r.hasPrefix("github."), parts.count == 2, plain { kind = .gitHub }
        else if r == "gitlab.com" || r.hasPrefix("gitlab."), parts.count >= 2, plain { kind = .gitLab }
        else if r == "bitbucket.org", parts.count == 2, plain { kind = .bitbucket }
        else { kind = .other }
        self.host = r + (port.map { ":\($0)" } ?? ""); self.scheme = scheme; repository = parts.joined(separator: "/")
    }

    /// What the menus call it.
    public var name: String { switch kind { case .gitHub: "GitHub"; case .gitLab: "GitLab"; case .bitbucket: "Bitbucket"; case .other: host } }
    /// Other hosts each have their own addresses for files, so only the main page is offered there.
    public var hasFilePages: Bool { kind != .other }

    func address(_ more: String = "", fragment: String? = nil) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        if let colon = host.firstIndex(of: ":") { c.host = String(host[..<colon]); c.port = Int(host[host.index(after: colon)...]) } else { c.host = host }
        c.path = "/" + repository + more; c.fragment = fragment
        return c.url!
    }
    public var page: URL { address() }
    public func page(commit sha: String) -> URL { kind == .other ? page : address((kind == .gitHub ? "/commit/" : kind == .gitLab ? "/-/commit/" : "/commits/") + sha) }
    /// `at` is a branch or a commit.
    public func page(at: String, path: String = "", isFolder: Bool = true) -> URL {
        let tail = at + (path.isEmpty ? "" : "/" + path)
        return switch kind {
        case .gitHub: address((isFolder ? "/tree/" : "/blob/") + tail)
        case .gitLab: address((isFolder ? "/-/tree/" : "/-/blob/") + tail)
        case .bitbucket: address("/src/" + tail)
        case .other: page
        }
    }
}

/// An open pull request whose newest commit is the one that is checked out. GitLab calls it a merge request.
public struct GitPullRequest: Hashable, Sendable {
    public var web: GitWeb, number: Int
    /// The commit it would be merged into.
    public var base: String?
    public init(web: GitWeb, number: Int, base: String? = nil) { self.web = web; self.number = number; self.base = base }
    public var title: String { web.kind == .gitLab ? "Merge Request !\(number)" : "Pull Request #\(number)" }
    public var page: URL { web.address(web.kind == .gitLab ? "/-/merge_requests/\(number)" : "/pull/\(number)") }
    /// The changes to one file in it.
    public func changes(to path: String) -> URL {
        web.kind == .gitLab ? web.address("/-/merge_requests/\(number)/diffs", fragment: Digest.sha1(path)) : web.address("/pull/\(number)/files", fragment: "diff-" + Digest.sha256(path))
    }

    /// Takes in a list of them from GitHub or GitLab. Only an open one with exactly this commit at its head counts.
    static func find(_ sha: String, in d: Data, web: GitWeb) -> GitPullRequest? {
        guard let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        for p in list {
            if web.kind == .gitLab {
                if p["state"] as? String == "opened", p["sha"] as? String == sha, let n = p["iid"] as? Int { return GitPullRequest(web: web, number: n) }
            } else if p["state"] as? String == "open", (p["head"] as? [String: Any])?["sha"] as? String == sha, let n = p["number"] as? Int {
                // The base goes to `git merge-base` later, so only a plain commit id is kept, never something Git could take as an option.
                let base = ((p["base"] as? [String: Any])?["sha"] as? String).flatMap { b in b.count >= 7 && b.allSatisfy(\.isHexDigit) ? b : nil }
                return GitPullRequest(web: web, number: n, base: base)
            }
        }
        return nil
    }
}

extension GitReader.Safe {
    /// `origin` first. `web` is nil for the ones without a web address.
    func remotes() async throws -> [(name: String, web: GitWeb?)] {
        let o = try await run(["remote", "-v"])
        guard o.status == 0 else { return [] }
        let all = o.text.split(separator: "\n").compactMap { l -> (name: String, web: GitWeb?)? in
            guard let tab = l.firstIndex(of: "\t"), let end = l.range(of: " (fetch)", options: .backwards) else { return nil }
            return (String(l[..<tab]), GitWeb(remote: String(l[l.index(after: tab)..<end.lowerBound])))
        }
        return all.filter { $0.name == "origin" } + all.filter { $0.name != "origin" }
    }
    /// The newest commit on this branch that the remote has. nil when it has none of them.
    func pushedCommit(to remote: String) async throws -> String? {
        let o = try await run(["rev-list", "--first-parent", "HEAD", "--not", "--remotes=" + remote])
        guard o.status == 0 else { return nil }
        let sha = try await run(["rev-parse", "-q", "--verify", (o.text.split(separator: "\n").last.map { $0 + "^" } ?? "HEAD") + "^{commit}"])
        return sha.status == 0 ? sha.text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
}

extension GitReader {
    /// The web page for a file or folder, at the checked out commit or the newest one that was pushed. Without a path, it is the branch's page.
    public func page(_ root: String, path: String?) async throws -> URL {
        guard let r = try await safely(DiskFileSource.real(root)) else { throw GitError("This folder isn\u{2019}t in a Git repository any more.") }
        guard let remote = try await r.remotes().first, let web = remote.web else { throw GitError("This repository has no web page.") }
        guard web.hasFilePages else { return web.page }
        guard let path else {
            let b = try await r.run(["symbolic-ref", "-q", "--short", "HEAD"])
            if b.status == 0 {
                let name = b.text.trimmingCharacters(in: .newlines), there = try await r.run(["rev-parse", "-q", "--verify", "refs/remotes/\(remote.name)/\(name)"]).status == 0
                return there ? web.page(at: name) : web.page
            }
            return try await r.pushedCommit(to: remote.name).map { web.page(at: $0) } ?? web.page
        }
        let name = (path as NSString).lastPathComponent
        guard let sha = try await r.pushedCommit(to: remote.name) else { throw GitError("This branch isn\u{2019}t on \(web.name) yet. Push it first.") }
        let entry = try await r.run(["--literal-pathspecs", "ls-tree", "-z", sha, "--", path]).text.split(separator: " ")
        guard entry.count > 1 else { throw GitError("\u{201C}\(name)\u{201D} isn\u{2019}t on \(web.name) yet.") }
        return web.page(at: sha, path: path, isFolder: entry[1] != "blob")
    }

    /// Asks the host whether the checked out commit is the head of an open pull request. nil also when there is no answer.
    /// The repository's own settings choose who gets asked, so only GitHub and GitLab are, and hosts that the user has signed in to with `gh`.
    public func pullRequest(_ info: GitInfo) async -> GitPullRequest? {
        guard let sha = info.commit?.sha else { return nil }
        for web in info.webs.prefix(3) { if let p = await Self.pullRequest(sha, web) { return p } }
        return nil
    }
    private static func pullRequest(_ sha: String, _ web: GitWeb) async -> GitPullRequest? {
        var address: String?
        switch web.kind {
        case .gitHub:
            let path = "repos/\(web.repository)/commits/\(sha)/pulls"
            let gh = CommandLineTool.searchFolders(home: NSHomeDirectory(), path: ProcessInfo.processInfo.environment["PATH"] ?? "").map { $0 + "/gh" }.first { FileManager.default.isExecutableFile(atPath: $0) }
            if let gh {
                var env = ProcessInfo.processInfo.environment
                env["GH_PROMPT_DISABLED"] = "1"; env["GH_NO_UPDATE_NOTIFIER"] = "1"; env["GH_REPO"] = nil
                // Reads the saved sign-in without asking anyone.
                if let t = try? await run(gh, ["auth", "token", "--hostname", web.host], env), t.status == 0 {
                    guard let o = try? await run(gh, ["api", "--hostname", web.host, path], env), o.status == 0 else { return nil }
                    return GitPullRequest.find(sha, in: Data(o.text.utf8), web: web)
                }
            }
            if web.host == "github.com" { address = "https://api.github.com/" + path }
        case .gitLab:
            if web.host == "gitlab.com" { address = "https://gitlab.com/api/v4/projects/\(web.repository.replacingOccurrences(of: "/", with: "%2F"))/repository/commits/\(sha)/merge_requests" }
        case .bitbucket, .other: break
        }
        guard let url = address.flatMap({ URL(string: $0) }) else { return nil }
        var q = URLRequest(url: url, timeoutInterval: 10); q.httpShouldHandleCookies = false
        guard let (d, a) = try? await URLSession.shared.data(for: q), (a as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return GitPullRequest.find(sha, in: d, web: web)
    }

    /// The pull request's changes to this file, or its first page when it doesn't change the file.
    public func page(_ p: GitPullRequest, root: String, path: String) async -> URL {
        // Without the other side's commit on this Mac there is no telling, and GitHub shows all the changes then.
        guard let base = p.base, let r = try? await safely(DiskFileSource.real(root)), let o = try? await r.run(["merge-base", base, "HEAD"]), o.status == 0 else { return p.changes(to: path) }
        let from = o.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = (try? await r.run(["--literal-pathspecs", "diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--name-only", "-z", from, "HEAD", "--", path]))?.text.split(separator: "\0") ?? []
        return names.first.map { p.changes(to: String($0)) } ?? p.page
    }
}

import CryptoKit
enum Digest {
    static func sha256(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func sha1(_ s: String) -> String { Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
}
