// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Turns whatever someone types or pastes into the path bar into an absolute path.
public enum PathInput {
    public static func resolve(_ raw: String, home: String, current: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var quoted = false
        if s.count >= 2, let f = s.first, f == s.last, f == "\"" || f == "'" {
            s = String(s.dropFirst().dropLast()); quoted = true
        }
        if s.lowercased().hasPrefix("file://") {
            guard let url = URL(string: s), url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
            return normalize(url.path(percentEncoded: false))
        }
        if !quoted { s = unescape(s) }
        if s == "~" { return home }
        if s.hasPrefix("~/") { s = home + s.dropFirst(1) }
        if !s.hasPrefix("/") { s = current + "/" + s }
        return normalize(s)
    }

    /// Terminal-style escapes: `My\ Files` becomes `My Files`.
    static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = "", escaped = false
        for c in s {
            if escaped { out.append(c); escaped = false } else if c == "\\" { escaped = true } else { out.append(c) }
        }
        return escaped ? out + "\\" : out
    }

    public static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func abbreviate(_ path: String, home: String) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    public struct Crumb: Identifiable, Hashable { public var label: String; public var path: String; public var id: String { path } }

    public static func crumbs(_ path: String, home: String, locations: [Location]) -> [Crumb] {
        var root = Crumb(label: "Macintosh HD", path: "/")
        if path == home || path.hasPrefix(home + "/") { root = Crumb(label: "Home", path: home) }
        for l in locations where l.path != "/" && (path == l.path || path.hasPrefix(l.path + "/")) { root = Crumb(label: l.name, path: l.path) }
        var out = [root], at = root.path == "/" ? "" : root.path
        for part in path.dropFirst(root.path.count).split(separator: "/") {
            at += "/" + part
            out.append(Crumb(label: String(part), path: at))
        }
        return out
    }

    /// Splits partly typed text into the folder to look in and the start of the name being typed.
    public static func completionParts(_ raw: String, home: String, current: String) -> (folder: String, prefix: String)? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s != "~", !s.hasPrefix("file://") else { return nil }
        guard let slash = s.lastIndex(of: "/") else { return (current, unescape(s)) }
        let head = String(s[...slash]), tail = String(s[s.index(after: slash)...])
        guard let folder = resolve(head, home: home, current: current) else { return nil }
        return (folder, unescape(tail))
    }
}
