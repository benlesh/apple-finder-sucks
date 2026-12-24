// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
@testable import FilesCore
@testable import FilesLogic
import Foundation
import StateMachine
import Testing

/// Checks the machine's shape, then tries every sample event in every situation that can be reached.
/// "Proven" here means: for these sample events, with nothing left untried.
private func prove<S, E, C, F>(_ m: Machine<S, E, C, F>, from c: C, also: [(S, C)] = [], limit: Int = 50_000, simplify: @escaping (inout C) -> Void = { _ in },
                               events: @escaping (S, C) -> [E], promise: @escaping (S, C, [F]) -> String? = { _, _, _ in nil }) {
    #expect(m.problems() == [])
    var unused: Set<String>?, states: Set<S> = [], count = 0
    for (s, start) in [(m.initial, c)] + also {
        let r = m.explore(from: start, state: s, limit: limit, simplify: simplify, events: events, promise: promise)
        #expect(r.failure == nil, "\(r.failure ?? "")")
        #expect(r.finished, "\(m.id) was not walked to the end")
        unused = unused.map { $0.intersection(r.unusedRules) } ?? Set(r.unusedRules); states.formUnion(r.states); count += r.count
    }
    #expect(unused == [], "rules of \(m.id) that never ran")
    #expect(states == Set(S.allCases), "states of \(m.id) that were never reached")
    print("proved \(m.id): \(count) situations")
}

private func file(_ p: String) -> FileItem { FileItem(path: p, isDirectory: false, size: 1, modified: Date(timeIntervalSince1970: 0)) }

@Suite struct Machines {
    @Test func graphsAreUpToDate() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/machines")
        for g in AllMachines.graphs {
            let saved = try? String(contentsOf: dir.appendingPathComponent("\(g.id).dot"), encoding: .utf8)
            #expect(saved == g.dot, "\(g.id) changed. Run scripts/graphs.sh and look at the new graph.")
        }
        #expect(Set(AllMachines.graphs.map(\.id)).count == 20)
    }

    @Test func folder() {
        let a = file("/a/x"), b = file("/a/.y")
        var bySize = SortSpec(); bySize.levels = [SortLevel(.size)]
        prove(FolderMachine.machine, from: .init(path: "/a"), limit: 100_000, simplify: { $0.version = 0 }, events: { s, c in
            var e: [FolderMachine.Event] = [.back, .forward, .up, .changedOnDisk, .reload(select: "/a/x"), .reload(select: nil), .failed("gone"),
                .listed([a, b], free: 1, sort: c.sort), .listed([b], free: 1, sort: c.sort), .arranged([FileSection(title: nil, items: c.showHidden ? c.items : c.items.filter { !$0.isHidden })]),
                .showHidden(!c.showHidden), .select(["/a/x", "/a/.y"]), .select([]), .reveal("/a/x"), .revealed("/a/x"), .go(c.path, select: "/a/x")]
            if c.back.count + c.forward.count < 2 { e += [.go("/a", select: nil), .go("/b", select: nil)] }
            // Every way through history with searches in it is walked in historyWithSearches().
            if c.back.isEmpty, c.forward.isEmpty, c.sort == SortSpec(), c.sortScope == .folder, c.showHidden { e.append(.search(1)) }
            if c.back.count >= 2 || c.path == "/" { e.removeAll { $0 == .up } }
            // The sort is stored, never decided on, so one change from each side is enough.
            if c.back.isEmpty, c.forward.isEmpty { e += [.sort(c.sort == bySize ? SortSpec() : bySize), .sortScope(.everywhere)] }
            return e
        }, promise: { s, c, _ in
            if s == .ready, c.error != nil { return "files and an error at the same time" }
            if s == .failed, c.error == nil { return "failed without saying why" }
            if s == .failed, !c.items.isEmpty { return "files left over after a failure" }
            if s == .ready, c.wanted != nil { return "still waiting to select something" }
            if !c.showHidden, s == .ready, c.sections.flatMap(\.items).contains(where: \.isHidden) { return "dot files shown when hidden" }
            if c.back.last == c.stop || c.forward.last == c.stop { return "the page before or after is this one" }
            return nil
        })
    }

    /// Only the history, with searches in it: listing is answered at once, and the files are left out.
    @Test func historyWithSearches() {
        let r = FolderMachine.machine.explore(from: .init(path: "/a"), state: .listing, simplify: { $0.version = 0 }, events: { s, c in
            if s == .listing { return [.listed([], free: nil, sort: c.sort)] }
            if s == .arranging { return [.arranged([])] }
            var e: [FolderMachine.Event] = [.back, .forward, .up, .go(c.path, select: nil)]
            if c.back.count + c.forward.count < 3 { e += [.go("/a", select: nil), .go("/b", select: nil), .search(1), .search(2)] }
            if c.back.count >= 3 || c.path == "/" { e.removeAll { $0 == .up } }
            return e
        }, promise: { _, c, _ in c.back.last == c.stop || c.forward.last == c.stop ? "the page before or after is this one" : nil })
        #expect(r.failure == nil, "\(r.failure ?? "")")
        #expect(r.finished, "folder history was not walked to the end")
        print("walked folder history: \(r.count) situations")
    }

    @Test func topOfTheDiskHasNoParent() { #expect(FolderMachine.machine.next(.ready, .init(path: "/"), .up) == nil) }

    @Test func historyGoesBackAndForward() {
        var c = FolderMachine.Context(path: "/a"), s = FolderMachine.State.listing
        func send(_ e: FolderMachine.Event) { if let m = FolderMachine.machine.next(s, c, e) { s = m.state; c = m.context } }
        send(.go("/a/b", select: nil)); send(.go("/c", select: nil)); send(.back)
        #expect(c.path == "/a/b" && c.forward == [.folder("/c")])
        send(.back); #expect(c.path == "/a" && c.wanted == "/a/b", "the folder you left gets selected")
        send(.forward); send(.forward); #expect(c.path == "/c" && c.forward.isEmpty && c.back == [.folder("/a"), .folder("/a/b")])
        send(.back); send(.go("/d", select: nil)); #expect(c.forward.isEmpty)
    }

    @Test func searchesArePagesInHistory() {
        var c = FolderMachine.Context(path: "/a"), s = FolderMachine.State.ready
        c.selection = ["/a/x"]
        func send(_ e: FolderMachine.Event) { if let m = FolderMachine.machine.next(s, c, e) { s = m.state; c = m.context } }
        send(.search(1)); #expect(c.search == 1 && c.back == [.folder("/a")] && s == .ready)
        send(.back); #expect(c.search == nil && c.path == "/a" && s == .ready && c.selection == ["/a/x"], "Back shows the folder as it was, without listing it again")
        send(.forward); #expect(c.search == 1 && c.forward.isEmpty && s == .ready, "Forward shows the search again")
        send(.go("/b", select: nil)); #expect(c.search == nil && c.path == "/b" && c.back == [.folder("/a"), .search(1)] && s == .listing)
        send(.back); #expect(c.search == 1 && c.forward == [.folder("/b")])
        send(.back); #expect(c.search == nil && c.path == "/a" && s == .listing && c.forward == [.folder("/b"), .search(1)])
        for e in [.listed([], free: nil, sort: c.sort), .arranged([])] as [FolderMachine.Event] { send(e) }
        send(.search(2)); #expect(c.back == [.folder("/a")] && c.forward.isEmpty, "a new search drops the pages ahead")
        send(.go("/a", select: "/a/y")); #expect(c.search == nil && c.selection == ["/a/y"] && c.back == [.folder("/a"), .search(2)] && s == .ready, "going to the folder behind a search shows it")
    }

    /// A change on disk used to cancel the load that was going to select the new folder.
    @Test func reloadKeepsWhatWasWanted() {
        var c = FolderMachine.Context(path: "/a"), s = FolderMachine.State.ready
        for e in [.reload(select: "/a/x"), .changedOnDisk, .listed([file("/a/x")], free: nil, sort: c.sort), .arranged([FileSection(title: nil, items: [file("/a/x")])])] as [FolderMachine.Event] {
            let m = FolderMachine.machine.next(s, c, e)!; s = m.state; c = m.context
        }
        #expect(s == .ready && c.selection == ["/a/x"] && c.reveal == "/a/x")
    }

    @Test func search() {
        var q = SearchQuery(folder: "/"); q.terms = [.init("x")]; var r = q; r.terms = [.init("xy")]
        let blank = SearchQuery(folder: "/"), hits = [SearchHit(item: file("/x"), place: .name, pieces: [])]
        prove(SearchMachine.machine, from: .init(query: blank), also: [(.waiting, .init(query: q))], events: { _, _ in
            [.ask(q), .ask(r), .ask(blank), .again, .pause, .partial(hits), .results(hits, seconds: 1), .results([], seconds: 1), .failed("bad"), .select(["/x"]), .select([])]
        }, promise: { s, c, _ in
            if (s == .blank) != c.query.isEmpty { return "\(s) with \(c.query.isEmpty ? "no" : "a") question" }
            if s == .found, c.hits.isEmpty { return "found, with nothing to show" }
            if s == .nothing || s == .blank, !c.hits.isEmpty { return "results that don't belong to the question" }
            if (s == .failed) != (c.error != nil), s != .waiting, s != .searching { return "error and state disagree" }
            return nil
        })
    }

    @Test func name() {
        prove(NameMachine.machine, from: .init(), events: { _, _ in
            [.newFolder(in: "/a"), .created("/a/n"), .rename("/a/x"), .rename("/a/y"), .shown("/a/x"), .shown("/a/n"), .tooLong,
             .finish("x"), .finish(" new "), .finish("  "), .cancel, .left, .saved, .failed("taken")]
        }, promise: { s, c, _ in
            s == .saving && (c.name.isEmpty || c.name == (c.path as NSString).lastPathComponent) ? "saving a name that didn't change" : nil
        })
        // Escape first cancels, then the field reports that editing ended. That must not save.
        let c = NameMachine.machine.next(.editing, .init(), .cancel)!
        #expect(NameMachine.machine.next(c.state, c.context, .finish("new")) == nil)
    }

    @Test func path() {
        typealias P = PathMachine
        let rows = ["/h/a", "/h/b"].map { P.Row(.place, $0, title: $0, detail: "", folder: true) }, one = [P.Row(.place, "/h/f.txt", title: "f.txt", detail: "")]
        // Kept small on purpose: every row and text multiplies the situations to walk. ⌘Return is checked on its own below.
        let recents = [rows[0], P.Row(.saved, "id", title: "Big files", detail: "size:>100MB")]
        let found = [P.Row(.goTo, "/h/docs", title: "Go to docs", detail: "~", folder: true)], kinds = [P.Row(.value, "kind:pdf ", title: "kind:pdf", detail: "PDFs")]
        // What to open is only read by the work that opens it, and each way into that work sets it again.
        prove(P.machine, from: .init(), simplify: { $0.target = ""; $0.fallback = nil; $0.newTab = false }, events: { _, _ in
            [.open(current: "/h", home: "/h", recents: recents, text: nil), .typed("~/x"), .typed(""), .typed("docs"), .typed("kind:p"),
             .found(found), .found(kinds), .found([]), .up, .down, .hover(0), .complete,
             .enter(.here), .enter(.everywhere), .pick(0), .pick(1), .forget, .opened, .missing("no"), .cancel, .lostFocus, .tabChanged]
        }, promise: { s, c, out in
            if let p = c.picked, !c.rows.indices.contains(p) { return "highlights a row that isn't there" }
            if s == .notFound, c.error == nil { return "not found without saying so" }
            if s == .checking, c.target.isEmpty, c.fallback == nil, !c.text.isEmpty { return "nothing to open" }
            if out.contains(where: { if case .search(let t, _) = $0 { t.isEmpty } else { false } }) { return "searches for nothing" }
            if s == .looking || s == .suggestions, c.intent == .search, !Omnibox.searchText(c.text).isEmpty, c.rows.first?.kind != .search { return "a search that isn't the first row" }
            return nil
        })
        // Return while suggestions are being looked up waits for them, so a fast typist still gets there.
        var c = P.Context(); c.current = "/h"; c.home = "/h"; c.text = "~/a"
        let wait = P.machine.next(.looking, c, .enter(.newTab))!, go = P.machine.next(wait.state, wait.context, .found(rows))!
        #expect(go.state == .checking && go.context.target == "~/a" && go.context.fallback == "/h/a" && go.context.newTab)
        // A typed folder opens itself, not the first thing in it.
        c.text = "~/a/"; c.rows = one; c.picked = 0
        let open = P.machine.next(.suggestions, c, .enter(.here))!
        #expect(open.state == .checking && open.context.target == "~/a/" && open.context.fallback == "/h/f.txt")
    }

    /// A word searches at once, before the disk answers. A folder with that name is a row away.
    @Test func searchFromTheBar() {
        typealias P = PathMachine
        let m = P.machine
        var c = P.machine.next(.closed, .init(), .open(current: "/h/p", home: "/h", recents: [], text: nil))!.context
        let typed = m.next(.recents, c, .typed("docs"))!
        #expect(typed.state == .looking && typed.context.rows.map(\.kind) == [.search] && typed.context.picked == 0)
        #expect(typed.context.rows[0].detail == "in ~/p")
        c = typed.context
        #expect(m.next(.looking, c, .enter(.here))?.effects == [.search("docs", newTab: false), .focusFiles])
        #expect(m.next(.looking, c, .enter(.newTab))?.effects == [.search("docs", newTab: true), .focusFiles])
        #expect(m.next(.looking, c, .enter(.everywhere))?.effects == [.search("docs in:everywhere", newTab: false), .focusFiles])
        #expect(m.next(.looking, c, .enter(.repo))?.effects == [.search("docs in:repo", newTab: false), .focusFiles])

        let docs = P.Row(.goTo, "/h/p/docs", title: "Go to docs", detail: "~/p", folder: true)
        let listed = m.next(.looking, c, .found([docs]))!
        #expect(listed.context.rows.map(\.kind) == [.search, .goTo] && listed.context.picked == 0, "Return still searches")
        let down = m.next(listed.state, listed.context, .down)!, go = m.next(down.state, down.context, .enter(.here))!
        #expect(go.state == .checking && go.context.target == "\"/h/p/docs\"")
        let tab = m.next(down.state, down.context, .complete)!
        #expect(tab.state == .looking && tab.context.text == "~/p/docs/", "Tab puts the folder in the text")

        // ? forces a search, even for something that looks like a path.
        let forced = m.next(.recents, c, .typed("?~/x"))!
        #expect(m.next(forced.state, forced.context, .enter(.here))?.effects == [.search("~/x", newTab: false), .focusFiles])

        // Values for a qualifier complete with Tab, and Return still searches what is typed.
        let kind = m.next(.recents, c, .typed("x kind:p"))!, values = m.next(kind.state, kind.context, .found([P.Row(.value, "x kind:pdf ", title: "kind:pdf", detail: "")]))!
        #expect(m.next(values.state, values.context, .complete)?.context.text == "x kind:pdf ")
        #expect(m.next(values.state, values.context, .enter(.here))?.effects.first == .search("x kind:p", newTab: false))
    }

    /// The list on focus: places and saved searches. ⇧Delete forgets a place.
    @Test func recentPlaces() {
        typealias P = PathMachine
        let m = P.machine
        let rows = [P.Row(.place, "/a", title: "a", detail: ""), P.Row(.saved, "s1", title: "Big", detail: "")]
        let open = m.next(.closed, .init(), .open(current: "/h", home: "/h", recents: rows, text: "invoice"))!
        #expect(open.context.text == "invoice" && open.context.picked == nil)
        #expect(m.next(.recents, open.context, .enter(.here))?.state == .closed, "Return on the search as it was just closes the bar")
        var c = m.next(.recents, open.context, .down)!.context
        let forgot = m.next(.recents, c, .forget)!
        #expect(forgot.effects == [.forget("/a")] && forgot.context.rows == [rows[1]] && forgot.context.picked == 0)
        c = m.next(.recents, c, .down)!.context
        #expect(m.next(.recents, c, .forget) == nil, "a saved search isn't forgotten this way")
        #expect(m.next(.recents, c, .enter(.newTab))?.effects == [.openSaved("s1", newTab: true), .focusFiles])
    }

    @Test func fileJob() {
        prove(JobMachine.machine, from: .init(), events: { _, _ in [.start(askFirst: true), .start(askFirst: false), .yes, .no, .worked, .failed("no"), .dismissed] })
        // The only way from a question to the work is a yes.
        let m = JobMachine.machine
        for e in [.start(askFirst: true), .start(askFirst: false), .no, .worked, .failed(""), .dismissed] as [JobMachine.Event] { #expect(m.next(.asking, .init(), e)?.state != .working) }
        for s in [JobMachine.State.done, .cancelled] { #expect(m.next(s, .init(), .start(askFirst: false)) == nil, "a job runs once") }
    }

    @Test func diskSpace() {
        typealias S = SpaceMachine
        prove(S.machine, from: .init(root: "/r"), events: { _, c in
            var e: [S.Event] = [.finished, .failed("no"), .stop, .again, .back, .view(.largest), .view(.folders), .open("/elsewhere"), .open("/rx")]
            if c.back.count < 2 { e += [.open("/r/a"), .open("/r/a/b")] }
            return e
        }, promise: { s, c, _ in
            if !c.isInside(c.folder) { return "showing a folder that wasn't measured" }
            if s == .failed, c.error == nil { return "failed without saying why" }
            if s != .failed, c.error != nil { return "an old error left over" }
            if c.back.last == c.folder { return "Back would go to the folder already showing" }
            return nil
        })
        let m = S.machine
        var c = S.Context(root: "/")
        #expect(c.isInside("/Users") && !S.Context(root: "/r").isInside("/rx"))
        c.view = .largest
        let opened = m.next(.done, c, .open("/Users"))!
        #expect(opened.context.folder == "/Users" && opened.context.back == ["/"] && opened.context.view == .folders, "opening a folder from the largest files shows its folders")
        #expect(m.next(.done, opened.context, .again)?.context.folder == "/", "measuring again starts from the top")
        #expect(m.next(.measuring, c, .again) == nil, "one measure at a time")
    }

    @Test func archive() {
        typealias A = ArchiveMachine
        let events: (A.State, A.Context) -> [A.Event] = { _, c in
            [.start, .progress(40), .progress(130), .worked("/a/\(c.step)"), .needsPassword(wrong: c.password != nil), .password("x"), .failed("no"), .dismissed, .stop]
        }
        prove(A.machine, from: .init(.extract(["/a/1.zip", "/a/2.zip"])), events: events, promise: { s, c, out in
            if !(0..<2).contains(c.step) { return "went past the last archive" }
            if !(0...100).contains(c.percent) { return "impossible progress" }
            if s == .askingPassword, c.password != nil { return "asks while it still has a password" }
            if s == .askingPassword, c.typedPassword, c.step > 0, c.made.contains("/a/1") { return "asks after it was made" }
            if s == .done, !c.made.isEmpty, out != [.finish(c.made)] { return "made something and didn't say so" }
            if s != .done, out.contains(where: { if case .finish = $0 { true } else { false } }) { return "finished before it was done" }
            return nil
        })
        let c = A.Context(.compress(["/a/x"], in: "/a", as: .zip))
        #expect(A.machine.next(.working, c, .worked("/a/x.zip"))?.effects == [.finish(["/a/x.zip"])])
        #expect(A.machine.next(.working, c, .stop)?.effects == [], "nothing was made, so there is nothing to undo")
    }
    /// A password typed for one archive is tried on the next, but failing there isn't called a wrong password.
    @Test func archivePasswords() {
        typealias A = ArchiveMachine
        var s = A.State.new, c = A.Context(.extract(["/a/1.zip", "/a/2.zip"]))
        func send(_ e: A.Event) { if let m = A.machine.next(s, c, e) { s = m.state; c = m.context } }
        send(.start); send(.needsPassword(wrong: false)); #expect(s == .askingPassword && !c.typedPassword)
        send(.password("a")); send(.needsPassword(wrong: true)); #expect(s == .askingPassword && c.typedPassword)
        send(.password("b")); send(.worked("/a/1")); #expect(s == .working && c.step == 1 && c.password == "b")
        send(.needsPassword(wrong: true)); #expect(s == .askingPassword && !c.typedPassword && c.password == nil)
    }
    @Test func installer() {
        typealias I = InstallerMachine
        let lists: [[InstallerSetting]] = [[], [.showInFinder], [.drives], [.showInFinder, .drives], [.drives, .showInFinder], [.drives, .drives], [.showInFinder, .showInFinder]]
        let events: [I.Event] = [.drop, .click, .waited, .failed("no"), .retry, .change, .skip, .changed, .tidied, .open, .opened] + lists.map { .installed($0) }
        prove(I.machine, from: .init(), events: { _, _ in events }, promise: { s, c, out in
            if [.explaining, .changing].contains(s), c.settings.isEmpty { return "a settings page with no setting" }
            if [.tidying, .opening, .stuck, .finished].contains(s), !c.settings.isEmpty { return "finished with settings left" }
            if [.notInstalled, .stuck].contains(s), c.error == nil { return "stopped without saying why" }
            if s == .explaining, c.error == nil, c.settings.first?.hasPopup == false { return "a page about a popup that never comes" }
            return nil
        })
        for s in I.State.allCases { for e in events {
            var c = I.Context(); c.settings = [.showInFinder, .drives]
            let m = I.machine.next(s, c, e)
            // The download is only thrown away once the app is in place, and only a page with a button leads to a popup.
            if m?.state == .tidying { #expect([.installing, .explaining, .changing].contains(s)) }
            if m?.state == .changing, m?.context.settings.first?.hasPopup == true { #expect(s == .explaining && e == .change) }
        } }
        for e in events where I.machine.next(.installing, .init(), e)?.state == .tidying { #expect(e.kind == .installed) }
    }

    @Test func installerFaces() {
        let face = { InstallerFace.showing(.choosing, pointing: $0, dragged: $1) }
        #expect(face(false, nil) == nil && face(true, nil) == .skeptical)
        for d in [-0.3, 0, 0.5, 0.74] { #expect(face(true, d) == .pleased) }
        for d in [0.75, 0.9, 1] { #expect(face(false, d) == .aroused) }
        // Once the app is in the folder, the pointer no longer matters.
        for p in [true, false] { for d in [nil, 0.5] as [Double?] { for s in InstallerMachine.State.allCases where s != .choosing {
            #expect(InstallerFace.showing(s, pointing: p, dragged: d) == (s == .glowing ? .glowing : s == .sulking ? .sulky : nil))
        } } }
    }

    @Test func git() {
        func info(_ root: String) -> GitInfo { var i = GitInfo(root: root, gitFolder: root + "/.git", branch: "main"); i.marks = ["x": .changed]; i.changes = 1; return i }
        prove(GitMachine.machine, from: .init(path: "/a"), events: { _, c in
            // An answer is always about the folder that was asked for.
            [.folder("/a"), .folder("/a/b"), .folder("/c"), .changed, .pause, .found(nil), .found(info(c.path == "/c" ? "/c" : "/a")), .failed("no")]
        }, promise: { s, c, _ in
            if let i = c.info, c.path != i.root, !c.path.hasPrefix(i.root + "/") { return "a branch from another repository" }
            if s == .shown, c.info == nil { return "shown with nothing to show" }
            if s == .outside, c.info != nil || c.error != nil { return "outside a repository with something to show" }
            if s == .failed, c.error == nil { return "failed without saying why" }
            if c.error != nil, c.info != nil { return "an answer and an error at the same time" }
            if s != .reading, c.changedMeanwhile { return "forgot to read again" }
            return nil
        })
        // Moving within a repository keeps the branch up, but never marks that belong to the other folder's files.
        var c = GitMachine.Context(path: "/a"); c.info = info("/a")
        let m = GitMachine.machine.next(.shown, c, .folder("/a/b"))!
        #expect(m.state == .reading && m.context.info?.branch == "main" && m.context.info?.marks == [:])
    }

    @Test func gitMenu() {
        var d = GitDetails(root: "/a"); d.branch = "main"
        d.branches = [GitBranch(name: "main", date: .distantPast), GitBranch(name: "maintenance", date: .distantPast, elsewhere: "/b"), GitBranch(name: "main", remote: "fork", date: .distantPast)]
        prove(GitMenuMachine.machine, from: .init(), events: { _, _ in
            [.toggle(root: "/a"), .changed, .found(d), .failed("no"), .search("main"), .search(""), .chosen, .escape, .clickedAway, .tabChanged]
        }, promise: { s, c, _ in
            if s == .open, c.details == nil { return "open with nothing to show" }
            if s == .failed, c.error == nil || c.details != nil { return "failed, but not showing why" }
            if let b = c.firstMatch, b.remote == nil { return "Return would switch to a branch that can't be switched to" }
            return nil
        })
    }

    @Test func gitAction() {
        let b = GitBranch(name: "b", date: .distantPast)
        let all: [GitAction] = [.addAll, .push, .switchTo(b, nil), .switchTo(b, .bring), .newBranch(""), .discardAll, .cancel(.merge)]
        var asked = false
        prove(GitActionMachine.machine, from: .init(), events: { _, c in
            all.map { .start($0) } + [.yes(c.action ?? .fetch), .yes(.switchTo(b, .stash)), .no, .worked(GitResult("ok")), .failed("no"), .stop, .dismissed]
        }, promise: { s, c, _ in
            if (s == .idle) != (c.action == nil) { return "\(s) and the action disagree" }
            if s == .asking { asked = true; if c.action?.asksFirst != true { return "asked about something harmless" } }
            return nil
        })
        #expect(asked)
        // From rest, nothing that could lose work starts without an answer, and nothing starts while something else runs.
        for a in all {
            #expect(GitActionMachine.machine.next(.idle, .init(), .start(a))?.state == (a.asksFirst ? .asking : .working))
            for s in GitActionMachine.State.allCases where s != .idle { #expect(GitActionMachine.machine.next(s, .init(), .start(a)) == nil) }
        }
    }

    @Test func gitCommit() {
        func details(_ files: [GitFile], _ op: GitOperation? = nil, hasCommit: Bool = true) -> GitDetails {
            var d = GitDetails(root: "/a"); d.files = files; d.operation = op; d.hasCommit = hasCommit; d.lastMessage = hasCommit ? "last" : ""; d.suggestedMessage = op == nil ? "" : "Merge"; return d
        }
        var inner = GitFile(path: "inner/", mark: .untracked); inner.isRepository = true
        let a = GitFile(path: "a", mark: .changed), s = GitFile(path: "s", mark: .staged), n = GitFile(path: "n", mark: .untracked), x = GitFile(path: "x", mark: .conflict)
        let answers = [details([a, n, inner]), details([a, s, n]), details([a, n], .merge), details([x, a], .merge), details([a], .rebase), details([n], hasCommit: false), details([])]
        prove(GitCommitMachine.machine, from: .init(root: "/a"), events: { _, _ in
            answers.map { .found($0) } + [.failed("no"), .check("a", true), .check("a", false), .check("n", false), .check("inner/", true), .checkAll(true), .checkAll(false), .message("hi"), .message(" "),
                                          .amend(true), .amend(false), .commit(push: false), .commit(push: true), .worked(GitResult("ok")), .cancel]
        }, promise: { st, c, out in
            if c.chosen.contains("inner/") { return "chose another repository" }
            if !c.chosen.isSubset(of: c.files.map(\.path)) { return "chose a file that isn't there" }
            if c.details?.operation != nil, c.files.contains(where: { $0.mark != .untracked && !c.chosen.contains($0.path) }) { return "left a file out of a merge" }
            if st == .committing, !c.canCommit { return "committed without a message or files" }
            if c.amend, c.details?.hasCommit != true { return "amended nothing" }
            if out.contains(where: { if case .close(nil, push: true) = $0 { true } else { false } }) { return "pushed after Cancel" }
            return nil
        })
        // Staged files are what gets committed. With none staged, it is everything.
        func first(_ d: GitDetails) -> Set<String> { GitCommitMachine.machine.next(.reading, .init(root: "/a"), .found(d))!.context.chosen }
        #expect(first(answers[0]) == ["a", "n"] && first(answers[1]) == ["s"])
        // Commit This File chooses that file, and not what happens to be staged.
        func asked(_ only: [String], _ d: GitDetails) -> Set<String> { GitCommitMachine.machine.next(.reading, .init(root: "/a", only: only), .found(d))!.context.chosen }
        #expect(asked(["a"], answers[1]) == ["a"] && asked(["folder"], details([a, s, GitFile(path: "folder/x", mark: .changed), GitFile(path: "folder2/x", mark: .changed)])) == ["folder/x"])
        #expect(asked(["inner"], answers[0]) == [] && asked(["n"], answers[2]) == ["a", "n"], "finishing a merge takes every changed file")
        // A failed commit keeps the message and the choices.
        var c = GitCommitMachine.Context(root: "/a"); c.details = answers[1]; c.chosen = ["a"]; c.message = "hi"
        let back = GitCommitMachine.machine.next(.committing, c, .failed("ugly"))!, again = GitCommitMachine.machine.next(back.state, back.context, .found(answers[1]))!
        #expect(again.state == .editing && again.context.chosen == ["a"] && again.context.message == "hi" && again.context.error == "ugly")
    }

    @Test func gitPanel() {
        typealias P = GitPanelMachine
        let a = GitTarget(root: "/r", paths: ["a"]), b = GitTarget(root: "/r", paths: ["b"])
        let files: [P.Files?] = [nil, .init(target: a, sides: [.diff, .history, .blame]), .init(target: a, sides: [.history, .blame]), .init(target: b, sides: [.diff])]
        func answer(_ s: P.Side, _ t: GitTarget) -> P.Content {
            let p = t.paths[0]
            switch s {
            case .history: return .history(GitHistory(entries: [.uncommitted(p)]))
            case .blame: var x = GitBlame(); x.note = p; return .blame(x)
            default: return .diff(GitDiff(files: [.init(path: p)]))
            }
        }
        prove(P.machine, from: .init(), events: { _, c in
            P.Side.allCases.map { .show($0) } + files.map { .select($0) } + [.changed, .failed("no")] + (c.files.map { [.found(answer(c.side, $0.target))] } ?? [])
        }, promise: { s, c, _ in
            if let x = c.content, c.files.map({ answer(c.side, $0.target) }) != x { return "shows another file or side" }
            let has = c.files?.sides.contains(c.side) == true
            if s == .reading || s == .shown || s == .failed, !has { return "\(s) without a file that has it" }
            if s == .nothing, has { return "nothing, with a file selected that has it" }
            if s == .preview, c.content != nil { return "kept something that isn't watched" }
            return s == .shown && c.content == nil ? "shown without content" : nil
        })
    }

    @Test func gitHistory() {
        typealias H = GitHistoryMachine
        let a = GitTarget(root: "/r", paths: ["a"]), b = GitTarget(root: "/r", paths: ["b"])
        func e(_ s: String, _ p: String = "a") -> GitHistory.Entry { .init(sha: s, subject: "", author: "", date: nil, path: p) }
        let lists: [(GitTarget, GitHistory)] = [(a, .init(entries: [.uncommitted("a"), e("2"), e("1")])), (a, .init(entries: [e("3")], hasMore: true)), (a, .init(entries: [])), (b, .init(entries: [e("2", "b")]))]
        func diff(_ c: H.Context) -> GitDiff { GitDiff(files: [.init(path: (c.target?.paths[0] ?? "") + (c.chosen ?? "-"))]) }
        prove(H.machine, from: .init(), events: { _, c in
            lists.map { .list($0.0, $0.1) } + [.want(a, e("1")), .want(a, e("0")), .choose(""), .choose("2"), .choose("nope"), .found(diff(c)), .failed("no")]
        }, promise: { s, c, _ in
            if (s == .empty) != (c.entry == nil) { return "\(s) and the chosen commit disagree" }
            if let d = c.diff, d != diff(c) { return "shows another commit's changes" }
            if Set(c.entries.map(\.id)).count != c.entries.count { return "the same commit twice" }
            return s == .shown && c.diff == nil ? "shown without changes" : nil
        })
        // Clicking in Blame chooses that commit, even when it is too old for the list. For another file it means nothing.
        var c = H.Context(); c.wanted = e("0"); c.wantedIn = a
        #expect(H.machine.next(.empty, c, .list(lists[0].0, lists[0].1))?.context.chosen == "0" && H.machine.next(.empty, c, .list(lists[3].0, lists[3].1))?.context.chosen == "2")
        // Committing elsewhere must not move the choice. A commit that was amended away goes.
        c = H.Context(); c.take(a, lists[0].1); c.chosen = "2"; c.diff = GitDiff(files: [])
        #expect(H.machine.next(.shown, c, .list(a, .init(entries: [e("3"), e("2")])))?.entered == false)
        #expect(H.machine.next(.shown, c, .list(a, .init(entries: [e("2b"), e("1")])))?.context.chosen == "2b")
    }

    @Test func tabDrag() {
        let t = UUID()
        prove(TabDragMachine.machine, from: .init(), events: { _, _ in
            [.press(t, at: .init(x: 100, y: 20)), .release] + [1, 2].flatMap { n in [(101.0, 21.0), (160, 20), (100, 200), (100, -60)].map { .move(.init(x: $0.0, y: $0.1), tabs: n) } }
        }, promise: { s, c, out in
            if (s == .idle) != (c.tab == nil) { return "\(s) and the tab disagree" }
            if s == .sliding || s == .pressed, out.contains(.followMouse) { return "the window moved while a tab was sliding" }
            return nil
        })
    }

    @Test func panel() {
        prove(PanelMachine.machine, from: .init(), events: { _, _ in [.togglePreview(previewable: true), .togglePreview(previewable: false), .open] })
        for s in PanelMachine.State.allCases { #expect((PanelMachine.machine.next(s, .init(), .open)?.state ?? s) == .previewOpen) }
        // The button always flips what is on screen.
        let m = PanelMachine.machine
        for s in PanelMachine.State.allCases { for p in [true, false] {
            let after = m.next(s, .init(), .togglePreview(previewable: p))!.state
            #expect(PanelMachine.showsPreview(after, previewable: p) != PanelMachine.showsPreview(s, previewable: p), "\(s), \(p)")
        } }
    }

    @Test func sortOptions() {
        prove(SortOptionsMachine.machine, from: .init(), events: { _, _ in SortOptionsMachine.Event.allCases })
        for e in SortOptionsMachine.Event.allCases { #expect(SortOptionsMachine.machine.next(.open, .init(), e)?.state == .closed) }
    }

    @Test func notice() { prove(NoticeMachine.machine, from: .init(), events: { _, _ in [.say("a"), .say("b"), .timeUp] }) }

    @Test func update() {
        func release(_ v: String) -> Release { Release(version: AppVersion(v)!, notes: "", page: URL(string: "https://x.test")!, download: URL(string: "https://x.test/a.zip")!, sha256: "") }
        let current = AppVersion("1.1")!
        prove(UpdateMachine.machine, from: .init(current: current), events: { _, _ in
            [.check, .checkQuietly, .latest(release("1.0")), .latest(release("1.1")), .latest(release("1.2")), .latest(release("1.3")), .update, .skip,
             .progress(50), .progress(20), .progress(900), .downloaded(URL(fileURLWithPath: "/new.app")), .installed, .failed("no"), .cancel]
        }, promise: { s, c, _ in
            if let r = c.release, r.version <= current { return "offers a version that isn't newer" }
            if [.available, .downloading, .installing, .restarting].contains(s), c.release == nil { return "\(s) without a release" }
            if (s == .installing || s == .restarting), c.ready == nil { return "\(s) without a checked app" }
            if (s == .failed) != (c.error != nil) { return "error and state disagree" }
            if let k = c.skipped, k <= current { return "skipped a version that isn't newer" }
            return nil
        })
        // The only way to a download is the user saying Update.
        let m = UpdateMachine.machine
        for r in m.rules where r.to == .downloading { #expect(r.event == .update && r.from == [.available]) }
        for r in m.rules where r.to == .installing { #expect(r.event == .downloaded && r.from == [.downloading]) }
        #expect(m.next(.installing, .init(current: current), .cancel) == nil)
        // A quiet check never shows a problem, and doesn't offer a skipped version. Asking still does.
        let skipped = UpdateMachine.Context(current: current, skipped: AppVersion("1.2")!)
        #expect(m.next(.checkingQuietly, skipped, .failed("offline"))?.state == .idle)
        #expect(m.next(.checkingQuietly, skipped, .latest(release("1.2")))?.state == .idle)
        #expect(m.next(.checkingQuietly, skipped, .latest(release("1.3")))?.state == .available)
        #expect(m.next(.checking, skipped, .latest(release("1.2")))?.state == .available)
        var offered = UpdateMachine.Context(current: current); offered.release = release("1.3")
        #expect(m.next(.available, offered, .skip)?.effects == [.skip(AppVersion("1.3")!)])
        #expect(m.next(.idle, skipped, .checkQuietly)?.context.skipped == AppVersion("1.2"))
        // Not Now (closing the window) keeps the offer, and the toolbar button with it. The daily look keeps it too unless GitHub says otherwise.
        #expect(m.next(.available, offered, .cancel) == nil)
        let looking = m.next(.available, offered, .checkQuietly)
        #expect(looking?.state == .checkingQuietly && looking?.context.release == offered.release)
        #expect(m.next(.checkingQuietly, offered, .failed("offline"))?.state == .available)
        #expect(m.next(.checkingQuietly, offered, .latest(release("1.4")))?.context.release?.version == AppVersion("1.4"))
        #expect(m.next(.checkingQuietly, offered, .latest(release("1.1")))?.state == .idle)
    }

    @Test func player() {
        prove(PlayerMachine.machine, from: .init(length: 5), events: { _, _ in [.toggle, .tick, .seek(0), .seek(0.5), .seek(9), .seek(-1)] }, promise: { _, c, _ in (0..<c.length).contains(c.at) ? nil : "outside the recording" })
    }
}

/// The part that runs machines: timers, work and late answers.
@MainActor @Suite struct Running {
    private func query(_ s: String) -> SearchQuery { var q = SearchQuery(folder: "/"); q.terms = s.isEmpty ? [] : [.init(s)]; return q }

    @Test func lateAnswersAreDropped() async throws {
        let a = SearchMachine.Runner(SearchMachine.machine, context: .init(query: query("")))
        var answers: [String: SearchMachine.Runner.Send] = [:], stopped: [String] = []
        a.start { e, send in guard case .search(let q) = e else { return nil }; let t = q.terms.first?.text ?? ""; answers[t] = send; return { stopped.append(t) } }
        a.send(.ask(query("old"))); try await Task.sleep(for: .milliseconds(250)); #expect(a.state == .searching)
        a.send(.ask(query("new"))); #expect(stopped == ["old"]); try await Task.sleep(for: .milliseconds(250))
        answers["old"]!(.results([SearchHit(item: file("/old"), place: .name, pieces: [])], seconds: 1))
        #expect(a.state == .searching && a.context.hits.isEmpty, "the first search's answer must not show up under the second")
        answers["new"]!(.results([], seconds: 1)); #expect(a.state == .nothing)
    }

    @Test func leavingAStateStopsItsTimer() async throws {
        let a = SearchMachine.Runner(SearchMachine.machine, context: .init(query: query("")))
        var searches = 0; a.start { _, _ in searches += 1; return nil }
        a.send(.ask(query("x"))); a.send(.ask(query(""))); try await Task.sleep(for: .milliseconds(250))
        #expect(a.state == .blank && searches == 0)
    }

    @Test func eventsWaitTheirTurn() {
        let a = JobMachine.Runner(JobMachine.machine, context: .init()); var seen: [JobMachine.State] = []
        a.start { e, send in seen.append(a.state); switch e { case .ask: send(.yes); case .work: send(.failed("no")); case .showError: send(.dismissed) }; return nil }
        a.send(.start(askFirst: true))
        #expect(seen == [.asking, .working, .showingError] && a.state == .done)
    }

    @Test func finishedJobsAreFreed() {
        weak var gone: JobMachine.Runner?
        do {
            let a = JobMachine.Runner(JobMachine.machine, context: .init()); gone = a
            a.start { e, send in _ = a; if e == .work { send(.worked) }; return nil }
            a.send(.start(askFirst: false))
        }
        #expect(gone == nil)
    }
}
