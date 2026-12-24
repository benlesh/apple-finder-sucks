// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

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

public extension SearchQuery {
    /// The words a name can match, for putting exact names first: not excluded, not regular expressions, not `content:` only.
    var nameWords: String { terms.filter { !$0.excluded && !$0.isRegex && $0.field != .content }.map(\.text).joined(separator: " ") }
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

public extension SearchHit {
    struct AgeGroup: Identifiable, Hashable, Sendable {
        public var title: String, hits: [SearchHit]
        public var id: String { title }
    }
    /// Hits that are already newest first, under Today, Yesterday and so on.
    static func byAge(_ hits: [SearchHit], _ sort: SearchQuery.Sort, now: Date = Date()) -> [AgeGroup] {
        var out: [AgeGroup] = []
        for h in hits {
            let t = Sorter.ageGroup(sort.date(of: h.item), now: now)
            if out.last?.title == t { out[out.count - 1].hits.append(h) } else { out.append(AgeGroup(title: t, hits: [h])) }
        }
        return out
    }
}

public struct SearchMatcher: Sendable {
    let query: SearchQuery
    /// The folder being searched, with `in:repo` and `in:everywhere` worked out.
    let root: String
    /// Words, phrases and `regex:` values: all in the name, or all in the contents.
    let anywhere: [NSRegularExpression]
    let names: [NSRegularExpression]
    let contents: [NSRegularExpression]
    /// Excluded ones. Nothing may match them.
    let notAnywhere: [NSRegularExpression]
    let notNames: [NSRegularExpression]
    let notContents: [NSRegularExpression]
    let from: Date?, to: Date?

    /// Throws when a `regex:` doesn't parse. `root` defaults to the query's, which looks at the disk for `in:repo`.
    public init(_ query: SearchQuery, root: String? = nil, now: Date = Date(), calendar: Calendar = .current) throws {
        self.query = query
        self.root = root ?? query.root
        let options: NSRegularExpression.Options = query.matchCase ? [] : [.caseInsensitive]
        func patterns(_ field: SearchQuery.Term.Field, excluded: Bool) throws -> [NSRegularExpression] {
            try query.terms.filter { $0.field == field && $0.excluded == excluded && !$0.text.isEmpty }.map {
                try NSRegularExpression(pattern: $0.isRegex ? $0.text : NSRegularExpression.escapedPattern(for: $0.text), options: options)
            }
        }
        anywhere = try patterns(.anywhere, excluded: false); notAnywhere = try patterns(.anywhere, excluded: true)
        names = try patterns(.name, excluded: false); notNames = try patterns(.name, excluded: true)
        contents = try patterns(.content, excluded: false); notContents = try patterns(.content, excluded: true)
        let bounds = query.modified?.bounds(now: now, calendar: calendar)
        from = bounds?.from; to = bounds?.to
    }

    /// Whether a file's text has to be read before its name alone can be called a match: something to look for, or leave out, inside it.
    public var needsTextForNames: Bool { !notAnywhere.isEmpty || !contents.isEmpty || !notContents.isEmpty }

    /// `text` is the file's text, or nil when it has none.
    public func match(_ item: FileItem, text: String?) -> SearchHit? {
        if !query.includeHidden, (root == "/" ? item.path[...] : item.path.dropFirst(root.count)).contains("/.") { return nil }
        if query.sort != nil {
            if item.isDirectory, !query.kinds.contains(.folder) { return nil }
            guard RecentRules.allows(item.path, under: root) else { return nil }
        }
        if !query.kinds.isEmpty, !query.kinds.contains(item.kind) { return nil }
        if query.excludedKinds.contains(item.kind) { return nil }
        if let size = query.size, !size.contains(item.size ?? 0) { return nil }
        if let from, item.modified < from { return nil }
        if let to, item.modified >= to { return nil }
        guard nameCouldMatch(item.name) else { return nil }
        if !contents.isEmpty { guard let text, matchesAll(contents, in: text) else { return nil } }
        if let text, matchesAny(notContents, in: text) || matchesAny(notAnywhere, in: text) { return nil }
        let inName = anywhere.isEmpty || matchesAll(anywhere, in: item.name)
        if contents.isEmpty, inName {
            if anywhere.isEmpty, names.isEmpty, !query.hasFilters { return nil }
            return SearchHit(item: item, place: .name, pieces: pieces(item.name, anywhere + names))
        }
        let lookFor = anywhere + contents
        guard let text, matchesAll(anywhere, in: text) else { return nil }
        // Show the line where the most of them match.
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let best = lines.max { hits(lookFor, in: $0) < hits(lookFor, in: $1) } ?? ""
        return SearchHit(item: item, place: .contents, pieces: pieces(String(best.prefix(220)), lookFor))
    }

    /// A quick check that needs only the name. False means the name can't be what matches.
    func couldMatch(name: String) -> Bool {
        nameCouldMatch(name) && contents.isEmpty && (anywhere.isEmpty || matchesAll(anywhere, in: name))
    }

    /// The parts of the query that only need the name: `name:`, `ext:`, and words left out.
    private func nameCouldMatch(_ name: String) -> Bool {
        if !query.extensions.isEmpty || !query.excludedExtensions.isEmpty {
            let lower = name.lowercased()
            if !query.extensions.isEmpty, !query.extensions.contains(where: { lower.hasSuffix("." + $0) }) { return false }
            if query.excludedExtensions.contains(where: { lower.hasSuffix("." + $0) }) { return false }
        }
        return matchesAll(names, in: name) && !matchesAny(notNames, in: name) && !matchesAny(notAnywhere, in: name)
    }

    private func found(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    private func matchesAll(_ patterns: [NSRegularExpression], in s: String) -> Bool { patterns.allSatisfy { found($0, s) } }
    private func matchesAny(_ patterns: [NSRegularExpression], in s: String) -> Bool { patterns.contains { found($0, s) } }
    private func hits(_ patterns: [NSRegularExpression], in s: String) -> Int { patterns.filter { found($0, s) }.count }

    /// Splits text so the parts that match any word, phrase or `name:`/`content:` value can be highlighted.
    func pieces(_ s: String) -> [SearchHit.Piece] { pieces(s, anywhere + names + contents) }

    private func pieces(_ s: String, _ patterns: [NSRegularExpression]) -> [SearchHit.Piece] {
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
