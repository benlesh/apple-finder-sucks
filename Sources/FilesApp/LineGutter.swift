// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit

/// What a `LineGutter` shows beside the text: a number and maybe a fold toggle for each line in view.
@MainActor protocol LineSource: AnyObject {
    /// The lines in a part of the text view, in its own coordinates.
    func marks(in rect: NSRect) -> [LineGutter.Mark]
    func toggle(_ fold: Int)
    func setAllFolded(_ folded: Bool)
}

extension LineSource {
    func toggle(_ fold: Int) {}
    func setAllFolded(_ folded: Bool) {}
}

/// Line numbers down the left of a scrolling text, with a toggle beside each block that folds.
/// Click a toggle to fold or unfold its block; right-click for Collapse All and Expand All.
final class LineGutter: NSRulerView {
    struct Mark {
        /// The line's place in the text view.
        var rect: NSRect
        /// Counting from 1. 0 shows no number, for the rest of a line too long for one row.
        var number: Int
        /// Which fold starts on this line, if one does.
        var fold: Int? = nil
        var folded = false
    }

    weak var source: LineSource?
    /// Whether to leave room for fold toggles.
    var folds = false { didSet { if folds != oldValue { fit(lines: lines) } } }
    private var lines = 1
    private var font: NSFont
    private var ascender: CGFloat
    private var digit: CGFloat
    private var open: NSImage?, closed: NSImage?
    private static let toggleWidth: CGFloat = 16

    init(scrollView: NSScrollView, textFont: NSFont) {
        font = .monospacedDigitSystemFont(ofSize: max(9, textFont.pointSize - 1), weight: .regular)
        ascender = textFont.ascender
        digit = 0
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        style(textFont)
        // Rulers don't redraw by themselves when the text scrolls.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }
    required init(coder: NSCoder) { fatalError("not used") }

    /// Matches the numbers to the text's font.
    func style(_ textFont: NSFont) {
        font = .monospacedDigitSystemFont(ofSize: max(9, textFont.pointSize - 1), weight: .regular)
        ascender = textFont.ascender
        digit = ("0" as NSString).size(withAttributes: [.font: font]).width
        let config = NSImage.SymbolConfiguration(pointSize: max(7, font.pointSize - 3), weight: .bold)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        open = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Collapse")?.withSymbolConfiguration(config)
        closed = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Expand")?.withSymbolConfiguration(config)
        fit(lines: lines)
        needsDisplay = true
    }

    /// Makes room for the biggest line number.
    func fit(lines: Int) {
        self.lines = lines
        let width = ceil(12 + CGFloat(max(2, String(lines).count)) * digit + (folds ? Self.toggleWidth : 6))
        let old = ruleThickness
        guard old != width else { return }
        ruleThickness = width
        // The ruler floats over the text: the scroll view makes room for it with a left content inset, and shows the
        // text's left edge by scrolling to minus that inset. When the ruler widens after the text is in view (the
        // big-file viewer's line count grows as it reads), the inset grows but the scroll position stays put, so the
        // first characters sit under the numbers. Lay out again, then scroll left by the change to keep the same text
        // beside the gutter. Later, since this can be called while SwiftUI or AppKit is part way through laying out.
        DispatchQueue.main.async { [weak self] in
            guard let s = self?.scrollView else { return }
            s.tile()
            let clip = s.contentView
            var origin = clip.bounds.origin
            origin.x = max(-clip.contentInsets.left, origin.x - (width - old))
            clip.scroll(to: origin)
            s.reflectScrolledClipView(clip)
        }
    }

    @objc private func scrolled(_ n: Notification) { needsDisplay = true }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirty: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: dirty.minY, width: 1, height: dirty.height).fill()
        guard let client = clientView, let source else { return }
        let right = bounds.maxX - (folds ? Self.toggleWidth : 6)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        for m in source.marks(in: client.visibleRect) {
            let r = convert(m.rect, from: client)
            guard r.maxY >= dirty.minY, r.minY <= dirty.maxY else { continue }
            // On the text's baseline.
            let top = r.minY + ascender - font.ascender
            if m.number > 0 {
                let s = String(m.number) as NSString
                s.draw(at: NSPoint(x: right - s.size(withAttributes: attributes).width, y: top), withAttributes: attributes)
            }
            if m.fold != nil, let image = m.folded ? closed : open {
                let z = image.size, height = font.ascender - font.descender
                image.draw(in: NSRect(x: right + (Self.toggleWidth - z.width) / 2, y: top + (height - z.height) / 2, width: z.width, height: z.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }

    override func mouseDown(with e: NSEvent) {
        guard let client = clientView, let source else { return }
        let y = convert(e.locationInWindow, from: nil).y
        for m in source.marks(in: client.visibleRect) {
            let r = convert(m.rect, from: client)
            if let f = m.fold, y >= r.minY, y < r.maxY { source.toggle(f); return }
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard folds else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "Collapse All", action: #selector(collapseAll), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Expand All", action: #selector(expandAll), keyEquivalent: "").target = self
        return menu
    }
    @objc private func collapseAll() { source?.setAllFolded(true) }
    @objc private func expandAll() { source?.setAllFolded(false) }
}
