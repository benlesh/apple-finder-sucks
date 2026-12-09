// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// The text rules of the bar that takes both paths and searches.
public enum Omnibox {
    public enum Intent: Hashable, Sendable { case path, search }

    /// Anything that looks like a path is a path. Anything else is a search.
    /// A path starts with `/`, `~`, `./`, `../` or `file://`, or is wrapped in quotes. `?` in front forces a search.
    public static func intent(_ raw: String) -> Intent {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("?") { return .search }
        if s.hasPrefix("/") || s == "~" || s.hasPrefix("~/") || s == "." || s == ".." || s.hasPrefix("./") || s.hasPrefix("../") || s.lowercased().hasPrefix("file://") { return .path }
        if s.count >= 2, let f = s.first, f == s.last, f == "\"" || f == "'", !hasQualifier(s) { return .path }
        return .search
    }

    /// The search as it will run: without a leading `?`.
    public static func searchText(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("?") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return s
    }

    // MARK: Qualifiers

    /// Every key the query language knows, with its aliases.
    public static let keys: [String: String] = [
        "in": "in", "kind": "kind", "type": "kind", "ext": "ext", "modified": "modified", "size": "size",
        "name": "name", "content": "content", "hidden": "hidden", "case": "case", "regex": "regex",
    ]

    public struct Token: Hashable, Sendable {
        /// Where it is in the text, by character offset.
        public var start: Int, end: Int
        public var text: String
        /// The qualifier's key, lowercased and without a leading `-`. nil for a plain word.
        public var key: String?
        public var value: String
    }

    /// Splits on spaces that are not inside quotes.
    public static func tokens(_ s: String) -> [Token] {
        var out: [Token] = [], current = "", start = 0, quote: Character?
        func flush(_ at: Int) {
            if !current.isEmpty { out.append(token(current, start: start, end: at)) }
            current = ""
        }
        for (i, c) in s.enumerated() {
            if let q = quote { current.append(c); if c == q { quote = nil }; continue }
            if c == " " { flush(i); continue }
            if current.isEmpty { start = i }
            if c == "\"" { quote = c }
            current.append(c)
        }
        flush(s.count)
        return out
    }

    private static func token(_ t: String, start: Int, end: Int) -> Token {
        guard let colon = t.firstIndex(of: ":") else { return Token(start: start, end: end, text: t, key: nil, value: t) }
        var k = t[..<colon].lowercased()
        if k.hasPrefix("-") { k.removeFirst() }
        guard keys[k] != nil else { return Token(start: start, end: end, text: t, key: nil, value: t) }
        return Token(start: start, end: end, text: t, key: k, value: String(t[t.index(after: colon)...]))
    }

    public static func hasQualifier(_ s: String) -> Bool { tokens(s).contains { $0.key != nil } }

    /// The text with its `in:` replaced, for ⌥Return (everywhere) and ⇧⌘Return (the repository).
    public static func widen(_ raw: String, to scope: String) -> String {
        let s = searchText(raw)
        let kept = tokens(s).filter { $0.key != "in" }.map(\.text)
        return (kept + ["in:" + scope]).joined(separator: " ")
    }

    /// How to write a folder as the value of `in:`.
    public static func inValue(_ path: String, home: String) -> String {
        let p = PathInput.abbreviate(path, home: home)
        return p.contains(" ") || p.contains("\"") ? "\"" + p.replacingOccurrences(of: "\"", with: "") + "\"" : p
    }

    // MARK: Completing values

    public struct Completion: Hashable, Sendable {
        /// The whole text of the bar once it is taken.
        public var text: String
        public var title: String, detail: String
        public init(text: String, title: String, detail: String) { self.text = text; self.title = title; self.detail = detail }
    }

    /// The qualifier being typed at the end of the text, if there is one and nothing follows it.
    public static func typingQualifier(_ s: String) -> Token? {
        guard !s.hasSuffix(" ") || openQuote(s), let t = tokens(s).last, t.key != nil else { return nil }
        return t
    }
    private static func openQuote(_ s: String) -> Bool { s.filter { $0 == "\"" }.count % 2 == 1 }

    /// The text with the last token swapped for `key:value`.
    public static func replacingLast(_ s: String, _ t: Token, with value: String, end: String = " ") -> String {
        let keyPart = t.text.prefix { $0 != ":" }
        return String(s.prefix(t.start)) + keyPart + ":" + value + end
    }

    /// Values for the qualifier being typed: kinds, sizes, yes or no, and dates with the range each one covers.
    /// Folders for `in:` come from the disk, so the caller adds those.
    public static func valueCompletions(_ s: String, home: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> [Completion] {
        guard let t = typingQualifier(s), let key = t.key.flatMap({ keys[$0] }) else { return [] }
        let partial = t.value.lowercased(), keyPart = String(t.text.prefix { $0 != ":" })
        func list(_ values: [(String, String)]) -> [Completion] {
            values.filter { partial.isEmpty || ($0.0.lowercased().hasPrefix(partial) && $0.0.lowercased() != partial) }
                .map { Completion(text: replacingLast(s, t, with: $0.0), title: keyPart + ":" + $0.0, detail: $0.1) }
        }
        switch key {
        case "kind": return list(FileKind.allCases.filter { $0 != .other }.map { ($0.rawValue.lowercased(), kindLabel($0)) })
        case "size":
            // `size:1` finds >1MB and >100MB too, so the > can be left for the bar to add.
            let bare = String(partial.drop { "<>=".contains($0) })
            return [">1MB", ">10MB", ">100MB", ">1GB", "<1MB"]
                .filter { v in partial.isEmpty || (v.lowercased().hasPrefix(partial) || (partial.first?.isNumber == true && v.dropFirst().lowercased().hasPrefix(bare))) && v.lowercased() != partial }
                .map { Completion(text: replacingLast(s, t, with: $0), title: keyPart + ":" + $0, detail: ($0.hasPrefix(">") ? "Over " : "Under ") + $0.dropFirst()) }
        case "hidden", "case", "regex": return list([("yes", "On"), ("no", "Off")])
        case "in": return list([(".", "This folder"), ("repo", "The Git repository this folder is in"), ("everywhere", "The whole disk"), ("~", "Your home folder")])
        case "modified": return dates(s, t, now: now, calendar: calendar, locale: locale)
        default: return []
        }
    }

    static func kindLabel(_ k: FileKind) -> String {
        switch k {
        case .folder: "Folders"; case .image: "Images"; case .movie: "Movies"; case .audio: "Audio"; case .pdf: "PDFs"; case .document: "Documents"; case .spreadsheet: "Spreadsheets"
        case .code: "Code"; case .model: "3D models"; case .archive: "Archives"; case .diskImage: "Disk images"; case .other: "Other"
        }
    }

    // MARK: Dates

    /// The date words a saved search keeps. Each one is worked out again on every run.
    public enum DateWord: String, CaseIterable, Sendable {
        case today, yesterday, thisweek, lastweek, thismonth, thisyear

        /// The parts a person might start typing: `y` finds yesterday and this year.
        var parts: [String] {
            switch self {
            case .today: ["today"]; case .yesterday: ["yesterday"]
            case .thisweek: ["this", "week"]; case .lastweek: ["last", "week"]; case .thismonth: ["this", "month"]; case .thisyear: ["this", "year"]
            }
        }
        public func matches(_ partial: String) -> Bool {
            let p = partial.lowercased().replacingOccurrences(of: " ", with: "")
            return p.isEmpty || rawValue.hasPrefix(p) || parts.contains { $0.hasPrefix(p) }
        }
        /// From the start of the first day to the end of the last, in the person's calendar.
        public func range(now: Date, calendar: Calendar) -> DateInterval {
            func span(_ c: Calendar.Component, back: Int = 0) -> DateInterval {
                let at = calendar.date(byAdding: c, value: -back, to: now) ?? now
                return calendar.dateInterval(of: c, for: at) ?? DateInterval(start: at, duration: 0)
            }
            switch self {
            case .today: return span(.day)
            case .yesterday: return span(.day, back: 1)
            case .thisweek: return span(.weekOfYear)
            case .lastweek: return span(.weekOfYear, back: 1)
            case .thismonth: return span(.month)
            case .thisyear: return span(.year)
            }
        }
    }

    static func dates(_ s: String, _ t: Token, now: Date, calendar: Calendar, locale: Locale) -> [Completion] {
        var partial = t.value
        let comparator = partial.prefix { "<>=".contains($0) }
        partial = String(partial.dropFirst(comparator.count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let key = String(t.text.prefix { $0 != ":" })
        func day(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)) }
        func describe(_ r: DateInterval) -> String {
            let last = r.end.addingTimeInterval(-1)
            return calendar.isDate(r.start, inSameDayAs: last) ? day(r.start) : "\(day(r.start)) \u{2013} \(day(last))"
        }
        func word(_ w: DateWord) -> Completion { Completion(text: replacingLast(s, t, with: w.rawValue), title: "\(key):\(w.rawValue)", detail: describe(w.range(now: now, calendar: calendar))) }
        func age(_ n: Int) -> Completion {
            let since = calendar.date(byAdding: .day, value: -n, to: now) ?? now
            return Completion(text: replacingLast(s, t, with: "<\(n)d"), title: "\(key):<\(n)d", detail: "Since \(day(since))")
        }
        if comparator.isEmpty, partial.isEmpty { return DateWord.allCases.map(word) + [age(7), age(30)] }
        if !comparator.isEmpty, partial.isEmpty || partial.first?.isNumber == true {
            let n = Int(partial.prefix { $0.isNumber })
            return [7, 30, 90, 365].filter { n == nil || String($0).hasPrefix(String(n!)) }.map(age)
        }
        if comparator.isEmpty, t.value.first != "\"" {
            let words = DateWord.allCases.filter { $0.matches(partial) && $0.rawValue != partial.lowercased() }
            if !words.isEmpty { return words.map(word) }
        }
        // Anything else is read in the person's language: modified:"last tuesday", modified:"1 dec".
        if let d = detectDate(partial, now: now) {
            let start = calendar.startOfDay(for: d)
            return [Completion(text: replacingLast(s, t, with: ">=" + iso(start, calendar: calendar)), title: "\(key):>=\(iso(start, calendar: calendar))", detail: "Since \(day(start))")]
        }
        // Nothing understood: offer the words instead of failing quietly.
        return DateWord.allCases.map(word)
    }

    /// A date written in words, in any language NSDataDetector reads. nil when there is none.
    public static func detectDate(_ text: String, now: Date = Date()) -> Date? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard s.count >= 3, let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        return d.firstMatch(in: s, options: [], range: NSRange(s.startIndex..., in: s))?.date
    }

    public static func iso(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Places

    /// How well typed text matches a folder's name. Higher is better, nil is no match.
    /// Whole name, then start of the name, then the first letters of its words (`afs` for apple-finder-sucks),
    /// then the start of a word, then anywhere, then the letters in order (`dl` for Downloads).
    public static func fuzzyScore(_ typed: String, name: String) -> Int? {
        let q = typed.lowercased(), n = name.lowercased()
        guard !q.isEmpty, !n.isEmpty else { return nil }
        if n == q { return 1000 }
        if n.hasPrefix(q) { return 900 - min(n.count, 99) }
        let words = Self.words(name).map { $0.lowercased() }
        if words.count > 1, String(words.compactMap(\.first)).hasPrefix(q) { return 700 }
        if words.contains(where: { $0.hasPrefix(q) }) { return 600 - min(n.count, 99) }
        if n.contains(q) { return 500 - min(n.count, 99) }
        var gaps = 0, at = n.startIndex
        for c in q {
            guard let found = n[at...].firstIndex(of: c) else { return nil }
            gaps += n.distance(from: at, to: found)
            at = n.index(after: found)
        }
        return max(1, 300 - gaps * 5 - min(n.count, 99))
    }

    /// `apple-finder-sucks`, `AppleFinder` and `apple_finder` are all two or three words.
    static func words(_ s: String) -> [String] {
        var out: [String] = [], w = ""
        var lastLower = false
        for c in s {
            if !(c.isLetter || c.isNumber) { if !w.isEmpty { out.append(w) }; w = ""; lastLower = false; continue }
            if c.isUppercase, lastLower, !w.isEmpty { out.append(w); w = "" }
            w.append(c); lastLower = c.isLowercase
        }
        if !w.isEmpty { out.append(w) }
        return out
    }
}
