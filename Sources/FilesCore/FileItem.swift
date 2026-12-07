// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, Codable, CaseIterable, Sendable {
    case folder, image, movie, audio, pdf, document, spreadsheet, code, model, archive, diskImage, other

    public var groupName: String {
        switch self {
        case .folder: "Folders"
        case .image: "Images"
        case .movie: "Movies"
        case .audio: "Audio"
        case .pdf, .document, .spreadsheet: "Documents"
        case .code: "Code"
        case .model: "3D models"
        case .archive, .diskImage: "Archives and disk images"
        case .other: "Other"
        }
    }

    public static func from(extension ext: String) -> FileKind {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "svg": .image
        case "mov", "mp4", "m4v", "mkv", "avi": .movie
        case "m4a", "mp3", "wav", "aiff", "flac": .audio
        case "pdf": .pdf
        case "md", "txt", "docx", "doc", "pages", "rtf": .document
        case "xlsx", "xls", "csv", "numbers": .spreadsheet
        case "swift", "js", "ts", "tsx", "jsx", "json", "sh", "py", "rs", "go", "html", "css", "yml", "yaml", "toml": .code
        case "gltf", "glb", "obj", "stl", "ply", "usdz", "usd", "usda", "usdc", "fbx", "dae", "abc", "scn": .model
        case "zip", "gz", "tar", "tgz", "7z": .archive
        case "dmg", "iso": .diskImage
        default: .other
        }
    }
}

/// One file or folder, as the UI needs it. Cheap to copy and safe to hand between threads.
public struct FileItem: Identifiable, Hashable, Sendable {
    public var path: String
    public var isDirectory: Bool
    /// For folders this is the total size of the contents, or nil while it is unknown.
    public var size: Int64?
    public var modified: Date
    public var created: Date
    public var kind: FileKind
    public var details: [String: String]

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var parent: String { (path as NSString).deletingLastPathComponent }
    public var fileExtension: String { isDirectory ? "" : (name as NSString).pathExtension }
    public var isHidden: Bool { name.hasPrefix(".") }

    public init(path: String, isDirectory: Bool, size: Int64?, modified: Date, created: Date? = nil,
                kind: FileKind? = nil, details: [String: String] = [:]) {
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
        self.created = created ?? modified
        self.kind = kind ?? (isDirectory ? .folder : .from(extension: (path as NSString).pathExtension))
        self.details = details
    }

    /// Formats that can look like text inside, but are no use pasted as text.
    public var isFormatted: Bool { ["rtf", "pdf"].contains(fileExtension.lowercased()) }
    /// Whether the name alone says it is text, for files that can't be looked into.
    var hasTextName: Bool {
        guard !isDirectory, !isFormatted else { return false }
        // Checked first, because macOS takes .ts for a movie.
        return kind == .code || ["md", "txt", "csv"].contains(fileExtension.lowercased()) || UTType(filenameExtension: fileExtension)?.conforms(to: .text) == true
    }

    public var kindName: String {
        if isDirectory { return isHidden ? "Hidden folder" : "Folder" }
        let ext = fileExtension
        switch kind {
        case .image: return "\(ext.uppercased()) image"
        case .movie: return "\(ext.uppercased()) movie"
        case .audio: return "\(ext.uppercased()) audio"
        case .pdf: return "PDF document"
        case .document:
            return ["md": "Markdown", "txt": "Plain text", "docx": "Word document", "rtf": "Rich text"][ext.lowercased()] ?? "Document"
        case .spreadsheet: return "Spreadsheet"
        case .code: return ["sh": "Shell script", "json": "JSON", "ts": "TypeScript", "js": "JavaScript", "css": "Stylesheet"][ext.lowercased()] ?? "\(ext.uppercased()) source"
        case .model: return (["glb": "glTF binary", "gltf": "glTF", "usdz": "USDZ", "usd": "USD", "usda": "USD", "usdc": "USD", "dae": "Collada", "abc": "Alembic", "scn": "SceneKit"][ext.lowercased()] ?? ext.uppercased()) + " 3D model"
        case .archive: return "Archive"
        case .diskImage: return "Disk image"
        case .folder: return "Folder"
        case .other where ext.lowercased() == "app": return "Application"
        case .other: return isHidden ? "Dot file" : (ext.isEmpty ? "File" : "\(ext.uppercased()) file")
        }
    }
}

public struct Location: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case internalDisk, removable, external, network, cloud }
    public var name: String
    public var path: String
    public var kind: Kind
    public var id: String { path }
    public var canEject: Bool { kind == .removable || kind == .external || kind == .network }
    public init(name: String, path: String, kind: Kind) { self.name = name; self.path = path; self.kind = kind }
}
