// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

public struct SearchQuery: Codable, Hashable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable {
        case both, names, contents
        public var label: String { switch self { case .both: "Names and contents"; case .names: "Names only"; case .contents: "Contents only" } }
    }
    public enum Age: String, Codable, CaseIterable, Sendable {
        case any, day, week, month, year
        public var label: String { switch self { case .any: "Any time"; case .day: "Today"; case .week: "Last 7 days"; case .month: "Last 30 days"; case .year: "Last 12 months" } }
        public var days: Int? { switch self { case .any: nil; case .day: 1; case .week: 7; case .month: 30; case .year: 365 } }
    }
    public var text = ""
    public var scope: String
    public var target: Target = .both
    public var age: Age = .any
    public var kind: FileKind?
    public var minimumSize: Int64?
    public var includeHidden = true
    public var matchCase = false
    public var regex = false
    public init(scope: String) { self.scope = scope }

    public var hasFilters: Bool { age != .any || kind != nil || minimumSize != nil }
    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && !hasFilters }
}

public struct SearchHit: Identifiable, Hashable, Sendable {
    public enum Place: Hashable, Sendable { case name, contents }
    public var item: FileItem
    public var place: Place
    /// The name, or the line that matched, split so matched parts can be highlighted.
    public var pieces: [Piece]
    public var id: String { item.path }
    public struct Piece: Hashable, Sendable {
        public var text: String; public var matched: Bool
        public init(_ text: String, matched: Bool) { self.text = text; self.matched = matched }
    }
}

public extension SearchHit {
    /// Name matches first, best first: an exact name (folders before files), then names that start with the words, then the rest.
    /// Matches inside files come after. Otherwise hits keep the order they were found in.
    /// `words` is what the names are searched for.
    static func ranked(_ hits: [SearchHit], words: String) -> [SearchHit] {
        let w = words.trimmingCharacters(in: .whitespaces).lowercased()
        func rank(_ h: SearchHit) -> Int {
            guard h.place == .name else { return 4 }
            guard !w.isEmpty else { return 3 }
            let name = h.item.name.lowercased(), base = (name as NSString).deletingPathExtension
            if name == w || base == w { return h.item.isDirectory ? 0 : 1 }
            return name.hasPrefix(w) ? 2 : 3
        }
        return hits.enumerated().map { (rank($1), $0, $1) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}

public struct SearchMatcher: Sendable {
    let query: SearchQuery
    let patterns: [NSRegularExpression]
    let cutoff: Date?

    /// Throws when the query is a regular expression that does not parse.
    public init(_ query: SearchQuery, now: Date = Date()) throws {
        self.query = query
        let options: NSRegularExpression.Options = query.matchCase ? [] : [.caseInsensitive]
        let text = query.text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { patterns = [] }
        else if query.regex { patterns = [try NSRegularExpression(pattern: text, options: options)] }
        else {
            patterns = try text.split(separator: " ").map {
                try NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: String($0)), options: options)
            }
        }
        cutoff = query.age.days.map { now.addingTimeInterval(-Double($0) * 86400) }
    }

    public func match(_ item: FileItem, text: String?) -> SearchHit? {
        if !query.includeHidden, item.path.dropFirst(query.scope.count).contains("/.") { return nil }
        if let kind = query.kind, item.kind != kind { return nil }
        if let min = query.minimumSize, (item.size ?? 0) < min { return nil }
        if let cutoff, item.modified < cutoff { return nil }
        if patterns.isEmpty { return query.hasFilters ? SearchHit(item: item, place: .name, pieces: [.init(item.name, matched: false)]) : nil }
        if query.target != .contents, all(in: item.name) { return SearchHit(item: item, place: .name, pieces: pieces(item.name)) }
        if query.target != .names, let text, all(in: text) {
            // Show the line where the most words match.
            let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let best = lines.max { hits(in: $0) < hits(in: $1) } ?? ""
            return SearchHit(item: item, place: .contents, pieces: pieces(String(best.prefix(220))))
        }
        return nil
    }

    /// A quick check that needs only the name. False means the name can't be what matches.
    func couldMatch(name: String) -> Bool { patterns.isEmpty || (query.target != .contents && all(in: name)) }

    private func found(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    private func all(in s: String) -> Bool { patterns.allSatisfy { found($0, s) } }
    private func hits(in s: String) -> Int { patterns.filter { found($0, s) }.count }

    func pieces(_ s: String) -> [SearchHit.Piece] {
        let ns = s as NSString
        var marks = IndexSet()
        for re in patterns {
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) where m.range.length > 0 {
                marks.insert(integersIn: m.range.location..<(m.range.location + m.range.length))
            }
        }
        var out: [SearchHit.Piece] = [], at = 0
        for r in marks.rangeView {
            if r.lowerBound > at { out.append(.init(ns.substring(with: NSRange(location: at, length: r.lowerBound - at)), matched: false)) }
            out.append(.init(ns.substring(with: NSRange(location: r.lowerBound, length: r.count)), matched: true))
            at = r.upperBound
        }
        if at < ns.length { out.append(.init(ns.substring(from: at), matched: false)) }
        return out
    }
}
