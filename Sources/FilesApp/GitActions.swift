// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import StateMachine

/// Carries out what the Git menu asks for. There is one for each repository, shared by every window.
@MainActor final class GitWork {
    private static var all: [String: GitWork] = [:]
    static func on(_ root: String) -> GitWork {
        if let w = all[root] { return w }
        let w = GitWork(root); all[root] = w; return w
    }

    let root: String
    private let runner = GitActionMachine.Runner(GitActionMachine.machine, context: .init())
    /// The window it was started from, for the questions and the result.
    private weak var model: WindowModel?
    private var details: GitDetails?

    private init(_ root: String) {
        self.root = root
        runner.start { [unowned self] e, send in self.perform(e, send) }
    }

    var busy: Bool { runner.state != .idle }
    /// What Git is doing right now.
    var running: GitAction? { runner.state == .working ? runner.context.action : nil }
    func stop() { runner.send(.stop) }
    func start(_ a: GitAction, _ model: WindowModel, _ details: GitDetails? = nil) {
        guard !busy else { return NSSound.beep() }
        self.model = model; self.details = details
        runner.send(.start(a))
    }

    private func perform(_ e: GitActionMachine.Effect, _ send: @escaping GitActionMachine.Runner.Send) -> (() -> Void)? {
        switch e {
        case .ask(let a): ask(a) { send($0.map { .yes($0) } ?? .no) }
        case .work(let a):
            return job { [root] in
                do { let r = try await AppState.shared.source.git(a, in: root); Self.changed(root); send(.worked(r)) }
                catch { Self.changed(root); send(.failed(error.localizedDescription)) }
            }
        case .report(let r):
            guard let model else { return nil }
            model.say(r.message)
            if let sha = r.discarded, let undo = model.window?.undoManager {
                undo.registerUndo(withTarget: model) { m in MainActor.assumeIsolated { self.start(.undoDiscard(sha), m) } }
                undo.setActionName("Discard Changes")
            }
        case .showError(let m):
            guard let model else { send(.dismissed); return nil }
            FileActions(model: model).showError(m) { send(.dismissed) }
        }
        return nil
    }

    /// A worktree's branches live outside its folder, so watching the disk is not enough.
    static func changed(_ root: String) {
        for t in BrowserWindowController.all.flatMap(\.model.tabs) where t.git.context.info?.root == root { t.git.send(.changed) }
    }

    /// Answers with what to do, or nil for Cancel.
    private func ask(_ action: GitAction, _ answer: @escaping (GitAction?) -> Void) {
        guard let w = model?.window else { return answer(nil) }
        let a = NSAlert(), n = details?.usable ?? 0, files = n == 1 ? "1 uncommitted file" : "\(n.formatted()) uncommitted files"
        var buttons: [GitAction] = [], field: NSTextField?
        switch action {
        case .switchTo(let b, _):
            a.messageText = "Switch to \(b.name) with \(files)?"
            a.informativeText = "Stashing saves them on this Mac so you can restore them later. Bringing them along moves them to \(b.name), if they don\u{2019}t conflict with it."
            a.addButton(withTitle: "Stash and Switch"); a.addButton(withTitle: "Bring Changes")
            buttons = [.switchTo(b, .stash), .switchTo(b, .bring)]
        case .newBranch(let name):
            a.messageText = "New branch"
            a.informativeText = "It starts from \(details?.branch ?? "this commit")." + (n > 0 ? " Your \(files) will come along." : "")
            let f = NSTextField(string: name); f.frame = NSRect(x: 0, y: 0, width: 230, height: 24); f.placeholderString = "Branch name"; f.setAccessibilityLabel("Branch name")
            a.accessoryView = f; a.window.initialFirstResponder = f; field = f
            a.addButton(withTitle: "Create Branch"); buttons = [action]
        case .discardAll:
            a.alertStyle = .critical
            a.messageText = "Discard the changes in \(files)?"
            a.informativeText = "Changed files go back to the last commit, and new files are removed. You can undo this with \u{2318}Z until you close this window."
            a.addButton(withTitle: "Discard All Changes").hasDestructiveAction = true; buttons = [action]
        case .discard(let paths):
            let name = (paths[0] as NSString).lastPathComponent
            a.alertStyle = .critical
            a.messageText = "Discard the changes in \(paths.count == 1 ? "\u{201C}\(name)\u{201D}" : "\(paths.count.formatted()) items")?"
            a.informativeText = "Changed files go back to the last commit, and new files are removed. You can undo this with \u{2318}Z until you close this window."
            a.addButton(withTitle: "Discard Changes").hasDestructiveAction = true; buttons = [action]
        case .cancel(let o):
            a.messageText = "Cancel the \(o.rawValue)?"
            a.informativeText = "Everything goes back to how it was before the \(o.rawValue). Conflicts you have already fixed will be lost."
            a.addButton(withTitle: "Cancel the \(o.rawValue.capitalized)").hasDestructiveAction = true; buttons = [action]
        default: return answer(action)
        }
        let no = a.addButton(withTitle: { if case .cancel = action { "Keep Going" } else { "Cancel" } }()); no.keyEquivalent = "\u{1b}"
        a.beginSheetModal(for: w) { r in
            let i = r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard buttons.indices.contains(i) else { return answer(nil) }
            if let field {
                let name = field.stringValue.trimmingCharacters(in: .whitespaces)
                answer(name.isEmpty ? nil : .newBranch(name))
            } else { answer(buttons[i]) }
        }
    }
}

/// The files that are selected in a repository, and what can be done to them.
struct GitSelection {
    let info: GitInfo, items: [FileItem]
    private var marks: [GitMark] { items.compactMap { info.mark($0.name) } }
    var target: GitTarget { GitTarget(root: info.root, paths: items.map { info.path($0.name) }) }
    var ignorable: [GitIgnored] { items.map { GitIgnored(path: info.path($0.name), isFolder: $0.isDirectory) } }
    var canDiff: Bool { marks.contains { $0 != .ignored } }
    var canAdd: Bool { marks.contains { $0 != .ignored && $0 != .staged } }
    var canDiscard: Bool { canDiff && info.conflicts == 0 && info.commit != nil }
    /// Git has none of them yet. Ignoring the others would do nothing.
    var isNew: Bool { items.allSatisfy { info.mark($0.name) == .untracked } }
    var isIgnored: Bool { items.contains { info.mark($0.name) == .ignored } }
    /// Only one thing at a time has a past, and only if Git knows it.
    var hasHistory: Bool { items.count == 1 && !isNew && !isIgnored && info.commit != nil }
    var hasBlame: Bool { hasHistory && !items[0].isDirectory }
    var sides: [GitPanelMachine.Side] { (canDiff ? [.diff] : []) + (hasHistory ? [.history] : []) + (hasBlame ? [.blame] : []) }
    var these: String { items.count > 1 ? "These Items" : items[0].isDirectory ? "This Folder" : "This File" }
}

/// Remembers what GitHub or GitLab said about a commit, so a menu doesn't ask each time it opens.
@MainActor enum PullRequests {
    private static var answers: [String: (found: GitPullRequest?, at: Date)] = [:]
    private static var asking: [String: [(GitPullRequest?) -> Void]] = [:]
    private static func key(_ i: GitInfo) -> String { i.root + "\n" + (i.commit?.sha ?? "") }

    static func known(_ i: GitInfo) -> GitPullRequest? { answers[key(i)]?.found }
    /// Only ever called for a menu that someone opened. Looking at a folder asks nobody.
    static func find(_ i: GitInfo, then: @escaping (GitPullRequest?) -> Void) {
        let k = key(i)
        // One can be opened or merged at any time.
        if let a = answers[k], Date().timeIntervalSince(a.at) < 60 { return then(a.found) }
        asking[k, default: []].append(then)
        guard asking[k]?.count == 1 else { return }
        Task {
            let p = await AppState.shared.source.gitPullRequest(i)
            answers[k] = (p, Date())
            for t in asking.removeValue(forKey: k) ?? [] { t(p) }
        }
    }
}
