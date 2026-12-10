// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// A text file, ready to show. Everything slow (reading, colouring, laying out Markdown) is done on a worker thread first.
enum TextLoad: @unchecked Sendable {
    /// Small enough to hold: coloured source with its folds, the formatted page for Markdown, and the variables in a .env or shell startup file.
    case text(source: SourceText, formatted: NSAttributedString?, variables: [EnvVariable]?)
    /// Too big to hold, or with lines too long to lay out: read as it scrolls.
    case rows(TextRows, Language?)
    case notText
}

enum TextLoader {
    /// Bigger files are read as they scroll, never all at once.
    static let wholeLimit = 2_000_000
    /// A line this long is slow to lay out, so the file is shown in rows instead.
    static let longestLine = 20_000

    /// Whether it is worth looking into the file for text, rather than asking Quick Look.
    static func mightBeText(_ item: FileItem) -> Bool {
        !item.isDirectory && !item.isFormatted && [.code, .document, .other].contains(item.kind)
    }

    /// Reads the disk, so call it on a worker thread.
    static func load(_ path: String, fontSize: CGFloat, flag: WorkPool.Flag) -> TextLoad {
        var s = stat()
        // Looking into a file that is only in the cloud would download it.
        guard stat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, s.st_flags & UInt32(SF_DATALESS) == 0,
              let h = FileHandle(forReadingAtPath: path) else { return .notText }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 8000), !head.contains(0) else { return .notText }
        let name = (path as NSString).lastPathComponent, language = Language.forFile(name)
        if s.st_size > wholeLimit { return TextRows(path: path).map { .rows($0, language) } ?? .notText }
        guard !flag.isCancelled, var data = try? head + (h.readToEnd() ?? Data()) else { return .notText }
        // The mark some Windows apps put first.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        let text = String(decoding: data, as: UTF8.self), units = Array(text.utf16)
        var run = 0, longest = 0
        for c in units { if c == 10 { run = 0 } else { run += 1; longest = max(longest, run) } }
        if longest > longestLine { return TextRows(path: path).map { .rows($0, language) } ?? .notText }
        guard !flag.isCancelled else { return .notText }
        let source = CodeStyle.source(text, units: units, language: language, size: fontSize)
        guard !flag.isCancelled else { return .notText }
        let formatted = language?.mode == .markdown
            ? MarkdownRender.render(text, base: URL(fileURLWithPath: path).deletingLastPathComponent(), size: fontSize + 1) : nil
        let variables = EnvFile.style(forFile: name).map { EnvFile.parse(text, style: $0) }
        return .text(source: source, formatted: formatted, variables: variables?.isEmpty == false ? variables : nil)
    }
}

/// The colours for code. System colours, so they follow light and dark mode, made just dark or light enough to read (Contrast.swift).
enum CodeStyle {
    static func color(_ k: TokenKind) -> NSColor { colors[k]! }
    private static let colors = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map { k in
        (k, Contrast.readable(system(k), on: { [box] }))
    })
    /// The text box in the preview panel is a little darker than a list (Preview.swift).
    private static var box: NSColor { Contrast.tint(.labelColor, 0.05, on: .textBackgroundColor) }
    private static func system(_ k: TokenKind) -> NSColor {
        switch k {
        case .keyword, .literal: .systemPink
        case .type: .systemPurple
        case .function: .systemTeal
        case .string: .systemRed
        case .number: .systemBlue
        case .comment: .secondaryLabelColor
        case .attribute: .systemOrange
        case .variable: .systemCyan
        case .tag: .systemBlue
        case .key: .systemIndigo
        case .heading: .labelColor
        }
    }

    static func font(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }

    static func paragraph(_ font: NSFont) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.tabStops = []
        p.defaultTabInterval = 4 * (" " as NSString).size(withAttributes: [.font: font]).width
        return p
    }

    /// Coloured, with the blocks that can fold.
    static func source(_ text: String, units: [UInt16], language: Language?, size: CGFloat) -> SourceText {
        let f = Self.font(size)
        let s = NSMutableAttributedString(string: text, attributes: [.font: f, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph(f)])
        var folds: [Fold] = []
        if let language {
            var state = Syntax.State()
            let tokens = Syntax.tokens(units, language, &state)
            paint(s, tokens, font: f)
            folds = Folding.folds(units, language, tokens: tokens)
        }
        return SourceText(text: s, lineStarts: Folding.lineStarts(units), folds: folds)
    }

    static func paint(_ s: NSMutableAttributedString, _ tokens: [Token], font: NSFont, offset: Int = 0) {
        guard !tokens.isEmpty else { return }
        let bold = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .bold)
        s.beginEditing()
        for t in tokens {
            let r = NSRange(location: t.start + offset, length: t.length)
            s.addAttribute(.foregroundColor, value: color(t.kind), range: r)
            if t.kind == .heading { s.addAttribute(.font, value: bold, range: r) }
        }
        s.endEditing()
    }

    /// The rows of a block, coloured, with tabs as four spaces so the columns line up.
    static func rows(_ lines: [String], language: Language?, font: NSFont) -> [NSAttributedString] {
        var state = Syntax.State()
        return lines.map { line in
            let text = TextFind.shown(line)
            let s = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            if let language { paint(s, Syntax.tokens(Array(text.utf16), language, &state), font: font) }
            return s
        }
    }
}

/// The text of a file in the preview, with line numbers and blocks that fold.
/// Markdown can be shown formatted or as written, and a .env file as a list of variables.
struct TextPreview: View {
    let source: SourceText, formatted: NSAttributedString?
    let variables: [EnvVariable]?
    let height: CGFloat
    @State private var asWritten: Bool
    @State private var find: FindState
    init(source: SourceText, formatted: NSAttributedString?, variables: [EnvVariable]? = nil, height: CGFloat, seed: TextQuery? = nil) {
        self.source = source; self.formatted = formatted; self.variables = variables; self.height = height
        _find = State(initialValue: FindState(seed: seed))
        // A file search that found a .env file by what is in it opens on its text, where the match can be shown.
        _asWritten = State(initialValue: variables != nil && seed != nil)
    }
    var body: some View {
        let showFormatted = formatted != nil && !asWritten
        VStack(alignment: .trailing, spacing: 6) {
            if formatted != nil {
                Picker("Show", selection: $asWritten) { Text("Formatted").tag(false); Text("Markdown").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            } else if variables != nil {
                HStack(spacing: 6) {
                    if !asWritten {
                        // Finding works on the text, so this switches to it.
                        Button { asWritten = true; find.show() } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).controlSize(.small)
                            .help("Find in this file (\u{2318}F)").accessibilityLabel("Find in this file")
                    }
                    Picker("Show", selection: $asWritten) { Text("Variables").tag(false); Text("Text").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                }
            }
            if let variables, !asWritten {
                EnvVariablesView(variables: variables, height: height)
            } else {
                Group {
                    if showFormatted, let formatted { TextBox(text: formatted, find: find) } else { SourceBox(source: source, find: find) }
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .topTrailing) { FindOverlay(state: find) }
            }
        }
    }
}

struct RowsPreview: View {
    let rows: TextRows, language: Language?
    let height: CGFloat
    @State private var progress = TextRows.Progress()
    @State private var find: FindState
    init(rows: TextRows, language: Language?, height: CGFloat, seed: TextQuery? = nil) {
        self.rows = rows; self.language = language; self.height = height
        _find = State(initialValue: FindState(seed: seed))
    }
    var body: some View {
        RowsBox(rows: rows, language: language, size: height > 400 ? 13 : 11, progress: progress, find: find)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) { FindOverlay(state: find) }
            .overlay(alignment: .bottomTrailing) {
                Text(status).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 3).background(.regularMaterial, in: .rect(cornerRadius: 5)).padding(6)
            }
            .task {
                rows.begin()
                while !Task.isCancelled {
                    progress = rows.progress
                    if progress.done { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
    }
    private var status: String {
        if progress.done { return "\(progress.lines.formatted()) lines" }
        let part = rows.size > 0 ? Double(progress.scanned) / Double(rows.size) : 0
        return "\(progress.lines.formatted()) lines so far, \(part.formatted(.percent.precision(.fractionLength(0)))) read"
    }
}

/// A read-only text view that scrolls and wraps, for formatted Markdown.
private struct TextBox: NSViewRepresentable {
    let text: NSAttributedString
    let find: FindState
    func makeCoordinator() -> TextFinder { TextFinder() }

    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        s.drawsBackground = false
        s.autohidesScrollers = true
        s.hasHorizontalScroller = false
        guard let t = s.documentView as? NSTextView else { return s }
        t.isEditable = false
        t.isSelectable = true
        t.isRichText = true
        t.allowsUndo = false
        t.drawsBackground = false
        // The find bar over the corner finds instead, the same way for files of any size.
        t.usesFindBar = false
        // Matches are marked with temporary attributes, which belong to TextKit 1. Switch before there is any text.
        _ = t.layoutManager
        t.textContainerInset = NSSize(width: 8, height: 12)
        t.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        context.coordinator.view = t
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        guard context.coordinator.shown !== text, let t = s.documentView as? NSTextView else { return }
        context.coordinator.shown = text
        t.textStorage?.setAttributedString(text)
        t.scroll(.zero)
        find.attach(context.coordinator, view: s)
    }
    static func dismantleNSView(_ s: NSScrollView, coordinator: TextFinder) { coordinator.job?.cancel() }
}

/// Finds in a text view, on a worker thread, and marks what it found.
@MainActor final class TextFinder: FindTarget {
    var shown: NSAttributedString?
    weak var view: NSTextView?
    var job: Task<Void, Never>?
    private var found: [NSRange] = []
    private var current: Int?

    func findChanged(_ f: FindState) {
        job?.cancel()
        let from = current.map { found[$0].location } ?? view?.selectedRange().location ?? 0
        unmark()
        guard f.open, !f.query.isEmpty, let t = view else { f.status = ""; f.invalid = false; return }
        let re: Handed<NSRegularExpression>
        do { re = try Handed(f.query.expression()) } catch { f.status = "Not a valid pattern"; f.invalid = true; return }
        let text = t.string, limit = FindState.limit
        job = Task { [weak self, weak f] in
            let got = await WorkPool.run { flag in TextFind.ranges(re.value, in: text, limit: limit, flag: flag) }
            guard !Task.isCancelled, let self, let f else { return }
            self.mark(got, from: from, f)
        }
    }

    func findStep(_ f: FindState, forward: Bool) {
        guard !found.isEmpty else { return }
        let n = found.count
        go(current.map { (forward ? $0 + 1 : $0 - 1 + n) % n } ?? (forward ? 0 : n - 1), f)
    }

    private func mark(_ got: [NSRange], from: Int, _ f: FindState) {
        found = got
        guard let lm = view?.layoutManager else { return }
        for r in got { lm.addTemporaryAttribute(.backgroundColor, value: FindColors.match, forCharacterRange: r) }
        if let i = got.firstIndex(where: { $0.location >= from }) ?? (got.isEmpty ? nil : 0) { go(i, f) }
        else { f.report(current: nil, count: 0, more: false) }
    }

    private func go(_ i: Int, _ f: FindState) {
        guard let t = view, let lm = t.layoutManager else { return }
        if let c = current, c < found.count { lm.addTemporaryAttribute(.backgroundColor, value: FindColors.match, forCharacterRange: found[c]) }
        current = i
        let r = found[i]
        lm.addTemporaryAttribute(.backgroundColor, value: FindColors.current, forCharacterRange: r)
        t.scrollRangeToVisible(r)
        if t.window != nil { t.showFindIndicator(for: r) }
        f.report(current: i, count: found.count, more: false)
    }

    private func unmark() {
        if let t = view, let lm = t.layoutManager {
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (t.string as NSString).length))
        }
        found = []
        current = nil
    }
}

private struct RowsBox: NSViewRepresentable {
    let rows: TextRows, language: Language?, size: CGFloat
    let progress: TextRows.Progress
    let find: FindState

    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView()
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.hasHorizontalScroller = true
        s.autohidesScrollers = true
        let v = RowsView(rows: rows, language: language, size: size)
        s.documentView = v
        let g = LineGutter(scrollView: s, textFont: v.font)
        g.clientView = v
        g.source = v
        s.verticalRulerView = g
        s.hasVerticalRuler = true
        s.rulersVisible = true
        find.attach(v, view: s)
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) { (s.documentView as? RowsView)?.update(progress) }
    static func dismantleNSView(_ s: NSScrollView, coordinator: ()) {
        guard let v = s.documentView as? RowsView else { return }
        v.rows.stop()
        v.stopFinding()
    }
}

/// Draws only the rows in view. Each block of rows is read and coloured on a worker thread the first time it shows,
/// and only the last few blocks are kept, so a file of any size takes little memory.
/// Click or drag to pick rows, and Copy copies them as they are in the file.
final class RowsView: NSView, LineSource {
    let rows: TextRows
    private let language: Language?
    let font: NSFont
    private let lineHeight: CGFloat, charWidth: CGFloat
    private let inset: CGFloat = 10
    private var known = TextRows.Progress()
    private var shown: [Int: [NSAttributedString]] = [:]
    /// The line number of each row of the blocks in `shown`, or 0 for the rest of a long line.
    private var numbers: [Int: [Int]] = [:]
    private var recent: [Int] = []
    private var asked: Set<Int> = []
    private var anchor: Int?
    private var picked: ClosedRange<Int>?
    private let per = TextRows.rowsPerBlock
    // Finding. Matches are kept in order, so the ones in view are quick to pick out.
    fileprivate var matches: [RowMatch] = []
    fileprivate var current: Int?
    fileprivate var finding: Task<Void, Never>?
    fileprivate var findDone = true
    /// Which way to go once the next match is found, when one was asked for before it was.
    fileprivate var wantsStep: Bool?

    init(rows: TextRows, language: Language?, size: CGFloat) {
        self.rows = rows
        self.language = language
        font = CodeStyle.font(size)
        lineHeight = ceil(font.ascender - font.descender + font.leading) + 3
        charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func update(_ p: TextRows.Progress) {
        guard p != known else { return }
        known = p
        // Blocks that weren't read yet may be ready now.
        asked.removeAll()
        let content = enclosingScrollView?.contentSize ?? .zero
        let size = NSSize(width: ceil(max(content.width, CGFloat(p.widest) * charWidth + inset * 2)),
                          height: ceil(max(content.height, CGFloat(p.rows) * lineHeight + inset * 2)))
        if size != frame.size { setFrameSize(size) }
        needsDisplay = true
        if let g = enclosingScrollView?.verticalRulerView as? LineGutter { g.fit(lines: p.lines); g.needsDisplay = true }
    }

    /// The line numbers of the rows in view, for the gutter. Rows not read yet have none.
    func marks(in rect: NSRect) -> [LineGutter.Mark] {
        guard known.rows > 0 else { return [] }
        let first = max(0, Int((rect.minY - inset) / lineHeight)), last = min(known.rows - 1, Int((rect.maxY - inset) / lineHeight))
        guard first <= last else { return [] }
        return (first...last).map { r in
            let n = r / per, k = r - n * per
            let number = numbers[n].flatMap { k < $0.count ? $0[k] : nil } ?? 0
            return .init(rect: NSRect(x: 0, y: inset + CGFloat(r) * lineHeight, width: bounds.width, height: lineHeight), number: number)
        }
    }

    override func draw(_ dirty: NSRect) {
        guard known.rows > 0 else { return }
        let first = max(0, Int((dirty.minY - inset) / lineHeight)), last = min(known.rows - 1, Int((dirty.maxY - inset) / lineHeight))
        guard first <= last else { return }
        if let p = picked, p.upperBound >= first, p.lowerBound <= last {
            NSColor.selectedTextBackgroundColor.setFill()
            let a = max(first, p.lowerBound), b = min(last, p.upperBound)
            NSRect(x: 0, y: inset + CGFloat(a) * lineHeight, width: bounds.width, height: CGFloat(b - a + 1) * lineHeight).fill()
        }
        drawMatches(first...last)
        for n in first / per...last / per {
            guard let lines = shown[n] else { ask(n); continue }
            let a = max(first, n * per), b = min(last, n * per + lines.count - 1)
            guard a <= b else { continue }
            for r in a...b { lines[r - n * per].draw(at: NSPoint(x: inset, y: inset + CGFloat(r) * lineHeight)) }
        }
    }

    private func ask(_ n: Int) {
        guard !asked.contains(n) else { return }
        asked.insert(n)
        let rows = self.rows, language = self.language, font = Handed(self.font), me = Handed(Weak(self))
        WorkPool.start {
            guard let block = rows.numbered(n) else { return }
            let styled = Handed(CodeStyle.rows(block.rows, language: language, font: font.value)), numbers = block.numbers
            Task { @MainActor in me.value.view?.keep(n, styled.value, numbers) }
        }
    }

    private func keep(_ n: Int, _ lines: [NSAttributedString], _ lineNumbers: [Int]) {
        shown[n] = lines
        numbers[n] = lineNumbers
        recent.removeAll { $0 == n }
        recent.append(n)
        if recent.count > 24 { let old = recent.removeFirst(); shown[old] = nil; numbers[old] = nil }
        // Only when the block is in view. Marking just the block's rect was sometimes lost far down a big file, which
        // left the rows blank until the next scroll; the whole view is cheap, since `draw` draws only what is in view.
        let rect = NSRect(x: 0, y: inset + CGFloat(n * per) * lineHeight, width: bounds.width, height: CGFloat(lines.count) * lineHeight)
        if rect.intersects(visibleRect) { needsDisplay = true }
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    // MARK: Picking and copying rows

    private func row(at e: NSEvent) -> Int {
        let y = convert(e.locationInWindow, from: nil).y
        return min(max(0, Int((y - inset) / lineHeight)), max(0, known.rows - 1))
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard known.rows > 0 else { return }
        let r = row(at: e)
        if e.modifierFlags.contains(.shift), let a = anchor { picked = min(a, r)...max(a, r) } else { anchor = r; picked = r...r }
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard let a = anchor else { return }
        autoscroll(with: e)
        let r = row(at: e)
        picked = min(a, r)...max(a, r)
        needsDisplay = true
    }
    override func selectAll(_ sender: Any?) {
        guard known.rows > 0 else { return }
        anchor = 0; picked = 0...known.rows - 1; needsDisplay = true
    }
    /// At most 200,000 rows, so the clipboard never holds gigabytes.
    @objc func copy(_ sender: Any?) {
        guard let p = picked else { return }
        let rows = self.rows, range = p.lowerBound..<min(p.upperBound + 1, p.lowerBound + 200_000)
        WorkPool.start {
            let text = rows.text(range)
            Task { @MainActor in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}

// MARK: Finding

extension RowsView: FindTarget {
    func stopFinding() { finding?.cancel(); finding = nil }

    func findChanged(_ f: FindState) {
        stopFinding()
        matches = []; current = nil; wantsStep = nil; findDone = true
        needsDisplay = true
        guard f.open, !f.query.isEmpty else { f.status = ""; f.invalid = false; return }
        let re: Handed<NSRegularExpression>
        do { re = try Handed(f.query.expression()) } catch { f.status = "Not a valid pattern"; f.invalid = true; return }
        findDone = false
        wantsStep = true
        f.report(current: nil, count: 0, more: true)
        let rows = self.rows, limit = FindState.limit
        // Reads a few blocks at a time on a worker thread, then lets go of it, so reading rows to show is never held up.
        // Waits for the rows to be found when it gets ahead of them.
        finding = Task { [weak self, weak f] in
            var n = 0, total = 0
            while !Task.isCancelled, total < limit {
                let p = rows.progress, ready = p.readyBlocks
                if n >= ready {
                    if p.done { break }
                    try? await Task.sleep(for: .milliseconds(150))
                    continue
                }
                let blocks = n..<min(ready, n + 64), left = limit - total
                let got = await WorkPool.run { flag in rows.matches(re.value, blocks: blocks, limit: left, flag: flag) }
                guard !Task.isCancelled, let me = self, let f else { return }
                n = blocks.upperBound
                total += got.count
                me.found(got, f)
            }
            guard !Task.isCancelled, let me = self, let f else { return }
            me.findDone = true
            if let forward = me.wantsStep { me.findStep(f, forward: forward) } else { me.reportFind(f) }
        }
    }

    func findStep(_ f: FindState, forward: Bool) {
        wantsStep = nil
        let n = matches.count, next: Int?
        if let c = current {
            if forward { next = c + 1 < n ? c + 1 : findDone ? 0 : nil }
            else { next = c > 0 ? c - 1 : n - 1 }
        } else {
            let top = max(0, Int((visibleRect.minY - inset) / lineHeight))
            next = forward ? matches.firstIndex { $0.row >= top } ?? (findDone && n > 0 ? 0 : nil)
                : matches.lastIndex { $0.row <= top } ?? (n > 0 ? n - 1 : nil)
        }
        guard let next else {
            // Not found yet. Go there when it is.
            if !findDone { wantsStep = forward }
            reportFind(f)
            return
        }
        current = next
        reveal(matches[next])
        reportFind(f)
    }

    private func found(_ got: [RowMatch], _ f: FindState) {
        guard !got.isEmpty else { return reportFind(f) }
        matches += got
        needsDisplay = true
        if let forward = wantsStep { findStep(f, forward: forward) } else { reportFind(f) }
    }

    private func reportFind(_ f: FindState) { f.report(current: current, count: matches.count, more: !findDone) }

    private func reveal(_ m: RowMatch) {
        let r = rect(m)
        // The rows found so far may run past what was laid out at the last update.
        let need = NSSize(width: max(frame.width, r.maxX + inset), height: max(frame.height, r.maxY + inset))
        if need != frame.size { setFrameSize(need) }
        scrollToVisible(r.insetBy(dx: -40, dy: -3 * lineHeight))
        needsDisplay = true
    }

    /// Where a match is drawn. Measured when its row is read, and guessed from the width of a digit when it isn't.
    private func rect(_ m: RowMatch) -> NSRect {
        var x = CGFloat(m.location) * charWidth, w = CGFloat(m.length) * charWidth
        if let lines = shown[m.row / per], m.row % per < lines.count {
            let line = lines[m.row % per], length = line.length
            let a = min(m.location, length), b = min(m.location + m.length, length)
            x = line.attributedSubstring(from: NSRange(location: 0, length: a)).size().width
            w = line.attributedSubstring(from: NSRange(location: a, length: b - a)).size().width
        }
        return NSRect(x: inset + x, y: inset + CGFloat(m.row) * lineHeight, width: max(w, 2), height: lineHeight)
    }

    func drawMatches(_ visible: ClosedRange<Int>) {
        guard !matches.isEmpty else { return }
        // The first match on or after the first row in view.
        var lo = 0, hi = matches.count
        while lo < hi { let mid = (lo + hi) / 2; if matches[mid].row < visible.lowerBound { lo = mid + 1 } else { hi = mid } }
        while lo < matches.count, matches[lo].row <= visible.upperBound {
            (lo == current ? FindColors.current : FindColors.match).setFill()
            NSBezierPath(roundedRect: rect(matches[lo]), xRadius: 2, yRadius: 2).fill()
            lo += 1
        }
    }
}

private final class Weak<T: AnyObject> {
    weak var view: T?
    init(_ view: T) { self.view = view }
}
