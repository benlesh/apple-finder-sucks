// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import StateMachine

/// The menu that hangs from the branch in the path bar.
public enum GitMenuMachine {
    public enum State: String, CaseIterable { case closed, reading, open, failed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case toggle(root: String), changed, found(GitDetails), failed(String), search(String), chosen, escape, clickedAway, tabChanged
        public enum Kind: String, CaseIterable { case toggle, changed, found, failed, search, chosen, escape, clickedAway, tabChanged }
        public var kind: Kind {
            switch self {
            case .toggle: .toggle; case .changed: .changed; case .found: .found; case .failed: .failed; case .search: .search
            case .chosen: .chosen; case .escape: .escape; case .clickedAway: .clickedAway; case .tabChanged: .tabChanged
            }
        }
    }

    public struct Context: Hashable {
        public var root = ""
        /// Stays up while it is read again, so nothing flickers.
        public var details: GitDetails?
        public var error: String?
        public var search = ""
        public init() {}

        public var branches: [GitBranch] {
            let all = details?.branches ?? []
            return search.isEmpty ? all : all.filter { $0.id.localizedCaseInsensitiveContains(search) }
        }
        /// What Return in the search field switches to.
        public var firstMatch: GitBranch? { search.isEmpty ? nil : branches.first { $0.elsewhere == nil && ($0.remote != nil || $0.name != details?.branch) } }
    }
    public enum Effect: Equatable { case read(String) }
    typealias M = Machine<State, Event, Context, Effect>
    private static let empty = M.Step("forget the last time") { c, e, _ in if case .toggle(let r) = e { c = Context(); c.root = r } }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git-menu", title: "Git menu", about: "Reads the branches, stashes and remote when it opens, and again when the repository changes.",
        initial: .closed,
        states: [.reading: .init(runs: .init("ask Git for the details") { .read($0.root) })],
        rules: [
            .on(.toggle, from: .closed, to: .reading, do: empty),
            .on(.toggle, from: .reading, .open, .failed, to: .closed),
            .on(.found, from: .reading, to: .open, do: .init("take the answer") { c, e, _ in if case .found(let d) = e { c.details = d; c.error = nil } }),
            .on(.failed, from: .reading, to: .failed, do: .init("keep the error") { c, e, _ in if case .failed(let m) = e { c.details = nil; c.error = m } }),
            .on(.changed, from: .reading, .open, .failed, to: .reading),
            .on(.search, from: .reading, .open, do: .init("narrow the branches") { c, e, _ in if case .search(let s) = e { c.search = s } }),
            .on(.chosen, from: .reading, .open, .failed, to: .closed),
            .on(.escape, from: .reading, .open, .failed, to: .closed),
            .on(.clickedAway, from: .reading, .open, .failed, to: .closed),
            .on(.tabChanged, from: .reading, .open, .failed, to: .closed),
        ])
}

/// What is being done to one repository. Every window that shows it shares this, so two things never run at once.
public enum GitActionMachine {
    public enum State: String, CaseIterable { case idle, asking, working, showingError }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case start(GitAction), yes(GitAction), no, worked(GitResult), failed(String), stop, dismissed
        public enum Kind: String, CaseIterable { case start, yes, no, worked, failed, stop, dismissed }
        public var kind: Kind { switch self { case .start: .start; case .yes: .yes; case .no: .no; case .worked: .worked; case .failed: .failed; case .stop: .stop; case .dismissed: .dismissed } }
    }
    public struct Context: Hashable { public var action: GitAction?; public var error = ""; public init() {} }
    public enum Effect: Equatable { case ask(GitAction), work(GitAction), report(GitResult), showError(String) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let take = M.Step("remember what to do") { c, e, _ in switch e { case .start(let a), .yes(let a): c.action = a; default: break } }
    private static let forget = M.Step("forget it") { c, _, _ in c = Context() }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git-action", title: "Git action", about: "One thing at a time in each repository: pull, push, switch and so on. The ones that could lose work ask first.",
        initial: .idle,
        states: [
            .asking: .init(runs: .init("ask the question") { .ask($0.action ?? .fetch) }),
            .working: .init(runs: .init("run Git") { .work($0.action ?? .fetch) }),
            .showingError: .init(runs: .init("show the error") { .showError($0.error) }),
        ],
        rules: [
            .on(.start, from: .idle, to: .asking, if: .init("it asks first") { _, e in if case .start(let a) = e { a.asksFirst } else { false } }, do: take),
            .on(.start, from: .idle, to: .working, do: take),
            .on(.yes, from: .asking, to: .working, do: take),
            .on(.no, from: .asking, to: .idle, do: forget),
            .on(.worked, from: .working, to: .idle, do: forget, .init("say so") { _, e, out in if case .worked(let r) = e { out.append(.report(r)) } }),
            .on(.failed, from: .working, to: .showingError, do: .init("remember the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.stop, from: .working, to: .idle, if: .init("it can be stopped") { c, _ in c.action?.canStop == true }, do: forget),
            .on(.dismissed, from: .showingError, to: .idle, do: forget),
        ])
}

/// The commit window.
public enum GitCommitMachine {
    public enum State: String, CaseIterable { case reading, editing, committing, unreadable, closed }
    public typealias Runner = MachineActor<State, Event, Context, Effect>

    public enum Event: MachineEvent {
        case found(GitDetails), failed(String), check(String, Bool), checkAll(Bool), message(String), amend(Bool), commit(push: Bool), worked(GitResult), cancel
        public enum Kind: String, CaseIterable { case found, failed, check, checkAll, message, amend, commit, worked, cancel }
        public var kind: Kind {
            switch self {
            case .found: .found; case .failed: .failed; case .check: .check; case .checkAll: .checkAll; case .message: .message
            case .amend: .amend; case .commit: .commit; case .worked: .worked; case .cancel: .cancel
            }
        }
    }

    public struct Context: Hashable {
        public var root: String
        public var details: GitDetails?
        public var chosen: Set<String> = []
        public var message = "", amend = false, push = false
        public var error: String?
        /// Files and folders to choose at first. Empty leaves it to what is staged.
        public var only: [String]
        public init(root: String, only: [String] = []) { self.root = root; self.only = only }

        public var files: [GitFile] { details?.files ?? [] }
        /// Finishing a merge needs every changed file. Leaving one out would undo the other side's work on it.
        public func isLocked(_ f: GitFile) -> Bool { f.isRepository || details?.operation != nil && f.mark != .untracked }
        public var canAmend: Bool { details?.hasCommit == true && details?.operation == nil }
        public var problem: String? { (details?.conflicts ?? 0) > 0 ? "Fix the conflicts first, then choose Add All." : nil }
        public var canCommit: Bool {
            guard let d = details, problem == nil, d.operation != .rebase, message.contains(where: { !$0.isWhitespace }) else { return false }
            return !chosen.isEmpty || amend || d.operation != nil
        }
        public var request: GitCommitRequest { GitCommitRequest(files: files.filter { chosen.contains($0.path) }, message: message, amend: amend) }

        mutating func take(_ d: GitDetails) {
            let first = details == nil
            details = d
            let usable = d.files.filter { !$0.isRepository }, staged = usable.filter(\.isStaged)
            // What was asked for, then what was staged on purpose, or everything when nothing was.
            let asked = GitTarget(root: root, paths: only)
            if first { chosen = Set((!only.isEmpty ? usable.filter { asked.contains($0.path) } : staged.isEmpty ? usable : staged).map(\.path)); message = d.suggestedMessage }
            else { chosen.formIntersection(usable.map(\.path)) }
            if d.operation != nil { chosen.formUnion(usable.filter { $0.mark != .untracked }.map(\.path)) }
            if !canAmend { amend = false }
        }
    }
    public enum Effect: Equatable { case read(String, opening: [String]), commit(GitCommitRequest), close(GitResult?, push: Bool) }
    typealias M = Machine<State, Event, Context, Effect>

    private static let ready = M.Guard("there is a message and something to commit") { c, _ in c.canCommit }

    public static let machine = Machine<State, Event, Context, Effect>(
        id: "git-commit", title: "Commit window", about: "Choose files, write a message, commit. After a failure the list is read again and the message stays.",
        initial: .reading,
        states: [
            .reading: .init(runs: .init("ask Git for the files") { .read($0.root, opening: $0.only) }),
            .committing: .init(runs: .init("commit the chosen files") { .commit($0.request) }),
            .closed: .init(isFinal: true),
        ],
        rules: [
            .on(.found, from: .reading, to: .editing, do: .init("take the files") { c, e, _ in if case .found(let d) = e { c.take(d) } }),
            .on(.failed, from: .reading, to: .unreadable, do: .init("keep the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.check, from: .editing, do: .init("add or leave out the file") { c, e, _ in
                guard case .check(let p, let on) = e, let f = c.files.first(where: { $0.path == p }), !c.isLocked(f) else { return }
                if on { c.chosen.insert(p) } else { c.chosen.remove(p) }
            }),
            .on(.checkAll, from: .editing, do: .init("add or leave out every file") { c, e, _ in
                guard case .checkAll(let on) = e else { return }
                for f in c.files where !c.isLocked(f) { if on { c.chosen.insert(f.path) } else { c.chosen.remove(f.path) } }
            }),
            .on(.message, from: .reading, .editing, do: .init("take the message") { c, e, _ in if case .message(let s) = e { c.message = s } }),
            .on(.amend, from: .editing, if: .init("there is a commit to amend") { c, _ in c.canAmend }, do: .init("swap in the last message, or take it out") { c, e, _ in
                guard case .amend(let on) = e, let last = c.details?.lastMessage else { return }
                c.amend = on
                if on, !c.message.contains(where: { !$0.isWhitespace }) { c.message = last } else if !on, c.message == last { c.message = "" }
            }),
            .on(.commit, from: .editing, to: .committing, if: ready, do: .init("drop the old error") { c, e, _ in if case .commit(let p) = e { c.push = p; c.error = nil } }),
            .on(.worked, from: .committing, to: .closed, do: .init("close, and push if asked") { c, e, out in if case .worked(let r) = e { out.append(.close(r, push: c.push)) } }),
            .on(.failed, from: .committing, to: .reading, do: .init("keep the error") { c, e, _ in if case .failed(let m) = e { c.error = m } }),
            .on(.cancel, from: .reading, .editing, .unreadable, to: .closed, do: .effect("close", .close(nil, push: false))),
            .on(.cancel, from: .committing, to: .reading, do: .init("say it was stopped") { c, _, _ in c.error = "The commit was stopped." }),
        ])
}
