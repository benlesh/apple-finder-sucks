// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

// A small stand-in for the search query language (words plus key:value), so saved searches and links work
// before the full parser and formatter land. The names match the real ones, so this file is simply deleted when they arrive.

extension SearchQuery {
    /// The query as one line of text. `in:` is left out when the scope is `currentFolder`; pass nil to always write it,
    /// as saved files and links do. Paths under `home` are written with `~`.
    public func formatted(home: String, currentFolder: String?) -> String {
        var out: [String] = []
        let words = text.trimmingCharacters(in: .whitespaces)
        if !words.isEmpty {
            if regex { out.append("regex:" + Self.quoted(words)) }
            else { out += words.split(separator: " ").map { Self.quoted(String($0)) } }
        }
        if scope != currentFolder { out.append("in:" + Self.quoted(PathInput.abbreviate(scope, home: home))) }
        if let kind { out.append("kind:" + kind.rawValue.lowercased()) }
        if let days = age.days { out.append("modified:" + (days == 1 ? "today" : "<\(days)d")) }
        if let minimumSize { out.append("size:>\(Self.sizeText(minimumSize))") }
        switch target { case .both: break; case .names: out.append("name:yes"); case .contents: out.append("content:yes") }
        if !includeHidden { out.append("hidden:no") }
        if matchCase { out.append("case:yes") }
        return out.joined(separator: " ")
    }

    /// Reads a line written by `formatted`. A missing `in:` means `currentFolder`. Never fails: what it can't read stays a plain word.
    public static func parse(_ line: String, currentFolder: String, home: String) -> SearchQuery {
        var q = SearchQuery(scope: currentFolder), words: [String] = []
        for token in tokens(line) {
            guard let colon = token.firstIndex(of: ":"), !token.hasPrefix("\"") else { words.append(unquoted(token)); continue }
            let key = token[..<colon].lowercased(), value = unquoted(String(token[token.index(after: colon)...]))
            switch key {
            case "in": q.scope = PathInput.normalize(value.hasPrefix("~") ? home + value.dropFirst() : value)
            case "kind", "type":
                guard let k = FileKind.allCases.first(where: { $0.rawValue.lowercased() == value.lowercased() }) else { words.append(token); continue }
                q.kind = k
            case "modified":
                switch value { case "today": q.age = .day; case "<7d": q.age = .week; case "<30d": q.age = .month; case "<365d": q.age = .year
                default: words.append(token) }
            case "size":
                guard value.hasPrefix(">"), let n = size(String(value.dropFirst())) else { words.append(token); continue }
                q.minimumSize = n
            case "name": q.target = .names
            case "content": q.target = .contents
            case "hidden": q.includeHidden = !["no", "false"].contains(value.lowercased())
            case "case": q.matchCase = ["yes", "true"].contains(value.lowercased())
            case "regex": q.regex = true; words.append(value)
            default: words.append(unquoted(token))
            }
        }
        q.text = words.joined(separator: " ")
        return q
    }

    static func quoted(_ s: String) -> String { s.contains(where: { $0 == " " || $0 == "\"" }) || s.isEmpty ? "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : s }
    static func unquoted(_ s: String) -> String {
        guard s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
        return String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
    }
    /// Splits on spaces outside quotes. A quote can start mid-token, as in `in:"~/Client Work"`.
    static func tokens(_ line: String) -> [String] {
        var out: [String] = [], cur = "", inQuote = false, escaped = false
        for ch in line {
            if escaped { cur.append(ch); escaped = false; continue }
            if ch == "\\", inQuote { cur.append(ch); escaped = true; continue }
            if ch == "\"" { inQuote.toggle(); cur.append(ch); continue }
            if ch == " ", !inQuote { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
    private static let units: [(String, Int64)] = [("TB", 1_000_000_000_000), ("GB", 1_000_000_000), ("MB", 1_000_000), ("KB", 1_000), ("B", 1)]
    static func sizeText(_ n: Int64) -> String {
        for (u, f) in units where n >= f && n % f == 0 { return "\(n / f)\(u)" }
        return "\(n)B"
    }
    static func size(_ s: String) -> Int64? {
        let up = s.uppercased()
        for (u, f) in units where up.hasSuffix(u) { return Int64(up.dropLast(u.count)).map { $0 * f } }
        return Int64(up)
    }
}
