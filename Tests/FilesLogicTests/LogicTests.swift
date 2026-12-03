// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
@testable import FilesCore
@testable import FilesLogic
import Foundation
import StateMachine
import Testing

/// Checks the machine's shape, then tries every sample event in every situation that can be reached.
/// "Proven" here means: for these sample events, with nothing left untried.
private func prove<S, E, C, F>(_ m: Machine<S, E, C, F>, from c: C, also: [(S, C)] = [], simplify: @escaping (inout C) -> Void = { _ in },
                               events: @escaping (S, C) -> [E], promise: @escaping (S, C, [F]) -> String? = { _, _, _ in nil }) {
    #expect(m.problems() == [])
    var unused: Set<String>?, states: Set<S> = [], count = 0
    for (s, start) in [(m.initial, c)] + also {
        let r = m.explore(from: start, state: s, simplify: simplify, events: events, promise: promise)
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
        #expect(Set(AllMachines.graphs.map(\.id)).count == 11)
    }

    @Test func folder() {
        let a = file("/a/x"), b = file("/a/.y")
        var bySize = SortSpec(); bySize.levels = [SortLevel(.size)]
        prove(FolderMachine.machine, from: .init(path: "/a"), simplify: { $0.version = 0 }, events: { s, c in
            var e: [FolderMachine.Event] = [.back, .forward, .up, .changedOnDisk, .reload(select: "/a/x"), .reload(select: nil), .failed("gone"),
                .listed([a, b], free: 1, sort: c.sort), .listed([b], free: 1, sort: c.sort), .arranged([FileSection(title: nil, items: c.showHidden ? c.items : c.items.filter { !$0.isHidden })]),
                .showHidden(!c.showHidden), .select(["/a/x", "/a/.y"]), .select([]), .reveal("/a/x"), .revealed("/a/x"), .go(c.path, select: "/a/x")]
            if c.back.count + c.forward.count < 2 { e += [.go("/a", select: nil), .go("/b", select: nil)] }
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
            return nil
        })
    }

    @Test func topOfTheDiskHasNoParent() { #expect(FolderMachine.machine.next(.ready, .init(path: "/"), .up) == nil) }

    @Test func historyGoesBackAndForward() {
        var c = FolderMachine.Context(path: "/a"), s = FolderMachine.State.listing
        func send(_ e: FolderMachine.Event) { if let m = FolderMachine.machine.next(s, c, e) { s = m.state; c = m.context } }
        send(.go("/a/b", select: nil)); send(.go("/c", select: nil)); send(.back)
        #expect(c.path == "/a/b" && c.forward == ["/c"])
        send(.back); #expect(c.path == "/a" && c.wanted == "/a/b", "the folder you left gets selected")
        send(.forward); send(.forward); #expect(c.path == "/c" && c.forward.isEmpty && c.back == ["/a", "/a/b"])
        send(.back); send(.go("/d", select: nil)); #expect(c.forward.isEmpty)
    }

    /// A change on disk used to cancel the load that was going to select the new folder.
    @Test func reloadKeepsWhatWasWanted() {
        var c = FolderMachine.Context(path: "/a"), s = FolderMachine.State.ready
        for e in [.reload(select: "/a/x"), .changedOnDisk, .listed([file("/a/x")], free: nil, sort: c.sort), .arranged([FileSection(title: nil, items: [file("/a/x")])])] as [FolderMachine.Event] {
            let m = FolderMachine.machine.next(s, c, e)!; s = m.state; c = m.context
        }
        #expect(s == .ready && c.selection == ["/a/x"] && c.reveal == "/a/x")
    }

    @Test func page() {
        let q = SearchQuery(scope: "/")
        prove(PageMachine.machine, from: .init(), also: [(.search, .init())], events: { _, _ in [.find(nil), .find(q), .leave(otherTabs: true), .leave(otherTabs: false), .openFolder] }, promise: { s, _, out in
            if s == .closed, out.contains(.endSearch) { return "a closed tab dropped its search" }
            if s == .folder, out.contains(.closeTab) { return "closed the only tab" }
            return nil
        })
    }

    @Test func search() {
        var q = SearchQuery(scope: "/"); q.text = "x"; var r = q; r.text = "xy"
        let blank = SearchQuery(scope: "/"), hits = [SearchHit(item: file("/x"), place: .name, pieces: [])]
        prove(SearchMachine.machine, from: .init(query: blank), also: [(.waiting, .init(query: q))], events: { _, _ in
            [.ask(q), .ask(r), .ask(blank), .again, .pause, .results(hits, seconds: 1), .results([], seconds: 1), .failed("bad"), .select(["/x"]), .select([])]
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
        let rows = ["/h/a", "/h/b"].map { PathMachine.Row(path: $0, title: $0, detail: "", folder: true) }, one = [PathMachine.Row(path: "/h/f.txt", title: "f.txt", detail: "", folder: false)]
        prove(PathMachine.machine, from: .init(), events: { _, _ in
            [.open(current: "/h", home: "/h", recents: rows), .open(current: "/h", home: "/h", recents: []), .typed("~/x"), .typed("/nowhere"), .typed(""), .typed("~"),
             .found(rows), .found(one), .found([]), .up, .down, .hover(0), .hover(1), .hover(5), .complete, .enter, .pick(0), .pick(5), .opened, .missing("no"), .cancel, .lostFocus, .tabChanged]
        }, promise: { s, c, out in
            if let p = c.picked, !c.rows.indices.contains(p) { return "highlights a row that isn't there" }
            if s == .notFound, c.error == nil { return "not found without saying so" }
            if s == .checking, c.target.isEmpty, c.fallback == nil, !c.text.isEmpty { return "nothing to open" }
            return nil
        })
        // Return while suggestions are being looked up waits for them, so a fast typist still gets there.
        var c = PathMachine.Context(); c.current = "/h"; c.home = "/h"; c.text = "~/a"
        let wait = PathMachine.machine.next(.looking, c, .enter)!, go = PathMachine.machine.next(wait.state, wait.context, .found(rows))!
        #expect(go.state == .checking && go.context.target == "~/a" && go.context.fallback == "/h/a")
    }

    @Test func fileJob() {
        prove(JobMachine.machine, from: .init(), events: { _, _ in [.start(askFirst: true), .start(askFirst: false), .yes, .no, .worked, .failed("no"), .dismissed] })
        // The only way from a question to the work is a yes.
        let m = JobMachine.machine
        for e in [.start(askFirst: true), .start(askFirst: false), .no, .worked, .failed(""), .dismissed] as [JobMachine.Event] { #expect(m.next(.asking, .init(), e)?.state != .working) }
        for s in [JobMachine.State.done, .cancelled] { #expect(m.next(s, .init(), .start(askFirst: false)) == nil, "a job runs once") }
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
        prove(PanelMachine.machine, from: .init(), events: { _, _ in [.togglePreview(previewable: true), .togglePreview(previewable: false)] })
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

    @Test func player() {
        prove(PlayerMachine.machine, from: .init(length: 5), events: { _, _ in [.toggle, .tick, .seek(0), .seek(0.5), .seek(9), .seek(-1)] }, promise: { _, c, _ in (0..<c.length).contains(c.at) ? nil : "outside the recording" })
    }
}

/// The part that runs machines: timers, work and late answers.
@MainActor @Suite struct Running {
    private func query(_ s: String) -> SearchQuery { var q = SearchQuery(scope: "/"); q.text = s; return q }

    @Test func lateAnswersAreDropped() async throws {
        let a = SearchMachine.Runner(SearchMachine.machine, context: .init(query: query("")))
        var answers: [String: SearchMachine.Runner.Send] = [:], stopped: [String] = []
        a.start { e, send in guard case .search(let q) = e else { return nil }; answers[q.text] = send; return { stopped.append(q.text) } }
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
