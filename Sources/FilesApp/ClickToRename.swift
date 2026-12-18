// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit

/// Clicking the name of the file that is already the only one selected starts renaming it, as in Finder.
///
/// Renaming starts a double-click's length after the click is let go, so a double-click still opens the file.
/// A second click, a drag, a key, or a click anywhere else calls it off.
@MainActor final class ClickToRename {
    private let start: (String) -> Void
    /// The file whose name was pressed, until the press is let go.
    private var armed: String?
    private var waiting: DispatchWorkItem?

    init(start: @escaping (String) -> Void) { self.start = start }

    /// Every press, before the view handles it. `path` is the file whose name was pressed, if it was already the only one selected.
    func pressed(_ path: String?) { cancel(); armed = path }

    /// Right after the view's own `mouseDown` returns. Some views follow the mouse until it is let go, and some return at once.
    func afterPress() {
        if NSApp.currentEvent?.type == .leftMouseUp { released() }
        else if NSEvent.pressedMouseButtons & 1 == 0 { cancel() }
    }

    /// The press was let go without a drag.
    func released() {
        guard let path = armed else { return }
        armed = nil
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.waiting = nil
            if NSEvent.pressedMouseButtons == 0 { self.start(path) }
        }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: w)
    }

    func cancel() { armed = nil; waiting?.cancel(); waiting = nil }

    /// Whether a press counts: one plain click, in the focused list of the key window, with no name being edited already.
    static func plainClick(_ e: NSEvent, in view: NSView) -> Bool {
        e.type == .leftMouseDown && e.clickCount == 1 && e.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
            && view.window?.isKeyWindow == true && view.window?.firstResponder === view
    }
}

extension NSTextField {
    /// Whether a point, in this field's coordinates, is on its text rather than the empty space beside it.
    func isOnText(_ p: NSPoint) -> Bool {
        guard bounds.insetBy(dx: 0, dy: -2).contains(p) else { return false }
        let width = min(bounds.width, ceil(cell?.cellSize.width ?? bounds.width))
        let left: CGFloat = switch alignment { case .center: (bounds.width - width) / 2; case .right: bounds.width - width; default: 0 }
        return p.x >= left - 3 && p.x <= left + width + 3
    }
}
