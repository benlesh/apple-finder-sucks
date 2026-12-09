// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private let home = "/Users/sample"
private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 1; return c }()
private let us = Locale(identifier: "en_US")
/// Wednesday, December 9, 2026, at noon.
private let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
private func values(_ s: String) -> [Omnibox.Completion] { Omnibox.valueCompletions(s, home: home, now: now, calendar: utc, locale: us) }

@Suite struct OmniboxText {
    @Test func pathOrSearch() {
        for p in ["/", "/Users", "~", "~/Documents", ".", "..", "./src", "../x", "file:///tmp", "FILE:///tmp", "\"My Files\"", "'a b'"] { #expect(Omnibox.intent(p) == .path, "\(p)") }
        for s in ["docs", "invoice kind:pdf", "?/Users", "? ~", "dl", "kind:pdf", "Package.swift", "\"tax return\" kind:pdf", ""] { #expect(Omnibox.intent(s) == .search, "\(s)") }
        #expect(Omnibox.searchText("  ?  invoice ") == "invoice")
    }

    @Test func tokensKeepQuotesTogether() {
        let t = Omnibox.tokens("invoice in:\"~/Client Work\" -kind:code Type:pdf note:x")
        #expect(t.map(\.text) == ["invoice", "in:\"~/Client Work\"", "-kind:code", "Type:pdf", "note:x"])
        #expect(t.map(\.key) == [nil, "in", "kind", "type", nil], "an unknown key is a plain word")
        #expect(t[1].value == "\"~/Client Work\"" && t[1].start == 8)
        #expect(Omnibox.hasQualifier("type:pdf") && !Omnibox.hasQualifier("note:x 10:30"))
    }

    @Test func widening() {
        #expect(Omnibox.widen("invoice in:~/Docs kind:pdf", to: "everywhere") == "invoice kind:pdf in:everywhere")
        #expect(Omnibox.widen("?x", to: "repo") == "x in:repo")
        #expect(Omnibox.inValue(home + "/Client Work", home: home) == "\"~/Client Work\"")
        #expect(Omnibox.inValue(home + "/Documents", home: home) == "~/Documents")
    }

    @Test func qualifierValues() {
        #expect(Omnibox.typingQualifier("kind:p")?.key == "kind")
        #expect(Omnibox.typingQualifier("kind:pdf ") == nil, "a space ends it")
        #expect(Omnibox.typingQualifier("modified:\"last tu")?.key == "modified", "an open quote keeps it going")
        #expect(Omnibox.typingQualifier("invoice") == nil)

        let kinds = values("invoice kind:p")
        #expect(kinds.map(\.title) == ["kind:pdf"] && kinds[0].text == "invoice kind:pdf " && kinds[0].detail == "PDFs")
        #expect(values("kind:pdf").isEmpty, "nothing to add to a whole value")
        #expect(values("type:").count == FileKind.allCases.count - 1, "aliases complete too")
        #expect(values("hidden:").map(\.title) == ["hidden:yes", "hidden:no"])
        #expect(values("in:e").map(\.text) == ["in:everywhere "])
        let sizes = values("size:1").map(\.text)
        #expect(sizes.count == 5 && sizes.contains("size:>10MB "))
        #expect(values("name:rea").isEmpty)
    }

    @Test func datesShowTheirRange() {
        let y = values("modified:y")
        #expect(y.map(\.title) == ["modified:yesterday", "modified:thisyear"], "y finds yesterday and this year")
        #expect(y[0].detail.contains("Dec 8"), "\(y[0].detail)")
        #expect(y[1].detail.contains("Jan 1") && y[1].detail.contains("Dec 31"), "\(y[1].detail)")
        #expect(values("modified:").count == Omnibox.DateWord.allCases.count + 2)
        #expect(values("modified:last").map(\.title) == ["modified:lastweek"])
        #expect(values("modified:<").map(\.title) == ["modified:<7d", "modified:<30d", "modified:<90d", "modified:<365d"])
        #expect(values("modified:<3").map(\.title) == ["modified:<30d", "modified:<365d"])
        #expect(values("modified:zzz").count == Omnibox.DateWord.allCases.count, "nothing understood offers the words")
        let since = values("x modified:\"december 1")
        #expect(since.count == 1 && since[0].text.hasPrefix("x modified:>=") && since[0].text.contains("-12-01"), "\(since.map(\.text))")

        let week = Omnibox.DateWord.thisweek.range(now: now, calendar: utc)
        #expect(Omnibox.iso(week.start, calendar: utc) == "2026-12-06", "the week starts on the calendar's first day")
        #expect(Omnibox.iso(Omnibox.DateWord.lastweek.range(now: now, calendar: utc).start, calendar: utc) == "2026-11-29")
    }

    @Test func looseMatches() {
        func s(_ q: String, _ n: String) -> Int { Omnibox.fuzzyScore(q, name: n) ?? -1 }
        #expect(s("docs", "docs") == 1000)
        #expect(s("Dow", "Downloads") > s("afs", "apple-finder-sucks"))
        #expect(s("afs", "apple-finder-sucks") > s("finder", "apple-finder-sucks"))
        #expect(s("finder", "apple-finder-sucks") > s("ind", "apple-finder-sucks"))
        #expect(s("ind", "apple-finder-sucks") > s("dl", "Downloads"))
        #expect(s("dl", "Downloads") > 0)
        #expect(s("afs", "AppleFinderSucks") == s("afs", "apple-finder-sucks"))
        #expect(Omnibox.fuzzyScore("xyz", name: "Downloads") == nil)
        #expect(Omnibox.fuzzyScore("", name: "Downloads") == nil)
    }
}

@Suite struct FrecencyTests {
    @Test func recentVisitsCountMore() {
        var f = Frecency()
        f.visit("/old", at: now.addingTimeInterval(-100 * 86400))
        for _ in 0..<4 { f.visit("/old", at: now.addingTimeInterval(-100 * 86400)) }
        f.visit("/new", at: now)
        #expect(f.score("/new", now: now) == 100 && f.score("/old", now: now) == 50)
        #expect(f.top(5, now: now) == ["/new", "/old"])
        #expect(f.top(5, now: now, except: ["/new"]) == ["/old"])
        // Ten visits a month ago beat one today.
        for _ in 0..<10 { f.visit("/often", at: now.addingTimeInterval(-20 * 86400)) }
        #expect(f.top(1, now: now) == ["/often"])
    }

    @Test func forgetAndMove() {
        var f = Frecency()
        f.visit("/a/b", at: now); f.visit("/a/b/c", at: now); f.visit("/ab", at: now)
        f.moved(from: "/a/b", to: "/z")
        #expect(Set(f.places.keys) == ["/z", "/z/c", "/ab"])
        f.forget("/z")
        #expect(Set(f.places.keys) == ["/z/c", "/ab"])
    }

    @Test func keepsOnlyRecentVisitsAndPlaces() {
        var f = Frecency()
        for i in 0..<20 { f.visit("/a", at: now.addingTimeInterval(Double(i))) }
        #expect(f.places["/a"]?.count == 20 && f.places["/a"]?.visits.count == Frecency.sampled)
        for i in 0..<(Frecency.kept + 5) { f.visit("/p\(i)", at: now) }
        #expect(f.places.count == Frecency.kept && f.places["/a"] != nil, "the least used place goes first")
    }

    @Test func roundTrips() throws {
        var f = Frecency(); f.visit("/a", at: now)
        #expect(try JSONDecoder().decode(Frecency.self, from: JSONEncoder().encode(f)) == f)
    }
}
