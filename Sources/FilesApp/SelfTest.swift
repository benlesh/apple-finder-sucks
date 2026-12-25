// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic

/// `--selftest` sends mouse and key events to a window, checks what happened, prints the results, and quits.
/// It needs no permissions and does not take the keyboard from whoever is using the Mac.
@MainActor enum SelfTest {
    static var isOn: Bool { CommandLine.arguments.contains("--selftest") }
    private static var w: NSWindow!
    private static var m: WindowModel!
    private static var failures = 0
    private static var number = 100

    static func run() { Task { await all(); print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1) } }

    private static func wait(_ ms: Int = 350) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private static func check(_ what: String, _ ok: Bool, _ extra: @autoclosure () -> String = "") {
        print(ok ? "ok    \(what)" : "FAIL  \(what)  \(extra())"); fflush(stdout); if !ok {
            failures += 1
            if let d = ProcessInfo.processInfo.environment["SELFTEST_PICTURES"] { Snapshots.save(w, "fail-\(failures) \(what.prefix(40))", URL(fileURLWithPath: d)) }
        }
    }

    // Points are measured from the window's top left, as in a screenshot.
    private static func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: w.frame.height - y) }
    /// Made from a system-level event that names the window, so gestures and headers see the same fields a real mouse fills in.
    private static func mouse(_ t: NSEvent.EventType, _ p: NSPoint, _ clicks: Int, _ mods: NSEvent.ModifierFlags) -> NSEvent {
        let s = w.convertPoint(toScreen: p), top = NSScreen.screens[0].frame.maxY
        let kind: CGEventType = t == .leftMouseDown ? .leftMouseDown : t == .leftMouseUp ? .leftMouseUp : .leftMouseDragged
        let c = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: kind, mouseCursorPosition: CGPoint(x: s.x, y: top - s.y), mouseButton: .left)!
        c.flags = CGEventFlags(rawValue: UInt64(mods.rawValue))
        c.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        c.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        c.setIntegerValueField(.mouseEventNumber, value: Int64(number))
        c.setDoubleValueField(.mouseEventPressure, value: t == .leftMouseUp ? 0 : 1)
        for f in [51, 91, 92] as [UInt32] { c.setIntegerValueField(CGEventField(rawValue: f)!, value: Int64(w.windowNumber)) }
        // Where in the window, from its top left. Only tests use this call; the app itself does not.
        typealias SetPoint = @convention(c) (CGEvent, CGPoint) -> Void
        if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") { unsafeBitCast(f, to: SetPoint.self)(c, CGPoint(x: p.x, y: w.frame.height - p.y)) }
        return NSEvent(cgEvent: c)!
    }
    /// macOS drops the first click on a window that isn't in front, unless the view under it says it wants it. This window
    /// is never in front, so every click is a first click. Here the views under the click say yes; in the app they decide.
    private static func takeFirstClick(_ p: NSPoint) {
        let sel = #selector(NSView.acceptsFirstMouse(for:)), yes: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        var view = w.contentView?.superview?.hitTest(p)
        while let v = view {
            var kind: AnyClass? = object_getClass(v)
            while let k = kind, patched.insert(ObjectIdentifier(k)).inserted {
                var n: UInt32 = 0
                if let list = class_copyMethodList(k, &n) {
                    for i in 0..<Int(n) where method_getName(list[i]) == sel { method_setImplementation(list[i], imp_implementationWithBlock(yes)) }
                    free(list)
                }
                kind = k == NSView.self ? nil : class_getSuperclass(k)
            }
            view = v.superview
        }
    }
    private static var patched = Set<ObjectIdentifier>()
    private static func click(_ x: CGFloat, _ y: CGFloat, _ count: Int = 1, _ mods: NSEvent.ModifierFlags = []) async {
        takeFirstClick(at(x, y))
        for n in 1...count {
            // The release waits in the queue, because lists run their own loop until they see it.
            number += 1
            let down = mouse(.leftMouseDown, at(x, y), n, mods)
            later(0.06) { mouse(.leftMouseUp, at(x, y), n, mods) }
            NSApp.postEvent(down, atStart: false)
            await wait(140)
        }
        await wait()
    }
    /// Timers fire even while a list is running its own loop waiting for the mouse.
    private static func later(_ s: Double, _ e: @escaping @MainActor () -> NSEvent) {
        let t = Timer(timeInterval: s, repeats: false) { _ in MainActor.assumeIsolated { NSApp.postEvent(e(), atStart: false) } }
        RunLoop.main.add(t, forMode: .common)
    }
    private static func drag(_ points: [(CGFloat, CGFloat)]) async {
        takeFirstClick(at(points[0].0, points[0].1))
        number += 1
        let down = mouse(.leftMouseDown, at(points[0].0, points[0].1), 1, [])
        for (n, p) in points.enumerated().dropFirst() { later(0.05 * Double(n)) { mouse(.leftMouseDragged, at(p.0, p.1), 1, []) } }
        later(0.05 * Double(points.count)) { mouse(.leftMouseUp, at(points.last!.0, points.last!.1), 1, []) }
        NSApp.postEvent(down, atStart: false)
        await wait(600)
    }
    /// Shortcuts are built from the key's position on the keyboard, so macOS fills in the characters as for a real key.
    private static func key(_ name: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], throughApp: Bool = false) async {
        if !mods.contains(.command) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: name, charactersIgnoringModifiers: name, isARepeat: false, keyCode: code)!
            // Key monitors only see events that go through the app.
            if throughApp { NSApp.sendEvent(e) } else { w.sendEvent(e) }
            await wait(); return
        }
        let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        c.flags = CGEventFlags(rawValue: UInt64(mods.rawValue))
        guard let e = NSEvent(cgEvent: c) else { check("key \(name)", false); return }
        if mods.contains(.command), NSApp.mainMenu?.performKeyEquivalent(with: e) == true {} else { w.sendEvent(e) }
        await wait()
    }
    private static func type(_ s: String) async {
        if let t = w.firstResponder as? NSTextView { t.insertText(s, replacementRange: t.selectedRange()) } else { check("a text field has the keyboard for \u{201C}\(s)\u{201D}", false, "\(String(describing: w.firstResponder))") }
        await wait()
    }
    private static func find<T: NSView>(_ t: T.Type, in v: NSView? = nil) -> T? {
        let v = v ?? w.contentView!
        if let x = v as? T { return x }
        for s in v.subviews { if let x = find(t, in: s) { return x } }
        return nil
    }
    /// Middle of a file's name in the list or grid.
    private static func spot(_ name: String) -> (CGFloat, CGFloat) {
        var r = NSRect.zero
        if let t = find(FileTable.TableView.self), let i = t.coordinator?.rows.firstIndex(where: { if case .item(let f) = $0 { f.name == name } else { false } }) {
            t.scrollRowToVisible(i); r = t.convert(t.frameOfCell(atColumn: 0, row: i), to: nil); r.size.width = 120
        } else if let g = find(FileGrid.GridView.self), let p = g.coordinator?.sections.enumerated().lazy.compactMap({ s, x in x.items.firstIndex { $0.name == name }.map { IndexPath(item: $0, section: s) } }).first {
            g.scrollToItems(at: [p], scrollPosition: .nearestHorizontalEdge); r = g.convert(g.layoutAttributesForItem(at: p)!.frame, to: nil)
        } else { check("\(name) is on screen", false); return (0, 0) }
        return (r.midX, w.frame.height - r.midY)
    }
    private static var names: [String] { m.tab.selectedItems.map(\.name).sorted() }
    private static func exists(_ p: String) async -> Bool { await AppState.shared.source.item(p) != nil }

    /// Every screen must say what its controls are, to VoiceOver and to a resting mouse.
    private static func accessibility() async {
        let h = AppState.shared.source.home
        @MainActor func look(_ screen: String, _ window: NSWindow? = nil) async {
            await wait(900)
            let (seen, problems) = await AccessibilityCheck.run(window ?? w)
            check("\(screen): \(seen) controls have names and hover text", seen > 0 && problems.isEmpty, "\n      " + problems.joined(separator: "\n      "))
        }
        m.tab.go(h + "/Downloads"); await look("details")
        m.tab.viewMode = .medium; await look("icons"); m.tab.viewMode = .details
        for k in [FileKind.image, .audio, .pdf] { if let i = m.tab.visibleItems.first(where: { $0.kind == k }) { m.tab.selection = [i.path]; if !m.previewOpen { m.togglePreview() }; await look("preview of \(i.name)") } }
        m.tab.selection = Set(m.tab.visibleItems.prefix(3).map(\.path)); await look("preview of several")
        if m.previewOpen { m.togglePreview() }; m.tab.selection = []
        let job = m.tab.visibleItems.first { $0.name == "fonts" }.map { ArchiveMachine.Work.compress([$0.path], in: $0.parent, as: .zip) }
        if let job { ArchiveJob.start(job, m) }; await look("compressing"); m.archives.first?.stop()
        m.editPath(); await look("typing a path"); m.pathEditor.send(.cancel); await wait()
        var q = SearchQuery(folder: h); q.terms = [.init("invoice")]; q.modified = .age(.less, 1, .year); q.size = .compare(.greaterOrEqual, 1); m.startSearch(q); await look("search"); m.leaveSearch(); await wait()
        m.showRecents(); await look("recents"); m.leaveSearch(); await wait()
        m.tab.sort.levels = [SortLevel(.size), SortLevel(.name)]; m.toggleSortOptions(); await wait(600)
        if let p = w.childWindows?.first { await look("sort popover", p) } else { check("sort popover has a window", false) }
        m.sortOpen = false; await wait(600)
        m.tab.go(h + "/Projects/website"); await wait(600); m.toggleGit(); await wait(900)
        if let p = w.childWindows?.first { await look("Git menu", p) } else { check("Git menu has a window", false) }
        m.toggleGit(); await wait(600); m.openCommit(); await wait(900)
        if let s = w.attachedSheet { await look("commit window", s); w.endSheet(s) } else { check("commit window opens", false) }
        await wait(600)
        m.tab.selection = Set(m.tab.visibleItems.filter { $0.name == "README.md" }.map(\.path))
        for s in [GitPanelMachine.Side.diff, .history, .blame] { m.show(s); await look("\(s)") }
        for p in SettingsView.Page.allCases { SettingsWindow.show(p); if let s = SettingsWindow.window { await look("settings, \(p.rawValue)", s); s.close() } }
        AboutWindow.show(); if let a = AboutWindow.window { await look("about", a); a.close() }
        await updates(look)
        await installer(look)
        w.makeKeyAndOrderFront(nil); await wait()
    }

    /// Colors the app chooses must be readable: 4.5:1 for words, 3:1 for icons (WCAG AA), in light and dark.
    /// Increase Contrast is whatever the Mac is set to. SELFTEST_CONTRAST=1 prints every ratio as a table, and does nothing else.
    private static func contrast() {
        let text = NSColor.textBackgroundColor, window = NSColor.windowBackgroundColor, table = ProcessInfo.processInfo.environment["SELFTEST_CONTRAST"] != nil
        func tint(_ c: NSColor, _ light: CGFloat, _ dark: CGFloat) -> () -> NSColor { { Contrast.tint(c, NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, on: text) } }
        // Name, needed ratio (0: only printed), color, background.
        var pairs: [(String, Double, () -> NSColor, () -> NSColor)] = [
            ("Secondary text on lists (system color)", 0, { .secondaryLabelColor }, { text }),
            ("Secondary text on the window (system color)", 0, { .secondaryLabelColor }, { window }),
            ("Disabled toolbar button, 30% (exempt)", 0, { NSColor.labelColor.withAlphaComponent(0.3) }, { window }),
            ("Disabled Git menu row, 40% (exempt)", 0, { NSColor.labelColor.withAlphaComponent(0.4) }, { window }),
            ("Accent words on the window", 4.5, { Contrast.accentText }, { window }),
            ("Accent words on a tinted chip", 4.5, { Contrast.accentText }, { Contrast.tint(.controlAccentColor, 0.13, on: window) }),
            ("Accent icon on a tinted toolbar button", 3, { Contrast.accentText }, { Contrast.tint(.controlAccentColor, 0.14, on: window) }),
            ("Search icon and bar outline (accent)", 3, { .controlAccentColor }, { window }),
            ("Error words", 4.5, { Contrast.errorText }, { window }),
            ("Path bar outline after an error (red)", 3, { .systemRed }, { text }),
            ("Text on a selected row", 4.5, { .alternateSelectedControlTextColor }, { .selectedContentBackgroundColor }),
            ("Text on a selected row, window behind", 4.5, { .labelColor }, { .unemphasizedSelectedContentBackgroundColor }),
            ("+ in a diff, on an added line", 4.5, { GitMark.staged.color }, tint(GitMark.staged.color, 0.12, 0.18)),
            ("- in a diff, on a removed line", 4.5, { GitMark.conflict.color }, tint(GitMark.conflict.color, 0.12, 0.18)),
            ("Text on an added line", 4.5, { .labelColor }, tint(GitMark.staged.color, 0.12, 0.18)),
            ("Line numbers on an added line (system secondary)", 0, { .secondaryLabelColor }, tint(GitMark.staged.color, 0.12, 0.18)),
            ("Line numbers and fold marks (system secondary)", 0, { .secondaryLabelColor }, { Contrast.tint(.labelColor, 0.05, on: text) }),
            ("Text on a find match", 4.5, { .labelColor }, { Contrast.over(FindColors.match, text) }),
            ("Text on the current find match", 4.5, { .labelColor }, { Contrast.over(FindColors.current, text) }),
            ("Text on a search-results match", 4.5, { .black }, { NSColor(srgbRed: 1, green: 0.88, blue: 0.54, alpha: 1) }),
        ]
        for m in [GitMark.changed, .untracked, .staged, .conflict] { pairs.append(("Git mark, \(m)", 3, { m.color }, { text })) }
        pairs.append(("Not committed, in Blame", 4.5, { GitMark.changed.color }, { text }))
        for k in TokenKind.allCases { pairs.append(("Code: \(k.rawValue)", 4.5, { CodeStyle.color(k) }, { Contrast.tint(.labelColor, 0.05, on: text) })) }
        if table { print("| What | Needs | Light | Dark |\n|---|---|---|---|") }
        for (name, need, color, back) in pairs {
            let ratios = [NSAppearance.Name.aqua, .darkAqua].map { n in
                var r = 0.0; NSAppearance(named: n)!.performAsCurrentDrawingAppearance { r = Contrast.ratio(color(), back()) }; return r
            }
            let shown = ratios.map { String(format: "%.2f", $0) }
            if table { print("| \(name) | \(need == 0 ? "-" : String(format: "%g", need)) | \(shown.joined(separator: " | ")) |") }
            if need > 0 { check("contrast of \(name): \(shown.joined(separator: " light, ")) dark", ratios.allSatisfy { $0 >= need }) }
        }
    }

    /// Software Update in each state, made up as in the snapshots. Nothing is asked of GitHub.
    private static func updates(_ look: (String, NSWindow?) async -> Void) async {
        var none = UpdateMachine.Context(current: AppVersion("0.1.0")!), found = none
        found.release = Release(version: AppVersion("0.2.0")!, notes: "## What\u{2019}s new\n- Opens **real** files\n- Faster search, see [the list](https://github.com/\(AppInfo.repository))", page: URL(string: "https://github.com")!, download: URL(string: "https://github.com")!, sha256: "")
        found.percent = 40; none.error = "The internet connection appears to be offline."
        var damaged = found; damaged.error = "The download is damaged. Try again."
        for s in UpdateMachine.State.allCases {
            let shows: [(String, UpdateMachine.Context)] = switch s {
            case .idle, .checkingQuietly, .checking, .upToDate: [("", none)]
            case .failed: [(" to check", none), (" to update", damaged)]
            default: [("", found)]
            }
            for (name, c) in shows { let u = UpdateWindow.show(.init(UpdateMachine.machine, state: s, context: c)); await look("update window, \(s)\(name)", u) }
        }
        UpdateWindow.window?.close()
    }

    /// Every page of the installer, and its button as the way to install without dragging.
    private static func installer(_ look: (String, NSWindow?) async -> Void) async {
        typealias I = InstallerMachine
        func c(_ s: [InstallerSetting] = [], error: String? = nil) -> I.Context { var c = I.Context(); c.settings = s; c.error = error; return c }
        let failed = "That didn\u{2019}t work. Try again, or skip it."
        for s in I.State.allCases where s != .finished {
            let pages: [(String, I.Context)] = switch s {
            case .explaining, .changing: InstallerSetting.allCases.flatMap { [(" \($0)", c([$0])), (" \($0), after an error", c([$0], error: failed))] }
            case .notInstalled, .stuck: [("", c(error: failed))]
            default: [("", c())]
            }
            for (name, context) in pages {
                let r = I.Runner(I.machine, state: s, context: context), iw = InstallerDelegate.makeWindow(r, Rehearsal())
                iw.setFrameOrigin(NSPoint(x: 80, y: 80)); iw.orderFront(nil)
                await look("installer, \(s)\(name)", iw); iw.close()
            }
        }
        // Not started, so nothing is installed: only the state changes.
        func fresh() async -> (I.Runner, NSWindow) {
            let r = I.Runner(I.machine, context: c()), iw = InstallerDelegate.makeWindow(r, Rehearsal())
            iw.setFrameOrigin(NSPoint(x: 80, y: 80)); iw.orderFront(nil); await wait(900); return (r, iw)
        }
        var (r, iw) = await fresh()
        let pressed = await AccessibilityCheck.press("Click To Install", in: iw)
        check("VoiceOver can install with the button instead of dragging", pressed && r.state == .sulking, "pressed: \(pressed), \(r.state)"); iw.close()
        (r, iw) = await fresh(); SelfTestApplication.window = iw; iw.makeKeyAndOrderFront(nil); await wait()
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: iw.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        _ = iw.performKeyEquivalent(with: enter); await wait()
        check("and so can Return", r.state == .sulking, "\(r.state)"); iw.close(); SelfTestApplication.window = w
    }

    private static func all() async {
        let app = AppState.shared, h = app.source.home, dl = h + "/Downloads"
        let c = BrowserWindowController.open(tabs: [BrowserTab(path: dl)], frame: NSRect(x: 60, y: 60, width: 1280, height: 800))
        w = c.window!; m = c.model; SelfTestApplication.window = w
        await wait(1200)
        if ProcessInfo.processInfo.environment["SELFTEST_CONTRAST"] != nil { contrast(); return }

        if ProcessInfo.processInfo.environment["SELFTEST_HITS"] != nil {
            for q in [(600.0, 68.0), (85, 434), (75, 226), (1120, 106), (300, 106), (500, 248), (27, 68)] {
                var v = w.contentView!.superview!.hitTest(at(q.0, q.1)), chain = ""
                for _ in 0..<4 { if let x = v { chain += "\(Swift.type(of: x)) \(x.gestureRecognizers.count)g < "; v = x.superview } }
                print("HIT", q, chain)
            }
        }
        if ProcessInfo.processInfo.environment["SELFTEST_HITS"] != nil { let e = mouse(.leftMouseDown, at(600, 68), 1, []); print("HIT", e.windowNumber, w.windowNumber, e.locationInWindow, at(600, 68), e.clickCount) }
        print("-- list")
        var p = spot("ridge-sunset.heic"); await click(p.0, p.1)
        check("click selects", names == ["ridge-sunset.heic"], "\(names)")
        check("preview opens by itself for an image", m.previewOpen)
        AppState.shared.settings.previewOnSelect = false; check("Settings can stop it opening by itself", !m.previewOpen)
        AppState.shared.settings.previewOnSelect = true; check("and start it again", m.previewOpen)
        // Reading saved settings back fails an assertion if a setting is left out of Settings.init(from:).
        check("saved settings read back", (try? JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Settings()))) != nil)
        p = spot("harbor.jpg"); await click(p.0, p.1, 1, .command)
        check("Command-click adds", names == ["harbor.jpg", "ridge-sunset.heic"], "\(names)")
        p = spot("aurora.jpg"); await click(p.0, p.1); p = spot("deploy.sh"); await click(p.0, p.1, 1, .shift)
        check("Shift-click selects a range", names == ["aurora.jpg", "budget-2027.xlsx", "deploy.sh"], "\(names)")
        await key("\u{F701}", 125); check("down arrow moves the selection", names.count == 1, "\(names)")
        await key("r", 15); await wait(1000); check("typing jumps to a name", names.first?.hasPrefix("r") == true, "\(names)")
        p = spot("fonts"); await click(p.0, p.1, 2)
        check("double-click opens a folder", m.tab.path == dl + "/fonts", m.tab.path)
        await click(27, 68); check("back button", m.tab.path == dl, m.tab.path); check("the folder you left is selected", names == ["fonts"], "\(names)")
        await key("\r", 36); check("Return opens", m.tab.path == dl + "/fonts", m.tab.path)
        await key("[", 33, .command); check("Command-[ goes back", m.tab.path == dl, m.tab.path)
        await click(1120, 106); check("header click sorts by size", m.tab.sort.levels.first?.field == .size, "\(m.tab.sort.levels)")
        await click(300, 106); check("header click sorts by name", m.tab.sort.levels.first?.field == .name, "\(m.tab.sort.levels)")

        print("-- path bar")
        await click(600, 68); check("click edits the path", m.editingPath)
        await type("~/Doc"); check("suggestion list does not change the folder", m.tab.path == dl)
        await key("\t", 48); await wait()
        check("Tab completes", (w.firstResponder as? NSTextView)?.string == "~/Documents/", (w.firstResponder as? NSTextView)?.string ?? "-")
        await key("\r", 36); check("Return goes there", m.tab.path == h + "/Documents" && !m.editingPath, m.tab.path)
        await key("l", 37, .command); await type("\(dl)/harbor.jpg"); await key("\r", 36); await wait()
        check("pasting a file path selects the file", m.tab.path == dl && names == ["harbor.jpg"], "\(m.tab.path) \(names)")
        await key("l", 37, .command); await type("/nowhere"); await key("\r", 36); check("a wrong path stays open with an error", m.editingPath && m.tab.path == dl)
        await key("\u{1b}", 53); check("Escape cancels", !m.editingPath)
        await key("l", 37, .command); await type("fonts"); await wait(500)
        let rows = m.pathEditor.context.rows
        check("a folder's name searches, and offers to go there", rows.first?.kind == .search && rows.contains { $0.kind == .goTo && $0.value == dl + "/fonts" }, "\(rows.map(\.id))")
        await key("\u{1b}", 53)
        await click(600, 68); await type("~/Pic"); await click(250, 110); check("clicking a suggestion goes there", m.tab.path == h + "/Pictures", m.tab.path)
        await click(152, 68); check("clicking a crumb goes there", m.tab.path == h, m.tab.path)

        print("-- sidebar")
        await click(75, 113); await wait(700); check("Recents opens", m.tab.search?.query.isRecents(home: h) == true && m.tab.search?.hits.isEmpty == false); m.leaveSearch(); await wait()
        m.tab.go(h + "/Music"); await wait(); await click(75, 262); check("favorite opens", m.tab.path == dl, m.tab.path)
        await click(85, 470); check("drive opens", m.tab.path == "/Volumes/SanDisk 64GB", m.tab.path)
        await click(190, 470); await wait(); check("eject removes the drive and leaves it", !app.locations.contains { $0.name == "SanDisk 64GB" } && m.tab.path == h, m.tab.path)
        m.tab.go(h + "/Projects"); await wait(); await click(187, 149); check("plus keeps one copy of a favorite", app.settings.favorites.filter { $0 == h + "/Projects" }.count == 1)

        print("-- files")
        m.tab.go(dl); await wait()
        await key("n", 45, [.command, .shift]); await wait(500)
        check("new folder starts a rename", m.tab.naming.state == .editing && w.firstResponder is NSTextView)
        await type("My stuff"); await key("\r", 36); await wait(500)
        check("folder gets its name", await exists(dl + "/My stuff")); check("renamed item stays selected", names == ["My stuff"], "\(names)")
        await key("z", 6, .command); await wait(); check("Undo takes back the name", await !exists(dl + "/My stuff"))
        p = spot("harbor.jpg"); await click(p.0, p.1); await key("\u{F705}", 120); await type("port"); await key("\r", 36); await wait(500)
        check("F2 renames and keeps the extension", await exists(dl + "/port.jpg"))
        await key("d", 2, .command); await wait(); check("duplicate", names.count == 1 && names[0].hasPrefix("port") && names[0] != "port.jpg", "\(names)")
        await key("\u{7f}", 51); check("Delete asks first", w.attachedSheet != nil)
        if let s = w.attachedSheet { w.endSheet(s, returnCode: .alertFirstButtonReturn) }; await wait(500)
        check("then moves to the Trash", m.tab.visibleItems.filter { $0.name.hasPrefix("port") }.count == 1)
        await key("z", 6, .command); await wait(); check("Undo brings it back", m.tab.visibleItems.filter { $0.name.hasPrefix("port") }.count == 2)
        p = spot("deploy.sh"); await click(p.0, p.1); await key("\u{8}", 51, .command); check("Command-Delete asks too", w.attachedSheet != nil)
        if let s = w.attachedSheet { w.endSheet(s, returnCode: .alertSecondButtonReturn) }; await wait(); check("Cancel keeps it", await exists(dl + "/deploy.sh"))
        await key(" ", 49); check("Space opens Quick Look", QuickLook.isOpen); await key(" ", 49); check("Space closes it", !QuickLook.isOpen)
        FileActions(model: m).move([dl + "/deploy.sh"], to: dl + "/fonts", copy: false); await wait()
        check("move", await exists(dl + "/fonts/deploy.sh")); await key("z", 6, .command); await wait(); check("Undo move", await exists(dl + "/deploy.sh"))
        await key(".", 47, [.command, .shift]); await wait(); check("hidden files hide", !m.tab.visibleItems.contains(where: \.isHidden))
        await key(".", 47, [.command, .shift]); await wait(); check("and come back", m.tab.visibleItems.contains(where: \.isHidden))

        func menu() -> [String] { ContextMenu(m).build(hasSelection: true).items.map(\.title) }
        p = spot("deploy.sh"); await click(p.0, p.1); check("a text file offers Copy Content", menu().contains("Copy Content"), "\(menu())")
        // Not the real clipboard, which belongs to whoever is using the Mac.
        let pb = NSPasteboard.withUniqueName(); FileActions(model: m).copyContent(m.tab.selectedItems[0], to: pb); await wait()
        let script = await app.source.text(dl + "/deploy.sh")
        check("and copies what is in it", script != nil && pb.string(forType: .string) == script, pb.string(forType: .string) ?? "-"); pb.releaseGlobally()
        p = spot("aurora.jpg"); await click(p.0, p.1); check("a picture does not", !menu().contains("Copy Content"))

        print("-- printing")
        p = spot("aurora.jpg"); await click(p.0, p.1); check("a picture offers Print", menu().contains("Print\u{2026}"), "\(menu())")
        p = spot("deploy.sh"); await click(p.0, p.1, 1, .command); check("so do a picture and a script together", menu().contains("Print\u{2026}"), "\(menu())")
        p = spot("fonts"); await click(p.0, p.1, 1, .command); check("but not with a folder", !menu().contains("Print\u{2026}"), "\(menu())")
        p = spot("photo-export.zip"); await click(p.0, p.1); check("and not an archive", !menu().contains("Print\u{2026}"), "\(menu())")
        let letter = CGSize(width: 612, height: 792)
        let sheets = try? await PrintPages.document(m.tab.visibleItems.filter { ["aurora.jpg", "deploy.sh"].contains($0.name) }, paper: letter)
        check("several files make one job, pictures on a turned page", sheets?.pageCount == 2 && sheets?.page(at: 0)?.bounds(for: .mediaBox).width == 792 && sheets?.page(at: 1)?.bounds(for: .mediaBox).width == 612)
        check("and text stays text", sheets?.page(at: 1)?.string?.contains("npm run build") == true && sheets?.page(at: 1)?.string?.contains("1 of 1") == true, sheets?.page(at: 1)?.string ?? "-")

        print("-- archives")
        func idle() async { for _ in 0..<40 where !m.archives.isEmpty { await wait(100) }; await wait(500) }
        p = spot("deploy.sh"); await click(p.0, p.1)
        check("a file can be compressed but not extracted", menu().contains("Compress \u{201C}deploy.sh\u{201D}") && menu().contains("Compress As") && !menu().contains("Extract"), "\(menu())")
        p = spot("aurora.jpg"); await click(p.0, p.1, 1, .command); check("so can several", menu().contains("Compress 2 Items"), "\(menu())")
        FileActions(model: m).compress(); await wait(400); check("the status bar shows it working", m.archives.count == 1)
        await idle(); check("compressing makes one archive and selects it", names == ["Archive.zip"], "\(names)")
        check("an archive offers Extract", menu().contains("Extract"), "\(menu())")
        p = spot("Archive.zip"); await click(p.0, p.1, 2); await idle()
        let unpacked = await exists(dl + "/Archive/deploy.sh")
        check("double-clicking it extracts everything into a folder", unpacked && names == ["Archive"], "\(names)")
        await key("z", 6, .command); await wait(); check("Undo takes the folder back", await !exists(dl + "/Archive"))
        FileActions(model: m).extract(m.tab.visibleItems.filter { $0.name == "Archive.zip" }); await wait(300); m.archives.first?.stop(); await wait(1200)
        let nothing = await !exists(dl + "/Archive"); check("stopping leaves nothing", nothing && m.archives.isEmpty)
        await key("z", 6, .command); await wait(); check("and Undo takes the archive back", await !exists(dl + "/Archive.zip"))
        _ = try? await app.source.rename(dl + "/photo-export.zip", to: "locked.zip"); await wait()
        FileActions(model: m).extract(m.tab.visibleItems.filter { $0.name == "locked.zip" }); await wait(800)
        for (typed, then) in [("nope", "a wrong password asks again"), (SampleFileSource.password, "the right one extracts it")] {
            if let s = w.attachedSheet, let f = find(NSSecureTextField.self, in: s.contentView) { f.stringValue = typed; w.endSheet(s, returnCode: .alertFirstButtonReturn) } else { check("it asks for the password", false) }
            await wait(1000); if typed == "nope" { check(then, w.attachedSheet != nil) } else { await idle(); check(then, w.attachedSheet == nil && names == ["locked"], "\(names)") }
        }
        await key("z", 6, .command); _ = try? await app.source.rename(dl + "/locked.zip", to: "photo-export.zip"); await wait()

        print("-- icons")
        await key("4", 21, .command); await wait(600); check("Command-4 shows large icons", m.tab.viewMode == .large && find(FileGrid.GridView.self) != nil)
        p = spot("aurora.jpg"); await click(p.0, p.1); check("click selects", names == ["aurora.jpg"], "\(names)")
        p = spot("deploy.sh"); await click(p.0, p.1, 1, .shift); check("Shift-click selects a range", names == ["aurora.jpg", "budget-2027.xlsx", "deploy.sh"], "\(names)")
        p = spot("budget-2027.xlsx"); await click(p.0, p.1, 1, .command); check("Command-click removes", names == ["aurora.jpg", "deploy.sh"], "\(names)")
        p = spot("aurora.jpg"); await click(p.0, p.1); check("clicking one of several selects only that one", names == ["aurora.jpg"], "\(names)")
        await key("\u{F703}", 124); check("right arrow moves", names == ["budget-2027.xlsx"], "\(names)")
        p = spot("aurora.jpg"); await click(p.0, p.1); await key("\u{F705}", 120); await type("lights"); await key("\r", 36); await wait(500); check("rename in icon view", await exists(dl + "/lights.jpg"))
        p = spot("fonts"); await click(p.0, p.1, 2); check("double-click opens", m.tab.path == dl + "/fonts", m.tab.path)
        await key("1", 18, .command); check("Command-1 shows details", m.tab.viewMode == .details)

        print("-- tabs")
        let first = m.activeID
        await key("t", 17, .command); check("Command-T opens a tab", m.tabs.count == 2 && m.activeID != first)
        m.tab.go(h + "/Music"); await wait()
        await click(150, 23); check("clicking a tab switches", m.activeID == first)
        await drag([(150, 23), (200, 23), (300, 23), (420, 23)]); check("dragging reorders", m.tabs.last?.id == first, "\(m.tabs.map(\.title))")
        await key("w", 13, .command); check("Command-W closes", m.tabs.count == 1)
        await key("t", 17, [.command, .shift]); check("Shift-Command-T reopens", m.tabs.count == 2)
        let windows = BrowserWindowController.all.count
        await drag([(150, 23), (170, 60), (200, 200), (260, 320)]); await wait(500)
        check("pulling a tab out makes a window", BrowserWindowController.all.count == windows + 1 && m.tabs.count == 1, "\(BrowserWindowController.all.count) windows, \(m.tabs.count) tabs")
        for x in BrowserWindowController.all where x !== c { x.window?.close() }
        w.makeKeyAndOrderFront(nil); await wait()

        print("-- search")
        m.tab.go(h); await wait()
        await key("f", 3, .command); await wait(500); check("Command-F opens the bar for a search", m.editingPath && m.pathEditor.context.text.isEmpty)
        await type("invoice"); check("a word is a search, first in the list", m.pathEditor.context.pickedRow?.kind == .search)
        await key("\r", 36); await wait(700); check("Return searches in this tab", m.tab.search != nil && !m.editingPath && m.tabs.count == 1)
        let hits = m.tab.search?.hits ?? []
        check("finds names, contents and dot files", hits.contains { $0.place == .name } && hits.contains { $0.item.name == ".billing.json" }, "\(hits.map(\.item.name))")
        // The search is typed in the bar, so the results start right under the chips.
        await click(500, 196); check("clicking a result selects it", names.count == 1, "\(names)")
        await click(985, 68); check("the search button goes back to the folder", m.tab.search == nil && m.tab.path == h && m.tabs.count == 1)
        m.tab.goForward(); await wait(); check("Forward shows the results as they were", m.tab.search?.query.terms == [.init("invoice")] && m.tab.search?.hits.isEmpty == false)
        m.tab.goBack(); await wait(); check("and Back leaves them again", m.tab.search == nil && m.tab.path == h)

        print("-- panels")
        await click(1184, 68); check("Claude button", m.notice?.hasPrefix("Claude would open in ~") == true, m.notice ?? "-")
        await click(1218, 68); check("Codex button", m.notice?.hasPrefix("Codex would open in ~") == true, m.notice ?? "-")
        await click(1252, 68); check("preview button opens it", m.previewOpen); await click(1252, 68); check("and closes it", !m.previewOpen)
        await click(1101, 68); await wait(); check("sort popover opens", m.sortOpen)
        await key("\u{1b}", 53, throughApp: true); await wait(); check("Escape closes the sort popover", !m.sortOpen); m.sortOpen = false; await wait()
        await click(1067, 68); check("icon button", m.tab.viewMode.isGrid); await click(1033, 68); check("details button", m.tab.viewMode == .details)

        print("-- accessibility")
        contrast()
        await accessibility()

        print("-- git")
        m.tab.go(h + "/Projects/website"); await wait(600); p = spot("README.md"); await click(p.0, p.1)
        func choose(_ title: String) async {
            let git = ContextMenu(m).build(hasSelection: true).items.compactMap(\.submenu).first { $0.items.contains { $0.title == title } }
            if let g = git { g.performActionForItem(at: g.indexOfItem(withTitle: title)) } else { check("the menu has \(title)", false) }
            await wait(600)
        }
        /// Middle of something in the side panel.
        func middle(_ v: NSView, _ r: NSRect) -> (CGFloat, CGFloat) { let q = v.convert(r, to: nil); return (q.midX, w.frame.height - q.midY) }
        func commits(_ v: NSView? = nil) -> NSTableView? { let v = v ?? w.contentView!; if let t = v as? NSTableView, !(t is FileTable.TableView), t.numberOfRows == m.history.context.entries.count { return t }; return v.subviews.lazy.compactMap { commits($0) }.first }
        var chosen: String { m.history.context.entry?.subject ?? "none" }
        await choose("File History"); check("File History opens the list, at the newest", m.previewOpen && m.gitPanel.context.side == .history && chosen == "Uncommitted changes", chosen)
        if let t = commits() { p = middle(t, t.rect(ofRow: 2)); await click(p.0, p.1) }
        check("clicking a commit shows what it changed", chosen == "Explain how to deploy" && m.history.context.diff?.added == 4, chosen)
        await key("\u{F701}", 125); check("down arrow goes to the one before it", chosen == "Move to Node 24" && m.history.state == .shown, chosen)
        await choose("Blame"); check("Blame shows lines", m.gitPanel.context.side == .blame && m.gitPanel.state == .shown)
        if let t = find(CodeView.self) { p = middle(t, NSRect(x: 30, y: 13 * DiffRows.rowHeight, width: 40, height: DiffRows.rowHeight)); await click(p.0, p.1) }
        check("clicking who changed a line shows that commit", m.gitPanel.context.side == .history && chosen == "Explain how to deploy", chosen)
        await choose("Blame")
        if let t = find(CodeView.self) {
            // The cursor at the start of line 13, then down a line with the arrow key.
            w.makeFirstResponder(t); t.setSelectedRange(NSRange(location: t.string.components(separatedBy: "\n").prefix(12).reduce(0) { $0 + $1.utf16.count + 1 }, length: 0))
        }
        await key("\u{F701}", 125); await key("\r", 36); check("Return in Blame shows the commit of the line the cursor is on", m.gitPanel.context.side == .history && chosen == "Explain how to deploy", chosen)
        await choose("File History"); await choose("Blame")
        let pressed = await AccessibilityCheck.press("Explain how to deploy", in: w); await wait()
        check("VoiceOver can read who changed lines, and open the commit", pressed && m.gitPanel.context.side == .history && chosen == "Explain how to deploy", "pressed: \(pressed), \(chosen)")
        m.togglePreview(); p = spot("src"); await click(p.0, p.1); await choose("Folder History"); check("Folder History opens too", m.previewOpen && m.gitPanel.context.side == .history && m.gitPanel.state == .shown)
    }
}

/// Behaves as the active app without taking focus, so the test can run while someone works in another app.
final class SelfTestApplication: NSApplication {
    nonisolated(unsafe) static weak var window: NSWindow?
    override var isActive: Bool { true }
    override var keyWindow: NSWindow? { Self.window }
    override var mainWindow: NSWindow? { Self.window }
    /// macOS tells VoiceOver only about the windows of the app in front, and this one isn't. The accessibility check reads them all.
    override func accessibilityWindows() -> [Any]? { windows.filter(\.isVisible) }
}
