// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// The copy of the app that is running, where the person sees it.
public struct ThisCopy: Equatable, Sendable {
    public let app: URL
    /// The .zip it came out of. Safari throws that away by itself, other browsers leave it next to the app.
    public let zip: URL?
    public init(app: URL, zipName: String?) { self.app = app; zip = zipName.map { app.deletingLastPathComponent().appendingPathComponent($0) } }

    /// nil if macOS doesn't say where it is. Then it isn't thrown away after installing.
    public static func find(_ running: URL, zipName: String?) -> ThisCopy? { original(running).map { ThisCopy(app: $0, zipName: zipName) } }

    /// Whether an app at this place should install itself: anywhere but in a folder called Applications, or a folder inside one.
    /// The project's own build folder doesn't count, or every new build would want to be installed.
    public static func shouldInstall(_ running: URL) -> Bool {
        let app = original(running) ?? running, folder = app.deletingLastPathComponent()
        guard app.pathExtension == "app", !folder.pathComponents.contains("Applications") else { return false }
        return !FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent("Package.swift").path)
    }

    /// macOS runs a downloaded app from a hidden read-only copy. Only these two calls know where the real one is. They are in macOS, but not offered to Swift.
    static func original(_ url: URL) -> URL? {
        typealias IsHidden = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutableRawPointer?) -> Bool
        typealias Original = @convention(c) (CFURL, UnsafeMutableRawPointer?) -> Unmanaged<CFURL>?
        guard let lib = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let isHidden = dlsym(lib, "SecTranslocateIsTranslocatedURL"), let original = dlsym(lib, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        var hidden = false
        guard unsafeBitCast(isHidden, to: IsHidden.self)(url as CFURL, &hidden, nil) else { return nil }
        return hidden ? unsafeBitCast(original, to: Original.self)(url as CFURL, nil)?.takeRetainedValue() as URL? : url
    }

    /// macOS asks before an app touches these. The name of the folder, if this copy is in one.
    public func guardedFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        ["Downloads", "Desktop", "Documents"].first { app.path.hasPrefix(home.appendingPathComponent($0).path + "/") }
    }

    public func moveToTrash() throws {
        do { try FileManager.default.trashItem(at: app, resultingItemURL: nil) } catch {
            throw Trouble("I couldn\u{2019}t throw away the download. You can drag it to the Trash yourself. Sorry about the dragging.")
        }
        if let zip { try? FileManager.default.trashItem(at: zip, resultingItemURL: nil) }
    }
}
