// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import StateMachine

/// A Mac setting the installer can change. The names are the ones used in the app's Info.plist.
public enum InstallerSetting: String, CaseIterable, Hashable {
    case showInFinder, drives
    /// macOS shows a popup before it makes this change, so the person gets a page about it first.
    public var hasPopup: Bool { self == .drives }
}

/// How the app installs itself, when it is opened anywhere but in an Applications folder.
public enum InstallerMachine {
    public enum State: String, CaseIterable { case choosing, glowing, sulking, installing, notInstalled, explaining, changing, tidying, opening, stuck, finished }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        /// `drop` on the folder and `click` on the button do the same thing. Only the face Jobs makes about it is different. `waited`: he is done.
        /// `installed` brings the settings the app needs that aren't set yet.
        case drop, click, waited, installed([InstallerSetting]), failed(String), retry, change, skip, changed, tidied, open, opened
        public enum Kind: String, CaseIterable { case drop, click, waited, installed, failed, retry, change, skip, changed, tidied, open, opened }
        public var kind: Kind {
            switch self {
            case .drop: .drop; case .click: .click; case .waited: .waited; case .installed: .installed; case .failed: .failed; case .retry: .retry
            case .change: .change; case .skip: .skip; case .changed: .changed; case .tidied: .tidied; case .open: .open; case .opened: .opened
            }
        }
    }
    public struct Context: Hashable {
        /// Still to do. The first one is the one on screen.
        public var settings: [InstallerSetting] = []
        public var error: String?
        public init() {}
    }
    public enum Effect: Equatable { case install, change(InstallerSetting), tidy, open, quit }

    private typealias M = Machine<State, Event, Context, Effect>
    /// The settings left after this event. The install brings the list. Anything else is about the first one, and finishes it.
    private static func left(_ c: Context, _ e: Event) -> ArraySlice<InstallerSetting> { if case .installed(let s) = e { s[...] } else { c.settings.dropFirst() } }
    private static let popupNext = M.Guard("the next setting has a popup") { c, e in left(c, e).first?.hasPopup == true }
    private static let silentNext = M.Guard("the next setting has no popup") { c, e in left(c, e).first?.hasPopup == false }
    private static let moveOn = M.Step("on to the next setting") { c, e, _ in c.settings = Array(left(c, e)); c.error = nil }
    private static let note = M.Step("note the settings to change") { c, e, _ in if case .installed(let s) = e { c.settings = s } }
    private static let remember = M.Step("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }
    private static let forget = M.Step("forget the error") { c, _, _ in c.error = nil }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "installer", title: "Installing itself", about: "Drag the app or click the button: both install it, after Jobs has reacted. Then the downloaded copy goes to the Trash and the installed one opens. A setting with a popup is never changed before its page has been shown.",
        initial: .choosing,
        states: [
            .glowing: .init(after: .init(3000, .waited)),
            .sulking: .init(after: .init(2000, .waited)),
            .installing: .init(runs: .init("copy the app") { _ in .install }),
            .changing: .init(runs: .init("change the first setting") { .change($0.settings[0]) }),
            .tidying: .init(runs: .init("move the downloaded copy to the Trash") { _ in .tidy }),
            .opening: .init(runs: .init("open the app") { _ in .open }),
            .finished: .init(isFinal: true),
        ],
        rules: [
            .on(.drop, from: .choosing, to: .glowing),
            .on(.click, from: .choosing, to: .sulking),
            .on(.waited, from: .glowing, .sulking, to: .installing),
            .on(.installed, from: .installing, to: .explaining, if: popupNext, do: note),
            .on(.installed, from: .installing, to: .changing, if: silentNext, do: note),
            .on(.installed, from: .installing, to: .tidying, do: note),
            .on(.failed, from: .installing, to: .notInstalled, do: remember),
            .on(.retry, from: .notInstalled, to: .installing, do: forget),

            .on(.change, from: .explaining, to: .changing, do: forget),
            .on(.skip, from: .explaining, to: .explaining, if: popupNext, do: moveOn),
            .on(.skip, from: .explaining, to: .changing, if: silentNext, do: moveOn),
            .on(.skip, from: .explaining, to: .tidying, do: moveOn),
            .on(.changed, from: .changing, to: .explaining, if: popupNext, do: moveOn),
            .on(.changed, from: .changing, to: .changing, if: silentNext, do: moveOn),
            .on(.changed, from: .changing, to: .tidying, do: moveOn),
            .on(.failed, from: .changing, to: .explaining, do: remember),

            .on(.tidied, from: .tidying, to: .opening),
            .on(.failed, from: .tidying, .opening, to: .stuck, do: remember),
            .on(.open, from: .stuck, to: .opening, do: forget),
            .on(.opened, from: .opening, to: .finished, do: .effect("quit", .quit)),
        ])

    /// Quitting now could leave something half done. These all end by themselves.
    public static func isBusy(_ s: State) -> Bool { [.installing, .changing, .tidying, .opening].contains(s) }
}

/// The face Steve Jobs makes at the edge of the window.
public enum InstallerFace: String, CaseIterable {
    case skeptical, pleased, aroused, glowing, sulky
    /// `dragged` is how much of the way to the folder the app has come, from 0 to 1, or nil when nobody is dragging it.
    public static func showing(_ s: InstallerMachine.State, pointing: Bool, dragged: Double?) -> InstallerFace? {
        switch s {
        case .choosing: if let dragged { dragged < 0.75 ? .pleased : .aroused } else { pointing ? .skeptical : nil }
        case .glowing: .glowing
        case .sulking: .sulky
        default: nil
        }
    }
}
