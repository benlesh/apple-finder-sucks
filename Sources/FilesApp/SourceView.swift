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
    let find: FindState
    func makeCoordinator() -> FoldingText { FoldingText() }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ s: NSScrollView, context: Context) {
        if context.coordinator.show(source) { find.attach(context.coordinator, view: s) }
    }
    static func dismantleNSView(_ s: NSScrollView, coordinator: FoldingText) { coordinator.job?.cancel() }
}

/// Keeps what a `SourceBox` shows: the file's text, less the blocks that are folded, each of them shown as " ⋯ ".
/// Folding takes the lines out of the text view, but Copy copies them, and Find finds in them and unfolds the block a match is in.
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
    /// What Find found, in the file's own text, folded lines included, and which one is current.
    private var found: [NSRange] = []
    private var current: Int?
    var job: Task<Void, Never>?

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
        // The find bar over the corner finds instead, in folded lines too.
        t.usesFindBar = false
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

    /// Shows `s`. False when it is already showing.
    @discardableResult func show(_ s: SourceText) -> Bool {
        guard s.text !== source.text else { return false }
        job?.cancel()
        source = s
        folded = []
        foldOn = [:]
        for (i, f) in s.folds.enumerated() { foldOn[f.line] = i }
        if s.text.length > 0, let font = s.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont { gutter?.style(font) }
        gutter?.folds = !s.folds.isEmpty
        gutter?.fit(lines: s.lineStarts.count)
        found = []
        current = nil
        rebuild()
        view?.scroll(.zero)
        return true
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
        let all = source.text, length = all.length, fileStarts = source.lineStarts
        let end = lineEnd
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
        mark()
    }

    /// Where a line of the file ends, before its line break, "\r\n" included, so a fold keeps the pair together.
    private func lineEnd(_ line: Int) -> Int {
        let ns = source.text.string as NSString, length = ns.length, starts = source.lineStarts
        var e = line + 1 < starts.count ? starts[line + 1] - 1 : length > 0 && ns.character(at: length - 1) == 10 ? length - 1 : length
        if e > starts[line], ns.character(at: e - 1) == 13 { e -= 1 }
        return e
    }

    /// The part of the file a fold hides when folded: from the line break after its first line to the end of its last.
    private func hidden(_ fold: Int) -> NSRange {
        let f = source.folds[fold], from = lineEnd(f.line)
        return NSRange(location: from, length: lineEnd(f.end) - from)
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

// MARK: Finding

extension FoldingText: FindTarget {
    /// Finds in the file's own text, so folded lines are found too.
    func findChanged(_ f: FindState) {
        job?.cancel()
        let from = current.map { found[$0].location } ?? fileLocation(view?.selectedRange().location ?? 0)
        found = []
        current = nil
        mark()
        guard f.open, !f.query.isEmpty else { f.status = ""; f.invalid = false; return }
        let re: Handed<NSRegularExpression>
        do { re = try Handed(f.query.expression()) } catch { f.status = "Not a valid pattern"; f.invalid = true; return }
        let text = source.text.string, limit = FindState.limit
        job = Task { [weak self, weak f] in
            let got = await WorkPool.run { flag in TextFind.ranges(re.value, in: text, limit: limit, flag: flag) }
            guard !Task.isCancelled, let self, let f else { return }
            self.found = got
            if let i = got.firstIndex(where: { $0.location >= from }) ?? (got.isEmpty ? nil : 0) { self.go(i, f) }
            else { self.mark(); f.report(current: nil, count: 0, more: false) }
        }
    }

    func findStep(_ f: FindState, forward: Bool) {
        guard !found.isEmpty else { return }
        let n = found.count
        go(current.map { (forward ? $0 + 1 : $0 - 1 + n) % n } ?? (forward ? 0 : n - 1), f)
    }

    /// Makes match `i` current, unfolding whatever hides it.
    private func go(_ i: Int, _ f: FindState) {
        current = i
        let r = found[i]
        let hiding = source.folds.indices.filter { folded.contains($0) && NSIntersectionRange(hidden($0), r).length > 0 }
        if hiding.isEmpty { mark() } else { folded.subtract(hiding); rebuild() }
        if let t = view, let shown = shownRange(r) {
            t.scrollRangeToVisible(shown)
            if t.window != nil { t.showFindIndicator(for: shown) }
        }
        f.report(current: i, count: found.count, more: false)
    }

    /// Marks the matches that are in view, that is not folded away. Both lists are in order, so one pass does it.
    private func mark() {
        guard let t = view, let lm = t.layoutManager else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: t.textStorage?.length ?? 0))
        var k = 0
        for (n, r) in found.enumerated() {
            while k < pieces.count, NSMaxRange(pieces[k].file) <= r.location { k += 1 }
            guard k < pieces.count, !pieces[k].fold, NSMaxRange(r) <= NSMaxRange(pieces[k].file) else { continue }
            let shown = NSRange(location: pieces[k].shown.location + r.location - pieces[k].file.location, length: r.length)
            lm.addTemporaryAttribute(.backgroundColor, value: n == current ? FindColors.current : FindColors.match, forCharacterRange: shown)
        }
    }

    /// Where a part of the file is in the view, or nil when it is folded away.
    private func shownRange(_ r: NSRange) -> NSRange? {
        guard let p = pieces.first(where: { !$0.fold && r.location >= $0.file.location && NSMaxRange(r) <= NSMaxRange($0.file) }) else { return nil }
        return NSRange(location: p.shown.location + r.location - p.file.location, length: r.length)
    }

    /// Where a place in the view is in the file. A fold's " ⋯ " stands for where its hidden lines start.
    private func fileLocation(_ shown: Int) -> Int {
        guard let p = pieces.first(where: { shown >= $0.shown.location && shown < NSMaxRange($0.shown) }) else { return 0 }
        return p.fold ? p.file.location : p.file.location + shown - p.shown.location
    }
}
