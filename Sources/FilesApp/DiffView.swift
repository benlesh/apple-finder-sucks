// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

/// What Git says about the selected files, in the side panel.
struct GitPanel: View {
    let model: WindowModel, selection: GitSelection, side: GitPanelMachine.Side

    var body: some View {
        let c = model.gitPanel.context
        VStack(alignment: .leading, spacing: 14) {
            switch c.content {
            case .diff(let d): diff(d)
            case .history(let h): HistorySide(model: model, selection: selection, history: h, title: title)
            case .blame(let b): BlameSide(model: model, blame: b, title: title)
            case nil:
                PanelTitle(title: title, detail: side == .diff ? "Compared with the last commit" : side == .blame ? BlameSide.detail : "")
                if let e = c.error { ErrorText(e) } else { Waiting() }
            }
        }
        .font(.system(size: 13)).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func diff(_ d: GitDiff) -> some View {
        let paths = selection.target.paths
        PanelTitle(title: title, detail: subtitle(d), counts: d)
        DiffBox(diff: d)
        let add = Button("Git Add") { model.gitFiles(.add(paths)) }.disabled(!selection.canAdd)
        let commit = Button("Commit\u{2026}") { model.commit(selection) }.disabled(selection.info.conflicts > 0)
        let discard = Button { model.gitFiles(.discard(paths)) } label: {
            Text("Discard Changes\u{2026}").foregroundStyle(selection.canDiscard ? AnyShapeStyle(Color(nsColor: GitMark.conflict.color)) : AnyShapeStyle(.tertiary))
        }.disabled(!selection.canDiscard)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { add; commit; Spacer(minLength: 8); discard }
            VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) { add; commit }; discard }
        }
    }

    private var title: String { selection.items.count == 1 ? selection.items[0].name : "\(selection.items.count.formatted()) items" }
    private func subtitle(_ d: GitDiff) -> String {
        if d.files.count == 1, d.files[0].isNew { return "New file" }
        return (d.files.count > 1 ? "\(d.files.count.formatted()) files, c" : "C") + "ompared with the last commit"
    }
}

struct PanelTitle: View {
    let title: String, detail: String
    var counts: GitDiff?
    var size: CGFloat = 15
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: size, weight: .semibold)).lineLimit(2).textSelection(.enabled)
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if let d = counts {
                HStack(spacing: 8) {
                    Text("+\(d.added.formatted())").foregroundStyle(Color(nsColor: GitMark.staged.color))
                    Text("\u{2212}\(d.removed.formatted())").foregroundStyle(Color(nsColor: GitMark.conflict.color))
                }
                .fontWeight(.medium).monospacedDigit().fixedSize()
                .accessibilityElement(children: .ignore).accessibilityLabel("\(d.added) lines added, \(d.removed) removed")
            }
        }
    }
}
struct ErrorText: View {
    let message: String
    init(_ m: String) { message = m }
    var body: some View { Text(message).foregroundStyle(Color(nsColor: GitMark.conflict.color)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
}
struct Waiting: View { var body: some View { ProgressView().controlSize(.small).accessibilityLabel("Loading").frame(maxWidth: .infinity).padding(.vertical, 20) } }

/// As tall as the diff, or as there is room for.
struct DiffBox: View {
    let diff: GitDiff
    var body: some View {
        if diff.files.isEmpty { Text("There are no changes.").foregroundStyle(.secondary) }
        else { let rows = DiffRows(diff); DiffText(rows: rows).codeBox(height: rows.height) }
    }
}
extension View {
    func codeBox(height: CGFloat) -> some View {
        frame(maxWidth: .infinity, maxHeight: height).clipShape(.rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

/// A diff as rows that are all the same height.
struct DiffRows: Equatable {
    struct Row: Equatable { var kind: GitDiff.Line.Kind?; var old: Int? = nil, new: Int? = nil; var text: String }
    static let rowHeight: CGFloat = 20
    let rows: [Row]
    var height: CGFloat { CGFloat(rows.count) * Self.rowHeight }

    /// A heading for each file, unless there is only one.
    init(_ d: GitDiff) {
        var out: [Row] = []
        for f in d.files {
            if d.files.count > 1 { out.append(Row(kind: nil, text: f.path + (f.isNew ? " (new)" : ""))) }
            for l in f.lines { out.append(Row(kind: l.kind, old: l.old, new: l.new, text: l.text)) }
        }
        rows = out
    }
}

/// Real text, so lines can be selected and copied. Only what is on screen is drawn, however long it is.
class CodeView: NSTextView {
    static let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    static let digit = ("0" as NSString).size(withAttributes: [.font: mono]).width
    static let line: NSMutableParagraphStyle = { let p = NSMutableParagraphStyle(); p.minimumLineHeight = DiffRows.rowHeight; p.maximumLineHeight = DiffRows.rowHeight; p.lineBreakMode = .byClipping; return p }()

    func inScrollView(label: String, _ s: NSScrollView = NSScrollView()) -> NSScrollView {
        let t = self
        t.isEditable = false; t.isSelectable = true; t.isRichText = true; t.drawsBackground = true; t.backgroundColor = .textBackgroundColor
        t.isHorizontallyResizable = true; t.isVerticallyResizable = true; t.autoresizingMask = [.width]
        t.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        t.textContainer?.widthTracksTextView = false; t.textContainer?.lineFragmentPadding = 0
        t.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        t.layoutManager?.allowsNonContiguousLayout = true
        t.setAccessibilityLabel(label)
        s.documentView = t; s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        return s
    }
    /// Otherwise the text moves when it is wider than the view, and the line numbers don't.
    override var textContainerOrigin: NSPoint { .zero }

    static func indented(_ by: CGFloat) -> NSParagraphStyle { let p = line.mutableCopy() as! NSMutableParagraphStyle; p.firstLineHeadIndent = by; return p }
    /// Stays at the same place when the new text is a newer version of the same thing.
    func setText(_ s: NSAttributedString, rows: Int) {
        let at = enclosingScrollView?.contentView.bounds.origin
        textStorage?.setAttributedString(s)
        if let at, let v = enclosingScrollView { scroll(NSPoint(x: at.x, y: min(at.y, max(0, CGFloat(rows) * DiffRows.rowHeight - v.contentSize.height)))) }
        needsDisplay = true
    }
    func rows(in rect: NSRect, count: Int) -> Range<Int> {
        let first = max(0, Int(rect.minY / DiffRows.rowHeight)), end = min(count, Int(rect.maxY / DiffRows.rowHeight) + 1)
        return first < end ? first..<end : 0..<0
    }
}

private struct DiffText: NSViewRepresentable {
    let rows: DiffRows

    func makeNSView(context: Context) -> NSScrollView { let t = TextView(usingTextLayoutManager: false), s = t.inScrollView(label: "Changes"); t.show(rows); return s }
    func updateNSView(_ s: NSScrollView, context: Context) { (s.documentView as? TextView)?.show(rows) }

    final class TextView: CodeView {
        private var shown: DiffRows?
        private var gutter: CGFloat = 0, digits = 1
        private static let bold = NSFont.systemFont(ofSize: 12, weight: .semibold)
        private static let green = GitMark.staged.color, red = GitMark.conflict.color

        func show(_ r: DiffRows) {
            guard r != shown else { return }
            shown = r
            digits = String(r.rows.lazy.map { max($0.old ?? 0, $0.new ?? 0) }.max() ?? 0).count
            gutter = CGFloat(digits * 2 + 4) * Self.digit + 6
            let all = NSMutableAttributedString(), edge = Self.indented(10), inner = Self.indented(gutter)
            for (n, row) in r.rows.enumerated() {
                // Headings start at the edge. The text itself starts after the line numbers.
                var a: [NSAttributedString.Key: Any] = [.font: Self.mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: edge, .baselineOffset: 4], sign = ""
                switch row.kind {
                case nil: a[.font] = Self.bold
                case .hunk, .note: a[.foregroundColor] = NSColor.secondaryLabelColor
                case .added: sign = "+ "
                case .removed: sign = "- "
                case .same: sign = "  "
                }
                if !sign.isEmpty {
                    a[.paragraphStyle] = inner
                    var s = a; if row.kind != .same { s[.foregroundColor] = row.kind == .added ? Self.green : Self.red }
                    all.append(NSAttributedString(string: sign, attributes: s))
                }
                all.append(NSAttributedString(string: row.text + (n == r.rows.count - 1 ? "" : "\n"), attributes: a))
            }
            setText(all, rows: r.rows.count)
        }

        override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            guard let rows = shown?.rows, !rows.isEmpty else { return }
            let h = DiffRows.rowHeight, dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let a: [NSAttributedString.Key: Any] = [.font: Self.mono, .foregroundColor: NSColor.secondaryLabelColor]
            for n in self.rows(in: rect, count: rows.count) {
                let row = rows[n], y = CGFloat(n) * h, strip = NSRect(x: rect.minX, y: y, width: rect.width, height: h)
                switch row.kind {
                case .added: Self.green.withAlphaComponent(dark ? 0.18 : 0.12).setFill(); strip.fill(using: .sourceOver)
                case .removed: Self.red.withAlphaComponent(dark ? 0.18 : 0.12).setFill(); strip.fill(using: .sourceOver)
                case .hunk, nil: NSColor.labelColor.withAlphaComponent(row.kind == nil ? 0.1 : 0.06).setFill(); strip.fill(using: .sourceOver)
                case .same, .note: break
                }
                for (value, end) in [(row.old, digits + 1), (row.new, digits * 2 + 3)] {
                    guard let value else { continue }
                    let s = String(value) as NSString
                    s.draw(at: NSPoint(x: CGFloat(end - s.length) * Self.digit, y: y + 3), withAttributes: a)
                }
            }
        }
    }
}
