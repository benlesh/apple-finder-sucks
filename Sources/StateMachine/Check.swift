// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

private struct Situation<State: Hashable, Context: Hashable>: Hashable { var state: State, context: Context }

public extension Machine {
    /// Mistakes that can be found without running anything.
    func problems() -> [String] {
        var out: [String] = [], seen = Set([initial] + alsoStarts), todo = [initial] + alsoStarts
        while let s = todo.popLast() {
            for r in rules where applies(r, in: s) { if let t = r.to, seen.insert(t).inserted { todo.append(t) } }
        }
        for s in State.allCases {
            let i = info(s)
            if !seen.contains(s) { out.append("\(s.rawValue) can't be reached") }
            if !i.isFinal, !i.staysPut, !rules.contains(where: { applies($0, in: s) && $0.to != nil && $0.to != s }) { out.append("\(s.rawValue) can't be left") }
            if let t = i.timer, !rules.contains(where: { applies($0, in: s) && $0.event == t.event.kind }) { out.append("\(s.rawValue) ignores its own timer") }
            for k in Event.Kind.allCases {
                let mine = rules.filter { $0.event == k && applies($0, in: s) }
                if let n = mine.firstIndex(where: { $0.when == nil }), n < mine.count - 1, mine[(n + 1)...].contains(where: { $0.from != nil }) { out.append("\(s.rawValue) has a rule for \(k.rawValue) that can never run") }
            }
        }
        for k in Event.Kind.allCases where !rules.contains(where: { $0.event == k }) { out.append("nothing handles \(k.rawValue)") }
        return out
    }

    struct Exploration {
        /// Every combination of state and context that was reached.
        public var count = 0
        public var states: Set<State> = []
        /// False when the limit stopped it, so the result is not complete.
        public var finished = true
        /// Rules that never ran.
        public var unusedRules: [String] = []
        /// The first broken promise, with the events that led to it.
        public var failure: String?
    }

    /// Tries every event in every situation that can be reached, and checks a promise in each one.
    /// `simplify` drops parts of the context that only count up, so the walk can finish.
    func explore(from start: Context, state: State? = nil, limit: Int = 50_000, simplify: (inout Context) -> Void = { _ in },
                 events: (State, Context) -> [Event], promise: (State, Context, [Effect]) -> String? = { _, _, _ in nil }) -> Exploration {
        typealias Spot = Situation<State, Context>
        var first = Spot(state: state ?? initial, context: start); simplify(&first.context)
        var seen: [Spot: Int] = [first: 0], list: [(spot: Spot, parent: Int, event: String)] = [(first, -1, "start")]
        var used: Set<Int> = [], out = Exploration(), at = 0
        func story(_ n: Int) -> String { var n = n, s: [String] = []; while n >= 0 { s.insert("\(list[n].event) => \(list[n].spot.state.rawValue)", at: 0); n = list[n].parent }; return s.joined(separator: "\n  ") }
        if let p = promise(first.state, first.context, []) { out.failure = p }
        while at < list.count, out.failure == nil {
            let here = list[at].spot
            for e in events(here.state, here.context) {
                guard let m = next(here.state, here.context, e) else { continue }
                used.insert(m.rule)
                var c = m.context; simplify(&c)
                let spot = Spot(state: m.state, context: c)
                var n = seen[spot]
                if n == nil {
                    if list.count >= limit { out.finished = false; continue }
                    n = list.count; seen[spot] = n; list.append((spot, at, e.kind.rawValue))
                }
                if let p = promise(m.state, m.context, m.effects) { out.failure = "\(p)\n  \(story(at))\n  \(e.kind.rawValue) => \(m.state.rawValue)"; break }
            }
            at += 1
        }
        out.count = list.count; out.states = Set(list.map(\.spot.state))
        out.unusedRules = rules.indices.filter { !used.contains($0) }.map { n in
            let r = rules[n]; return "\(r.from?.map(\.rawValue).joined(separator: ", ") ?? "any state") on \(r.event.rawValue)" + (r.when.map { " if \($0.name)" } ?? "")
        }
        return out
    }
}
