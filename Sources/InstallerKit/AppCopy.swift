// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import Security

/// A problem in words a person can use.
public struct Trouble: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ s: String) { errorDescription = s }
}

/// Puts the app in place. The new copy is made and checked elsewhere, then swapped in, so a failure leaves the old one alone.
public struct AppCopy: Sendable {
    let source: URL, folders: [URL]

    /// The first folder that can be written to is used.
    public init(of source: URL, into folders: [URL] = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]) {
        self.source = source; self.folders = folders
    }

    /// Returns where the app ended up.
    public func install() async throws -> URL {
        let fm = FileManager.default
        guard let id = Self.info(source)["CFBundleIdentifier"] as? String else { throw Trouble("This download is damaged. Download it again.") }
        guard let folder = folders.first(where: { (try? fm.createDirectory(at: $0, withIntermediateDirectories: true)) != nil && fm.isWritableFile(atPath: $0.path) }) else {
            throw Trouble("This account can\u{2019}t add apps to this Mac.")
        }
        let target = folder.appendingPathComponent(source.lastPathComponent), old = fm.fileExists(atPath: target.path)
        if old, Self.info(target)["CFBundleIdentifier"] as? String != id { throw Trouble("There is already something else called \(target.lastPathComponent) in \(folder.path). Move it, then try again.") }
        // Opening an old download must not put an older version over a newer one.
        if old, let have = Self.version(target), let mine = Self.version(source), have > mine {
            throw Trouble("Version \(have) is already in \(folder.path), and this download is the older version \(mine). Open the one in \(folder.lastPathComponent) instead.")
        }

        let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent(source.lastPathComponent)
        try fm.copyItem(at: source, to: copy)
        try Self.checkSignature(copy)
        Self.removeDownloadMark(copy)

        if old {
            try await Self.quit(target, id: id)
            _ = try fm.replaceItemAt(target, withItemAt: copy)
        } else {
            try fm.moveItem(at: copy, to: target)
        }
        return target
    }

    static func version(_ app: URL) -> AppVersion? { (info(app)["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) }

    static func info(_ app: URL) -> [String: Any] {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
    }

    /// Catches a copy that is damaged or was changed after it was built.
    static func checkSignature(_ app: URL) throws {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw Trouble("This download is damaged. Download it again.")
        }
    }

    /// The person already approved this download when they opened it. Without this, macOS asks about the same thing again.
    static func removeDownloadMark(_ app: URL) {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for u in [app] + inside { removexattr(u.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    private static func quit(_ app: URL, id: String) async throws {
        func open() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == app.resolvingSymlinksInPath() } }
        open().forEach { $0.terminate() }
        for _ in 0..<50 { if open().isEmpty { return }; try await Task.sleep(for: .milliseconds(200)) }
        throw Trouble("\(app.deletingPathExtension().lastPathComponent) is open. Quit it, then try again.")
    }
}
