// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// One search. Its canonical form is a single line of text (`formatted(home:currentFolder:)`), which
/// `parse(_:currentFolder:home:)` reads back: `invoice -draft kind:pdf modified:<30d in:~/Documents`.
/// The line is the contract for saved searches and links. The fields here are what the app works with.
public struct SearchQuery: Hashable, Sendable {
    /// Where to look, relative to `folder`.
    public enum Scope: String, Hashable, Sendable, CaseIterable {
        /// `folder` itself. Written as `in:<path>`, or left out when it is the current folder.
        case folder
        /// The nearest Git repository at or above `folder` (`in:repo`), or `folder` when there is none.
        case repo
        /// The whole disk (`in:everywhere`).
        case everywhere
    }

    /// A word, a "phrase", or a `name:`, `content:` or `regex:` value. Excluded terms start with `-`.
    public struct Term: Hashable, Sendable {
        public enum Field: String, Hashable, Sendable { case anywhere, name, content }
        public var text: String
        /// Where it has to match. Words match when every one of them is in the name, or every one is in the contents.
        public var field: Field
        /// `-word`: nothing may match it.
        public var excluded: Bool
        /// `regex:`. Matches in the name or the contents, like a word.
        public var isRegex: Bool
        public init(_ text: String, field: Field = .anywhere, excluded: Bool = false, isRegex: Bool = false) {
            self.text = text; self.field = isRegex ? .anywhere : field; self.excluded = excluded; self.isRegex = isRegex
        }
        /// The order the formatter writes groups in: words, then `name:`, `content:`, `regex:`.
        var group: Int { isRegex ? 3 : field == .anywhere ? 0 : field == .name ? 1 : 2 }
    }

    /// `sort:`. Newest files first, instead of the best matches.
    public enum Sort: String, Hashable, Codable, Sendable, CaseIterable {
        case modified, created
        public func date(of i: FileItem) -> Date { self == .modified ? i.modified : i.created }
        public var label: String { self == .modified ? "Recently modified" : "Recently created" }
    }

    /// The folder the search starts from: the current folder when it was typed, or the `in:` path. Always absolute.
    public var folder: String
    public var scope: Scope = .folder
    /// Kept in the order the formatter writes them, so a query equals itself after a trip through text.
    public var terms: [Term] = [] {
        didSet { let sorted = Self.ordered(terms); if sorted != terms { terms = sorted } }
    }
    /// Any of these kinds. Empty means every kind.
    public var kinds: Set<FileKind> = []
    public var excludedKinds: Set<FileKind> = []
    /// Name endings without the dot, lowercased: `swift`, `tar.gz`. Any of them.
    public var extensions: Set<String> = []
    public var excludedExtensions: Set<String> = []
    public var modified: DateFilter?
    public var size: SizeFilter?
    /// `hidden:no` skips dot files and dot folders.
    public var includeHidden = true
    /// `case:yes`.
    public var matchCase = false
    /// Lists the newest files first. Folders are left out unless `kind:folder` asks for them, and so are caches (`RecentRules`).
    public var sort: Sort?

    public init(folder: String) { self.folder = folder }

    static func ordered(_ terms: [Term]) -> [Term] {
        terms.enumerated().sorted { ($0.element.group, $0.offset) < ($1.element.group, $1.offset) }.map(\.element)
    }

    /// Anything besides words to find: kinds, endings, dates, sizes, the newest files, or something to leave out.
    public var hasFilters: Bool {
        !kinds.isEmpty || !excludedKinds.isEmpty || !extensions.isEmpty || !excludedExtensions.isEmpty
            || modified != nil || size != nil || sort != nil || terms.contains { $0.excluded }
    }
    public var isEmpty: Bool { !terms.contains { !$0.excluded } && !hasFilters }
    /// The newest files of a whole home folder, which the app keeps ready. Kinds, dates and sizes can narrow them down.
    public func isRecents(home: String) -> Bool { sort != nil && scope == .folder && folder == home && terms.isEmpty && !kinds.contains(.folder) }
    /// Whether any part of it has to look inside files.
    public var needsContents: Bool { terms.contains { $0.field != .name } }

    /// The folder to search, with `in:repo` and `in:everywhere` worked out. Looks at the disk for `in:repo`.
    public var root: String {
        switch scope {
        case .folder: folder
        case .everywhere: "/"
        case .repo: GitReader.repository(containing: folder)?.root ?? folder
        }
    }

    // MARK: Shortcuts for the search tab's chips

    public enum Target: String, CaseIterable, Sendable {
        case both, names, contents
        public var label: String { switch self { case .both: "Names and contents"; case .names: "Names only"; case .contents: "Contents only" } }
    }
    /// Where the words match. Setting it moves every word, phrase and `name:`/`content:` value there.
    public var target: Target {
        get {
            let fields = Set(terms.filter { !$0.isRegex }.map(\.field))
            return fields == [.name] ? .names : fields == [.content] ? .contents : .both
        }
        set {
            let field: Term.Field = switch newValue { case .both: .anywhere; case .names: .name; case .contents: .content }
            terms = terms.map { var t = $0; if !t.isRegex { t.field = field }; return t }
        }
    }
    /// Whether the words are regular expressions. Turning it on makes every word a `regex:`, and off makes them words again.
    public var regex: Bool {
        get { terms.contains { $0.isRegex } }
        set { terms = terms.map { var t = $0; if newValue, t.field == .anywhere { t.isRegex = true } else if !newValue { t.isRegex = false }; return t } }
    }
}

// MARK: Keys

/// The qualifier keys, in the order the formatter writes them.
public enum SearchKey: String, CaseIterable, Sendable {
    case `in`, kind, ext, modified, size, name, content, hidden, `case`, sort, regex

    /// Other spellings that mean the same key.
    public var aliases: [String] {
        switch self { case .kind: ["type"]; case .ext: ["extension"]; case .content: ["contents"]; default: [] }
    }
    /// Keys case-insensitively, aliases included. Nil means the text is a plain word.
    public init?(named s: some StringProtocol) {
        let l = s.lowercased()
        guard let k = Self.allCases.first(where: { $0.rawValue == l || $0.aliases.contains(l) }) else { return nil }
        self = k
    }
    /// Whether `-key:value` means something.
    public var allowsExclusion: Bool { [.kind, .ext, .name, .content, .regex].contains(self) }
    /// Values to offer while someone types `key:`.
    public var valueSuggestions: [String] {
        switch self {
        case .`in`: ["repo", "everywhere", "~", "."]
        case .kind: FileKind.allCases.filter { $0 != .other }.map(\.queryName)
        case .modified: DateKeyword.allCases.map(\.rawValue) + ["<7d", "<30d", "<1y"]
        case .size: [">1MB", ">10MB", ">100MB", ">1GB", "<1KB"]
        case .hidden, .`case`: ["yes", "no"]
        case .sort: SearchQuery.Sort.allCases.map(\.rawValue)
        case .ext, .name, .content, .regex: []
        }
    }
}

extension FileKind {
    /// How the query line spells it: `kind:diskimage`.
    public var queryName: String { rawValue.lowercased() }
    /// Reads `kind:` values, with a few everyday words for them.
    public init?(queryName s: some StringProtocol) {
        let l = s.lowercased()
        if let k = Self.allCases.first(where: { $0.queryName == l }) { self = k; return }
        switch l {
        case "folders", "dir", "directory", "directories": self = .folder
        case "images", "picture", "pictures", "photo", "photos": self = .image
        case "movies", "video", "videos": self = .movie
        case "music", "sound", "sounds": self = .audio
        case "pdfs": self = .pdf
        case "documents", "doc", "docs", "text": self = .document
        case "spreadsheets", "sheet", "sheets": self = .spreadsheet
        case "source": self = .code
        case "models", "3d": self = .model
        case "archives", "zip": self = .archive
        case "dmg", "disk", "diskimages": self = .diskImage
        default: return nil
        }
    }
}

// MARK: Dates

public enum Comparison: String, Hashable, Sendable, CaseIterable {
    // Two-character ones first, so they are tried first.
    case lessOrEqual = "<=", greaterOrEqual = ">=", less = "<", greater = ">"
}

/// A calendar day, as `2026-12-01`, in the calendar the search runs with.
public struct Day: Hashable, Comparable, Sendable, CustomStringConvertible {
    public var year: Int, month: Int, day: Int
    public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }
    /// Only `YYYY-MM-DD` with a real date.
    public init?(iso s: some StringProtocol) {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var g = Calendar(identifier: .gregorian); g.timeZone = TimeZone(identifier: "UTC") ?? g.timeZone
        guard DateComponents(calendar: g, year: y, month: m, day: d).isValidDate else { return nil }
        self.init(year: y, month: m, day: d)
    }
    public var description: String {
        func pad(_ n: Int, _ w: Int) -> String { let s = String(n); return String(repeating: "0", count: max(0, w - s.count)) + s }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
    }
    public func start(_ calendar: Calendar) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast }
    public func end(_ calendar: Calendar) -> Date { calendar.date(byAdding: .day, value: 1, to: start(calendar)) ?? .distantFuture }
    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

/// The date words a saved query may use. They are worked out again every time the search runs.
public enum DateKeyword: String, CaseIterable, Sendable {
    case today, yesterday, thisweek, lastweek, thismonth, thisyear

    public var label: String {
        switch self { case .today: "Today"; case .yesterday: "Yesterday"; case .thisweek: "This week"; case .lastweek: "Last week"; case .thismonth: "This month"; case .thisyear: "This year" }
    }
    /// The days it covers, from the start of the first to the start of the day after the last.
    public func interval(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        func of(_ unit: Calendar.Component, _ date: Date) -> DateInterval { calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0) }
        switch self {
        case .today: return of(.day, now)
        case .yesterday: return of(.day, calendar.date(byAdding: .day, value: -1, to: now) ?? now)
        case .thisweek: return of(.weekOfYear, now)
        case .lastweek: return of(.weekOfYear, calendar.date(byAdding: .weekOfYear, value: -1, to: now) ?? now)
        case .thismonth: return of(.month, now)
        case .thisyear: return of(.year, now)
        }
    }
}

public enum AgeUnit: String, Hashable, Sendable, CaseIterable {
    case hour = "h", day = "d", week = "w", month = "m", year = "y"
    var component: Calendar.Component { switch self { case .hour: .hour; case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year } }
    var words: [String] {
        switch self {
        case .hour: ["h", "hr", "hrs", "hour", "hours"]
        case .day: ["d", "day", "days"]
        case .week: ["w", "wk", "wks", "week", "weeks"]
        case .month: ["m", "mo", "mon", "month", "months"]
        case .year: ["y", "yr", "yrs", "year", "years"]
        }
    }
    var name: String { switch self { case .hour: "hour"; case .day: "day"; case .week: "week"; case .month: "month"; case .year: "year" } }
}

/// What `modified:` holds.
public enum DateFilter: Hashable, Sendable {
    /// `today`, `lastweek` and the rest.
    case keyword(DateKeyword)
    /// `<7d` is newer than seven days, `>2w` older than two weeks.
    case age(Comparison, Int, AgeUnit)
    /// `2026-12-01` is that day, `>=2026-12-01` since it, `<2026-12-01` before it.
    case day(Comparison?, Day)
    /// `2026-11-01..2026-11-30`, with `*` for an open end. Both days are included.
    case range(Day?, Day?)

    /// From (included) and to (left out). Nil means open.
    public func bounds(now: Date = Date(), calendar: Calendar = .current) -> (from: Date?, to: Date?) {
        switch self {
        case .keyword(let k): let i = k.interval(now: now, calendar: calendar); return (i.start, i.end)
        case .age(let c, let n, let u):
            let cutoff = calendar.date(byAdding: u.component, value: -n, to: now) ?? now
            return c == .less || c == .lessOrEqual ? (cutoff, nil) : (nil, cutoff)
        case .day(let c, let d):
            switch c {
            case nil: return (d.start(calendar), d.end(calendar))
            case .less: return (nil, d.start(calendar))
            case .lessOrEqual: return (nil, d.end(calendar))
            case .greater: return (d.end(calendar), nil)
            case .greaterOrEqual: return (d.start(calendar), nil)
            }
        case .range(let a, let b): return (a?.start(calendar), b?.end(calendar))
        }
    }
    public func contains(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let b = bounds(now: now, calendar: calendar)
        return (b.from.map { date >= $0 } ?? true) && (b.to.map { date < $0 } ?? true)
    }

    /// How the query line writes it, after `modified:`.
    public var text: String {
        switch self {
        case .keyword(let k): k.rawValue
        case .age(let c, let n, let u): "\(c.rawValue)\(n)\(u.rawValue)"
        case .day(let c, let d): "\(c?.rawValue ?? "")\(d)"
        case .range(let a, let b): "\(a?.description ?? "*")..\(b?.description ?? "*")"
        }
    }

    /// Words for a chip, such as "Last 7 days" or "Since Dec 1, 2026".
    public func label(calendar: Calendar = .current) -> String {
        func show(_ d: Day) -> String {
            let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateStyle = .medium; f.timeStyle = .none
            return f.string(from: d.start(calendar))
        }
        switch self {
        case .keyword(let k): return k.label
        case .age(let c, let n, let u):
            let span = "\(n) \(u.name)\(n == 1 ? "" : "s")"
            return c == .less || c == .lessOrEqual ? "Last \(span)" : "Older than \(span)"
        case .day(let c, let d):
            switch c {
            case nil: return "On \(show(d))"
            case .less: return "Before \(show(d))"
            case .lessOrEqual: return "Until \(show(d))"
            case .greater: return "After \(show(d))"
            case .greaterOrEqual: return "Since \(show(d))"
            }
        case .range(let a, let b):
            switch (a, b) {
            case let (a?, b?): return "\(show(a)) to \(show(b))"
            case let (a?, nil): return "Since \(show(a))"
            case let (nil, b?): return "Until \(show(b))"
            case (nil, nil): return "Any time"
            }
        }
    }
}

/// Reads dates written in everyday language, such as "last Tuesday" or "1 déc.", while someone types.
/// The standard one uses NSDataDetector, in the person's language. Tests use their own.
public struct DateReader: Sendable {
    public var read: @Sendable (_ text: String, _ now: Date) -> DateInterval?
    public init(_ read: @escaping @Sendable (_ text: String, _ now: Date) -> DateInterval?) { self.read = read }
    public static let none = DateReader { _, _ in nil }
    public static let standard = DateReader { text, _ in
        #if canImport(Darwin)
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let m = d.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let date = m.date else { return nil }
        return DateInterval(start: date, duration: max(0, m.duration))
        #else
        return nil
        #endif
    }
}

// MARK: Sizes

/// What `size:` holds, in bytes.
public enum SizeFilter: Hashable, Sendable {
    case compare(Comparison, Int64)
    case exactly(Int64)
    /// Both ends included. Nil means open.
    case range(Int64?, Int64?)

    public func contains(_ n: Int64) -> Bool {
        switch self {
        case .exactly(let v): n == v
        case .compare(let c, let v): switch c { case .less: n < v; case .lessOrEqual: n <= v; case .greater: n > v; case .greaterOrEqual: n >= v }
        case .range(let a, let b): (a.map { n >= $0 } ?? true) && (b.map { n <= $0 } ?? true)
        }
    }
    public var text: String {
        switch self {
        case .exactly(let v): Self.written(v)
        case .compare(let c, let v): c.rawValue + Self.written(v)
        case .range(let a, let b): "\(a.map(Self.written) ?? "*")..\(b.map(Self.written) ?? "*")"
        }
    }
    public var label: String {
        func show(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        switch self {
        case .exactly(let v): return "Exactly \(show(v))"
        case .compare(let c, let v): return (c == .less || c == .lessOrEqual ? "Under " : "Over ") + show(v)
        case .range(let a, let b):
            switch (a, b) {
            case let (a?, b?): return "\(show(a)) to \(show(b))"
            case let (a?, nil): return "Over \(show(a))"
            case let (nil, b?): return "Under \(show(b))"
            case (nil, nil): return "Any size"
            }
        }
    }

    private static let units: [(String, Int64)] = [
        ("TB", 1_000_000_000_000), ("GB", 1_000_000_000), ("MB", 1_000_000), ("KB", 1_000),
        ("TiB", 1 << 40), ("GiB", 1 << 30), ("MiB", 1 << 20), ("KiB", 1 << 10),
    ]
    /// The largest unit that divides it evenly, decimal first: `10MB`, `1500MB`, `1KiB`, `999`.
    static func written(_ n: Int64) -> String {
        guard n != 0 else { return "0" }
        for (name, size) in units where n % size == 0 { return "\(n / size)\(name)" }
        return String(n)
    }
    /// `10MB`, `1.5gb`, `2k`, `100`, `4KiB`. Decimal units are 1000, as in Finder.
    static func bytes(_ raw: some StringProtocol) -> Int64? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let digits = s.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard !digits.isEmpty, digits.filter({ $0 == "." }).count <= 1, digits.first != ".", digits.last != ".", let number = Double(digits) else { return nil }
        let unit = s.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).lowercased()
        let scale: Int64
        switch unit {
        case "", "b", "byte", "bytes": scale = 1
        case "k", "kb": scale = 1_000
        case "m", "mb": scale = 1_000_000
        case "g", "gb": scale = 1_000_000_000
        case "t", "tb": scale = 1_000_000_000_000
        case "kib": scale = 1 << 10
        case "mib": scale = 1 << 20
        case "gib": scale = 1 << 30
        case "tib": scale = 1 << 40
        default: return nil
        }
        let value = (number * Double(scale)).rounded()
        guard value.isFinite, value >= 0, value < 9e18 else { return nil }
        return Int64(value)
    }
    static func parse(_ raw: some StringProtocol) -> SizeFilter? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if let dots = s.range(of: "..") {
            let a = s[..<dots.lowerBound], b = s[dots.upperBound...]
            let lo = a == "*" || a.isEmpty ? nil : bytes(a), hi = b == "*" || b.isEmpty ? nil : bytes(b)
            guard (lo != nil || a == "*" || a.isEmpty), (hi != nil || b == "*" || b.isEmpty), lo != nil || hi != nil else { return nil }
            if let lo, let hi, lo > hi { return nil }
            return .range(lo, hi)
        }
        if let c = Comparison.allCases.first(where: { s.hasPrefix($0.rawValue) }) { return bytes(s.dropFirst(c.rawValue.count)).map { .compare(c, $0) } }
        return bytes(s).map { .exactly($0) }
    }
}
