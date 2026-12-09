// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import StateMachine

/// The preview panel on the right of the window.
public enum PanelMachine {
    public enum State: String, CaseIterable { case automatic, previewOpen, previewClosed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        /// Says whether the selection would open the preview by itself.
        case togglePreview(previewable: Bool)
        /// Something is about to be shown in it, such as a diff.
        case open
        public enum Kind: String, CaseIterable { case togglePreview, open }
        public var kind: Kind { switch self { case .togglePreview: .togglePreview; case .open: .open } }
    }
    public struct Context: Hashable { public init() {} }
    public enum Effect: Equatable {}
    typealias M = Machine<State, Event, Context, Effect>

    private static let previewable = M.Guard("the selection previews by itself") { _, e in e == .togglePreview(previewable: true) }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "panel", title: "Side panel", about: "The preview. Automatic opens it when one file is selected, unless Settings turns that off or leaves out its kind.",
        initial: .automatic,
        rules: [
            .on(.togglePreview, from: .automatic, to: .previewClosed, if: previewable),
            .on(.togglePreview, from: .automatic, to: .previewOpen),
            .on(.togglePreview, from: .previewOpen, to: .previewClosed),
            .on(.togglePreview, from: .previewClosed, to: .automatic, if: previewable),
            .on(.togglePreview, from: .previewClosed, to: .previewOpen),
            .on(.open, from: .automatic, .previewClosed, to: .previewOpen),
        ])

    /// Whether the preview is on screen.
    public static func showsPreview(_ s: State, previewable: Bool) -> Bool { s == .previewOpen || s == .automatic && previewable }
}

/// The sort and group options that hang from the toolbar.
public enum SortOptionsMachine {
    public enum State: String, CaseIterable { case closed, open }
    public typealias Runner = MachineActor<State, Event, Context, Effect>
    public enum Event: String, MachineEvent, CaseIterable { case toggle, escape, clickedAway, tabChanged
        public typealias Kind = Event
        public var kind: Event { self }
    }
    public struct Context: Hashable { public init() {} }
    public enum Effect: Equatable { case watchForEscape }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "sort-options", title: "Sort options", about: "Open or closed. Escape is watched for, because the popover doesn't always have the keyboard.",
        initial: .closed,
        states: [.open: .init(runs: .init("watch for Escape") { _ in .watchForEscape })],
        rules: [
            .on(.toggle, from: .closed, to: .open),
            .on(.toggle, from: .open, to: .closed),
            .on(.escape, from: .open, to: .closed),
            .on(.clickedAway, from: .open, to: .closed),
            .on(.tabChanged, from: .open, to: .closed),
        ])
}

/// The short message at the bottom of the window.
public enum NoticeMachine {
    public enum State: String, CaseIterable { case hidden, showing }
    public typealias Runner = MachineActor<State, Event, Context, Effect>
    public enum Event: MachineEvent {
        case say(String), timeUp
        public enum Kind: String, CaseIterable { case say, timeUp }
        public var kind: Kind { switch self { case .say: .say; case .timeUp: .timeUp } }
    }
    public struct Context: Hashable { public var text = ""; public init() {} }
    public enum Effect: Equatable {}

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "notice", title: "Notice", about: "A short message. A new one starts the time again.",
        initial: .hidden,
        states: [.showing: .init(after: .init(4000, .timeUp))],
        rules: [
            .onAny(.say, to: .showing, do: .init("set the text") { c, e, _ in if case .say(let s) = e { c.text = s } }),
            .on(.timeUp, from: .showing, to: .hidden),
        ])
}

/// Dragging a tab: along the bar to reorder, or out of it to make or join a window.
public enum TabDragMachine {
    public enum State: String, CaseIterable { case idle, pressed, sliding, carryingTab, carryingWindow }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    /// Places are in the tab bar, with y going down.
    public struct Point: Hashable { public var x: Double, y: Double; public init(x: Double, y: Double) { self.x = x; self.y = y } }

    public enum Event: MachineEvent {
        case press(UUID, at: Point), move(Point, tabs: Int), release
        public enum Kind: String, CaseIterable { case press, move, release }
        public var kind: Kind { switch self { case .press: .press; case .move: .move; case .release: .release } }
    }
    public struct Context: Hashable {
        public var tab: UUID?
        public var start = Point(x: 0, y: 0)
        public init() {}
    }
    public enum Effect: Equatable { case show(UUID), slide(UUID, to: Point), tearOff(UUID), liftWindow, followMouse, drop(UUID), settle }
    typealias M = Machine<State, Event, Context, Effect>

    public static let barHeight = 44.0, slack = 4.0, pull = 30.0

    private static let still = M.Guard("moved less than 4 points") { c, e in if case .move(let p, _) = e { abs(p.x - c.start.x) < slack && abs(p.y - c.start.y) < slack } else { false } }
    private static let only = M.Guard("it is the only tab") { _, e in if case .move(_, let n) = e { n == 1 } else { false } }
    private static let outside = M.Guard("30 points outside the bar") { _, e in if case .move(let p, _) = e { p.y < -pull || p.y > barHeight + pull } else { false } }
    private static func with(_ name: String, _ f: @escaping (UUID) -> Effect) -> M.Step { .init(name) { c, _, out in if let t = c.tab { out.append(f(t)) } } }
    private static let slide = M.Step("slide the tab, reorder the others") { c, e, out in if case .move(let p, _) = e, let t = c.tab { out.append(.slide(t, to: p)) } }
    private static let tear = with("put the tab in its own window") { .tearOff($0) }
    private static let forget = M.Step("forget the tab") { c, _, _ in c.tab = nil }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "tab-drag", title: "Dragging a tab", about: "A tab that is slid along the bar reorders. Pulled out, it becomes a window, which can be dropped on another bar.",
        initial: .idle,
        rules: [
            .on(.press, from: .idle, to: .pressed, do: .init("switch to the tab") { c, e, out in if case .press(let t, let p) = e { c.tab = t; c.start = p; out.append(.show(t)) } }),
            .on(.move, from: .pressed, if: still),
            .on(.move, from: .pressed, to: .carryingWindow, if: only, do: .effect("pick up the window", .liftWindow)),
            .on(.move, from: .pressed, .sliding, to: .carryingTab, if: outside, do: tear),
            .on(.move, from: .pressed, to: .sliding, do: slide),
            .on(.move, from: .sliding, do: slide),
            .on(.move, from: .carryingTab, .carryingWindow, do: .effect("follow the mouse", .followMouse)),
            .on(.release, from: .pressed, .sliding, to: .idle, do: forget, .effect("settle into place", .settle)),
            .on(.release, from: .carryingTab, .carryingWindow, to: .idle, do: with("join the tab bar below, or stay a window") { .drop($0) }, forget),
        ])
}
