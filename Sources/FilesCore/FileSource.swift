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
    case notFound(String), notAFolder(String), nameTaken(String), badName(String), intoItself(String), noPermission(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let p): "\u{201C}\(p)\u{201D} can\u{2019}t be found."
        case .notAFolder(let p): "\u{201C}\(p)\u{201D} isn\u{2019}t a folder."
        case .nameTaken(let n): "The name \u{201C}\(n)\u{201D} is already taken in this folder."
        case .badName(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be used as a name."
        case .intoItself(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be moved into itself."
        case .noPermission(let p): "macOS didn\u{2019}t allow access to \u{201C}\((p as NSString).lastPathComponent)\u{201D}. You can allow it in System Settings, under Privacy & Security, in Files & Folders or Full Disk Access."
        }
    }
}

/// Everything the UI needs from a disk. `DiskFileSource` is the real one.
/// `SampleFileSource` is made up and in memory, for tests and pictures.
public protocol FileSource: Sendable {
    var home: String { get }
    var isSample: Bool { get }
    func list(_ folder: String) async throws -> [FileItem]
    func item(_ path: String) async -> FileItem?
    func text(_ path: String) async -> String?
    func locations() async -> [Location]
    func eject(_ location: Location) async throws
    func freeSpace(_ path: String) async -> Int64?
    /// The repository this folder is in, or nil when it isn't in one.
    func git(_ folder: String) async throws -> GitInfo?
    /// More about it, for the Git menu and the commit window.
    func gitDetails(_ root: String) async throws -> GitDetails
    func git(_ action: GitAction, in root: String) async throws -> GitResult
    func commit(_ request: GitCommitRequest, in root: String) async throws -> GitResult
    func search(_ query: SearchQuery) -> AsyncThrowingStream<[SearchHit], Error>

    func newFolder(in folder: String) async throws -> String
    func rename(_ path: String, to name: String) async throws -> String
    func duplicate(_ paths: [String]) async throws -> [String]
    func transfer(_ paths: [String], to folder: String, copy: Bool) async throws -> [Transfer]
    func trash(_ paths: [String]) async throws -> [TrashedItem]
    func restore(_ items: [TrashedItem]) async throws
    func emptyTrash() async throws

    /// Folders whose contents changed, for any reason.
    func changes() -> AsyncStream<Set<String>>
}

public extension FileSource {
    var trashPath: String { home + "/.Trash" }
}
