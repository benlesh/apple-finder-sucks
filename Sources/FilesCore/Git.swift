// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// What Git says about one file or folder.
public enum GitMark: Hashable, Sendable {
    case changed, untracked, staged, conflict, ignored
    /// A folder with this many uncommitted files in it.
    case inside(Int)

    public var title: String {
        switch self {
        case .changed: "Changed"
        case .untracked: "Untracked"
        case .staged: "Staged"
        case .conflict: "Conflict"
        case .ignored: "Ignored"
        case .inside(let n): "\(n) inside"
        }
    }
}

public struct GitCommit: Hashable, Sendable {
    public var sha: String, shortSHA: String, subject: String, date: Date
    public init(sha: String, shortSHA: String, subject: String, date: Date) { self.sha = sha; self.shortSHA = shortSHA; self.subject = subject; self.date = date }
}

/// A repository, seen from one of its folders.
public struct GitInfo: Hashable, Sendable {
    /// The top folder of the working copy, with links followed.
    public var root: String
    /// Where Git keeps its own files. It is outside `root` for worktrees and submodules.
    public var gitFolder: String
    /// nil when no branch is checked out.
    public var branch: String?
    /// nil before the first commit.
    public var commit: GitCommit?
    /// The folder being shown, from the top of the working copy. "" is the top.
    public var folder = ""
    /// Where it is on the web. nil when the remote is a folder, or there is none.
    public var web: GitWeb?
    /// The same, for every remote. A fork's pull requests are in the other one.
    public var webs: [GitWeb] = []
    /// Uncommitted files. A new folder counts once, as in `git status`.
    public var changes = 0
    public var conflicts = 0
    /// For the items in the folder, by name.
    public var marks: [String: GitMark] = [:]
    /// Set when the folder itself is new or ignored, so everything in it is too.
    public var everything: GitMark?

    public init(root: String, gitFolder: String, branch: String? = nil, commit: GitCommit? = nil) { self.root = root; self.gitFolder = gitFolder; self.branch = branch; self.commit = commit }

    public func mark(_ name: String) -> GitMark? { marks[name] ?? everything }
    /// From the top of the working copy.
    public func path(_ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
    /// What the path bar shows.
    public var label: String { branch ?? commit.map { "at " + $0.shortSHA } ?? "no branch" }
    public var summary: String { changes == 0 ? "Nothing to commit" : changes == 1 ? "1 uncommitted file" : "\(changes) uncommitted files" }

    /// Whether changes in these folders can change what is shown.
    public func isTouched(by folders: Set<String>) -> Bool {
        folders.contains { f in f == root || f.hasPrefix(root + "/") || f == gitFolder || f.hasPrefix(gitFolder + "/") }
    }

    /// Takes in the answer of `git status --porcelain=v2 --branch -z`. `folder` is the one being shown, inside `root`; "" is `root` itself.
    mutating func read(status: String, folder: String) {
        self.folder = folder
        let prefix = folder.isEmpty ? "" : folder + "/"
        var inside: [String: Int] = [:]
        let answer = GitFile.parse(status)
        branch = answer.branch
        for f in answer.files {
            let mark = f.mark
            if mark == .conflict { conflicts += 1 }
            if mark != .ignored { changes += 1 }
            let p = f.isFolder ? f.path.dropLast() : f.path[...]
            if f.isFolder, folder == p || prefix.hasPrefix(f.path) { everything = mark; continue }
            guard p.hasPrefix(prefix) else { continue }
            let rest = p.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") { if mark != .ignored { inside[String(rest[..<slash]), default: 0] += 1 } }
            else { marks[String(rest)] = mark }
        }
        for (name, n) in inside { marks[name] = .inside(n) }
    }
}

/// One line of `git status`.
public struct GitFile: Hashable, Sendable, Identifiable {
    /// From the top of the working copy. A new folder ends in a slash.
    public var path: String
    /// What it was called before a staged rename.
    public var old: String?
    public var mark: GitMark
    /// Some or all of its changes are staged.
    public var isStaged = false
    /// Staged, and then changed again.
    public var isPartlyStaged = false
    /// New, with nothing in it but other repositories. Those are never added.
    public var isRepository = false
    public var id: String { path }
    public var isFolder: Bool { path.hasSuffix("/") }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public init(path: String, old: String? = nil, mark: GitMark) { self.path = path; self.old = old; self.mark = mark; isStaged = mark == .staged }

    static func parse(_ status: String) -> (branch: String?, files: [GitFile]) {
        var branch: String?, files: [GitFile] = [], records = status.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let r = records.next() {
            // The path comes last and can contain spaces.
            func path(after fields: Int) -> String { String(r.split(separator: " ", maxSplits: fields, omittingEmptySubsequences: false).last ?? "") }
            switch r.first {
            case "#": if r.hasPrefix("# branch.head ") { let b = String(r.dropFirst(14)); branch = b == "(detached)" ? nil : b }
            case "1", "2":
                // Two letters: what is staged, then what isn't.
                let staged = r.dropFirst(2).first != ".", more = r.dropFirst(3).first != "."
                var f = GitFile(path: path(after: r.first == "1" ? 8 : 9), mark: more ? .changed : .staged)
                f.isStaged = staged; f.isPartlyStaged = staged && more
                if r.first == "2" { f.old = records.next().map(String.init) }
                files.append(f)
            case "u": files.append(GitFile(path: path(after: 10), mark: .conflict))
            case "?": files.append(GitFile(path: path(after: 1), mark: .untracked))
            case "!": files.append(GitFile(path: path(after: 1), mark: .ignored))
            default: break
            }
        }
        return (branch, files)
    }
}

public struct GitError: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ m: String) { errorDescription = m }
}

/// Reads repositories with the `git` command. It never changes one, and never runs a program that a repository's own settings name:
/// looking at a downloaded folder must be safe. `GitWorker` is the one that changes things.
public struct GitReader: Sendable {
    let command: String?
    public init() { command = Self.find() }
    init(command: String?) { self.command = command }

    /// `/usr/bin/git` is left out on purpose. Without Apple's developer tools it only opens a window offering to install them.
    private static func find() -> String? {
        ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The nearest folder at or above this one with a `.git` in it. Looks without running anything, so other folders cost nothing.
    static func repository(containing folder: String) -> (root: String, gitFolder: String)? {
        var at = folder
        while true {
            let git = (at as NSString).appendingPathComponent(".git")
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: git, isDirectory: &isFolder) {
                if isFolder.boolValue { return (at, git) }
                // Worktrees and submodules have a file that says where the real one is.
                if let s = try? String(contentsOfFile: git, encoding: .utf8), s.hasPrefix("gitdir: ") {
                    let to = s.dropFirst(8).trimmingCharacters(in: .newlines)
                    let full = to.hasPrefix("/") ? to : (at as NSString).appendingPathComponent(to)
                    return (at, DiskFileSource.real((full as NSString).standardizingPath))
                }
            }
            if at == "/" || at.isEmpty { return nil }
            at = (at as NSString).deletingLastPathComponent
        }
    }

    /// A repository that can be asked things without running anything of its own.
    struct Safe: Sendable {
        let root: String, gitFolder: String, command: String
        fileprivate let env: [String: String]
        fileprivate var settings = [("core.fsmonitor", "false"), ("core.hooksPath", "/dev/null"), ("safe.bareRepository", "explicit")]
        /// False when the user turned new files off, as people do when their whole home folder is a repository.
        fileprivate(set) var showsNew = true

        func run(_ args: [String], more: [String: String] = [:]) async throws -> Output {
            var e = env.merging(more) { $1 }
            e["GIT_CONFIG_COUNT"] = String(settings.count)
            for (n, s) in settings.enumerated() { e["GIT_CONFIG_KEY_\(n)"] = s.0; e["GIT_CONFIG_VALUE_\(n)"] = s.1 }
            return try await GitReader.run(command, ["-C", root] + args, e)
        }
        /// nil when it isn't a repository after all.
        func status(ignored: Bool) async throws -> String? {
            // Git refuses to list ignored files when new ones are turned off.
            let s = try await run(["status", "--porcelain=v2", "--branch", "-z", "--no-ahead-behind", "--ignore-submodules=dirty"] + (ignored && showsNew ? ["--ignored=matching"] : []))
            if s.status == 0 { return s.text }
            if s.error.contains("not a git repository") { return nil }
            throw GitError(s.message)
        }
        /// Every new file. Repositories inside this one end in a slash.
        func newFiles() async throws -> [String] {
            guard showsNew else { return [] }
            let o = try await run(["ls-files", "--others", "--exclude-standard", "-z"])
            guard o.status == 0 else { throw GitError(o.message) }
            return o.text.split(separator: "\0").map(String.init)
        }
    }

    /// nil when the folder is not in a repository.
    func safely(_ folder: String) async throws -> Safe? {
        guard let (root, gitFolder) = Self.repository(containing: folder) else { return nil }
        guard let command else { throw GitError("Git isn\u{2019}t installed. Run \u{201C}xcode-select --install\u{201D} in Terminal to get it.") }
        var env = Self.environment(root: root)
        env["LC_ALL"] = "C"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        var r = Safe(root: root, gitFolder: gitFolder, command: command, env: env)
        let config = try await r.run(["config", "--show-scope", "-z", "--get-regexp", "^(filter\\..*|status\\.showuntrackedfiles)$"])
        guard config.status <= 1 else { // 1 means none of them are set
            if config.error.contains("not a git repository") { return nil }
            throw GitError(config.message)
        }
        let parts = config.text.components(separatedBy: "\0")
        for n in stride(from: 0, to: parts.count - 1, by: 2) {
            let kv = parts[n + 1].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if kv[0].hasPrefix("filter.") {
                // Filters from the user's own settings, such as Git LFS, are fine. The repository's are not run.
                if parts[n] == "local" || parts[n] == "worktree" { r.settings.append((kv[0], kv[0].hasSuffix(".required") ? "false" : "")) }
            } else { r.showsNew = !["no", "false", "off", "0"].contains(kv.count > 1 ? kv[1].lowercased() : "") }
        }
        return r
    }

    static func environment(root: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        // The folder that was found is the one to use, or none: without this Git would carry on looking further up.
        env["GIT_CEILING_DIRECTORIES"] = (root as NSString).deletingLastPathComponent
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env
    }

    /// nil when the folder is not in a repository.
    public func read(_ shown: String) async throws -> GitInfo? {
        let folder = DiskFileSource.real(shown)
        guard let r = try await safely(folder), let status = try await r.status(ignored: true) else { return nil }
        var info = GitInfo(root: r.root, gitFolder: r.gitFolder)
        info.read(status: status, folder: folder == r.root ? "" : String(folder.dropFirst(r.root == "/" ? 1 : r.root.count + 1)))
        // Fails before the first commit, when there is nothing to show.
        let log = try await r.run(["log", "-1", "--no-show-signature", "--no-color", "--format=%H%x00%h%x00%ct%x00%s"])
        let f = log.text.trimmingCharacters(in: .newlines).components(separatedBy: "\0")
        let remotes = try await r.remotes()
        info.web = remotes.first?.web
        for w in remotes.compactMap(\.web) where !info.webs.contains(w) { info.webs.append(w) }
        if log.status == 0, f.count == 4 { info.commit = GitCommit(sha: f[0], shortSHA: f[1], subject: f[3], date: Date(timeIntervalSince1970: Double(f[2]) ?? 0)) }
        return info
    }

    struct Output: Sendable {
        var status: Int32, text: String, error: String
        var message: String {
            let first = error.split(separator: "\n").first.map(String.init) ?? "Git stopped with error \(status)."
            return first.hasPrefix("fatal: ") ? String(first.dropFirst(7)) : first
        }
    }

    final class Running: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var cancelled = false
        func start() throws { try lock.withLock { if cancelled { throw CancellationError() }; try process.run() } }
        func cancel() { lock.withLock { cancelled = true; if process.isRunning { process.terminate() } } }
    }

    /// `toFiles` is for commands that can leave something running behind them, such as a hook. A pipe would then stay open and never end.
    static func run(_ command: String, _ args: [String], _ env: [String: String], input: Data? = nil, toFiles: Bool = false) async throws -> Output {
        let r = Running(), out = try Sink(file: toFiles), err = try Sink(file: toFiles)
        r.process.executableURL = URL(fileURLWithPath: command); r.process.arguments = args; r.process.environment = env
        r.process.standardOutput = out.end; r.process.standardError = err.end
        let stdin = try input.map { d in try Sink.file(containing: d) }
        r.process.standardInput = stdin ?? FileHandle.nullDevice
        return try await withTaskCancellationHandler {
            let o: Output = try await withCheckedThrowingContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { try r.start() } catch { return c.resume(throwing: error) }
                    if toFiles { r.process.waitUntilExit() }
                    // Both at once, so neither can fill up and block the other.
                    nonisolated(unsafe) var problem = Data(); let group = DispatchGroup()
                    DispatchQueue.global(qos: .userInitiated).async(group: group) { problem = err.read() }
                    let d = out.read()
                    group.wait(); r.process.waitUntilExit()
                    c.resume(returning: Output(status: r.process.terminationStatus, text: String(decoding: d, as: UTF8.self), error: String(decoding: problem, as: UTF8.self)))
                }
            }
            try Task.checkCancellation()
            return o
        } onCancel: { r.cancel() }
    }

    /// Where a command's output goes: a pipe, or a file that nobody else can open.
    private struct Sink: @unchecked Sendable {
        let end: Any
        private let reading: FileHandle
        init(file: Bool) throws {
            if file { let f = try Self.file(containing: Data()); end = f; reading = f } else { let p = Pipe(); end = p; reading = p.fileHandleForReading }
        }
        func read() -> Data {
            if end is FileHandle { try? reading.seek(toOffset: 0) }
            return reading.readDataToEndOfFile()
        }
        /// Already deleted, so it is gone when the last one using it closes it.
        static func file(containing d: Data) throws -> FileHandle {
            var name = Array((NSTemporaryDirectory() + "git-XXXXXX").utf8CString)
            let fd = mkstemp(&name)
            guard fd >= 0 else { throw GitError("There is no room for temporary files.") }
            unlink(name)
            let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try h.write(contentsOf: d); try h.seek(toOffset: 0)
            return h
        }
    }
}
