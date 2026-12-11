// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

extension GitHistory.Entry {
    /// Recent ones by how long ago, older ones by day.
    var when: String {
        guard let date else { return "" }
        if Date().timeIntervalSince(date) < 86400 { return GitControl.age(date, .full) }
        return date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}

/// The commits that changed the file, and what the chosen one did.
struct HistorySide: View {
    let model: WindowModel, selection: GitSelection, history: GitHistory, title: String
    private static let rowHeight: CGFloat = 44

    var body: some View {
        let c = model.history.context, n = history.commits
        PanelTitle(title: title, detail: history.hasMore ? "The newest \(n.formatted()) commits" : n == 0 ? "No commits yet" : n == 1 ? "1 commit" : "\(n.formatted()) commits")
        if !c.entries.isEmpty {
            ScrollViewReader { scroll in
                List(selection: Binding(get: { c.chosen }, set: { if let id = $0 { model.history.send(.choose(id)) } })) {
                    ForEach(c.entries) { e in
                        row(e).tag(e.id).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                            .contextMenu { if e.isCommitted { actions(e) } }
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, Self.rowHeight).accessibilityLabel("Commits")
                .onChange(of: c.chosen, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
            }
            .frame(height: CGFloat(min(c.entries.count, 6)) * Self.rowHeight + 20) // the list has margins of 10
            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
        }
        if let e = c.entry {
            PanelTitle(title: e.subject, detail: "", counts: c.diff, size: 13)
            if let d = c.diff { DiffBox(diff: d) } else if let m = c.error { ErrorText(m) } else { Waiting() }
            if e.isCommitted { HStack(spacing: 8) { actions(e) } }
        }
    }

    @ViewBuilder private func actions(_ e: GitHistory.Entry) -> some View {
        Button("Copy SHA") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.sha, forType: .string); model.say("\(e.shortSHA) copied") }
        if let web = selection.info.web, web.hasFilePages { Button("View on \(web.name)") { model.openWeb(selection.info, commit: e.sha) } }
    }

    private func row(_ e: GitHistory.Entry) -> some View {
        HStack(spacing: 10) {
            Group {
                if e.isCommitted { CommitIcon().stroke(.secondary, lineWidth: 1.2) }
                else if let i = GitMark.changed.image(14) { Image(nsImage: i) }
            }.frame(width: 14).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.subject).lineLimit(1)
                Text([e.author, e.when].filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(e.shortSHA).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
        }
        .frame(height: Self.rowHeight).help(e.subject).accessibilityElement(children: .combine)
    }
}

/// A circle on a line.
private struct CommitIcon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(ellipseIn: CGRect(x: r.midX - 2.5, y: r.midY - 2.5, width: 5, height: 5))
        for x in [r.minX + 1, r.midX + 2.5] { p.move(to: CGPoint(x: x, y: r.midY)); p.addLine(to: CGPoint(x: x + r.width / 2 - 3.5, y: r.midY)) }
        return p
    }
}

/// Who last changed each line.
struct BlameSide: View {
    static let detail = "Who last changed each line"
    let model: WindowModel, blame: GitBlame, title: String
    var body: some View {
        PanelTitle(title: title, detail: Self.detail)
        if let n = blame.note { Text(n).foregroundStyle(.secondary) }
        else { BlameText(blame: blame) { model.showInHistory($0) }.codeBox(height: CGFloat(blame.lines.count) * DiffRows.rowHeight) }
    }
}

private struct BlameText: NSViewRepresentable {
    let blame: GitBlame, open: (GitHistory.Entry) -> Void

    func makeNSView(context: Context) -> NSScrollView { let t = TextView(usingTextLayoutManager: false), s = t.inScrollView(label: "Lines, with who last changed them", Scroll()); t.open = open; t.show(blame); return s }
    func updateNSView(_ s: NSScrollView, context: Context) { if let t = s.documentView as? TextView { t.open = open; t.show(blame) } }

    /// VoiceOver finds the names next to the lines, not inside them, where it would only read the text.
    final class Scroll: NSScrollView {
        override func accessibilityChildren() -> [Any]? {
            let names = (documentView as? TextView)?.namesElement
            return (names.map { [$0] } ?? []) + (super.accessibilityChildren() ?? [])
        }
    }

    /// Names and dates are to the left of the lines. Clicking one goes to the commit.
    /// From the keyboard, Return opens the commit of the line the cursor is on.
    final class TextView: CodeView, NSViewToolTipOwner {
        var open: (GitHistory.Entry) -> Void = { _ in }
        private var shown: GitBlame?
        /// Lines next to each other from the same commit.
        private var groups: [Range<Int>] = []
        private var numbers: CGFloat = 0
        private var over: Int? { didSet { if over != oldValue { needsDisplay = true } } }
        /// The group of the line the cursor is on is marked only after a key is pressed, so clicking looks as it always has.
        private var byKeyboard = false { didSet { if byKeyboard != oldValue { needsDisplay = true } } }
        private var spoken: Int?
        private static let names: CGFloat = 168
        private static let font = NSFont.systemFont(ofSize: 11)

        func show(_ b: GitBlame) {
            guard b != shown else { return }
            shown = b; over = nil; groups = []; namesCache = nil; spoken = nil
            var start = 0
            for n in b.lines.indices where n + 1 == b.lines.count || b.lines[n + 1].sha != b.lines[n].sha { groups.append(start..<n + 1); start = n + 1 }
            numbers = CGFloat(String(b.lines.count).count + 1) * Self.digit
            let a: [NSAttributedString.Key: Any] = [.font: Self.mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.indented(Self.names + numbers + 14), .baselineOffset: 4]
            setText(NSAttributedString(string: b.lines.map(\.text).joined(separator: "\n"), attributes: a), rows: b.lines.count)
            updateTips()
        }

        private func group(at y: CGFloat) -> Int? {
            let row = Int(y / DiffRows.rowHeight)
            // Found by halves: long files have thousands.
            var low = 0, high = groups.count
            while low < high { let m = (low + high) / 2; if groups[m].upperBound <= row { low = m + 1 } else { high = m } }
            return low < groups.count && y >= 0 && groups[low].contains(row) ? low : nil
        }
        private func entry(_ g: Int) -> GitHistory.Entry? { shown.flatMap { b in b.commits[b.lines[groups[g].lowerBound].sha] } }
        private func name(at e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); return p.x < Self.names ? group(at: p.y) : nil }
        /// The group of the line the cursor is on.
        private var current: Int? {
            let at = selectedRange().location
            guard at != NSNotFound else { return nil }
            let line = string.utf16.prefix(at).reduce(0) { $1 == 10 ? $0 + 1 : $0 }
            return group(at: (CGFloat(line) + 0.5) * DiffRows.rowHeight)
        }
        private func marked() -> Int? { byKeyboard && window?.firstResponder === self ? current : nil }
        /// "Jane Appleseed, Dec 1, Fix the header"
        fileprivate func about(_ g: Int) -> String {
            guard let e = entry(g) else { return "" }
            return e.isCommitted ? [e.author, e.when, e.subject].filter { !$0.isEmpty }.joined(separator: ", ") : "Not committed"
        }
        fileprivate func lines(_ g: Int) -> String { groups[g].count == 1 ? "line \(groups[g].lowerBound + 1)" : "lines \(groups[g].lowerBound + 1) to \(groups[g].upperBound)" }
        fileprivate func openGroup(_ g: Int) { if g < groups.count, let x = entry(g) { open(x) } }
        /// Where a group's name is, on the screen.
        fileprivate func screenFrame(_ g: Int?) -> NSRect {
            guard let window else { return .zero }
            let r = g.map { NSRect(x: 0, y: CGFloat(groups[$0].lowerBound) * DiffRows.rowHeight, width: Self.names, height: CGFloat(groups[$0].count) * DiffRows.rowHeight) }
                ?? visibleRect.intersection(NSRect(x: 0, y: 0, width: Self.names, height: bounds.height))
            return window.convertToScreen(convert(r, to: nil))
        }

        // MARK: Keyboard and VoiceOver
        override func keyDown(with e: NSEvent) {
            byKeyboard = true
            let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if [36, 76].contains(e.keyCode), plain, let g = current { openGroup(g); return }
            // Text that can't be edited has no cursor to move, so the arrows move it here, a line at a time.
            if [125, 126].contains(e.keyCode), plain { moveLine(e.keyCode == 125 ? 1 : -1); return }
            super.keyDown(with: e)
        }
        private func moveLine(_ by: Int) {
            let text = string as NSString, at = min(selectedRange().location, text.length), line = text.lineRange(for: NSRange(location: at, length: 0))
            var to = line.location
            if by > 0, NSMaxRange(line) < text.length || (NSMaxRange(line) == text.length && text.length > 0 && text.character(at: text.length - 1) == 10) { to = min(NSMaxRange(line), text.length) }
            if by < 0, line.location > 0 { to = text.lineRange(for: NSRange(location: line.location - 1, length: 0)).location }
            setSelectedRange(NSRange(location: to, length: 0)); scrollRangeToVisible(NSRange(location: to, length: 0))
        }
        override func becomeFirstResponder() -> Bool {
            if NSApp.currentEvent?.type == .keyDown { byKeyboard = true }
            needsDisplay = true; return super.becomeFirstResponder()
        }
        override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            guard byKeyboard, !stillSelecting else { return }
            needsDisplay = true
            // Moving onto lines from another commit says whose they are, after VoiceOver reads the line.
            if let g = current, g != spoken, NSWorkspace.shared.isVoiceOverEnabled {
                spoken = g
                NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: about(g), .priority: NSAccessibilityPriorityLevel.low.rawValue])
            }
        }
        override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
            guard let g = current, entry(g) != nil else { return super.accessibilityCustomActions() }
            return [NSAccessibilityCustomAction(name: "Open in History: \(about(g))") { [weak self] in self?.openGroup(g); return true }] + (super.accessibilityCustomActions() ?? [])
        }
        private var namesCache: NamesElement?
        fileprivate var namesElement: NamesElement? {
            if namesCache == nil, shown?.lines.isEmpty == false { namesCache = NamesElement(self, count: groups.count) }
            return namesCache
        }

        // MARK: Pointing and clicking
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for t in trackingAreas where t.userInfo?["names"] != nil { removeTrackingArea(t) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["names": true]))
        }
        override func mouseMoved(with e: NSEvent) {
            over = name(at: e)
            if over != nil { NSCursor.pointingHand.set() } else { super.mouseMoved(with: e) }
        }
        override func cursorUpdate(with e: NSEvent) { if name(at: e) != nil { NSCursor.pointingHand.set() } else { super.cursorUpdate(with: e) } }
        override func mouseExited(with e: NSEvent) { over = nil; super.mouseExited(with: e) }
        override func mouseDown(with e: NSEvent) {
            guard let g = name(at: e) else { return super.mouseDown(with: e) }
            if let x = entry(g) { open(x) }
        }
        private func updateTips() {
            removeAllToolTips()
            for g in groups { addToolTip(NSRect(x: 0, y: CGFloat(g.lowerBound) * DiffRows.rowHeight, width: Self.names, height: CGFloat(g.count) * DiffRows.rowHeight), owner: self, userData: nil) }
        }
        func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
            guard let e = group(at: point.y).flatMap(entry) else { return "" }
            let about = e.isCommitted ? "\(e.shortSHA)  \(e.author), \(e.date?.formatted(date: .abbreviated, time: .shortened) ?? "")\n" : ""
            return "\(e.subject)\n\(about)Click to see it in History"
        }

        override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            let h = DiffRows.rowHeight, rows = rows(in: rect, count: shown?.lines.count ?? 0)
            guard !rows.isEmpty, var g = group(at: CGFloat(rows.lowerBound) * h) else { return }
            let gray: [NSAttributedString.Key: Any] = [.font: Self.mono, .foregroundColor: NSColor.secondaryLabelColor]
            for n in rows {
                let s = String(n + 1) as NSString
                s.draw(at: NSPoint(x: Self.names + numbers - CGFloat(s.length) * Self.digit, y: CGFloat(n) * h + 3), withAttributes: gray)
            }
            let cut = NSMutableParagraphStyle(); cut.lineBreakMode = .byTruncatingTail
            let mark = marked()
            while g < groups.count, groups[g].lowerBound < rows.upperBound {
                let top = CGFloat(groups[g].lowerBound) * h, e = entry(g)
                if g == over || g == mark { NSColor.controlAccentColor.withAlphaComponent(0.14).setFill(); NSRect(x: rect.minX, y: top, width: rect.width, height: CGFloat(groups[g].count) * h).fill(using: .sourceOver) }
                if g == mark { NSColor.controlAccentColor.setFill(); NSRect(x: rect.minX, y: top, width: 3, height: CGFloat(groups[g].count) * h).fill() }
                if g > 0 { NSColor.separatorColor.setFill(); NSRect(x: rect.minX, y: top, width: rect.width, height: 1).fill(using: .sourceOver) }
                let a: [NSAttributedString.Key: Any] = [.font: Self.font, .paragraphStyle: cut, .foregroundColor: e?.isCommitted == false ? GitMark.changed.color : g == over || g == mark ? NSColor.labelColor : .secondaryLabelColor]
                let day = (e?.when ?? "") as NSString, width = e?.isCommitted == false ? 0 : day.size(withAttributes: a).width
                if width > 0 { day.draw(at: NSPoint(x: Self.names - 10 - width, y: top + 3), withAttributes: a) }
                ((e?.isCommitted == false ? "Not committed" : e?.author ?? "") as NSString).draw(in: NSRect(x: 10, y: top + 3, width: max(0, Self.names - 28 - width), height: h - 4), withAttributes: a)
                g += 1
            }
        }
    }
}

/// The names next to the lines, for VoiceOver: one button for each run of lines from the same commit.
private final class NamesElement: NSAccessibilityElement {
    private weak var view: BlameText.TextView?
    private lazy var lines: [LineElement] = (0..<count).map { LineElement(self, $0) }
    private let count: Int
    init(_ v: BlameText.TextView, count: Int) {
        view = v; self.count = count; super.init()
        setAccessibilityRole(.group); setAccessibilityLabel("Who last changed each line"); setAccessibilityParent(v.enclosingScrollView)
    }
    override func accessibilityChildren() -> [Any]? { lines }
    override func accessibilityFrame() -> NSRect { view?.screenFrame(nil) ?? .zero }
    override func isAccessibilityElement() -> Bool { true }

    final class LineElement: NSAccessibilityElement {
        private unowned let names: NamesElement
        private let group: Int
        init(_ n: NamesElement, _ g: Int) {
            names = n; group = g; super.init()
            setAccessibilityRole(.button); setAccessibilityParent(n)
        }
        override func accessibilityLabel() -> String? { names.view.map { "\($0.about(group)), \($0.lines(group))" } }
        override func accessibilityHelp() -> String? { "Opens the commit in History" }
        override func accessibilityFrame() -> NSRect { names.view?.screenFrame(group) ?? .zero }
        override func accessibilityPerformPress() -> Bool { names.view?.openGroup(group); return names.view != nil }
        override func isAccessibilityElement() -> Bool { true }
    }
}
