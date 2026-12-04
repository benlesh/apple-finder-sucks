// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Something another app or the `open` command asks this app to open: a folder, or a file to select in its folder.
public struct OpenRequest: Hashable, Sendable {
    public let folder: String
    public let select: String?

    public init(_ path: String) {
        let p = PathInput.normalize(path), isFolder = Self.isFolder(p)
        folder = isFolder ? p : (p as NSString).deletingLastPathComponent
        select = isFolder ? nil : p
    }

    /// Apps and other packages are folders on disk, but open as one thing.
    public static func isFolder(_ path: String) -> Bool {
        let v = try? URL(fileURLWithPath: path).resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    /// The first of these paths that is this folder, also through a link or with other capitals.
    /// Reads the disk, and a drive that is gone can take long to answer, so not for the main thread.
    public func match(in paths: [String]) -> String? {
        if paths.contains(folder) { return folder }
        guard let here = Self.identity(folder) else { return nil }
        return paths.first { Self.identity($0) == here }
    }
    private static func identity(_ path: String) -> [UInt64]? {
        var s = stat()
        return stat(path, &s) == 0 ? [UInt64(truncatingIfNeeded: s.st_dev), UInt64(s.st_ino)] : nil
    }
}
