// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A frozen copy of search results, for other tools.
public enum ResultsExport {
    /// One absolute path per line, ready for `xargs`.
    public static func text(_ items: [FileItem]) -> String { items.map { $0.path + "\n" }.joined() }

    /// name, path, size in bytes, and date modified (ISO 8601, UTC), quoted where needed.
    public static func csv(_ items: [FileItem]) -> String {
        let dates = ISO8601DateFormatter()
        var out = "name,path,size,modified\r\n"
        for i in items {
            out += [i.name, i.path, i.size.map(String.init) ?? "", dates.string(from: i.modified)].map(field).joined(separator: ",") + "\r\n"
        }
        return out
    }
    static func field(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
}

/// The same search as a Terminal command, for people who live there. Close to what the app finds, not always the same:
/// the app also skips some system folders and reads text from at most 2 MB of each file.
public enum SearchCommand {
    /// `fd`, with `rg` for text inside files.
    public static func fd(_ q: SearchQuery, home: String) -> String {
        var common = q.includeHidden ? ["--hidden", "--no-ignore"] : ["--no-ignore"], folders = false
        if let kind = q.kind {
            if kind == .folder { folders = true } else { common += FileKind.extensions(of: kind).flatMap { ["-e", $0] } }
        }
        if let days = q.age.days { common += ["--changed-within", "\(days)d"] }
        if let min = q.minimumSize { common += ["--size", "+\(min)b"] }
        let scope = path(q.scope, home: home)
        let words = Self.words(q)
        let caseFlag = q.matchCase ? "--case-sensitive" : "--ignore-case"
        let type = folders ? ["--type", "d"] : []
        guard let first = words.first else { return join(["fd"] + type + common + [".", scope]) }

        // Names: fd matches one pattern, so each further word filters the last part of the path.
        var namesLine = join(["fd"] + type + common + [caseFlag] + (q.regex ? [] : ["--fixed-strings"]) + [quote(first), scope])
        for w in words.dropFirst() { namesLine += " | rg \(q.matchCase ? "-s" : "-i") " + quote("[^/]*" + NSRegularExpression.escapedPattern(for: w) + "[^/]*$") }

        // Contents: each word narrows the list of files that held the ones before.
        let rg = "rg -l \(q.matchCase ? "-s" : "-i")" + (q.regex ? "" : " -F")
        var contentsLine = join(["fd", "--type", "f"] + common + [".", scope, "-X"]) + " \(rg) -e " + quote(first)
        for w in words.dropFirst() { contentsLine += " | tr '\\n' '\\0' | xargs -0 \(rg) -e " + quote(w) }

        // Folders have no text inside.
        switch folders ? .names : q.target {
        case .names: return namesLine
        case .contents: return contentsLine
        case .both: return "{ \(namesLine); \(contentsLine); } | sort -u"
        }
    }

    /// Plain `find` and `grep`, which every Mac has.
    public static func find(_ q: SearchQuery, home: String) -> String {
        var out = ["find"], match: [String] = []
        let words = Self.words(q)
        if q.regex, !words.isEmpty, q.target != .contents { out.append("-E") }
        out.append(path(q.scope, home: home))
        if !q.includeHidden { out += ["-mindepth", "1", "-name", quote(".*"), "-prune", "-o"] }
        if let kind = q.kind {
            if kind == .folder { out += ["-type", "d"] }
            else {
                var any: [String] = []
                for e in FileKind.extensions(of: kind) { any += (any.isEmpty ? [] : ["-o"]) + ["-iname", quote("*." + e)] }
                out += ["-type", "f", "\\("] + any + ["\\)"]
            }
        }
        if let days = q.age.days { out += ["-mtime", "-\(days)"] }
        if let min = q.minimumSize { out += ["-size", "+\(max(0, min - 1))c"] }
        if !words.isEmpty {
            let names: [String] = q.regex
                ? [q.matchCase ? "-regex" : "-iregex", quote(nameRegex(words[0]))]
                : words.flatMap { [q.matchCase ? "-name" : "-iname", quote("*" + glob($0) + "*")] }
            let grep = "grep -q" + (q.matchCase ? "" : " -i") + (q.regex ? " -E" : " -F")
            let contents = ["-type", "f"] + words.flatMap { ["-exec"] + grep.split(separator: " ").map(String.init) + ["-e", quote($0), "{}", "\\;"] }
            switch q.target {
            case .names: match = names
            case .contents: match = contents
            case .both: match = ["\\("] + names + ["-o"] + contents + ["\\)"]
            }
        }
        return join(out + match + ["-print"])
    }

    static func words(_ q: SearchQuery) -> [String] {
        let t = q.text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return [] }
        return q.regex ? [t] : t.split(separator: " ").map(String.init)
    }

    /// `find -regex` matches the whole path, so the pattern is fitted to the last part of it.
    static func nameRegex(_ p: String) -> String {
        var body = p, head = ".*/[^/]*", tail = "[^/]*"
        if body.hasPrefix("^") { body.removeFirst(); head = ".*/" }
        if body.hasSuffix("$"), !body.hasSuffix("\\$") { body.removeLast(); tail = "" }
        return head + "(" + body + ")" + tail
    }
    static func glob(_ s: String) -> String {
        s.reduce(into: "") { out, c in if "*?[]\\".contains(c) { out.append("\\") }; out.append(c) }
    }

    /// A folder, with `~` for the home folder so the command works on another Mac too.
    static func path(_ p: String, home: String) -> String {
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~/" + quote(String(p.dropFirst(home.count + 1))) }
        return quote(p)
    }
    /// Shell quoting that leaves plain words alone, so the command stays readable.
    static func quote(_ s: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./+=,@%")
        if !s.isEmpty, s.unicodeScalars.allSatisfy(plain.contains) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    private static func join(_ parts: [String]) -> String { parts.joined(separator: " ") }
}
