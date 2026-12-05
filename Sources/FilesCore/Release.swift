// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A version such as 0.2.0. "v0.2" and "0.2.0" are the same version.
public struct AppVersion: Hashable, Comparable, CustomStringConvertible {
    private let parts: [Int]
    public init?(_ text: String) {
        let pieces = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        var p = pieces.compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        guard !p.isEmpty, p.count == pieces.count else { return nil }
        while p.count > 1, p.last == 0 { p.removeLast() }
        parts = p
    }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
    public var description: String { (parts + Array(repeating: 0, count: max(0, 3 - parts.count))).map(String.init).joined(separator: ".") }
}

/// A published version of the app, as GitHub describes it.
public struct Release: Hashable {
    public var version: AppVersion, notes: String, page: URL, download: URL
    /// What the download must hash to, in lowercase hex.
    public var sha256: String

    public init(version: AppVersion, notes: String, page: URL, download: URL, sha256: String) {
        self.version = version; self.notes = notes; self.page = page; self.download = download; self.sha256 = sha256
    }

    /// The download and the page are GitHub's own, over HTTPS. The answer names them, so a strange one is refused rather than followed.
    public var isOnGitHub: Bool {
        download.scheme == "https" && download.host?.lowercased() == "github.com" && page.scheme == "https" && page.host?.lowercased() == "github.com"
    }

    /// scripts/release.sh names the file this way.
    public static func fileName(_ v: AppVersion) -> String { "Apple-Finder-Sucks-\(v).zip" }

    /// Reads the answer of GitHub's "latest release" address.
    public init(github data: Data) throws {
        struct Answer: Decodable {
            struct Asset: Decodable { var name: String, browser_download_url: URL, digest: String? }
            var tag_name: String, body: String?, html_url: URL, assets: [Asset]
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { throw UpdateError("GitHub sent an answer this version doesn\u{2019}t understand.") }
        guard let v = AppVersion(a.tag_name) else { throw UpdateError("The latest release is named \u{201C}\(a.tag_name)\u{201D}, which isn\u{2019}t a version number.") }
        guard let file = a.assets.first(where: { $0.name == Self.fileName(v) }) else { throw UpdateError("Version \(v) has no download yet.") }
        guard let d = file.digest, d.hasPrefix("sha256:") else { throw UpdateError("GitHub didn\u{2019}t say what the download of version \(v) should contain, so it can\u{2019}t be checked.") }
        self.init(version: v, notes: (a.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines), page: a.html_url, download: file.browser_download_url, sha256: d.dropFirst(7).lowercased())
    }
}

/// Something that stopped an update, in words for the user.
public struct UpdateError: LocalizedError, Equatable {
    public var errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}
