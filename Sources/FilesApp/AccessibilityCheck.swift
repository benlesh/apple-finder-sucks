// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit

/// Reads a window the way VoiceOver does and lists what it could not explain. Used by the self test.
/// An app may read its own windows like this without any permission.
enum AccessibilityCheck {
    private static let controls: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSlider", "AXTextField", "AXTextArea", "AXSplitter", "AXIncrementor", "AXProgressIndicator", "AXBusyIndicator"]

    @MainActor static func run(_ w: NSWindow) async -> (seen: Int, problems: [String]) {
        let pid = getpid(), frame = w.frame, top = NSScreen.screens[0].frame.maxY
        let origin = CGPoint(x: frame.minX, y: top - frame.maxY), size = frame.size
        // Not on the main thread, which has to answer.
        // SwiftUI may build its answers only after the first question.
        for _ in 0..<3 {
            let r = await Task.detached { read(pid, origin, size) }.value
            if r.0 > 0 { return r }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return await Task.detached { read(pid, origin, size) }.value
    }

    private static func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
    private static func text(_ e: AXUIElement, _ k: String) -> String { get(e, k) as? String ?? "" }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, "AXChildren") as? [AXUIElement] ?? [] }
    private static func rect(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero
        if let v = get(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if let v = get(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }

    /// Presses the first control whose name has `name` in it, the way VoiceOver does. False if there is none.
    @MainActor static func press(_ name: String, in w: NSWindow) async -> Bool {
        let pid = getpid(), frame = w.frame, top = NSScreen.screens[0].frame.maxY
        let origin = CGPoint(x: frame.minX, y: top - frame.maxY), size = frame.size
        struct Found: @unchecked Sendable { let e: AXUIElement }
        let found = await Task.detached { () -> Found? in
            func first(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
                if controls.contains(text(e, "AXRole")), [text(e, "AXDescription"), text(e, "AXTitle")].contains(where: { $0.contains(name) }) { return e }
                return depth == 0 ? nil : children(e).lazy.compactMap { first($0, depth - 1) }.first
            }
            return window(pid, origin, size).flatMap { first($0, 18) }.map(Found.init)
        }.value
        // Pressing runs the button's action right here, in this app, so it has to be on the main thread.
        return found.map { AXUIElementPerformAction($0.e, "AXPress" as CFString) == .success } ?? false
    }

    private static func window(_ pid: pid_t, _ origin: CGPoint, _ size: CGSize) -> AXUIElement? {
        func same(_ e: AXUIElement) -> Bool { let r = rect(e); return abs(r.minX - origin.x) < 2 && abs(r.minY - origin.y) < 2 && abs(r.width - size.width) < 2 && abs(r.height - size.height) < 2 }
        func find(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if same(e) { return e }
            return depth == 0 ? nil : children(e).lazy.compactMap { find($0, depth - 1) }.first
        }
        /// Popovers and sheets are inside what they belong to.
        func popover(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if ["AXPopover", "AXSheet"].contains(text(e, "AXRole")) { return e }
            return depth == 0 ? nil : children(e).lazy.compactMap { popover($0, depth - 1) }.first
        }
        let app = AXUIElementCreateApplication(pid), windows = get(app, "AXWindows") as? [AXUIElement] ?? []
        return windows.lazy.compactMap({ find($0, 1) }).first ?? windows.lazy.compactMap({ popover($0, 8) }).first
    }

    private static func read(_ pid: pid_t, _ origin: CGPoint, _ size: CGSize) -> (Int, [String]) {
        var seen = 0, problems: [String] = []
        func walk(_ e: AXUIElement, _ path: String, _ depth: Int) {
            let role = text(e, "AXRole"), sub = text(e, "AXSubrole"), r = rect(e)
            if ["AXScrollBar", "AXMenu"].contains(role) || ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(sub) { return }
            let title = get(e, "AXTitleUIElement").map { text($0 as! AXUIElement, "AXValue") } ?? ""
            let name = [text(e, "AXDescription"), text(e, "AXTitle"), title].first { !$0.isEmpty } ?? ""
            let at = "\(role) \u{201C}\(name)\u{201D} \(Int(r.width))x\(Int(r.height)) at \(Int(r.minX - origin.x)),\(Int(r.minY - origin.y)) in \(path)"
            if controls.contains(role) {
                seen += 1
                if name.isEmpty { problems.append("no name: \(at)") }
                var a: CFArray?; AXUIElementCopyActionNames(e, &a)
                let actions = a as? [String] ?? []
                if ["AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton"].contains(role), !actions.contains("AXPress"), !actions.contains("AXShowMenu") { problems.append("can\u{2019}t be pressed: \(at)") }
                // Anything this small is an icon without words.
                if ["AXButton", "AXMenuButton"].contains(role), r.width <= 36, text(e, "AXHelp").isEmpty { problems.append("no hover text: \(at)") }
            }
            // A symbol nobody named is read out as its file name, such as "menubar.dock.rectangle".
            if role == "AXImage", !name.hasPrefix("Preview of") { problems.append("picture read aloud: \(at)") }
            if depth < 18 { for c in children(e) { walk(c, name.isEmpty ? path : name, depth + 1) } }
        }
        guard let w = window(pid, origin, size) else {
            let all = (get(AXUIElementCreateApplication(pid), "AXWindows") as? [AXUIElement] ?? []).map { "\(rect($0))" }
            return (0, ["the window \(CGRect(origin: origin, size: size)) was not found among \(all)"])
        }
        walk(w, "the window", 0)
        if seen == 0 { problems.append("nothing in it: \(text(w, "AXRole")) \(text(w, "AXSubrole")) \(rect(w)), with \(children(w).map { text($0, "AXRole") })") }
        return (seen, problems)
    }
}
