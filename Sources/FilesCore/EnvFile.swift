// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// One variable set in a .env file or exported by a shell startup file.
public struct EnvVariable: Hashable, Sendable {
    public var name: String
    /// What a program gets: quotes taken off and escapes like `\n` turned into what they stand for.
    public var value: String
    /// The value as it is written in the file, quotes and all.
    public var written: String
    /// Where the variable starts, counting from 1.
    public var line: Int
    /// Whether the value looks like a password, token or key, so it is hidden until asked for.
    public var isSecret: Bool
    /// Whether a later line sets the same name again, so this value is not the one that counts.
    public var isOverridden: Bool
    /// Spaces or tabs after an unquoted value, which dotenv tools drop. Usually a mistake, so the view says so.
    public var droppedTrailingSpace: Bool

    public init(name: String, value: String, written: String, line: Int, isSecret: Bool = false,
                isOverridden: Bool = false, droppedTrailingSpace: Bool = false) {
        self.name = name; self.value = value; self.written = written; self.line = line
        self.isSecret = isSecret; self.isOverridden = isOverridden; self.droppedTrailingSpace = droppedTrailingSpace
    }

    /// `NAME=value`, with the value as written so it pastes back into a .env file or a shell unchanged.
    public var assignment: String { name + "=" + written }
    /// Whether the value starts or ends with white space a reader would not see.
    public var hasEdgeSpace: Bool { value.first.map(\.isWhitespace) == true || value.last.map(\.isWhitespace) == true }
}

/// Reads the variables out of .env files, direnv's .envrc and shell startup files like .zshrc.
public enum EnvFile {
    public enum Style: Sendable {
        /// `NAME=value` lines, with or without `export`, the way the dotenv libraries and Docker read them.
        case dotenv
        /// A shell script: only its `export NAME=value` lines are variables; everything else is left alone.
        case shell
    }

    static let shellFiles: Set<String> = [".envrc", ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".bash_login", ".profile"]

    /// How to read a file for its variables, from its name, or nil when it isn't that kind of file.
    public static func style(forFile name: String) -> Style? {
        let lower = name.lowercased()
        if lower == ".env" || lower.hasPrefix(".env.") || (lower as NSString).pathExtension == "env" { return .dotenv }
        if shellFiles.contains(lower) { return .shell }
        return nil
    }

    /// The variables in the order the file sets them. Lines that aren't assignments are skipped.
    public static func parse(_ text: String, style: Style) -> [EnvVariable] {
        var s = Scanner(Array(text), style)
        var out: [EnvVariable] = []
        while !s.atEnd {
            s.spaces()
            var exported = false
            if s.word("export") { exported = true; s.spaces() }
            if style == .dotenv || exported {
                while let v = s.assignment() {
                    out.append(v)
                    // `export A=1 B=2` sets both; a .env line holds one.
                    guard style == .shell else { break }
                    s.spaces()
                }
            }
            s.restOfLine()
        }
        var last: [String: Int] = [:]
        for (n, v) in out.enumerated() { last[v.name] = n }
        for n in out.indices where last[out[n].name] != n { out[n].isOverridden = true }
        return out
    }

    // MARK: Secrets

    static let secretWords: Set<String> = [
        "SECRET", "SECRETS", "TOKEN", "TOKENS", "PASSWORD", "PASSWORDS", "PASSWD", "PASS", "PASSPHRASE", "PW",
        "KEY", "KEYS", "APIKEY", "PRIVATE", "CREDENTIAL", "CREDENTIALS", "CREDS", "AUTH", "SALT", "DSN",
        "COOKIE", "SESSION", "SIGNATURE", "PAT", "CERT", "OTP",
    ]
    static let secretParts = ["SECRET", "TOKEN", "PASSWORD", "PASSWD", "APIKEY", "PRIVATEKEY", "CREDENTIAL"]
    static let secretPrefixes = ["sk-", "sk_live_", "sk_test_", "rk_live_", "ghp_", "gho_", "ghs_", "ghu_", "github_pat_", "glpat-",
                                 "xoxb-", "xoxp-", "xoxa-", "AKIA", "ASIA", "AIza", "npm_", "pypi-", "-----BEGIN"]

    /// A guess from the name and the value. It errs toward hiding: a hidden value is one click away, a shown one can't be unseen.
    public static func looksSecret(name: String, value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let upper = name.uppercased()
        let words = upper.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." }).map(String.init)
        if words.contains(where: { secretWords.contains($0) }) { return true }
        let squashed = words.joined()
        if secretParts.contains(where: { squashed.contains($0) }) { return true }
        if secretPrefixes.contains(where: { value.hasPrefix($0) }) { return true }
        // A URL with a password in it, like postgres://user:pass@host/db.
        if let r = value.range(of: "://"), let at = value[r.upperBound...].firstIndex(of: "@"),
           value[r.upperBound..<at].contains(":") { return true }
        return false
    }

    // MARK: Reading

    private struct Scanner {
        let c: [Character], style: Style
        var i = 0, line = 1
        init(_ c: [Character], _ style: Style) { self.c = c; self.style = style }

        var atEnd: Bool { i >= c.count }
        func peek(_ k: Int = 0) -> Character? { i + k < c.count ? c[i + k] : nil }
        static func blank(_ ch: Character?) -> Bool { ch == " " || ch == "\t" }

        mutating func spaces() { while Self.blank(peek()) { i += 1 } }

        /// Skips to the start of the next line.
        mutating func restOfLine() {
            while let ch = peek(), !ch.isNewline { i += 1 }
            if !atEnd { i += 1; line += 1 }
        }

        /// The word, followed by a space, at the cursor. Moves past it if it is there.
        mutating func word(_ w: String) -> Bool {
            let chars = Array(w)
            guard i + chars.count < c.count, Array(c[i..<i + chars.count]) == chars, Self.blank(c[i + chars.count]) else { return false }
            i += chars.count
            return true
        }

        func isNameStart(_ ch: Character) -> Bool { ch == "_" || (ch.isASCII && ch.isLetter) }
        func isName(_ ch: Character) -> Bool {
            isNameStart(ch) || (ch.isASCII && ch.isNumber) || (style == .dotenv && (ch == "." || ch == "-"))
        }

        /// `NAME=value` at the cursor, or nil (and the cursor where it was) when there isn't one.
        mutating func assignment() -> EnvVariable? {
            let start = i, startLine = line
            guard let first = peek(), isNameStart(first) else { return nil }
            while let ch = peek(), isName(ch) { i += 1 }
            let name = String(c[start..<i])
            // dotenv allows `NAME = value`; a shell does not.
            if style == .dotenv { spaces() }
            guard peek() == "=" else { i = start; return nil }
            i += 1
            if style == .dotenv { spaces() }
            let from = i
            let (value, dropped, end) = style == .dotenv ? dotenvValue() : shellValue()
            let written = String(c[from..<end])
            return EnvVariable(name: name, value: value, written: written, line: startLine,
                               isSecret: EnvFile.looksSecret(name: name, value: value), droppedTrailingSpace: dropped)
        }

        static func noEscape(_ ch: Character) -> String? { nil }
        /// What a backslash and this character stand for in a double-quoted dotenv value, or nil if they stand for themselves.
        static func dotenvEscape(_ ch: Character) -> String? {
            switch ch {
            case "n": return "\n"
            case "r": return "\r"
            case "t": return "\t"
            case "\"", "\\", "$": return String(ch)
            default: return nil
            }
        }
        /// The same in a double-quoted shell string, where a backslash before a line break joins the lines.
        static func shellEscape(_ ch: Character) -> String? {
            if ch.isNewline { return "" }
            let kept: Set<Character> = ["\"", "\\", "$", "`"]
            return kept.contains(ch) ? String(ch) : nil
        }

        /// Reads a quoted run after its opening quote, up to the closing one, which may be lines away.
        /// Returns nil, with the cursor back where it was, if the quote is never closed.
        mutating func quoted(_ q: Character, escape: (Character) -> String?) -> String? {
            let start = i, startLine = line
            var out = ""
            while let ch = peek() {
                i += 1
                if ch == q { return out }
                if ch.isNewline { line += 1 }
                if ch == "\\", let next = peek() {
                    if let e = escape(next) {
                        i += 1
                        if next.isNewline { line += 1 }
                        out += e
                        continue
                    }
                }
                out.append(ch)
            }
            i = start; line = startLine
            return nil
        }

        /// The value as dotenv libraries read it. The flag says spaces after an unquoted value were dropped.
        mutating func dotenvValue() -> (value: String, dropped: Bool, end: Int) {
            if let q = peek(), q == "\"" || q == "'" || q == "`" {
                i += 1
                if let v = quoted(q, escape: q == "\"" ? Self.dotenvEscape : Self.noEscape) { return (v, false, i) }
                i -= 1
            }
            // Unquoted: to the end of the line, or to a # after a space, which starts a comment.
            let start = i
            while let ch = peek(), !ch.isNewline {
                if ch == "#", i == start || Self.blank(c[i - 1]) { break }
                i += 1
            }
            var end = i
            while end > start, Self.blank(c[end - 1]) { end -= 1 }
            // Spaces before a comment are how comments are written; spaces before the end of the line are easy to miss.
            let dropped = end < i && peek() != "#"
            return (String(c[start..<end]), dropped, end)
        }

        /// The value as a shell would set it, without running anything: `$HOME` and `$(cmd)` stay as written.
        mutating func shellValue() -> (value: String, dropped: Bool, end: Int) {
            var out = ""
            while let ch = peek(), !ch.isNewline, !Self.blank(ch), ch != ";", ch != "&", ch != "|" {
                if ch == "'" || ch == "\"" {
                    i += 1
                    if let v = quoted(ch, escape: ch == "\"" ? Self.shellEscape : Self.noEscape) { out += v; continue }
                    i -= 1
                    out.append(ch); i += 1
                } else if ch == "\\", let next = peek(1) {
                    i += 2
                    if next.isNewline { line += 1 } else { out.append(next) }
                } else if ch == "$", peek(1) == "(" {
                    // A command substitution can hold spaces, so read to its closing parenthesis.
                    var depth = 0
                    while let d = peek(), !d.isNewline {
                        out.append(d); i += 1
                        if d == "(" { depth += 1 } else if d == ")" { depth -= 1; if depth == 0 { break } }
                    }
                } else {
                    out.append(ch); i += 1
                }
            }
            return (out, false, i)
        }
    }
}
