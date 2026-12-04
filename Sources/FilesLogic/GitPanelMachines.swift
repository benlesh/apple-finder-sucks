// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import StateMachine

/// The switch at the top of the side panel: Preview, Diff, History or Blame. The choice stays while other files are selected.
public enum GitPanelMachine {
    public enum State: String, CaseIterable { case preview, nothing, reading, shown, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Side: String, CaseIterable, Sendable { case preview, diff, history, blame
        public var title: String { rawValue.capitalized }
    }
    /// What is selected, and what can be shown for it besides the preview.
    public struct Files: Hashable {
        public var target: GitTarget, isFolder: Bool, sides: [Side]
        public init(target: GitTarget, isFolder: Bool = false, sides: [Side]) { self.target = target; self.isFolder = isFolder; self.sides = sides }
    }
    public enum Content: Hashable { case diff(GitDiff), history(GitHistory), blame(GitBlame)
        public var side: Side { switch self { case .diff: .diff; case .history: .history; case .blame: .blame } }
    }

    public enum Event: MachineEvent {
        case show(Side), select(Files?), changed, found(Content), failed(String)
        public enum Kind: String, CaseIterable { case show, select, changed, found, failed }
        public var kind: Kind { switch self { case .show: .show; case .select: .select; case .changed: .changed; case .found: .found; case .failed: .failed } }
    }
    public struct Context: Hashable {
        public var side = Side.diff
        /// nil when the panel is closed, or Git has nothing to say about the selected files.
        public var files: Files?
        /// Stays up while the same files are read again, so nothing flickers.
        public var content: Content?
        public var error: String?
        public init() {}
    }
    public enum Effect: Equatable { case read(Side, Files?) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let pick = M.Step("remember the side") { c, e, _ in
        guard case .show(let s) = e, s != c.side else { return }
        c.side = s; c.content = nil; c.error = nil
    }
    private static let take = M.Step("remember the files, and drop what was shown for others") { c, e, _ in
        guard case .select(let f) = e else { return }
        if f?.target != c.files?.target || f?.sides.contains(c.side) != true { c.content = nil; c.error = nil }
        c.files = f
    }
    private static let preview = M.Guard("it is the preview") { _, e in e == .show(.preview) }
    private static let has = M.Guard("the files have that side") { c, e in
        switch e {
        case .show(let s): c.files?.sides.contains(s) == true
        case .select(let f): f?.sides.contains(c.side) == true
        default: false
        }
    }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git-panel", title: "Git in the side panel", about: "Preview, Diff, History or Blame. What Git says is read for the selected files, and again when they change.",
        initial: .preview,
        states: [.reading: .init(runs: .init("ask Git") { .read($0.side, $0.files) })],
        rules: [
            .onAny(.show, to: .preview, if: preview, do: .init("drop what was shown") { c, _, _ in c.content = nil; c.error = nil }),
            .onAny(.show, to: .reading, if: has, do: pick),
            .onAny(.show, to: .nothing, do: pick),
            .on(.select, from: .preview, do: take),
            .on(.select, from: .nothing, .reading, .shown, .failed, to: .reading, if: has, do: take),
            .on(.select, from: .nothing, .reading, .shown, .failed, to: .nothing, do: take),
            .on(.changed, from: .reading, .shown, .failed, to: .reading),
            .on(.found, from: .reading, to: .shown, do: .init("take the answer") { c, e, _ in if case .found(let x) = e { c.content = x; c.error = nil } }),
            .on(.failed, from: .reading, to: .failed, do: .init("keep the error") { c, e, _ in if case .failed(let m) = e { c.content = nil; c.error = m } }),
        ])
}

/// The commit that is chosen in History, and what it changed.
public enum GitHistoryMachine {
    public enum State: String, CaseIterable { case empty, reading, shown, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case list(GitTarget, GitHistory), want(GitTarget, GitHistory.Entry), choose(String), found(GitDiff), failed(String)
        public enum Kind: String, CaseIterable { case list, want, choose, found, failed }
        public var kind: Kind { switch self { case .list: .list; case .want: .want; case .choose: .choose; case .found: .found; case .failed: .failed } }
    }
    public struct Context: Hashable {
        public var target: GitTarget?
        public var entries: [GitHistory.Entry] = []
        public var chosen: String?
        public var diff: GitDiff?
        public var error: String?
        /// A commit clicked in Blame, to choose when the list for that file arrives.
        public var wanted: GitHistory.Entry?, wantedIn: GitTarget?
        public init() {}
        public var entry: GitHistory.Entry? { entries.first { $0.id == chosen } }

        mutating func take(_ t: GitTarget, _ h: GitHistory) {
            let was = t == target ? entry : nil, want = wantedIn == t ? wanted : nil
            entries = h.entries
            // A commit can be older than the ones that were read.
            if let e = want ?? (h.hasMore ? was : nil), e.isCommitted, !entries.contains(where: { $0.id == e.id }) { entries.append(e) }
            let now = [want?.id, was?.id].compactMap { $0 }.first { id in entries.contains { $0.id == id } } ?? entries.first?.id
            if t != target || now != chosen || now == nil { diff = nil; error = nil }
            target = t; chosen = now; wanted = nil; wantedIn = nil
        }
    }
    public enum Effect: Equatable { case read(GitHistory.Entry?, GitTarget?) }
    typealias M = Machine<State, Event, Context, Effect>

    private static func after(_ c: Context, _ e: Event) -> Context { var n = c; if case .list(let t, let h) = e { n.take(t, h) }; return n }
    private static let take = M.Step("take the commits, and choose the wanted one, the same one or the newest") { c, e, _ in c = after(c, e) }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git-history", title: "History", about: "The chosen commit and what it changed. A commit never changes, so it isn't read again when the list is.",
        initial: .empty,
        states: [.reading: .init(runs: .init("ask Git what it changed") { .read($0.entry, $0.target) })],
        rules: [
            .onAny(.want, do: .init("remember it for when the list comes") { c, e, _ in if case .want(let t, let x) = e { c.wanted = x; c.wantedIn = t } }),
            .onAny(.list, to: .empty, if: .init("there are none") { c, e in after(c, e).chosen == nil }, do: take),
            .on(.list, from: .shown, if: .init("the same commit stays chosen") { c, e in let n = after(c, e); return n.diff != nil && n.entry?.isCommitted == true && n.entry == c.entry }, do: take),
            .onAny(.list, to: .reading, do: take),
            .on(.choose, from: .reading, .shown, .failed, to: .reading, if: .init("it is another one in the list") { c, e in if case .choose(let id) = e { id != c.chosen && c.entries.contains { $0.id == id } } else { false } },
                do: .init("choose it") { c, e, _ in if case .choose(let id) = e { c.chosen = id; c.diff = nil; c.error = nil } }),
            .on(.found, from: .reading, to: .shown, do: .init("take the diff") { c, e, _ in if case .found(let d) = e { c.diff = d; c.error = nil } }),
            .on(.failed, from: .reading, to: .failed, do: .init("keep the error") { c, e, _ in if case .failed(let m) = e { c.diff = nil; c.error = m } }),
        ])
}
