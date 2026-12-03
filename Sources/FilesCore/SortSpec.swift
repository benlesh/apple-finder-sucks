// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

public enum SortField: String, Codable, CaseIterable, Sendable {
    case name, modified, created, size, kind, fileExtension
    public var label: String {
        switch self {
        case .name: "Name"
        case .modified: "Date modified"
        case .created: "Date created"
        case .size: "Size"
        case .kind: "Kind"
        case .fileExtension: "Extension"
        }
    }
    /// Newest and largest first is what people expect; names run A to Z.
    public var startsAscending: Bool { !(self == .modified || self == .created || self == .size) }
    public func directionLabel(ascending: Bool) -> String {
        switch self {
        case .name, .kind, .fileExtension: ascending ? "A to Z" : "Z to A"
        case .modified, .created: ascending ? "Oldest first" : "Newest first"
        case .size: ascending ? "Smallest first" : "Largest first"
        }
    }
}

public struct SortLevel: Codable, Hashable, Sendable {
    public var field: SortField
    public var ascending: Bool
    public init(_ field: SortField, ascending: Bool? = nil) {
        self.field = field
        self.ascending = ascending ?? field.startsAscending
    }
}

public enum GroupField: String, Codable, CaseIterable, Sendable {
    case none, kind, modified
    public var label: String {
        switch self {
        case .none: "None"
        case .kind: "Kind"
        case .modified: "Date modified"
        }
    }
}

public struct SortSpec: Codable, Hashable, Sendable {
    public var levels: [SortLevel] = [SortLevel(.name)]
    public var group: GroupField = .none
    public var foldersFirst = false
    public var naturalNumbers = true
    public var folderSizes = true
    public var dotFilesLast = false
    public init() {}

    /// What a click on a column header does: flip it if it already leads, otherwise make it the first level.
    public mutating func clicked(_ field: SortField) {
        if levels.first?.field == field {
            levels[0].ascending.toggle()
        } else {
            levels = [SortLevel(field)]
        }
    }
}

public struct FileSection: Identifiable, Hashable, Sendable {
    public var title: String?
    public var items: [FileItem]
    public var id: String { title ?? "" }
    public init(title: String?, items: [FileItem]) { self.title = title; self.items = items }
}

public enum Sorter {
    /// Case-folded name. With `natural`, digit runs are length-prefixed so "file 2" sorts before "file 10".
    static func nameKey(_ s: String, natural: Bool) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard natural, folded.utf8.contains(where: { $0 >= 48 && $0 <= 57 }) else { return folded }
        var out: [UInt8] = []
        out.reserveCapacity(folded.utf8.count + 8)
        var digits: [UInt8] = []
        func flush() {
            guard !digits.isEmpty else { return }
            let trimmed = digits.drop { $0 == 48 }
            let count = trimmed.count
            // Fixed-width length then the digits: compares as a number of any length.
            out.append(48 + UInt8(min(count, 99) / 10)); out.append(48 + UInt8(min(count, 99) % 10))
            out.append(contentsOf: trimmed)
            digits.removeAll(keepingCapacity: true)
        }
        for b in folded.utf8 {
            if b >= 48 && b <= 57 { digits.append(b) } else { flush(); out.append(b) }
        }
        flush()
        return String(decoding: out, as: UTF8.self)
    }

    private struct Keyed { var item: FileItem; var name: String; var kind: String; var ext: String; var size: Int64 }

    public static func arrange(_ items: [FileItem], spec: SortSpec, now: Date = Date()) -> [FileSection] {
        let fields = Set(spec.levels.map(\.field))
        var keyed = items.map { item in
            Keyed(item: item,
                  name: nameKey(item.name, natural: spec.naturalNumbers),
                  kind: fields.contains(.kind) ? item.kindName : "",
                  ext: fields.contains(.fileExtension) ? item.fileExtension.lowercased() : "",
                  // Unknown sizes, and folders when their sizes are off, sort as smallest.
                  size: item.isDirectory && !spec.folderSizes ? -1 : (item.size ?? -1))
        }
        keyed.sort { a, b in
            if spec.foldersFirst, a.item.isDirectory != b.item.isDirectory { return a.item.isDirectory }
            if spec.dotFilesLast, a.item.isHidden != b.item.isHidden { return b.item.isHidden }
            for level in spec.levels {
                let order: ComparisonResult
                switch level.field {
                case .name: order = cmp(a.name, b.name)
                case .modified: order = cmp(a.item.modified, b.item.modified)
                case .created: order = cmp(a.item.created, b.item.created)
                case .size: order = cmp(a.size, b.size)
                case .kind: order = cmp(a.kind, b.kind)
                case .fileExtension: order = cmp(a.ext, b.ext)
                }
                if order != .orderedSame { return (order == .orderedAscending) == level.ascending }
            }
            // Always finish with the name, then the exact path, so the order never jumps around.
            if a.name != b.name { return a.name < b.name }
            return a.item.path < b.item.path
        }
        let sorted = keyed.map(\.item)
        guard spec.group != .none else { return [FileSection(title: nil, items: sorted)] }

        var order: [String] = [], groups: [String: [FileItem]] = [:]
        for item in sorted {
            let key = spec.group == .kind ? item.kind.groupName : ageGroup(item.modified, now: now)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        let preferred = spec.group == .kind
            ? ["Folders", "Images", "Movies", "Audio", "Documents", "Code", "Archives and disk images", "Other"]
            : ["Today", "Yesterday", "Previous 7 days", "Previous 30 days", "Earlier this year", "Older"]
        return preferred.compactMap { key in groups[key].map { FileSection(title: key, items: $0) } }
    }

    private static func cmp<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (b < a ? .orderedDescending : .orderedSame)
    }

    static func ageGroup(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) || date > now { return "Today" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Yesterday" }
        if days <= 7 { return "Previous 7 days" }
        if days <= 30 { return "Previous 30 days" }
        return cal.component(.year, from: date) == cal.component(.year, from: now) ? "Earlier this year" : "Older"
    }
}
