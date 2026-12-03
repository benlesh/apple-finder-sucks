// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

// A small finite state machine in the spirit of XState.
//
// A machine is plain data: states, and rules saying which event leads from one state to another.
// `next` is a pure function, so tests can walk every path, and the graphs in docs/machines are drawn from the same data.
// Running one, with its timers and async work, is the job of `MachineActor`.

/// Events carry values, so a rule names an event by its kind.
public protocol MachineEvent: Equatable {
    associatedtype Kind: Hashable & CaseIterable & RawRepresentable where Kind.RawValue == String
    var kind: Kind { get }
}

public struct Machine<State, Event: MachineEvent, Context: Hashable, Effect: Equatable>
where State: Hashable & CaseIterable & RawRepresentable, State.RawValue == String {

    /// A yes or no question about the context and the event.
    public struct Guard {
        public let name: String, test: (Context, Event) -> Bool
        public init(_ name: String, _ test: @escaping (Context, Event) -> Bool) { self.name = name; self.test = test }
    }

    /// Changes the context, asks for effects, or both. It must not touch anything else.
    public struct Step {
        public let name: String, run: (inout Context, Event, inout [Effect]) -> Void
        public init(_ name: String, _ run: @escaping (inout Context, Event, inout [Effect]) -> Void) { self.name = name; self.run = run }
        public static func effect(_ name: String, _ e: Effect) -> Step { Step(name) { _, _, out in out.append(e) } }
    }

    /// Work that belongs to a state. It starts on entry and is cancelled on exit, and nothing it reports after that gets through.
    public struct Work {
        public let name: String, effect: (Context) -> Effect
        public init(_ name: String, _ effect: @escaping (Context) -> Effect) { self.name = name; self.effect = effect }
    }

    /// Sends an event if the state is still the same after this long.
    public struct Timer {
        public let milliseconds: Int, event: Event
        public init(_ ms: Int, _ event: Event) { milliseconds = ms; self.event = event }
    }

    public struct Info {
        public var work: Work?, timer: Timer?, isFinal: Bool
        /// Says on purpose that nothing leads out of this state. Otherwise that counts as a mistake.
        public var staysPut: Bool
        public init(runs work: Work? = nil, after timer: Timer? = nil, isFinal: Bool = false, staysPut: Bool = false) { self.work = work; self.timer = timer; self.isFinal = isFinal; self.staysPut = staysPut }
    }

    public struct Rule {
        /// nil means every state that isn't final.
        public let from: [State]?
        public let event: Event.Kind
        /// nil means stay: timers and work carry on. Naming the current state leaves it and enters it again.
        public let to: State?
        public let when: Guard?
        public let steps: [Step]

        public static func on(_ e: Event.Kind, from: State..., to: State? = nil, if when: Guard? = nil, do steps: Step...) -> Rule {
            Rule(from: from, event: e, to: to, when: when, steps: steps)
        }
        public static func onAny(_ e: Event.Kind, to: State? = nil, if when: Guard? = nil, do steps: Step...) -> Rule {
            Rule(from: nil, event: e, to: to, when: when, steps: steps)
        }
    }

    public struct Move {
        public let rule: Int, state: State, entered: Bool, context: Context, effects: [Effect]
    }

    public let id: String, title: String, about: String
    public let initial: State
    /// Other states it can begin in, chosen by whoever makes it.
    public let alsoStarts: [State]
    public let states: [State: Info]
    /// Tried in order. The first one that fits wins.
    public let rules: [Rule]

    public init(id: String, title: String, about: String, initial: State, alsoStarts: [State] = [], states: [State: Info] = [:], rules: [Rule]) {
        self.id = id; self.title = title; self.about = about; self.initial = initial; self.alsoStarts = alsoStarts; self.states = states; self.rules = rules
    }

    public func info(_ s: State) -> Info { states[s] ?? Info() }
    func applies(_ r: Rule, in s: State) -> Bool { !info(s).isFinal && (r.from?.contains(s) ?? true) }

    /// What an event does. nil means this state ignores it.
    public func next(_ state: State, _ context: Context, _ event: Event) -> Move? {
        for (n, r) in rules.enumerated() where r.event == event.kind && applies(r, in: state) && r.when?.test(context, event) != false {
            var c = context, out: [Effect] = []
            for s in r.steps { s.run(&c, event, &out) }
            return Move(rule: n, state: r.to ?? state, entered: r.to != nil, context: c, effects: out)
        }
        return nil
    }
}
