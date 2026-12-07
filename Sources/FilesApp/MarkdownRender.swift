// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore

/// Markdown laid out as a page: headings, lists, quotes, coloured code blocks, tables and links.
/// Foundation parses it; this turns the parts it finds into fonts, indents and boxes. Safe on a worker thread.
enum MarkdownRender {
    static func render(_ source: String, base: URL?, size: CGFloat) -> NSAttributedString? {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let md = try? AttributedString(markdown: source, options: options, baseURL: base) else { return nil }
        var page = Page(size: size)
        for run in md.runs {
            page.add(String(md[run.range].characters), blocks: run.presentationIntent?.components ?? [], inline: run.inlinePresentationIntent ?? [],
                     link: run.link, image: run.imageURL != nil)
        }
        page.finish()
        return page.out
    }

    private struct Page {
        let size: CGFloat
        let out = NSMutableAttributedString()
        let body: NSFont
        let mono: NSFont
        var block = -1, item = -1, table = -1, row = -1, tableRows = -1
        var codeBox: NSTextBlock?, codeBlock = -1
        var textTable: NSTextTable?
        var lastStyle = NSParagraphStyle()
        var lastWasCode = false

        init(size: CGFloat) {
            self.size = size
            body = .systemFont(ofSize: size)
            mono = .monospacedSystemFont(ofSize: size * 0.92, weight: .regular)
        }

        mutating func add(_ raw: String, blocks: [PresentationIntent.IntentType], inline: InlinePresentationIntent, link: URL?, image: Bool) {
            let id = blocks.first?.identity ?? -1
            var heading = 0, quotes = 0, lists = 0, code: String?? = nil, cell: (row: Int, column: Int, header: Bool)?
            var itemID = -1, ordinal = 0, ordered = false
            for (n, b) in blocks.enumerated() {
                if case .header(let level) = b.kind { heading = level }
                if case .blockQuote = b.kind { quotes += 1 }
                if case .codeBlock(let hint) = b.kind { code = .some(hint) }
                if case .listItem(let o) = b.kind, itemID == -1 {
                    itemID = b.identity; ordinal = o
                    // The components go from the innermost out, so the item's own list is the next list after it.
                    if let list = blocks.dropFirst(n + 1).first(where: { Self.isList($0.kind) }), case .orderedList = list.kind { ordered = true }
                }
                if Self.isList(b.kind) { lists += 1 }
                if case .tableCell(let column) = b.kind { cell = (0, column, false) }
            }
            // A table, then its row, then the cell: outermost first.
            if cell != nil {
                for b in blocks.reversed() {
                    if case .table(let columns) = b.kind, b.identity != table { table = b.identity; tableRows = -1; row = -1; textTable = Self.newTable(columns.count) }
                    if case .tableHeaderRow = b.kind { cell?.header = true; noteRow(b.identity) }
                    if case .tableRow = b.kind { noteRow(b.identity) }
                }
                cell?.row = tableRows
            }

            let newBlock = id != block
            if newBlock {
                if out.length > 0 { endBlock() }
                block = id
            }

            // The paragraph's shape.
            let p = NSMutableParagraphStyle()
            p.lineSpacing = size * 0.25
            p.paragraphSpacing = size * 0.7
            let indent = CGFloat(lists) * size * 1.6 + CGFloat(quotes) * size * 1.2
            p.headIndent = indent; p.firstLineHeadIndent = indent
            if heading > 0 { p.paragraphSpacingBefore = heading <= 2 && out.length > 0 ? size * 0.9 : size * 0.4; p.paragraphSpacing = size * 0.45 }
            if let cell, let t = textTable {
                let b = NSTextTableBlock(table: t, startingRow: cell.row, rowSpan: 1, startingColumn: cell.column, columnSpan: 1)
                b.setWidth(5, type: .absoluteValueType, for: .padding)
                b.setWidth(0.5, type: .absoluteValueType, for: .border)
                b.setBorderColor(.separatorColor)
                if cell.header { b.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08) }
                p.textBlocks = [b]; p.paragraphSpacing = 0
            }
            if code != nil {
                if codeBlock != id { codeBlock = id; codeBox = Self.newCodeBox(size) }
                if let box = codeBox { p.textBlocks = [box] }
                p.paragraphSpacing = 0; p.lineSpacing = 2
                p.tabStops = []; p.defaultTabInterval = 4 * (" " as NSString).size(withAttributes: [.font: mono]).width
            }

            // A list item's bullet or number, hanging in the margin.
            if newBlock, itemID != -1, itemID != item {
                item = itemID
                p.firstLineHeadIndent = max(0, indent - size * 1.4)
                p.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                let mark = ordered ? "\(ordinal).\t" : (lists > 1 ? "◦\t" : "•\t")
                out.append(NSAttributedString(string: mark, attributes: [.font: body, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p]))
            }

            // The run's own look.
            var text = raw
            var attrs: [NSAttributedString.Key: Any] = [.paragraphStyle: p, .foregroundColor: quotes > 0 ? NSColor.secondaryLabelColor : NSColor.labelColor]
            if case .some(let hint) = code {
                if text.hasSuffix("\n") { text.removeLast() }
                attrs[.font] = mono
                let start = out.length
                out.append(NSAttributedString(string: text, attributes: attrs))
                if let l = (hint ?? "").isEmpty ? nil : Language.named(hint ?? "") {
                    let s = Syntax.tokens(text, l)
                    CodeStyle.paint(out, s, font: mono, offset: start)
                }
                lastStyle = p; lastWasCode = true
                return
            }
            // Line breaks inside a paragraph stay inside it.
            text = text.replacingOccurrences(of: "\n", with: inline.contains(.lineBreak) ? "\u{2028}" : " ")
            var traits: NSFontDescriptor.SymbolicTraits = []
            if heading > 0 || inline.contains(.stronglyEmphasized) || cell?.header == true { traits.insert(.bold) }
            if inline.contains(.emphasized) || image { traits.insert(.italic) }
            let points = heading > 0 ? size * [1.9, 1.55, 1.3, 1.15, 1.0, 0.9][min(heading, 6) - 1] : size
            if inline.contains(.code) {
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: points * 0.92, weight: traits.contains(.bold) ? .bold : .regular)
                attrs[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.12)
            } else {
                let plain = NSFont.systemFont(ofSize: points, weight: heading > 0 ? .bold : .regular)
                attrs[.font] = traits.isEmpty ? plain : NSFont(descriptor: plain.fontDescriptor.withSymbolicTraits(traits), size: points) ?? plain
            }
            if inline.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link { attrs[.link] = link }
            if image { text = "🖼 " + text }
            out.append(NSAttributedString(string: text, attributes: attrs))
            lastStyle = p; lastWasCode = false
        }

        private mutating func noteRow(_ id: Int) {
            if id != row { row = id; tableRows += 1 }
        }

        /// Ends the paragraph. The last line of a code block gets the space other paragraphs have after them.
        private mutating func endBlock() {
            var style = lastStyle
            if lastWasCode, let m = lastStyle.mutableCopy() as? NSMutableParagraphStyle {
                m.paragraphSpacing = size * 0.7
                style = m
                let at = (out.string as NSString).paragraphRange(for: NSRange(location: max(0, out.length - 1), length: 0))
                out.addAttribute(.paragraphStyle, value: m, range: at)
            }
            out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style, .font: body]))
        }

        mutating func finish() {
            while out.length > 0, out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        }

        static func isList(_ k: PresentationIntent.Kind) -> Bool {
            switch k {
            case .orderedList, .unorderedList: return true
            default: return false
            }
        }

        static func newTable(_ columns: Int) -> NSTextTable {
            let t = NSTextTable()
            t.numberOfColumns = max(1, columns)
            t.layoutAlgorithm = .automaticLayoutAlgorithm
            t.collapsesBorders = true
            t.hidesEmptyCells = false
            return t
        }

        static func newCodeBox(_ size: CGFloat) -> NSTextBlock {
            let b = NSTextBlock()
            b.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.1)
            b.setWidth(size * 0.7, type: .absoluteValueType, for: .padding)
            b.setValue(100, type: .percentageValueType, for: .width)
            return b
        }
    }
}
