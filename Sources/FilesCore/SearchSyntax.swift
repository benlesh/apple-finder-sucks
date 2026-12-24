// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

// The one-line query language: `words "a phrase" -left-out key:value`.
// Reading never fails. Anything that isn't a known key with a value it understands is searched for as plain text.
// Writing puts keys in a fixed order and leaves defaults out, so the same search always becomes the same line.

extension SearchQuery {
    /// Something the parser read differently from how it looks, for underlining in the bar.
    public struct Note: Hashable, Sendable {
        public enum Problem: Hashable, Sendable {
            /// `kind:banana`: searched for as text.
            case unknownValue(SearchKey)
            /// `kind:` with nothing after it: left out.
            case missingValue(SearchKey)
            /// `-modified:today`: searched for as text, since there's no way to leave a date out.
            case cannotExclude(SearchKey)
            /// A second `in:`, `modified:`, `size:` or `sort:`: the last one counts.
            case repeated(SearchKey)
            /// A `"` with no closing one: read to the end of the line.
            case unclosedQuote
        }
        public var problem: Problem
        /// Where the token is in the text that was parsed.
        public var range: Range<String.Index>
    }

    /// Reads a query line. `currentFolder` is where a search with no `in:` looks; `home` is what `~` means.
    public static func parse(_ text: String, currentFolder: String, home: String, dates: DateReader = .standard,
                             now: Date = Date(), calendar: Calendar = .current) -> SearchQuery {
        parseWithNotes(text, currentFolder: currentFolder, home: home, dates: dates, now: now, calendar: calendar).query
    }

    public static func parseWithNotes(_ text: String, currentFolder: String, home: String, dates: DateReader = .standard,
                                      now: Date = Date(), calendar: Calendar = .current) -> (query: SearchQuery, notes: [Note]) {
        var q = SearchQuery(folder: currentFolder), notes: [Note] = [], seen: Set<SearchKey> = []
        var terms: [Term] = []
        for t in QueryToken.all(in: text) {
            if t.unclosed { notes.append(Note(problem: .unclosedQuote, range: t.range)) }
            guard let key = t.key else {
                if !t.value.isEmpty { terms.append(Term(t.value, excluded: t.excluded)) }
                continue
            }
            func literal(_ p: Note.Problem) { notes.append(Note(problem: p, range: t.range)); terms.append(Term(t.literal, excluded: t.excluded)) }
            if t.value.isEmpty, !t.quoted { notes.append(Note(problem: .missingValue(key), range: t.range)); continue }
            if t.excluded, !key.allowsExclusion { literal(.cannotExclude(key)); continue }
            if [.`in`, .modified, .size, .sort].contains(key), !seen.insert(key).inserted { notes.append(Note(problem: .repeated(key), range: t.range)) }
            switch key {
            case .`in`:
                let v = t.value.trimmingCharacters(in: .whitespaces)
                switch v.lowercased() {
                case "repo": q.scope = .repo; q.folder = currentFolder
                case "everywhere": q.scope = .everywhere; q.folder = currentFolder
                default:
                    guard let path = Self.path(t.quoted ? v : PathInput.unescape(v), home: home, current: currentFolder) else { literal(.unknownValue(key)); continue }
                    q.scope = .folder; q.folder = path
                }
            case .kind:
                guard let k = FileKind(queryName: t.value) else { literal(.unknownValue(key)); continue }
                if t.excluded { q.excludedKinds.insert(k) } else { q.kinds.insert(k) }
            case .ext:
                var e = t.value.lowercased().trimmingCharacters(in: .whitespaces)
                while e.hasPrefix(".") { e.removeFirst() }
                if e.hasPrefix("*.") { e.removeFirst(2) }
                guard !e.isEmpty, !e.contains("/") else { literal(.unknownValue(key)); continue }
                if t.excluded { q.excludedExtensions.insert(e) } else { q.extensions.insert(e) }
            case .modified:
                guard let d = DateFilter.parse(t.value, now: now, calendar: calendar, reader: dates) else { literal(.unknownValue(key)); continue }
                q.modified = d
            case .size:
                guard let s = SizeFilter.parse(t.value) else { literal(.unknownValue(key)); continue }
                q.size = s
            case .sort:
                guard let s = Sort(rawValue: t.value.lowercased()) else { literal(.unknownValue(key)); continue }
                q.sort = s
            case .name, .content, .regex:
                guard !t.value.isEmpty else { notes.append(Note(problem: .missingValue(key), range: t.range)); continue }
                terms.append(Term(t.value, field: key == .name ? .name : key == .content ? .content : .anywhere, excluded: t.excluded, isRegex: key == .regex))
            case .hidden, .`case`:
                guard let on = Self.yesNo(t.value) else { literal(.unknownValue(key)); continue }
                if key == .hidden { q.includeHidden = on } else { q.matchCase = on }
            }
        }
        q.terms = terms
        return (q, notes)
    }

    /// Writes the canonical line. A `currentFolder` that equals the query's folder leaves `in:` out, as the bar shows it.
    /// Pass nil for saved files and links, which have no current folder, so `in:` is always written. Paths under `home` start with `~`.
    public func formatted(home: String, currentFolder: String?) -> String {
        var out: [String] = []
        func put(_ key: SearchKey, _ value: String, excluded: Bool = false) { out.append((excluded ? "-" : "") + key.rawValue + ":" + Self.quoted(value)) }
        for t in terms where t.group == 0 { out.append((t.excluded ? "-" : "") + Self.quotedWord(t.text)) }
        switch scope {
        case .folder: if folder != currentFolder { put(.`in`, home.isEmpty || home == "/" ? folder : PathInput.abbreviate(folder, home: home)) }
        case .repo: put(.`in`, "repo")
        case .everywhere: put(.`in`, "everywhere")
        }
        for k in FileKind.allCases where kinds.contains(k) { put(.kind, k.queryName) }
        for k in FileKind.allCases where excludedKinds.contains(k) { put(.kind, k.queryName, excluded: true) }
        for e in extensions.sorted() { put(.ext, e) }
        for e in excludedExtensions.sorted() { put(.ext, e, excluded: true) }
        if let modified { put(.modified, modified.text) }
        if let size { put(.size, size.text) }
        for t in terms where t.group == 1 { put(.name, t.text, excluded: t.excluded) }
        for t in terms where t.group == 2 { put(.content, t.text, excluded: t.excluded) }
        if !includeHidden { put(.hidden, "no") }
        if matchCase { put(.`case`, "yes") }
        if let sort { put(.sort, sort.rawValue) }
        for t in terms where t.group == 3 { put(.regex, t.text, excluded: t.excluded) }
        return out.joined(separator: " ")
    }

    // MARK: Pieces

    static func path(_ raw: String, home: String, current: String) -> String? {
        guard !raw.isEmpty else { return nil }
        if raw.lowercased().hasPrefix("file://") { return PathInput.resolve(raw, home: home, current: current) }
        if raw == "~" { return PathInput.normalize(home) }
        if raw.hasPrefix("~/") { return PathInput.normalize(home + raw.dropFirst(1)) }
        if raw.hasPrefix("/") { return PathInput.normalize(raw) }
        return PathInput.normalize(current + "/" + raw)
    }

    static func yesNo(_ s: String) -> Bool? {
        switch s.lowercased() { case "yes", "y", "true", "on", "1": true; case "no", "n", "false", "off", "0": false; default: nil }
    }

    /// Quotes a value when it has spaces, quotes or backslashes in it, or is empty.
    static func quoted(_ s: String) -> String {
        s.isEmpty || s.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "\\" }) ? "\"" + escaped(s) + "\"" : s
    }
    /// A word also needs quotes when it would otherwise read as `-excluded` or as a `key:value`.
    static func quotedWord(_ s: String) -> String {
        let looksLikeKey = s.firstIndex(of: ":").map { SearchKey(named: s[..<$0]) != nil } ?? false
        return s.hasPrefix("-") || looksLikeKey ? "\"" + escaped(s) + "\"" : quoted(s)
    }
    /// Inside quotes, `\"` is a quote and `\\` a backslash. Other backslashes stay as they are, so regular expressions read naturally.
    private static func escaped(_ s: String) -> String {
        var out = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            if c == "\"" { out += "\\\"" }
            else if c == "\\", i + 1 == chars.count || chars[i + 1] == "\"" || chars[i + 1] == "\\" { out += "\\\\" }
            else { out.append(c) }
        }
        return out
    }
}

/// One piece of a query line: `word`, `"a phrase"`, `-word`, `key:value`, `key:"a value"`.
struct QueryToken {
    var range: Range<String.Index>
    var excluded = false
    var key: SearchKey?
    var value = ""
    var quoted = false
    var unclosed = false
    /// The token as typed, without the leading `-`, for when a qualifier is searched for as text.
    var literal = ""

    static func all(in s: String) -> [QueryToken] {
        var out: [QueryToken] = [], i = s.startIndex
        let end = s.endIndex
        func next(_ j: String.Index) -> String.Index { s.index(after: j) }
        while i < end {
            if s[i].isWhitespace { i = next(i); continue }
            var t = QueryToken(range: i..<i)
            let start = i
            if s[i] == "-", next(i) < end, !s[next(i)].isWhitespace { t.excluded = true; i = next(i) }
            let body = i
            var j = i
            while j < end, s[j].isLetter { j = next(j) }
            if j > i, j < end, s[j] == ":", let key = SearchKey(named: s[i..<j]) { t.key = key; i = next(j) }
            if i < end, s[i] == "\"" {
                t.quoted = true; i = next(i)
                var closed = false
                while i < end {
                    let c = s[i]
                    if c == "\\", next(i) < end, s[next(i)] == "\"" || s[next(i)] == "\\" { t.value.append(s[next(i)]); i = next(next(i)); continue }
                    i = next(i)
                    if c == "\"" { closed = true; break }
                    t.value.append(c)
                }
                t.unclosed = !closed
            }
            // A backslash keeps a space in the token, as in Terminal: `in:~/Client\ Work`.
            while i < end, !s[i].isWhitespace {
                if s[i] == "\\", next(i) < end, s[next(i)].isWhitespace { t.value.append(s[i]); i = next(i) }
                t.value.append(s[i]); i = next(i)
            }
            t.range = start..<i
            t.literal = t.key == nil ? t.value : String(s[body..<j]) + ":" + t.value
            out.append(t)
        }
        return out
    }
}

extension DateFilter {
    /// Reads `modified:` values: keywords, ages, ISO days, comparisons and ranges, then anything a `DateReader` understands.
    /// Words a person types are made canonical, so `"last week"` becomes `lastweek` and "Dec 1" becomes `>=2026-12-01`.
    public static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current, reader: DateReader = .standard) -> DateFilter? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let squashed = s.lowercased().filter { !" -_".contains($0) }
        if let k = DateKeyword(rawValue: squashed) { return .keyword(k) }
        if let dots = s.range(of: "..") {
            let a = s[..<dots.lowerBound].trimmingCharacters(in: .whitespaces), b = s[dots.upperBound...].trimmingCharacters(in: .whitespaces)
            let lo = Day(iso: a), hi = Day(iso: b)
            guard lo != nil || a == "*" || a.isEmpty, hi != nil || b == "*" || b.isEmpty, lo != nil || hi != nil else { return nil }
            if let lo, let hi, lo > hi { return nil }
            return .range(lo, hi)
        }
        let c = Comparison.allCases.first { s.hasPrefix($0.rawValue) }
        let rest = s.dropFirst(c?.rawValue.count ?? 0).trimmingCharacters(in: .whitespaces)
        if let d = Day(iso: rest) { return .day(c, d) }
        if let a = Self.age(rest) { return .age(c ?? .less, a.0, a.1) }
        guard c == nil, let found = reader.read(s, now) else { return nil }
        // Words such as "yesterday" in another language come back as a moment; make them a keyword when they are one.
        let first = Day(found.start, calendar: calendar)
        if found.duration > 86_400 {
            let last = Day(found.end.addingTimeInterval(-1), calendar: calendar)
            if last > first { return .range(first, last) }
        }
        if first == Day(now, calendar: calendar) { return .keyword(.today) }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), first == Day(y, calendar: calendar) { return .keyword(.yesterday) }
        return .day(.greaterOrEqual, first)
    }

    /// `7d`, `2 weeks`, `1y`.
    static func age(_ s: String) -> (Int, AgeUnit)? {
        let digits = s.prefix { $0.isASCII && $0.isNumber }
        // Capped so date arithmetic never overflows: 100,000 years is plenty.
        guard !digits.isEmpty, digits.count <= 6, let n = Int(digits), n > 0, n <= 100_000 else { return nil }
        let word = s.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).lowercased()
        guard let unit = AgeUnit.allCases.first(where: { $0.words.contains(word) }) else { return nil }
        return (n, unit)
    }
}

// MARK: Saving

/// Saved as the canonical line plus the folder it starts from, so the stored form is the same text people see.
/// Settings saved before the query language existed still load.
extension SearchQuery: Codable {
    private enum Keys: String, CodingKey {
        case query, folder
        case text, scope, target, age, kind, minimumSize, includeHidden, matchCase, regex
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(formatted(home: "", currentFolder: folder), forKey: .query)
        try c.encode(folder, forKey: .folder)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let line = try c.decodeIfPresent(String.self, forKey: .query) {
            self = Self.parse(line, currentFolder: try c.decode(String.self, forKey: .folder), home: "", dates: .none)
            return
        }
        // The fields one by one, as saved by 0.4 and earlier.
        self.init(folder: try c.decode(String.self, forKey: .scope))
        let text = (try c.decodeIfPresent(String.self, forKey: .text) ?? "").trimmingCharacters(in: .whitespaces)
        if try c.decodeIfPresent(Bool.self, forKey: .regex) ?? false {
            terms = text.isEmpty ? [] : [Term(text, isRegex: true)]
        } else {
            terms = text.split(separator: " ").map { Term(String($0)) }
        }
        if let t = try c.decodeIfPresent(String.self, forKey: .target).flatMap(Target.init(rawValue:)) { target = t }
        switch try c.decodeIfPresent(String.self, forKey: .age) {
        case "day": modified = .keyword(.today)
        case "week": modified = .age(.less, 7, .day)
        case "month": modified = .age(.less, 30, .day)
        case "year": modified = .age(.less, 1, .year)
        default: break
        }
        if let k = try c.decodeIfPresent(FileKind.self, forKey: .kind) { kinds = [k] }
        if let m = try c.decodeIfPresent(Int64.self, forKey: .minimumSize) { size = .compare(.greaterOrEqual, m) }
        includeHidden = try c.decodeIfPresent(Bool.self, forKey: .includeHidden) ?? true
        matchCase = try c.decodeIfPresent(Bool.self, forKey: .matchCase) ?? false
    }
}
