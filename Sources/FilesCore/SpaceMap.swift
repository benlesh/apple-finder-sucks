// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import CoreGraphics
import Foundation

/// The map in the Disk Space window: every file and folder as a box, with its area in proportion to the space it takes,
/// and folders as frames around what is in them. This is the arithmetic; the window draws it.
public enum SpaceMap {
    /// What a box is, for its color.
    public enum Group: String, CaseIterable, Hashable, Sendable {
        case media, archives, apps, other
        public var title: String {
            switch self {
            case .media: "Photos, video and music"
            case .archives: "Archives and disk images"
            case .apps: "Apps"
            case .other: "Everything else"
            }
        }

        public static func of(name: String, kind: UsageEntry.Kind) -> Group {
            let ext = (name as NSString).pathExtension.lowercased()
            if kind == .package {
                if ext == "app" { return .apps }
                return ["photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "imovielibrary", "logicx", "band"].contains(ext) ? .media : .other
            }
            guard kind == .file else { return .other }
            switch FileKind.from(extension: ext) {
            case .image, .movie, .audio: return .media
            case .archive, .diskImage: return .archives
            default: return ["img", "pkg", "xip", "ipsw", "sparseimage", "vmdk", "vdi", "qcow2"].contains(ext) ? .archives : .other
            }
        }
    }

    public struct Tile: Hashable, Sendable, Identifiable {
        public enum Content: Hashable, Sendable {
            /// A file, a package, or a folder drawn whole.
            case item
            /// A folder with its contents drawn inside it.
            case frame
            /// What is too small to draw, all together: how many things.
            case smaller(Int)
        }
        /// The item. For the smaller things, the folder they are in.
        public var path: String, name: String
        public var kind: UsageEntry.Kind, content: Content, group: Group
        public var bytes: Int64, modified: Date
        public var rect: CGRect
        /// How many folders in from the folder showing, from 0.
        public var depth: Int
        public var id: String { if case .smaller = content { path + "/" } else { path } }
    }

    /// The room a folder's name takes at the top of its frame.
    public static let nameHeight: CGFloat = 17
    static let gap: CGFloat = 2, padding: CGFloat = 3
    /// Nothing smaller than this many square points gets a box of its own.
    static let smallest: CGFloat = 150
    static let deepest = 5

    /// The box at a point: the innermost one. Tiles list a folder before what is in it.
    public static func tile(at p: CGPoint, in tiles: [Tile]) -> Tile? { tiles.last { $0.rect.contains(p) } }

    /// Splits a rectangle into one piece per value, each with an area in proportion, keeping them as close to square as it can
    /// ("Squarified Treemaps", Bruls, Huizing and van Wijk). Values must be positive and biggest first.
    public static func split(_ values: [Double], in whole: CGRect) -> [CGRect] {
        let sum = values.reduce(0, +)
        guard sum > 0, whole.width > 0, whole.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(whole.width * whole.height) / sum
        var out: [CGRect] = [], left = whole, i = 0
        while i < values.count {
            let side = Double(min(left.width, left.height))
            guard side > 0 else { out.append(CGRect(origin: left.origin, size: .zero)); i += 1; continue }
            // A row goes along the shorter side, and takes values for as long as that makes its boxes squarer.
            let first = values[i] * scale
            var end = i + 1, area = first, worst = max(side * side / first, first / (side * side))
            while end < values.count {
                let a = values[end] * scale, s = area + a
                let next = max(side * side * first / (s * s), s * s / (side * side * a))
                if next > worst { break }
                area = s; worst = next; end += 1
            }
            let thick = area / side, across = left.width >= left.height
            var at = 0.0
            for v in values[i..<end] {
                let long = v * scale / thick
                out.append(across ? CGRect(x: Double(left.minX), y: Double(left.minY) + at, width: thick, height: long)
                                  : CGRect(x: Double(left.minX) + at, y: Double(left.minY), width: long, height: thick))
                at += long
            }
            if across { left = CGRect(x: left.minX + thick, y: left.minY, width: max(0, left.width - thick), height: left.height) }
            else { left = CGRect(x: left.minX, y: left.minY + thick, width: left.width, height: max(0, left.height - thick)) }
            i = end
        }
        return out
    }
}
