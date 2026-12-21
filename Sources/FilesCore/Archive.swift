// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// What Compress can make.
public enum ArchiveFormat: String, CaseIterable, Hashable, Sendable {
    case zip, sevenZip, tarGzip

    public var title: String { switch self { case .zip: "Zip"; case .sevenZip: "7-Zip"; case .tarGzip: "Tar (gzip)" } }
    public var fileExtension: String { switch self { case .zip: "zip"; case .sevenZip: "7z"; case .tarGzip: "tar.gz" } }
    var arguments: [String] { switch self { case .zip: ["--format", "zip"]; case .sevenZip: ["--format", "7zip"]; case .tarGzip: ["--gzip"] } }
}

/// Names of archives, and what is known from a name alone.
public enum Archive {
    /// Several files in one.
    private static let bundles: Set<String> = ["zip", "rar", "7z", "tar", "tgz", "tbz", "tbz2", "txz", "cab", "lha", "lzh", "cpio"]
    /// One file made smaller, or a tar when the name says so.
    private static let single: Set<String> = ["gz", "bz2", "xz"]
    public static let extensions = bundles.union(single)

    /// Whether the app can extract it.
    public static func canExtract(_ item: FileItem) -> Bool { !item.isDirectory && extensions.contains(item.fileExtension.lowercased()) }

    static func isSingleFile(_ name: String) -> Bool {
        let n = name as NSString
        return single.contains(n.pathExtension.lowercased()) && (n.deletingPathExtension as NSString).pathExtension.lowercased() != "tar"
    }

    /// "photos.tar.gz" is "photos" and ".tar.gz". The number for a name that is taken goes between them.
    public static func split(_ name: String) -> (base: String, ext: String) {
        let ns = name as NSString, ext = ns.pathExtension, base = ns.deletingPathExtension
        guard !ext.isEmpty, !base.isEmpty else { return (name, "") }
        let inner = base as NSString
        if single.contains(ext.lowercased()), inner.pathExtension.lowercased() == "tar", !inner.deletingPathExtension.isEmpty { return (inner.deletingPathExtension, ".\(inner.pathExtension).\(ext)") }
        return (base, "." + ext)
    }

    /// What the new archive is called: after the one item in it, or just Archive.
    public static func name(for paths: [String], as format: ArchiveFormat) -> String {
        (paths.count == 1 ? (paths[0] as NSString).lastPathComponent : "Archive") + "." + format.fileExtension
    }

    /// The folder that holds everything, and the paths inside it. Something inside another chosen folder is already in it.
    static func layout(_ paths: [String]) -> (folder: String, inside: [String]) {
        let chosen = Set(paths)
        let tops = chosen.filter { p in
            var up = (p as NSString).deletingLastPathComponent
            while up.count > 1 { if chosen.contains(up) { return false }; up = (up as NSString).deletingLastPathComponent }
            return true
        }.sorted()
        var common = tops.first.map { (($0 as NSString).deletingLastPathComponent as NSString).pathComponents } ?? ["/"]
        for p in tops.dropFirst() {
            let c = ((p as NSString).deletingLastPathComponent as NSString).pathComponents
            common = zip(common, c).prefix { $0 == $1 }.map(\.0)
        }
        let folder = NSString.path(withComponents: common), skip = folder == "/" ? 1 : folder.count + 1
        return (folder, tops.map { String($0.dropFirst(skip)) })
    }

    /// Whether this is one piece of an archive that was split into several files. macOS's tool would quietly stop at the end of the piece.
    static func isPiece(_ name: String, exists: (String) -> Bool) -> Bool {
        let base = (name as NSString).deletingPathExtension
        switch (name as NSString).pathExtension.lowercased() {
        case "rar": return base.range(of: #"\.part\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil || exists(base + ".r00")
        case "zip": return exists(base + ".z01")
        default: return false
        }
    }
}

public enum ArchiveError: LocalizedError, Equatable {
    /// Nothing is wrong yet: ask for the password and try again. `wrong` when one was given.
    case needsPassword(wrong: Bool)
    case lockedFormat(String), notAnArchive(String), piece(String), nothingInside(String)
    case damaged(String, reason: String), notCompressed(reason: String), noRoom, cantWrite(String)

    public var errorDescription: String? {
        switch self {
        case .needsPassword(let wrong): wrong ? "That password didn\u{2019}t work." : "This archive needs a password."
        case .lockedFormat(let n): "\u{201C}\(n)\u{201D} is protected with a password. Only password-protected zip files can be extracted here, because macOS can\u{2019}t unlock the other kinds."
        case .notAnArchive(let n): "\u{201C}\(n)\u{201D} isn\u{2019}t an archive this app can read, or it is damaged."
        case .piece(let n): "\u{201C}\(n)\u{201D} is one part of an archive that was split into several files. Those can\u{2019}t be extracted here yet."
        case .nothingInside(let n): "There is nothing inside \u{201C}\(n)\u{201D}."
        case .damaged(let n, let why): "\u{201C}\(n)\u{201D} couldn\u{2019}t be extracted, so nothing was added. " + why
        case .notCompressed(let why): "No archive was made. " + why
        case .noRoom: "There isn\u{2019}t enough free space on this drive."
        case .cantWrite(let f): "Files can\u{2019}t be added to \u{201C}\(f)\u{201D}. Copy the items to another folder and try again there."
        }
    }
}

/// Reads what the archive tool says while it runs. Told to, it reports how many bytes it has gone through.
struct ArchiveOutput {
    private static let prompt = "Enter passphrase:"
    private var rest = Data()
    private(set) var bytes: Int64 = 0
    /// How many times it asked for a password. It asks again when one was wrong.
    private(set) var prompts = 0
    private(set) var errors: [String] = []

    mutating func hear(_ d: Data) {
        rest.append(d)
        while let end = rest.firstIndex(of: 10) { line(String(decoding: rest[..<end], as: UTF8.self)); rest = Data(rest[(end + 1)...]) }
        // The question has no line break after it.
        let open = String(decoding: rest, as: UTF8.self)
        if open.contains(Self.prompt) { rest = Data(withoutPrompts(open).utf8) }
    }
    mutating func finish() { if !rest.isEmpty { line(String(decoding: rest, as: UTF8.self)); rest = Data() } }

    private mutating func withoutPrompts(_ s: String) -> String {
        let parts = s.components(separatedBy: Self.prompt)
        prompts += parts.count - 1
        return parts.joined()
    }
    private mutating func line(_ s: String) {
        let l = withoutPrompts(s).trimmingCharacters(in: .whitespaces)
        if l.isEmpty || l.hasPrefix("Current: ") { return }
        // "In: 2 files, 31326346 bytes; Out: ..." or "In: 330301440 bytes, compression 0%; Out: ..."
        if l.hasPrefix("In: "), let r = l.range(of: #"\d+(?= bytes)"#, options: .regularExpression) { bytes = Int64(l[r]) ?? bytes; return }
        if errors.count < 20 { errors.append(l.hasPrefix("bsdtar: ") ? String(l.dropFirst(8)) : l) }
    }

    /// The first thing that went wrong, as a sentence.
    var reason: String {
        guard var s = errors.first(where: { !$0.hasPrefix("Error exit delayed") && !$0.hasPrefix("Removing leading") }) else { return "" }
        if let r = s.range(of: ": Unknown error", options: .backwards) { s = String(s[..<r.lowerBound]) }
        return s.hasSuffix(".") ? s : s + "."
    }
    func problem(extracting name: String) -> ArchiveError {
        let all = errors.joined(separator: "\n").lowercased()
        if all.contains("no space left") { return .noRoom }
        if all.contains("encrypt") { return .lockedFormat(name) }
        if all.contains("unrecognized archive format") || all.contains("mtree") || all.contains("not in gzip format") { return .notAnArchive(name) }
        // For a RAR with a password that still shows its names, the tool only complains about odd data.
        if name.lowercased().hasSuffix(".rar") { return .damaged(name, reason: "It can be damaged, protected with a password, or packed in a way macOS can\u{2019}t read.") }
        // The older zip encryption checks so little that one wrong password in 256 looks right until the data makes no sense.
        return .damaged(name, reason: prompts > 0 ? reason + " The password can also be wrong." : reason)
    }
    var problemCompressing: ArchiveError { errors.contains { $0.lowercased().contains("no space left") } ? .noRoom : .notCompressed(reason: reason) }
}
