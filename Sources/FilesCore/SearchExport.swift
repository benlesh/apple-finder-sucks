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
/// the app also skips some system folders and reads text from at most 2 MB of each file. Dates are written out as they
/// stand now, so `modified:today` becomes a fixed day. `sort:` only leaves folders out: neither command puts the newest first.
public enum SearchCommand {
    /// `fd`, with `rg` for text inside files.
    public static func fd(_ q: SearchQuery, home: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let f = Filters(q)
        var common = q.includeHidden ? ["--hidden", "--no-ignore"] : ["--no-ignore"]
        if f.onlyFolders { common += ["--type", "d"] } else if f.noFolders { common += ["--type", "f"] }
        // Values go in with `=`, and the pattern after `--`, so a word starting with a dash can't become an option.
        common += f.extensions.map { quote("--extension=" + $0) }
        common += f.excludedExtensions.map { quote("--exclude=*." + $0) }
        if let m = q.modified {
            let b = m.bounds(now: now, calendar: calendar)
            if let from = b.from { common += ["--changed-after", quote(stamp(from, calendar))] }
            if let to = b.to { common += ["--changed-before", quote(stamp(to, calendar))] }
        }
        if let s = q.size {
            let b = bytes(s)
            if let lo = b.atLeast { common += ["--size", "+\(lo)b"] }
            if let hi = b.atMost { common += ["--size", "-\(hi)b"] }
        }
        let t = Terms(q), root = path(q.root, home: home), caseFlag = q.matchCase ? "-s" : "-i"

        func pipeline(names: [SearchQuery.Term], contents: [SearchQuery.Term]) -> String {
            var line = ["fd"] + common
            if !contents.isEmpty, !f.noFolders { line += ["--type", "f"] }
            if let first = names.first {
                line += [q.matchCase ? "--case-sensitive" : "--ignore-case"] + (first.isRegex ? [] : ["--fixed-strings"]) + ["--", quote(first.text)]
            } else { line += ["--", "."] }
            var out = join(line + [root])
            for n in names.dropFirst() { out += " | rg \(caseFlag) -e " + quote(lastPart(n)) }
            for n in t.notInName { out += " | rg -v \(caseFlag) -e " + quote(lastPart(n)) }
            for c in contents { out += " | tr '\\n' '\\0' | xargs -0 rg -l \(caseFlag)\(c.isRegex ? "" : " -F") -e " + quote(c.text) }
            for c in t.notInContents { out += " | tr '\\n' '\\0' | xargs -0 rg --files-without-match \(caseFlag)\(c.isRegex ? "" : " -F") -e " + quote(c.text) }
            return out
        }
        // A word can be in the name or in the contents, so those are two searches put together.
        if t.anywhere.isEmpty || f.onlyFolders { return pipeline(names: t.name + (f.onlyFolders ? t.anywhere : []), contents: f.onlyFolders ? [] : t.content) }
        return "{ \(pipeline(names: t.name + t.anywhere, contents: t.content)); \(pipeline(names: t.name, contents: t.content + t.anywhere)); } | sort -u"
    }

    /// Plain `find` and `grep`, which every Mac has.
    public static func find(_ q: SearchQuery, home: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let f = Filters(q), t = Terms(q)
        let usesRegex = q.terms.contains { $0.isRegex && $0.field != .content }
        var out = ["find"] + (usesRegex ? ["-E"] : []) + [path(q.root, home: home)]
        if !q.includeHidden { out += ["-mindepth", "1", "-name", quote(".*"), "-prune", "-o"] }
        if f.onlyFolders { out += ["-type", "d"] } else if f.noFolders { out += ["!", "-type", "d"] }
        if !f.extensions.isEmpty {
            var any: [String] = []
            for e in f.extensions { any += (any.isEmpty ? [] : ["-o"]) + ["-iname", quote("*." + e)] }
            out += ["\\("] + any + ["\\)"]
        }
        for e in f.excludedExtensions { out += ["!", "-iname", quote("*." + e)] }
        if let m = q.modified {
            let b = m.bounds(now: now, calendar: calendar)
            if let from = b.from { out += ["-newermt", quote(stamp(from, calendar))] }
            if let to = b.to { out += ["!", "-newermt", quote(stamp(to, calendar))] }
        }
        if let s = q.size {
            let b = bytes(s)
            if let lo = b.atLeast, lo > 0 { out += ["-size", "+\(lo - 1)c"] }
            if let hi = b.atMost { out += ["-size", "-\(hi + 1)c"] }
        }
        func name(_ term: SearchQuery.Term) -> [String] {
            term.isRegex ? [q.matchCase ? "-regex" : "-iregex", quote(nameRegex(term.text))]
                : [q.matchCase ? "-name" : "-iname", quote("*" + glob(term.text) + "*")]
        }
        func inside(_ term: SearchQuery.Term) -> [String] {
            ["-exec", "grep", "-q"] + (q.matchCase ? [] : ["-i"]) + [term.isRegex ? "-E" : "-F", "-e", quote(term.text), "{}", "\\;"]
        }
        out += t.name.flatMap(name)
        if !t.content.isEmpty { out += ["-type", "f"] + t.content.flatMap(inside) }
        if !t.anywhere.isEmpty {
            let names = t.anywhere.flatMap(name)
            out += f.onlyFolders ? names : ["\\("] + names + ["-o", "-type", "f"] + t.anywhere.flatMap(inside) + ["\\)"]
        }
        for n in t.notInName { out += ["!"] + name(n) }
        for c in t.notInContents { out += ["!"] + inside(c) }
        return join(out + ["-print"])
    }

    /// The words of a query, sorted by where they have to match.
    struct Terms {
        var name: [SearchQuery.Term] = [], content: [SearchQuery.Term] = [], anywhere: [SearchQuery.Term] = []
        var notInName: [SearchQuery.Term] = [], notInContents: [SearchQuery.Term] = []
        init(_ q: SearchQuery) {
            for t in q.terms {
                switch (t.excluded, t.field) {
                case (false, .name): name.append(t)
                case (false, .content): content.append(t)
                case (false, .anywhere): anywhere.append(t)
                case (true, .name): notInName.append(t)
                case (true, .content): notInContents.append(t)
                case (true, .anywhere): notInName.append(t); notInContents.append(t)
                }
            }
        }
    }

    /// Kinds and name endings as extensions to keep or skip.
    struct Filters {
        var extensions: [String] = [], excludedExtensions: [String] = [], onlyFolders = false, noFolders = false
        init(_ q: SearchQuery) {
            let kinds = q.kinds.sorted { $0.rawValue < $1.rawValue }
            onlyFolders = q.kinds == [.folder] && q.extensions.isEmpty
            noFolders = q.excludedKinds.contains(.folder) || (q.sort != nil && !q.kinds.contains(.folder))
            extensions = Self.unique(kinds.flatMap(FileKind.extensions(of:)) + q.extensions.sorted())
            excludedExtensions = Self.unique(q.excludedKinds.sorted { $0.rawValue < $1.rawValue }.flatMap(FileKind.extensions(of:)) + q.excludedExtensions.sorted())
        }
        private static func unique(_ a: [String]) -> [String] { var seen = Set<String>(); return a.filter { seen.insert($0).inserted } }
    }

    /// The smallest and largest size that match, in bytes, both inclusive.
    static func bytes(_ s: SizeFilter) -> (atLeast: Int64?, atMost: Int64?) {
        switch s {
        case .exactly(let v): return (v, v)
        case .range(let a, let b): return (a, b)
        case .compare(.greater, let v): return (v + 1, nil)
        case .compare(.greaterOrEqual, let v): return (v, nil)
        case .compare(.less, let v): return (nil, max(0, v - 1))
        case .compare(.lessOrEqual, let v): return (nil, v)
        }
    }

    /// Local time, as both `fd` and `find -newermt` read it.
    static func stamp(_ d: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    /// A pattern for `rg` that only looks at the last part of a path.
    static func lastPart(_ t: SearchQuery.Term) -> String {
        "[^/]*" + (t.isRegex ? "(?:" + t.text + ")" : NSRegularExpression.escapedPattern(for: t.text)) + "[^/]*$"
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
