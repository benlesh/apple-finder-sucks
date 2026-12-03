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
    case notFound(String), notAFolder(String), nameTaken(String), badName(String), intoItself(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let p): "\u{201C}\(p)\u{201D} can\u{2019}t be found."
        case .notAFolder(let p): "\u{201C}\(p)\u{201D} isn\u{2019}t a folder."
        case .nameTaken(let n): "The name \u{201C}\(n)\u{201D} is already taken in this folder."
        case .badName(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be used as a name."
        case .intoItself(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be moved into itself."
        }
    }
}

/// Everything the UI needs from a disk. The sample source implements it in memory;
/// the real one will implement the same calls, and the UI will not need to change.
public protocol FileSource: Sendable {
    var home: String { get }
    var isSample: Bool { get }
    func list(_ folder: String) async throws -> [FileItem]
    func item(_ path: String) async -> FileItem?
    func text(_ path: String) async -> String?
    func locations() async -> [Location]
    func eject(_ location: Location) async throws
    func freeSpace(_ path: String) async -> Int64?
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
