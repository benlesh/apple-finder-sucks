// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Lines that can fold away under the line before them, like the body of a function. Lines count from 0.
public struct Fold: Equatable, Sendable {
    /// The line that stays in view, like the one with the "{".
    public var line: Int
    /// The last line that hides. Every line after `line`, up to and including this one, hides.
    public var end: Int
    public init(line: Int, end: Int) { self.line = line; self.end = end }
}

/// Finds the blocks of a file that can fold. Like `Syntax`, it is quick, not a parser.
public enum Folding {
    /// Where each line starts, in UTF-16 code units. A line break at the very end doesn't start another line.
    public static func lineStarts(_ u: [UInt16]) -> [Int] {
        var out = [0]
        for i in u.indices where u[i] == Syntax.newline && i + 1 < u.count { out.append(i + 1) }
        return out
    }

    /// The blocks that can fold, in line order, at most one for each line.
    /// Pass the tokens the text was coloured with, so brackets inside strings and comments don't count.
    /// Brackets for most code; indentation for Python, YAML, HTML and XML and the like; headings for Markdown,
    /// fenced code too; sections for TOML and INI; files and hunks for diffs.
    public static func folds(_ u: [UInt16], _ language: Language, tokens: [Token]) -> [Fold] {
        let starts = lineStarts(u)
        let found: [Fold]
        switch language.mode {
        case .markdown: found = markdown(u, starts)
        case .markup: found = indented(u, starts)
        case .code:
            switch language.name {
            case "Python", "YAML", "Ruby", "Lua", "Shell", "Makefile", "SQL", "Dockerfile": found = indented(u, starts)
            case "TOML": found = sections(u, starts) { u, s in u[s] == 91 ? 1 : nil }
            case "Diff":
                found = sections(u, starts) { u, s in
                    Syntax.matches(u, s, Array("diff ".utf16)) ? 1 : Syntax.matches(u, s, Array("@@".utf16)) ? 2 : nil
                }
            default: found = brackets(u, starts, tokens)
            }
        }
        // One fold for each line, the biggest, so the line's toggle does what it looks like it does.
        var best: [Int: Int] = [:]
        for f in found where f.end > f.line { best[f.line] = max(best[f.line] ?? 0, f.end) }
        return best.map { Fold(line: $0.key, end: $0.value) }.sorted { $0.line < $1.line }
    }

    /// Where the text of a line ends, before its line break.
    static func lineEnd(_ u: [UInt16], _ starts: [Int], _ n: Int) -> Int {
        var e = n + 1 < starts.count ? starts[n + 1] - 1 : u.count
        if e > starts[n], u[e - 1] == Syntax.newline { e -= 1 }
        if e > starts[n], u[e - 1] == 13 { e -= 1 }
        return e
    }

    /// The first character that isn't a space or a tab, and how far in it is, with a tab as four.
    static func indent(_ u: [UInt16], _ s: Int, _ e: Int) -> (at: Int, width: Int) {
        var j = s, w = 0
        while j < e, u[j] == Syntax.space || u[j] == Syntax.tab { w += u[j] == Syntax.tab ? 4 - w % 4 : 1; j += 1 }
        return (j, w)
    }

    // MARK: Brackets

    /// Between "{" and "}", "[" and "]", "(" and ")" on later lines. The closing line stays in view.
    /// A comment of three lines or more folds too.
    static func brackets(_ u: [UInt16], _ starts: [Int], _ tokens: [Token]) -> [Fold] {
        let skip = tokens.filter { $0.kind == .string || $0.kind == .comment || $0.kind == .key }
        var out: [Fold] = [], open: [(c: UInt16, line: Int)] = []
        var i = 0, line = 0, t = 0
        while i < u.count {
            while t < skip.count, skip[t].start + skip[t].length <= i { t += 1 }
            if t < skip.count, skip[t].start <= i {
                let token = skip[t], end = min(u.count, token.start + token.length), first = line
                for j in i..<end where u[j] == Syntax.newline { line += 1 }
                if token.kind == .comment, line - first >= 2 { out.append(Fold(line: first, end: line)) }
                i = end; t += 1
                continue
            }
            let c = u[i]
            switch c {
            case Syntax.newline: line += 1
            case 123, 91, 40: open.append((c, line))
            case 125, 93, 41:
                let opener: UInt16 = c == 125 ? 123 : c == 93 ? 91 : 40
                if let k = open.lastIndex(where: { $0.c == opener }) {
                    let from = open[k].line
                    open.removeSubrange(k...)
                    if line - from >= 2 { out.append(Fold(line: from, end: line - 1)) }
                }
            default: break
            }
            i += 1
        }
        return out
    }

    // MARK: Indentation

    /// A line folds over the lines after it that are further in. Blank lines at the end of a block stay in view.
    static func indented(_ u: [UInt16], _ starts: [Int]) -> [Fold] {
        var out: [Fold] = [], open: [(line: Int, width: Int)] = [], last = -1
        for n in starts.indices {
            let e = lineEnd(u, starts, n), (at, width) = indent(u, starts[n], e)
            guard at < e else { continue }
            while let top = open.last, top.width >= width {
                open.removeLast()
                if last > top.line { out.append(Fold(line: top.line, end: last)) }
            }
            open.append((n, width))
            last = n
        }
        for top in open where last > top.line { out.append(Fold(line: top.line, end: last)) }
        return out
    }

    // MARK: Headings and sections

    /// Headings fold over everything up to the next heading at the same level or higher.
    private struct Outline {
        var out: [Fold] = [], open: [(line: Int, level: Int)] = [], last = -1
        mutating func heading(_ n: Int, _ level: Int) {
            close(above: level)
            open.append((n, level))
        }
        mutating func close(above level: Int) {
            while let top = open.last, top.level >= level {
                open.removeLast()
                if last > top.line { out.append(Fold(line: top.line, end: last)) }
            }
        }
    }

    static func markdown(_ u: [UInt16], _ starts: [Int]) -> [Fold] {
        var o = Outline(), fence: Int?
        let ticks = Array("```".utf16), tildes = Array("~~~".utf16)
        for n in starts.indices {
            let e = lineEnd(u, starts, n), (at, width) = indent(u, starts[n], e)
            guard at < e else { continue }
            let isFence = width < 4 && (Syntax.matches(u, at, ticks) || Syntax.matches(u, at, tildes))
            if let f = fence {
                if isFence { fence = nil; if n - f >= 2 { o.out.append(Fold(line: f, end: n - 1)) } }
            } else if isFence {
                fence = n
            } else if width < 4 {
                var level = 0
                while at + level < e, u[at + level] == 35 { level += 1 }
                if (1...6).contains(level), at + level == e || u[at + level] == Syntax.space || u[at + level] == Syntax.tab { o.heading(n, level) }
            }
            o.last = n
        }
        o.close(above: 0)
        return o.out
    }

    /// Like headings, for lines that `level` picks out by how they start, like "[section]" in TOML.
    static func sections(_ u: [UInt16], _ starts: [Int], level: ([UInt16], Int) -> Int?) -> [Fold] {
        var o = Outline()
        for n in starts.indices {
            let e = lineEnd(u, starts, n), (at, _) = indent(u, starts[n], e)
            guard at < e else { continue }
            if let l = level(u, starts[n]) { o.heading(n, l) }
            o.last = n
        }
        o.close(above: 0)
        return o.out
    }
}
