// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// What to find in the text of a previewed file.
public struct TextQuery: Equatable, Sendable {
    public var text: String
    public var matchCase: Bool
    public var regex: Bool
    public init(_ text: String = "", matchCase: Bool = false, regex: Bool = false) {
        self.text = text; self.matchCase = matchCase; self.regex = regex
    }

    public var isEmpty: Bool { text.isEmpty }

    /// Throws when it is a regular expression that does not parse.
    public func expression() throws -> NSRegularExpression {
        var options: NSRegularExpression.Options = matchCase ? [] : [.caseInsensitive]
        if regex { options.insert(.anchorsMatchLines) }
        return try NSRegularExpression(pattern: regex ? text : NSRegularExpression.escapedPattern(for: text), options: options)
    }

    /// The same search a file search did, so a file it found by its contents can show where.
    /// Its words, phrases and `content:` and `regex:` values are found apart, as the file search found them.
    /// Nil when nothing in it looks inside files.
    public init?(_ search: SearchQuery) {
        let terms = search.terms.filter { !$0.excluded && $0.field != .name && !$0.text.isEmpty }
        guard !terms.isEmpty else { return nil }
        if terms.count == 1, !terms[0].isRegex { self.init(terms[0].text, matchCase: search.matchCase); return }
        let pattern = terms.map { $0.isRegex ? "(?:\($0.text))" : NSRegularExpression.escapedPattern(for: $0.text) }.joined(separator: "|")
        self.init(pattern, matchCase: search.matchCase, regex: true)
    }
}

public enum TextFind {
    /// Where `re` matches in `text`, at most `limit` of them. Empty matches are skipped, since they can't be shown.
    /// Can take a while for a big text, so call it on a worker thread.
    public static func ranges(_ re: NSRegularExpression, in text: String, limit: Int, flag: WorkPool.Flag? = nil) -> [NSRange] {
        var out: [NSRange] = []
        let all = NSRange(location: 0, length: (text as NSString).length)
        re.enumerateMatches(in: text, options: [.reportProgress], range: all) { m, _, stop in
            if flag?.isCancelled == true || out.count >= limit { stop.pointee = true; return }
            if let r = m?.range, r.length > 0 { out.append(r) }
        }
        return out
    }

    /// A row as the row viewer shows it: tabs as four spaces, so the columns line up.
    public static func shown(_ row: String) -> String {
        row.contains("\t") ? row.replacingOccurrences(of: "\t", with: "    ") : row
    }
}

/// A match in a file read as rows. `location` and `length` count UTF-16 units of the row as shown.
public struct RowMatch: Equatable, Comparable, Sendable {
    public var row: Int, location: Int, length: Int
    public init(row: Int, location: Int, length: Int) { self.row = row; self.location = location; self.length = length }
    public static func < (a: RowMatch, b: RowMatch) -> Bool { (a.row, a.location) < (b.row, b.location) }
}

extension TextRows.Progress {
    /// How many blocks can be read whole now.
    public var readyBlocks: Int { done ? (rows + TextRows.rowsPerBlock - 1) / TextRows.rowsPerBlock : rows / TextRows.rowsPerBlock }
}

extension TextRows {
    /// The matches in some blocks, row by row, at most `limit`. A match can't run from one row into the next.
    /// Reads the disk without touching the kept blocks, so the rows on screen stay kept. Call it on a worker thread.
    public func matches(_ re: NSRegularExpression, blocks: Range<Int>, limit: Int, flag: WorkPool.Flag? = nil) -> [RowMatch] {
        var out: [RowMatch] = []
        for n in blocks {
            if flag?.isCancelled == true || out.count >= limit { break }
            guard let lines = read(n)?.rows else { break }
            for (i, line) in lines.enumerated() {
                let text = TextFind.shown(line)
                for r in TextFind.ranges(re, in: text, limit: limit - out.count) {
                    out.append(RowMatch(row: n * Self.rowsPerBlock + i, location: r.location, length: r.length))
                }
                if out.count >= limit { break }
            }
        }
        return out
    }
}
