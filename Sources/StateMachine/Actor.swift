// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Observation

/// Runs a machine. SwiftUI can watch `state` and `context`; the only way to change them is to send an event.
@MainActor @Observable public final class MachineActor<State, Event: MachineEvent, Context: Hashable, Effect: Equatable>
where State: Hashable & CaseIterable & RawRepresentable, State.RawValue == String {
    public typealias Stop = () -> Void
    public typealias Send = @MainActor (Event) -> Void
    /// Carries out an effect. For a state's work, return a way to stop it.
    public typealias Perform = @MainActor (Effect, @escaping Send) -> Stop?

    public let machine: Machine<State, Event, Context, Effect>
    public private(set) var state: State
    public private(set) var context: Context
    @ObservationIgnored private var perform: Perform?
    @ObservationIgnored private var queue: [Event] = []
    @ObservationIgnored private var busy = false
    /// Goes up each time a state is entered, so late answers from an earlier visit are dropped.
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var stopWork: Stop?
    @ObservationIgnored private var timer: Task<Void, Never>?

    public init(_ machine: Machine<State, Event, Context, Effect>, state: State? = nil, context: Context) {
        self.machine = machine; self.state = state ?? machine.initial; self.context = context
    }
    deinit { timer?.cancel(); stopWork?() }

    /// Begins the first state's work and timer. Separate from `init`, so the owner can refer to itself in `perform`.
    public func start(_ perform: @escaping Perform = { _, _ in nil }) { if self.perform == nil { self.perform = perform; enter() } }

    /// Events sent while another is being handled wait their turn, so each one sees a settled state.
    public func send(_ event: Event) {
        queue.append(event)
        guard !busy else { return }
        busy = true; defer { busy = false }
        while !queue.isEmpty { handle(queue.removeFirst()) }
    }

    private static var trace: Bool { ProcessInfo.processInfo.environment["FILES_TRACE"] != nil }

    private func handle(_ event: Event) {
        guard let m = machine.next(state, context, event) else {
            if Self.trace { print("[\(machine.id)] \(state.rawValue): \(event.kind.rawValue) ignored") }
            return
        }
        if Self.trace { print("[\(machine.id)] \(state.rawValue) -> \(m.state.rawValue) on \(event.kind.rawValue)") }
        if m.entered { visit += 1; timer?.cancel(); timer = nil; stopWork?(); stopWork = nil }
        if context != m.context { context = m.context }
        if state != m.state { state = m.state }
        for e in m.effects { _ = perform?(e) { [weak self] in self?.send($0) } }
        if m.entered { enter() }
    }

    private func enter() {
        let info = machine.info(state), now = visit
        if info.isFinal { perform = nil; return } // lets go of whatever `perform` was holding on to
        if let w = info.work { stopWork = perform?(w.effect(context)) { [weak self] e in if let self, self.visit == now { self.send(e) } } }
        if let t = info.timer {
            timer = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(t.milliseconds))
                if !Task.isCancelled, let self, self.visit == now { self.send(t.event) }
            }
        }
    }
}

/// For an effect that is one async job.
@MainActor public func job(_ work: @escaping @MainActor () async -> Void) -> (() -> Void) {
    let t = Task { await work() }
    return { t.cancel() }
}
