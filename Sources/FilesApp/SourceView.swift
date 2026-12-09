// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// A file's text, coloured, with where its lines start and the blocks that can fold. Made on a worker thread.
struct SourceText: @unchecked Sendable {
    let text: NSAttributedString
    /// In UTF-16 code units, as `Folding.lineStarts` finds them.
    let lineStarts: [Int]
    let folds: [Fold]
}

/// Source text with line numbers, whose blocks fold away under their first line. All of them start unfolded.
struct SourceBox: NSViewRepresentable {
    let source: SourceText
    func makeCoordinator() -> FoldingText { FoldingText() }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ s: NSScrollView, context: Context) { context.coordinator.show(source) }
}

/// Keeps what a `SourceBox` shows: the file's text, less the blocks that are folded, each of them shown as " ⋯ ".
/// Folding takes the lines out of the text view, so Find doesn't find them, but Copy copies them.
@MainActor final class FoldingText: NSObject, NSTextViewDelegate, LineSource {
    private var source = SourceText(text: NSAttributedString(), lineStarts: [0], folds: [])
    private var folded = Set<Int>()
    /// Which fold starts on a line.
    private var foldOn: [Int: Int] = [:]
    /// For each line in view, the line of the file it is, and where it starts in the view.
    private var lines: [Int] = [], starts: [Int] = []
    /// Which parts of the view are which parts of the file. A fold's " ⋯ " stands for all of its lines.
    private var pieces: [(shown: NSRange, file: NSRange, fold: Bool)] = []
    private weak var view: SourceTextView?
    private weak var gutter: LineGutter?

    func makeView() -> NSScrollView {
        let s = NSScrollView()
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.hasHorizontalScroller = true
        s.autohidesScrollers = true
        // TextKit 1, for the line rectangles the numbers line up with.
        let t = SourceTextView(usingTextLayoutManager: false)
        t.folding = self
        t.delegate = self
        t.isEditable = false
        t.isSelectable = true
        t.isRichText = true
        t.allowsUndo = false
        t.drawsBackground = false
        t.usesFindBar = true
        t.isIncrementalSearchingEnabled = true
        t.usesRuler = false
        t.textContainerInset = NSSize(width: 6, height: 12)
        t.linkTextAttributes = [.foregroundColor: NSColor.secondaryLabelColor, .cursor: NSCursor.pointingHand]
        t.minSize = .zero
        t.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        t.isVerticallyResizable = true
        t.isHorizontallyResizable = true
        t.autoresizingMask = [.width, .height]
        t.textContainer?.widthTracksTextView = false
        t.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        t.layoutManager?.allowsNonContiguousLayout = true
        s.documentView = t
        let g = LineGutter(scrollView: s, textFont: CodeStyle.font(12))
        g.clientView = t
        g.source = self
        s.verticalRulerView = g
        s.hasVerticalRuler = true
        s.rulersVisible = true
        view = t
        gutter = g
        return s
    }

    func show(_ s: SourceText) {
        guard s.text !== source.text else { return }
        source = s
        folded = []
        foldOn = [:]
        for (i, f) in s.folds.enumerated() { foldOn[f.line] = i }
        if s.text.length > 0, let font = s.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont { gutter?.style(font) }
        gutter?.folds = !s.folds.isEmpty
        gutter?.fit(lines: s.lineStarts.count)
        rebuild()
        view?.scroll(.zero)
    }

    func toggle(_ fold: Int) {
        guard source.folds.indices.contains(fold) else { return }
        if folded.remove(fold) == nil { folded.insert(fold) }
        rebuild()
    }

    func setAllFolded(_ all: Bool) {
        folded = all ? Set(source.folds.indices) : []
        rebuild()
    }

    /// Puts the file's text in the view, less what is folded.
    private func rebuild() {
        guard let t = view, let storage = t.textStorage else { return }
        let all = source.text, ns = all.string as NSString, length = ns.length, fileStarts = source.lineStarts
        func end(_ line: Int) -> Int {
            line + 1 < fileStarts.count ? fileStarts[line + 1] - 1 : length > 0 && ns.character(at: length - 1) == 10 ? length - 1 : length
        }
        let out = NSMutableAttributedString()
        var pieces: [(shown: NSRange, file: NSRange, fold: Bool)] = [], lines: [Int] = [], at = 0, line = 0
        func take(_ to: Int) {
            guard to > at else { return }
            let r = NSRange(location: at, length: to - at)
            pieces.append((NSRange(location: out.length, length: r.length), r, false))
            out.append(all.attributedSubstring(from: r))
            at = to
        }
        let font = length > 0 ? all.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        // A fold inside one that is folded starts before `line`, and is hidden already.
        for (i, f) in source.folds.enumerated() where folded.contains(i) && f.line >= line && f.end < fileStarts.count {
            take(end(f.line))
            let mark = placeholder(i, hiding: f.end - f.line, font: font)
            let hidden = NSRange(location: at, length: end(f.end) - at)
            pieces.append((NSRange(location: out.length, length: mark.length), hidden, true))
            out.append(mark)
            lines += line...f.line
            at = NSMaxRange(hidden)
            line = f.end + 1
        }
        take(length)
        if line < fileStarts.count { lines += line..<fileStarts.count }

        var starts = [0], k = 0
        for c in out.string.utf16 { k += 1; if c == 10, k < out.length { starts.append(k) } }
        let count = min(starts.count, lines.count)
        self.lines = Array(lines.prefix(count))
        self.starts = Array(starts.prefix(count))
        self.pieces = pieces

        let keep = t.visibleRect.origin
        storage.setAttributedString(out)
        t.scroll(keep)
        gutter?.needsDisplay = true
    }

    private func placeholder(_ fold: Int, hiding count: Int, font: NSFont?) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.secondaryLabelColor, .backgroundColor: NSColor.quaternaryLabelColor,
            .toolTip: count == 1 ? "1 line folded. Click to show it." : "\(count) lines folded. Click to show them.",
        ]
        if let url = URL(string: "fold:\(fold)") { a[.link] = url }
        if let font { a[.font] = font }
        return NSAttributedString(string: " ⋯ ", attributes: a)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL, url.scheme == "fold", let fold = Int(url.absoluteString.dropFirst(5)) else { return false }
        toggle(fold)
        return true
    }

    /// The file's own text for what is picked in the view, when that takes in a fold. Nil when no fold is picked.
    func fileText(_ ranges: [NSRange]) -> String? {
        guard ranges.contains(where: { r in pieces.contains { $0.fold && NSIntersectionRange($0.shown, r).length > 0 } }) else { return nil }
        let all = source.text.string as NSString
        var out = ""
        for r in ranges {
            for p in pieces {
                let both = NSIntersectionRange(p.shown, r)
                guard both.length > 0 else { continue }
                out += all.substring(with: p.fold ? p.file : NSRange(location: p.file.location + both.location - p.shown.location, length: both.length))
            }
        }
        return out
    }

    // MARK: The gutter

    func marks(in rect: NSRect) -> [LineGutter.Mark] {
        guard let t = view, let lm = t.layoutManager, let tc = t.textContainer, !starts.isEmpty else { return [] }
        let o = t.textContainerOrigin, length = t.textStorage?.length ?? 0
        let glyphs = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -o.x, dy: -o.y), in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        // The last line that starts at or before the first character in view.
        var lo = 0, hi = starts.count - 1
        while lo < hi { let mid = (lo + hi + 1) / 2; if starts[mid] <= chars.location { lo = mid } else { hi = mid - 1 } }
        var out: [LineGutter.Mark] = []
        var k = lo
        while k < starts.count, starts[k] <= NSMaxRange(chars), starts[k] < length {
            let r = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: starts[k]), effectiveRange: nil)
            let line = lines[k], fold = foldOn[line]
            out.append(.init(rect: r.offsetBy(dx: o.x, dy: o.y), number: line + 1, fold: fold, folded: fold.map { folded.contains($0) } ?? false))
            k += 1
        }
        return out
    }
}

/// Copies the file's own text, folded lines and all.
final class SourceTextView: NSTextView {
    weak var folding: FoldingText?
    @objc override func copy(_ sender: Any?) {
        guard let text = folding?.fileText(selectedRanges.map(\.rangeValue)) else { return super.copy(sender) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
