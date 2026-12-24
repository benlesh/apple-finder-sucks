// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

public struct TrashedItem: Hashable, Sendable {
    public var original: String, inTrash: String
    public init(original: String, inTrash: String) { self.original = original; self.inTrash = inTrash }
}

public struct Transfer: Hashable, Sendable {
    public var from: String, to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
}

public enum FileSourceError: LocalizedError, Equatable {
    case notFound(String), notAFolder(String), nameTaken(String), badName(String), intoItself(String), noPermission(String), notText(String), tooBigToCopy(String)
    /// Moved to another drive: the copy there is whole, but some of the original couldn't be removed.
    case copiedNotRemoved(String, folder: String)
    /// Emptying the Trash deleted the rest, but not these names.
    case notAllDeleted([String], reason: String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let p): "\u{201C}\(p)\u{201D} can\u{2019}t be found."
        case .notAFolder(let p): "\u{201C}\(p)\u{201D} isn\u{2019}t a folder."
        case .nameTaken(let n): "The name \u{201C}\(n)\u{201D} is already taken in this folder."
        case .badName(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be used as a name."
        case .intoItself(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be moved into itself."
        case .notText(let n): "\u{201C}\(n)\u{201D} isn\u{2019}t plain text, so its content can\u{2019}t be copied."
        case .tooBigToCopy(let n): "\u{201C}\(n)\u{201D} is too big to copy its content. The limit is 50 MB."
        case .copiedNotRemoved(let n, let f): "\u{201C}\(n)\u{201D} was copied to \u{201C}\(f)\u{201D}, but some of the original couldn\u{2019}t be removed. Both are still there."
        case .notAllDeleted(let names, let why): Self.leftInTrash(names) + " Everything else was deleted. " + why
        case .noPermission(let p): "macOS didn\u{2019}t allow access to \u{201C}\((p as NSString).lastPathComponent)\u{201D}. You can allow it in System Settings, under Privacy & Security, in Files & Folders or Full Disk Access."
        }
    }
    private static func leftInTrash(_ names: [String]) -> String {
        let quoted: [String] = names.prefix(5).map { "\u{201C}\($0)\u{201D}" }
        if names.count == 1 { return quoted[0] + " couldn\u{2019}t be deleted, so it is still in the Trash." }
        let more = names.count > 5 ? ", and more" : ""
        return "\(names.count.formatted()) items couldn\u{2019}t be deleted, so they are still in the Trash: " + quoted.joined(separator: ", ") + more + "."
    }
}

/// Everything the UI needs from a disk. `DiskFileSource` is the real one.
/// `SampleFileSource` is made up and in memory, for tests and pictures.
public protocol FileSource: Sendable {
    var home: String { get }
    var isSample: Bool { get }
    func list(_ folder: String) async throws -> [FileItem]
    func item(_ path: String) async -> FileItem?
    /// The start of a file, for the preview.
    func text(_ path: String) async -> String?
    /// Whether the whole file can be copied as text. Quick, because a menu waits for it.
    func isText(_ item: FileItem) -> Bool
    /// All of a text file, for the clipboard.
    func wholeText(_ path: String) async throws -> String
    func locations() async -> [Location]
    func eject(_ location: Location) async throws
    func freeSpace(_ path: String) async -> Int64?
    /// The repository this folder is in, or nil when it isn't in one.
    func git(_ folder: String) async throws -> GitInfo?
    /// More about it, for the Git menu and the commit window.
    /// `opening` are paths that have to be in the list by themselves, even inside a new folder.
    func gitDetails(_ root: String, opening: [String]) async throws -> GitDetails
    func gitDiff(_ target: GitTarget) async throws -> GitDiff
    func gitHistory(_ target: GitTarget, isFolder: Bool) async throws -> GitHistory
    /// What one commit changed in the file or folder.
    func gitDiff(_ entry: GitHistory.Entry, of target: GitTarget) async throws -> GitDiff
    func gitBlame(_ root: String, path: String) async throws -> GitBlame
    func gitPage(_ root: String, commit: String) async throws -> URL
    /// The web page for a file or folder, or for the branch when there is no path.
    func gitPage(_ root: String, path: String?) async throws -> URL
    func gitPullRequest(_ info: GitInfo) async -> GitPullRequest?
    func gitPage(_ request: GitPullRequest, root: String, path: String) async -> URL
    func git(_ action: GitAction, in root: String) async throws -> GitResult
    func commit(_ request: GitCommitRequest, in root: String) async throws -> GitResult
    func search(_ query: SearchQuery) -> AsyncThrowingStream<[SearchHit], Error>
    /// Everything inside a folder and the space each thing takes, for Disk Space. `skipping` are paths not to go into.
    func measure(_ root: String, skipping: Set<String>) -> AsyncThrowingStream<[UsageEntry], Error>

    func newFolder(in folder: String) async throws -> String
    func rename(_ path: String, to name: String) async throws -> String
    func duplicate(_ paths: [String]) async throws -> [String]
    func transfer(_ paths: [String], to folder: String, copy: Bool) async throws -> [Transfer]
    /// Extracts an archive into the folder it is in, and returns what came out: its one item, or a new folder with all of them.
    func extract(_ path: String, password: String?, progress: @escaping ArchiveTool.Progress) async throws -> String
    /// Makes one archive of files and folders, in `folder`.
    func compress(_ paths: [String], in folder: String, as format: ArchiveFormat, progress: @escaping ArchiveTool.Progress) async throws -> String
    func trash(_ paths: [String]) async throws -> [TrashedItem]
    func restore(_ items: [TrashedItem]) async throws
    func emptyTrash() async throws

    /// Starts keeping the newest files ready for `sort:` searches of the home folder, saved in `file` between launches.
    /// Reads every folder in it that isn't in `skipping`, so macOS may ask about some of them.
    func startRecents(skipping: Set<String>, file: URL?)
    /// How far that is, now and whenever it or the newest files change.
    func recents() -> AsyncStream<RecentStatus>

    /// Folders whose contents changed, for any reason.
    func changes() -> AsyncStream<Set<String>>
}

public extension FileSource {
    var trashPath: String { home + "/.Trash" }
    func gitDetails(_ root: String) async throws -> GitDetails { try await gitDetails(root, opening: []) }
}
