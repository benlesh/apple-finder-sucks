// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private let home = "/Users/ben", here = "/Users/ben/Projects/app"
/// Monday-first weeks in UTC, so the dates below don't depend on the machine running the tests.
private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; c.locale = Locale(identifier: "en_US_POSIX")
    return c
}()
/// Wednesday, December 9, 2026, 15:00 UTC.
private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

/// Stands in for NSDataDetector: knows a few French phrases.
private let french = DateReader { text, _ in
    switch text {
    case "aujourd'hui": DateInterval(start: date(2026, 12, 9, 12), duration: 0)
    case "hier": DateInterval(start: date(2026, 12, 8, 12), duration: 0)
    case "1 déc.": DateInterval(start: date(2026, 12, 1, 12), duration: 0)
    case "du 1 au 3 déc.": DateInterval(start: date(2026, 12, 1), end: date(2026, 12, 4))
    default: nil
    }
}

private func parse(_ s: String, dates: DateReader = .none) -> SearchQuery {
    SearchQuery.parse(s, currentFolder: here, home: home, dates: dates, now: now, calendar: calendar)
}
private func line(_ q: SearchQuery, current: String? = here) -> String { q.formatted(home: home, currentFolder: current) }
private func canonical(_ s: String, dates: DateReader = .none) -> String { line(parse(s, dates: dates)) }

@Suite struct QueryLanguage {
    /// Lines already in canonical form come back unchanged, and read back as the same query.
    @Test(arguments: [
        "",
        "invoice",
        #"invoice acme "tax return" -draft"#,
        "invoice in:~/Documents kind:pdf modified:<30d",
        #"in:repo kind:code ext:swift -ext:md name:Search content:TODO hidden:no case:yes regex:"^App.*\.swift$""#,
        "in:everywhere size:>=1GB",
        "modified:lastweek size:1MB..1GB",
        "modified:2026-11-01..2026-11-30",
        "modified:>=2026-12-01",
        "modified:*..2026-01-01",
        "modified:>2w",
        #"in:"~/Client Work""#,
        "in:/Volumes/USB",
        #""kind:pdf" "-dash""#,
        #"-"tax return""#,
        "-kind:folder -name:node_modules",
        "size:<1KiB",
        #"say "\"hi\"""#,
        "kind:image kind:pdf",
        "ext:tar.gz",
        #"regex:"a\b""#,
        #"regex:"ends with \\""#,
        "note:colons:are:fine",
        "in:~ hidden:no",
        "in:/",
    ])
    func canonicalLinesRoundTrip(_ s: String) {
        let q = parse(s)
        #expect(line(q) == s)
        #expect(parse(line(q)) == q)
    }

    /// Anything else is read forgivingly and written the one canonical way.
    @Test(arguments: [
        ("Kind:PDF", "kind:pdf"),
        ("type:pictures", "kind:image"),
        ("kind:pdf invoice", "invoice kind:pdf"),
        ("in:. invoice", "invoice"),
        ("in:~/Projects/app", ""),
        ("in:..", "in:~/Projects"),
        ("in:src", "in:~/Projects/app/src"),
        (#"in:~/Client\ Work"#, #"in:"~/Client Work""#),
        (#"foo\ bar"#, #""foo\ bar""#),
        ("in:REPO", "in:repo"),
        ("in:repo in:everywhere", "in:everywhere"),
        (#"modified:"this week""#, "modified:thisweek"),
        ("modified:Yesterday", "modified:yesterday"),
        ("modified:last-month-ish", #""modified:last-month-ish""#),
        ("modified:7d", "modified:<7d"),
        (#"modified:"<2 weeks""#, "modified:<2w"),
        ("modified:2026-12-01..", "modified:2026-12-01..*"),
        ("size:>10mb", "size:>10MB"),
        ("size:1.5GB", "size:1500MB"),
        ("size:1000000", "size:1MB"),
        ("size:..1k", "size:*..1KB"),
        ("hidden:yes case:no", ""),
        ("hidden:false", "hidden:no"),
        ("ext:.SWIFT", "ext:swift"),
        ("ext:*.md", "ext:md"),
        (#""invoice""#, "invoice"),
        ("kind:banana", #""kind:banana""#),
        ("-modified:today", #"-"modified:today""#),
        ("kind:", ""),
        (#"name:"read me""#, #"name:"read me""#),
        (#""unclosed phrase"#, #""unclosed phrase""#),
        ("contents:x", "content:x"),
        (#"regex:"^App.*\.swift$" name:x foo"#, #"foo name:x regex:"^App.*\.swift$""#),
        ("  lots   of\tspace  ", "lots of space"),
        ("- lone dash", #""-" lone dash"#),
    ])
    func forgivingInput(_ input: String, _ output: String) {
        #expect(canonical(input) == output)
        #expect(canonical(output) == output)
    }

    @Test func fieldsAreWhatTheLineSays() {
        let q = parse(#"invoice -draft "tax return" in:~/Documents kind:pdf -kind:image ext:pdf modified:<30d size:>1MB name:acme -content:void hidden:no case:yes regex:\d+"#)
        #expect(q.terms == [.init("invoice"), .init("draft", excluded: true), .init("tax return"), .init("acme", field: .name),
                            .init("void", field: .content, excluded: true), .init(#"\d+"#, isRegex: true)])
        #expect(q.folder == home + "/Documents" && q.scope == .folder && q.root == home + "/Documents")
        #expect(q.kinds == [.pdf] && q.excludedKinds == [.image] && q.extensions == ["pdf"])
        #expect(q.modified == .age(.less, 30, .day) && q.size == .compare(.greater, 1_000_000))
        #expect(!q.includeHidden && q.matchCase && q.regex)
    }

    @Test func newestFirst() {
        #expect(parse("sort:Created").sort == .created && parse("sort:size").sort == nil)
        #expect(canonical("sort:modified kind:pdf case:yes") == "kind:pdf case:yes sort:modified")
        #expect(!parse("sort:modified").isEmpty, "a list of the newest files needs no words")
        #expect(parse("sort:modified in:~ kind:pdf").isRecents(home: home))
        for s in ["sort:modified", "sort:modified in:~ invoice", "sort:modified in:~ kind:folder", "in:~ kind:pdf"] { #expect(!parse(s).isRecents(home: home), "\(s)") }
    }

    /// Saved files and links have no current folder, so they always say where to look.
    @Test func savedFormAlwaysHasAScope() {
        #expect(line(parse("invoice"), current: nil) == "invoice in:~/Projects/app")
        #expect(line(parse("invoice in:repo"), current: nil) == "invoice in:repo")
        #expect(SearchQuery(folder: "/opt/x").formatted(home: "", currentFolder: nil) == "in:/opt/x")
        let saved = line(parse("invoice kind:pdf"), current: nil)
        #expect(SearchQuery.parse(saved, currentFolder: "/elsewhere", home: home, dates: .none) == parse("invoice kind:pdf"))
    }

    @Test func programmaticQueriesSurviveTheTrip() {
        var q = SearchQuery(folder: here)
        q.terms = [.init("x", field: .content), .init("y", isRegex: true), .init("a b"), .init("c", field: .name, excluded: true)]
        q.kinds = [.pdf, .image]; q.extensions = ["md"]; q.modified = .range(Day(year: 2026, month: 1, day: 1), nil); q.size = .exactly(1234)
        q.scope = .repo
        #expect(q.terms.map(\.text) == ["a b", "c", "x", "y"], "kept in the order the line is written")
        #expect(line(q) == #""a b" in:repo kind:image kind:pdf ext:md modified:2026-01-01..* size:1234 -name:c content:x regex:y"#)
        #expect(parse(line(q)) == q)
    }

    @Test func notesPointAtTheTrouble() {
        let text = #"kind:banana -size:>1MB modified: "open"#
        let (q, notes) = SearchQuery.parseWithNotes(text, currentFolder: here, home: home, dates: .none, now: now, calendar: calendar)
        #expect(notes.map(\.problem) == [.unknownValue(.kind), .cannotExclude(.size), .missingValue(.modified), .unclosedQuote])
        #expect(notes.map { String(text[$0.range]) } == ["kind:banana", "-size:>1MB", "modified:", #""open"#])
        #expect(q.terms.map(\.text) == ["kind:banana", "size:>1MB", "open"])
        #expect(SearchQuery.parseWithNotes("size:1 size:2", currentFolder: here, home: home).notes.map(\.problem) == [.repeated(.size)])
    }

    @Test func keysAndSuggestions() {
        #expect(SearchKey.allCases.map(\.rawValue) == ["in", "kind", "ext", "modified", "size", "name", "content", "hidden", "case", "sort", "regex"])
        #expect(SearchKey(named: "TYPE") == .kind && SearchKey(named: "note") == nil)
        #expect(SearchKey.modified.valueSuggestions.starts(with: ["today", "yesterday", "thisweek", "lastweek", "thismonth", "thisyear"]))
        #expect(SearchKey.kind.valueSuggestions.contains("diskimage") && FileKind(queryName: "diskimage") == .diskImage)
        for k in SearchKey.allCases { for v in k.valueSuggestions where k != .`in` { #expect(parseWithNoNotes("\(k.rawValue):\(v)"), "\(k):\(v)") } }
    }
    private func parseWithNoNotes(_ s: String) -> Bool { SearchQuery.parseWithNotes(s, currentFolder: here, home: home, dates: .none).notes.isEmpty }
}

@Suite struct QueryDates {
    @Test func keywordIntervals() {
        func days(_ k: DateKeyword) -> [Date] { let i = k.interval(now: now, calendar: calendar); return [i.start, i.end] }
        #expect(days(.today) == [date(2026, 12, 9), date(2026, 12, 10)])
        #expect(days(.yesterday) == [date(2026, 12, 8), date(2026, 12, 9)])
        #expect(days(.thisweek) == [date(2026, 12, 7), date(2026, 12, 14)])
        #expect(days(.lastweek) == [date(2026, 11, 30), date(2026, 12, 7)])
        #expect(days(.thismonth) == [date(2026, 12, 1), date(2027, 1, 1)])
        #expect(days(.thisyear) == [date(2026, 1, 1), date(2027, 1, 1)])
    }

    @Test func filterBounds() {
        func b(_ s: String) -> [Date?] { let x = parse("modified:\(s)").modified!.bounds(now: now, calendar: calendar); return [x.from, x.to] }
        #expect(b("<7d") == [date(2026, 12, 2, 15), nil])
        #expect(b(">1m") == [nil, date(2026, 11, 9, 15)])
        #expect(b("<24h") == [date(2026, 12, 8, 15), nil])
        #expect(b("2026-12-01") == [date(2026, 12, 1), date(2026, 12, 2)])
        #expect(b(">=2026-12-01") == [date(2026, 12, 1), nil])
        #expect(b(">2026-12-01") == [date(2026, 12, 2), nil])
        #expect(b("<2026-12-01") == [nil, date(2026, 12, 1)])
        #expect(b("<=2026-12-01") == [nil, date(2026, 12, 2)])
        #expect(b("2026-11-01..2026-11-30") == [date(2026, 11, 1), date(2026, 12, 1)])
        let week = DateFilter.keyword(.thisweek)
        #expect(week.contains(date(2026, 12, 7), now: now, calendar: calendar) && !week.contains(date(2026, 12, 6, 23), now: now, calendar: calendar))
    }

    @Test func badDatesAreText() {
        for s in ["2026-13-01", "2026-02-30", "26-12-01", "2026-12-01..2026-11-01", "*..*", "<soon", "0d", "7 fortnights", "<99999999999999d", "<100001y"] {
            #expect(parse("modified:\(s)").modified == nil, "\(s)")
        }
    }

    /// Words in someone's own language are read while typing, and saved as canonical English.
    @Test func everydayWordsBecomeCanonical() {
        #expect(canonical(#"modified:"aujourd'hui""#, dates: french) == "modified:today")
        #expect(canonical("modified:hier", dates: french) == "modified:yesterday")
        #expect(canonical(#"modified:"1 déc.""#, dates: french) == "modified:>=2026-12-01")
        #expect(canonical(#"modified:"du 1 au 3 déc.""#, dates: french) == "modified:2026-12-01..2026-12-03")
        #expect(canonical("modified:demain", dates: french) == #""modified:demain""#)
    }

    @Test func labels() {
        let utc = calendar
        #expect(DateFilter.keyword(.lastweek).label(calendar: utc) == "Last week")
        #expect(DateFilter.age(.less, 7, .day).label(calendar: utc) == "Last 7 days")
        #expect(DateFilter.age(.greater, 1, .year).label(calendar: utc) == "Older than 1 year")
        #expect(DateFilter.day(.greaterOrEqual, Day(year: 2026, month: 12, day: 1)).label(calendar: utc).hasPrefix("Since "))
        #expect(SizeFilter.compare(.greaterOrEqual, 10_000_000).label.hasPrefix("Over "))
    }
}

@Suite struct QuerySizes {
    @Test func reading() {
        #expect(SizeFilter.bytes("10MB") == 10_000_000 && SizeFilter.bytes("2k") == 2_000 && SizeFilter.bytes("4KiB") == 4_096)
        #expect(SizeFilter.bytes("1.5gb") == 1_500_000_000 && SizeFilter.bytes("100") == 100 && SizeFilter.bytes("12 bytes") == 12)
        for s in ["", "MB", "1.2.3MB", ".5MB", "10XB", "-5"] { #expect(SizeFilter.bytes(s) == nil, "\(s)") }
        #expect(SizeFilter.parse("1GB..1MB") == nil && SizeFilter.parse("*..*") == nil)
    }
    @Test func writing() {
        #expect(([0, 999, 1_000, 1_024, 1_500_000, 3_000_000_000_000, 1 << 30] as [Int64]).map(SizeFilter.written) == ["0", "999", "1KB", "1KiB", "1500KB", "3TB", "1GiB"])
    }
    @Test func matching() {
        #expect(SizeFilter.compare(.greater, 10).contains(11) && !SizeFilter.compare(.greater, 10).contains(10))
        #expect(SizeFilter.range(10, 20).contains(20) && !SizeFilter.range(10, nil).contains(9) && SizeFilter.exactly(5).contains(5))
    }
}

@Suite struct QuerySaving {
    @Test func savesAsItsLine() throws {
        var q = parse(#"invoice -draft in:repo kind:pdf modified:thisweek size:<1MB name:"a b" hidden:no case:yes"#)
        q.folder = "/Users/ben/Client Work"
        let data = try JSONEncoder().encode(q)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(json == ["query": #"invoice -draft in:repo kind:pdf modified:thisweek size:<1MB name:"a b" hidden:no case:yes"#, "folder": "/Users/ben/Client Work"])
        #expect(try JSONDecoder().decode(SearchQuery.self, from: data) == q)
        let plain = SearchQuery(folder: "/x")
        #expect(try JSONDecoder().decode(SearchQuery.self, from: JSONEncoder().encode(plain)) == plain)
    }

    /// Settings saved by 0.4 and earlier stored each field.
    @Test func readsTheOldForm() throws {
        let old = #"{"text":"invoice  acme","scope":"/Users/ben","target":"names","age":"month","kind":"pdf","minimumSize":100,"includeHidden":false,"matchCase":true,"regex":false}"#
        let q = try JSONDecoder().decode(SearchQuery.self, from: Data(old.utf8))
        #expect(q.folder == home && q.scope == .folder)
        #expect(line(q, current: nil) == "in:~ kind:pdf modified:<30d size:>=100 name:invoice name:acme hidden:no case:yes")
        let regex = #"{"text":"^a.c$","scope":"/","age":"day","regex":true}"#
        #expect(line(try JSONDecoder().decode(SearchQuery.self, from: Data(regex.utf8)), current: nil) == #"in:/ modified:today regex:^a.c$"#)
        let bare = #"{"scope":"/x"}"#
        #expect(try JSONDecoder().decode(SearchQuery.self, from: Data(bare.utf8)) == SearchQuery(folder: "/x"))
    }
}

@Suite struct QueryMatching {
    let sample = "/Users/sample"
    func run(_ s: String) async throws -> [SearchHit] {
        let q = SearchQuery.parse(s, currentFolder: sample, home: sample, dates: .none)
        var out: [SearchHit] = []
        for try await hits in SampleFileSource().search(q) { out += hits }
        return out
    }
    func text(_ h: SearchHit) -> String { h.pieces.map(\.text).joined() }

    @Test func exclusions() async throws {
        let all = try await run("invoice"), some = try await run("invoice -acme")
        #expect(!all.isEmpty && some.count < all.count)
        #expect(some.allSatisfy { !$0.item.name.lowercased().contains("acme") && !text($0).lowercased().contains("acme") })
        #expect(try await run(#"invoice -"acme""#).count == some.count)
    }
    @Test func kindsAndEndings() async throws {
        let pdfs = try await run("receipt ext:pdf")
        #expect(!pdfs.isEmpty && pdfs.allSatisfy { $0.item.name.lowercased().hasSuffix(".pdf") })
        #expect(try await run("receipt -kind:pdf").allSatisfy { $0.item.kind != .pdf })
        #expect(try await run("receipt -ext:PDF").allSatisfy { !$0.item.name.hasSuffix(".pdf") })
        let many = try await run("kind:image kind:movie")
        #expect(Set(many.map(\.item.kind)) == [.image, .movie])
    }
    @Test func namesAndContents() async throws {
        let named = try await run("name:receipt")
        #expect(!named.isEmpty && named.allSatisfy { $0.place == .name && $0.item.name.lowercased().contains("receipt") })
        let inside = try await run("name:receipt content:purchase")
        #expect(!inside.isEmpty && inside.allSatisfy { $0.place == .contents && $0.item.name.lowercased().contains("receipt") && text($0).contains("purchase") })
        #expect(try await run("name:receipt -content:purchase").allSatisfy { $0.item.isDirectory || !$0.item.name.hasSuffix(".pdf") })
        #expect(try await run("content:receipt").allSatisfy { $0.place == .contents })
    }
    @Test func datesAndSizes() async throws {
        let recent = try await run("modified:<30d"), old = try await run("modified:>30d")
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        #expect(!recent.isEmpty && recent.allSatisfy { $0.item.modified >= cutoff.addingTimeInterval(-60) })
        #expect(!old.isEmpty && old.allSatisfy { $0.item.modified < cutoff.addingTimeInterval(60) })
        let big = try await run("size:>5MB -kind:folder")
        #expect(!big.isEmpty && big.allSatisfy { ($0.item.size ?? 0) > 5_000_000 && !$0.item.isDirectory })
    }
    @Test func excludingAloneIsASearch() async throws {
        #expect(!parse("-node_modules").isEmpty)
        #expect(try await run("-kind:folder in:~/Downloads").allSatisfy { !$0.item.isDirectory })
    }
    @Test func repoScopeFindsTheNearestRepository() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("afs-query-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createDirectory(atPath: root + "/repo/.git", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/repo/src/deep", withIntermediateDirectories: true)
        var q = SearchQuery(folder: root + "/repo/src/deep"); q.scope = .repo
        #expect(q.root == root + "/repo")
        q.folder = root; #expect(q.root == root, "no repository: the folder itself")
        q.scope = .everywhere; #expect(q.root == "/")
    }
}
