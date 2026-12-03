// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A machine's graph in Graphviz form. Made from the rules that run, so it can't be out of date once regenerated.
public struct MachineGraph {
    public let id: String, title: String, about: String, dot: String, states: Int, rules: Int
}

public extension Machine {
    var graph: MachineGraph { MachineGraph(id: id, title: title, about: about, dot: dot(), states: State.allCases.count, rules: rules.count) }

    private func dot() -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        // camelCase to words
        func words(_ s: String) -> String { s.reduce(into: "") { $0 += $1.isUppercase ? " " + $1.lowercased() : String($1) } }
        func wrap(_ s: String, _ width: Int = 30) -> [String] {
            s.split(separator: " ").reduce(into: [""]) { l, w in if l[l.count - 1].isEmpty { l[l.count - 1] = String(w) } else if l[l.count - 1].count + w.count < width { l[l.count - 1] += " " + w } else { l.append(String(w)) } }
        }
        func font(_ s: String, _ size: Int, _ color: String, bold: Bool = false) -> String {
            wrap(s).map { "<TR><TD ALIGN=\"LEFT\"><FONT POINT-SIZE=\"\(size)\" COLOR=\"\(color)\">\(bold ? "<B>" : "")\(esc($0))\(bold ? "</B>" : "")</FONT></TD></TR>" }.joined()
        }
        let ink = "#111111", event = "#0a58ca", soft = "#666666", work = "#8a4b00"
        // True when an earlier rule for the same event had its chance first in one of these states.
        func otherwise(_ n: Int, _ states: [State]) -> Bool {
            states.contains { s in rules[..<n].contains { $0.event == rules[n].event && $0.when != nil && applies($0, in: s) } }
        }
        func rule(_ n: Int, timer: Timer?, in states: [State]) -> String {
            let r = rules[n]
            let auto = timer.map { $0.event.kind == r.event } ?? false
            var s = font(words(r.event.rawValue) + (auto ? " (after \(timer!.milliseconds) ms)" : ""), 12, event, bold: true)
            if let g = r.when { s += font("if \(g.name)", 11, soft) } else if otherwise(n, states) { s += font("otherwise", 11, soft) }
            for step in r.steps { s += font("\u{2192} \(step.name)", 11, ink) }
            return s
        }
        func table(_ rows: String, pad: Int = 0, left: Bool = false) -> String {
            // Keeps words on an arrow from touching it.
            let rows = left ? rows.replacingOccurrences(of: "<TR><TD ALIGN", with: "<TR><TD WIDTH=\"8\"></TD><TD ALIGN") : rows
            return "<<TABLE BORDER=\"0\" CELLBORDER=\"0\" CELLSPACING=\"0\" CELLPADDING=\"\(pad)\">\(rows)</TABLE>>" }

        let live = State.allCases.filter { !info($0).isFinal }
        // A rule shared by many states is drawn once, from a dashed box that names them.
        var groups: [(states: [State], rules: [Int])] = [], single: [(State, Int)] = []
        for (n, r) in rules.enumerated() {
            let from = r.from ?? Array(live)
            if from.count > 3 || r.from == nil && live.count > 1 {
                if let i = groups.firstIndex(where: { Set($0.states) == Set(from) }) { groups[i].rules.append(n) } else { groups.append((from, [n])) }
            } else { for s in from { single.append((s, n)) } }
        }
        var out = "digraph \"\(id)\" {\n  graph [rankdir=TB, nodesep=0.45, ranksep=0.55, pad=0.3, bgcolor=\"transparent\"];\n  node [fontname=\"Helvetica\", shape=box, style=\"rounded,filled\", fillcolor=\"#ffffff\", color=\"#9a9a9a\", margin=\"0.16,0.1\"];\n  edge [fontname=\"Helvetica\", color=\"#777777\", arrowsize=0.75];\n"
        out += "  start [shape=circle, width=0.16, label=\"\", style=filled, fillcolor=\"#111111\", color=\"#111111\"];\n"
        for s in [initial] + alsoStarts { out += "  start -> \"\(s.rawValue)\";\n" }
        for s in State.allCases {
            let i = info(s)
            var rows = font(words(s.rawValue), 15, ink, bold: true)
            if let w = i.work { rows += font("runs: \(w.name)", 11, work) }
            let stays = single.filter { $0.0 == s && rules[$0.1].to == nil }.map { rule($0.1, timer: i.timer, in: [s]) }
            if !stays.isEmpty { rows += "<TR><TD HEIGHT=\"6\"></TD></TR>" + stays.joined(separator: "<TR><TD HEIGHT=\"4\"></TD></TR>") }
            let fill = i.isFinal ? ", peripheries=2" : i.work != nil ? ", fillcolor=\"#fff4e0\", color=\"#d9a441\"" : ""
            out += "  \"\(s.rawValue)\" [label=\(table(rows))\(fill)];\n"
        }
        func edges(_ from: String, _ list: [Int], _ states: [State], timer: Timer?, dashed: Bool) {
            for t in State.allCases {
                let rs = list.filter { rules[$0].to == t }; guard !rs.isEmpty else { continue }
                out += "  \"\(from)\" -> \"\(t.rawValue)\" [label=\(table(rs.map { rule($0, timer: timer, in: states) }.joined(separator: "<TR><TD HEIGHT=\"6\"></TD></TR>"), pad: 1, left: true))\(dashed ? ", style=dashed" : "")];\n"
            }
        }
        for s in State.allCases { edges(s.rawValue, single.filter { $0.0 == s }.map(\.1), [s], timer: info(s).timer, dashed: false) }
        for (n, g) in groups.enumerated() {
            let missing = live.filter { !g.states.contains($0) }
            let name = missing.isEmpty ? "any state" : missing.count < g.states.count ? "any state except " + missing.map { words($0.rawValue) }.joined(separator: ", ") : g.states.map { words($0.rawValue) }.joined(separator: ", ")
            var rows = font(name, 13, soft, bold: true)
            let stays = g.rules.filter { rules[$0].to == nil }.map { rule($0, timer: nil, in: g.states) }
            if !stays.isEmpty { rows += "<TR><TD HEIGHT=\"6\"></TD></TR>" + stays.joined(separator: "<TR><TD HEIGHT=\"4\"></TD></TR>") }
            out += "  group\(n) [label=\(table(rows)), style=\"rounded,dashed\", color=\"#9a9a9a\"];\n"
            edges("group\(n)", g.rules, g.states, timer: nil, dashed: true)
        }
        return out + "}\n"
    }
}
