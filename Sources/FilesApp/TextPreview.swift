// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// A text file, ready to show. Everything slow (reading, colouring, laying out Markdown) is done on a worker thread first.
enum TextLoad: @unchecked Sendable {
    /// Small enough to hold: coloured source with its folds, and the formatted page for Markdown.
    case text(source: SourceText, formatted: NSAttributedString?)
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
        return .text(source: source, formatted: formatted)
    }
}

/// The colours for code. System colours, so they follow light and dark mode.
enum CodeStyle {
    static func color(_ k: TokenKind) -> NSColor {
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
            let text = line.contains("\t") ? line.replacingOccurrences(of: "\t", with: "    ") : line
            let s = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            if let language { paint(s, Syntax.tokens(Array(text.utf16), language, &state), font: font) }
            return s
        }
    }
}

/// The text of a file in the preview, with line numbers and blocks that fold. Markdown can be shown formatted or as written.
struct TextPreview: View {
    let source: SourceText, formatted: NSAttributedString?
    let height: CGFloat
    @State private var asWritten = false
    var body: some View {
        let showFormatted = formatted != nil && !asWritten
        VStack(alignment: .trailing, spacing: 6) {
            if formatted != nil {
                Picker("Show", selection: $asWritten) { Text("Formatted").tag(false); Text("Markdown").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            Group {
                if showFormatted, let formatted { TextBox(text: formatted) } else { SourceBox(source: source) }
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            .clipShape(.rect(cornerRadius: 8))
        }
    }
}

/// A text file too big to hold, read as it scrolls.
struct RowsPreview: View {
    let rows: TextRows, language: Language?
    let height: CGFloat
    @State private var progress = TextRows.Progress()
    var body: some View {
        RowsBox(rows: rows, language: language, size: height > 400 ? 13 : 11, progress: progress)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            .clipShape(.rect(cornerRadius: 8))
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
    final class Coordinator { var shown: NSAttributedString? }
    func makeCoordinator() -> Coordinator { Coordinator() }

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
        t.usesFindBar = true
        t.isIncrementalSearchingEnabled = true
        t.textContainerInset = NSSize(width: 8, height: 12)
        t.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        guard context.coordinator.shown !== text, let t = s.documentView as? NSTextView else { return }
        context.coordinator.shown = text
        t.textStorage?.setAttributedString(text)
        t.scroll(.zero)
    }
}

private struct RowsBox: NSViewRepresentable {
    let rows: TextRows, language: Language?, size: CGFloat
    let progress: TextRows.Progress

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
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) { (s.documentView as? RowsView)?.update(progress) }
    static func dismantleNSView(_ s: NSScrollView, coordinator: ()) { (s.documentView as? RowsView)?.rows.stop() }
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
        setNeedsDisplay(NSRect(x: 0, y: inset + CGFloat(n * per) * lineHeight, width: bounds.width, height: CGFloat(lines.count) * lineHeight))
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

private final class Weak<T: AnyObject> {
    weak var view: T?
    init(_ view: T) { self.view = view }
}
