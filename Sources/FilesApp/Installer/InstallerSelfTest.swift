// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
#if DEBUG
import AppKit
import FilesLogic

/// `--install-selftest <folder for pictures>` goes through the whole installer with made-up mouse events. Everything it does is real, so use it with `--install-into`.
/// Only in debug builds. scripts/test-installer.sh runs it.
@MainActor enum InstallerSelfTest {
    private static var number = 100
    /// Made from a system-level event that names the window, so gestures see the fields a real mouse fills in. The app's self-test does the same.
    private static func event(_ t: CGEventType, _ x: Double, _ y: Double, in w: NSWindow) -> NSEvent {
        let s = w.convertPoint(toScreen: NSPoint(x: x, y: w.frame.height - y)), top = NSScreen.screens[0].frame.maxY
        let c = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: t, mouseCursorPosition: CGPoint(x: s.x, y: top - s.y), mouseButton: .left)!
        c.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        c.setIntegerValueField(.mouseEventClickState, value: 1); c.setIntegerValueField(.mouseEventNumber, value: Int64(number))
        c.setDoubleValueField(.mouseEventPressure, value: t == .leftMouseUp || t == .mouseMoved ? 0 : 1)
        for f in [51, 91, 92] as [UInt32] { c.setIntegerValueField(CGEventField(rawValue: f)!, value: Int64(w.windowNumber)) }
        typealias SetPoint = @convention(c) (CGEvent, CGPoint) -> Void
        if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") { unsafeBitCast(f, to: SetPoint.self)(c, CGPoint(x: x, y: y)) }
        return NSEvent(cgEvent: c)!
    }
    private static func post(_ t: CGEventType, _ x: Double, _ y: Double, in w: NSWindow) { NSApp.postEvent(event(t, x, y, in: w), atStart: false) }
    /// SwiftUI ignores pointer moves until it has been told that the pointer came into the window.
    private static func point(at p: CGPoint, in w: NSWindow) {
        guard let v = w.contentView, let area = v.trackingAreas.first else { return }
        v.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil)!)
        v.mouseMoved(with: event(.mouseMoved, p.x, p.y, in: w))
    }

    static func run(_ w: NSWindow, _ r: InstallerMachine.Runner, _ out: URL) async {
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); fflush(stdout) }
        func drag(to x: Double, pictures: Bool = false) async {
            number += 1
            let from = InstallerView.from
            post(.leftMouseDown, from.x, from.y, in: w); await wait(50)
            for n in 1...10 { post(.leftMouseDragged, from.x + (x - from.x) * Double(n) / 10, from.y, in: w); await wait(30)
                if pictures, n == 5 || n == 9 { await wait(400); InstallerSnapshots.save(w, n == 5 ? "b-halfway" : "c-nearly", out) } }
            post(.leftMouseUp, x, from.y, in: w); await wait(700)
        }
        await wait(1000)
        // The button, in a second window that only pretends. It never finishes installing, because then it would quit the app.
        let pretend = InstallerMachine.Runner(InstallerMachine.machine, context: .init()), work = Rehearsal(installing: 3600)
        InstallerDelegate.start(pretend, work)
        let w2 = InstallerDelegate.makeWindow(pretend, work); w2.center(); w2.makeKeyAndOrderFront(nil); await wait(500)
        number += 1; let x = InstallerView.width / 2
        post(.leftMouseDown, x, 358, in: w2); await wait(60); post(.leftMouseUp, x, 358, in: w2); await wait(600)
        check(pretend.state == .sulking, "clicking the button makes him sulk: \(pretend.state)"); InstallerSnapshots.save(w2, "e-sulking", out)
        await wait(2000); check(pretend.state == .installing, "and then installs: \(pretend.state)"); w2.orderOut(nil); w.makeKeyAndOrderFront(nil); await wait(300)

        await drag(to: 300); check(r.state == .choosing, "dropping it outside the folder installs nothing"); point(at: InstallerView.from, in: w); await wait(600); InstallerSnapshots.save(w, "a-pointing", out)
        await drag(to: InstallerView.to.x, pictures: true); check(r.state == .glowing, "dropping it in the folder makes his eyes glow: \(r.state)"); await wait(1200); InstallerSnapshots.save(w, "d-dropped", out)
        for _ in 0..<20 where r.state == .glowing { await wait(200) }
        check(r.state != .glowing && r.state != .choosing, "and then installs: \(r.state)")
        InstallerSnapshots.save(w, "f-installing", out)
        // From here it quits by itself. scripts/test-installer.sh checks what it left behind.
    }
}
#endif
