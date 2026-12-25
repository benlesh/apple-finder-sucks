// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import ImageIO
import PDFKit
import SwiftUI

/// Printing the selected files: PDFs, pictures and text as one job with one print dialog. The rest are handed to their own apps.
extension FileActions {
    static func canPrint(_ items: [FileItem]) -> Bool { PrintRoute.canPrint(items, isText: AppState.shared.source.isText) }

    func printItems(_ items: [FileItem]? = nil) {
        let items = items ?? model.tab.selectedItems, source = AppState.shared.source
        guard Self.canPrint(items) else { return }
        let here = items.filter { PrintRoute.of($0, isText: source.isText) == .here }, others = items.filter { !here.contains($0) }
        if !here.isEmpty {
            attempt {
                // Long files take a moment to lay out. Say so only then.
                let slow = Task { try await Task.sleep(for: .seconds(1)); model.say("Getting the pages ready\u{2026}") }
                defer { slow.cancel() }
                let info = PrintPages.info(), pages = try await PrintPages.document(here, paper: info.paperSize)
                guard let w = model.window, let op = PrintPages.operation(pages, info) else { return }
                op.jobTitle = here.count == 1 ? here[0].name : "\(here.count) files"
                // It floats above every window, so it would cover the print dialog.
                QuickLook.close()
                op.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
            }
        }
        if !others.isEmpty { printInTheirApps(others) }
    }

    /// As Finder does it: the app that opens a file is asked to print it.
    private func printInTheirApps(_ items: [FileItem]) {
        if AppState.shared.source.isSample { model.say(items.count == 1 ? "\(items[0].name) is a sample file, so its app can\u{2019}t print it." : "These are sample files, so their apps can\u{2019}t print them."); return }
        attempt {
            var byApp: [URL: [URL]] = [:]
            for i in items {
                let file = URL(fileURLWithPath: i.path)
                guard let app = NSWorkspace.shared.urlForApplication(toOpen: file) else { throw PrintError.noApp(i.name) }
                byApp[app, default: []].append(file)
            }
            for (app, files) in byApp {
                let c = NSWorkspace.OpenConfiguration(); c.isForPrinting = true
                _ = try await NSWorkspace.shared.open(files, withApplicationAt: app, configuration: c)
            }
        }
    }
}

enum PrintError: LocalizedError {
    case locked(String), notAllowed(String), unreadable(String), tooLong(String), noApp(String)
    var errorDescription: String? {
        switch self {
        case .locked(let n): "\u{201C}\(n)\u{201D} is locked with a password. Open it to print it."
        case .notAllowed(let n): "The author of \u{201C}\(n)\u{201D} doesn\u{2019}t allow printing it."
        case .unreadable(let n): "\u{201C}\(n)\u{201D} can\u{2019}t be read, so it can\u{2019}t be printed. It may be damaged."
        case .tooLong(let n): "\u{201C}\(n)\u{201D} would take hundreds of pages. Files with more than 2 MB of text can\u{2019}t be printed from here."
        case .noApp(let n): "No app on this Mac opens \u{201C}\(n)\u{201D}, so it can\u{2019}t be printed."
        }
    }
}

/// Makes the pages. Reading and layout happen on a worker thread, and everything ends up in one PDF, which PDFKit prints.
@MainActor enum PrintPages {
    /// The person's usual paper, with only the edge the printer can't reach left out. Text and picture pages bring their own margins.
    static func info() -> NSPrintInfo {
        let i = NSPrintInfo.shared.copy() as! NSPrintInfo, paper = i.paperSize, can = i.imageablePageBounds
        i.leftMargin = max(0, can.minX); i.rightMargin = max(0, paper.width - can.maxX)
        i.bottomMargin = max(0, can.minY); i.topMargin = max(0, paper.height - can.maxY)
        return i
    }

    static func operation(_ pages: PDFDocument, _ info: NSPrintInfo) -> NSPrintOperation? {
        let op = pages.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
        op?.printPanel.options.formUnion([.showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
        return op
    }

    static func document(_ items: [FileItem], paper: CGSize) async throws -> PDFDocument {
        var parts: [PDFDocument] = []
        for i in items { parts.append(try await pages(i, paper)) }
        guard parts.count > 1 else { return parts[0] }
        let all = PDFDocument()
        for p in parts { for n in 0..<p.pageCount { if let page = p.page(at: n)?.copy() as? PDFPage { all.insert(page, at: all.pageCount) } } }
        return all
    }

    private static func pages(_ item: FileItem, _ paper: CGSize) async throws -> PDFDocument {
        let source = AppState.shared.source, name = item.name, url = URL(fileURLWithPath: item.path)
        let work: @Sendable () throws -> PDFDocument
        if source.isSample, let art = Artwork.thumbnail(item) {
            let image = Handed(art)
            work = { try PageMaker.picture(image.value, name, paper) }
        } else if !source.isSample, item.kind == .pdf {
            work = { try PageMaker.pdf(url, name) }
        } else if !source.isSample, item.kind == .image {
            work = { try PageMaker.picture(url, name, paper) }
        } else if !source.isSample, item.fileExtension.lowercased() == "rtf" {
            work = {
                guard let text = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { throw PrintError.unreadable(name) }
                return try PageMaker.text(text, name, paper)
            }
        } else {
            guard (item.size ?? 0) <= TextLoader.wholeLimit else { throw PrintError.tooLong(name) }
            let text = try await source.wholeText(item.path)
            guard text.utf8.count <= TextLoader.wholeLimit else { throw PrintError.tooLong(name) }
            work = { try PageMaker.text(PageMaker.styled(text, name, folder: url.deletingLastPathComponent()), name, paper) }
        }
        let made = await WorkPool.run { _ in Result { Handed(try work()) } }
        return try made.get().value
    }
}

/// Draws pages. Safe on a worker thread.
private enum PageMaker {
    static let margin: CGFloat = 48

    static func pdf(_ url: URL, _ name: String) throws -> PDFDocument {
        guard let d = PDFDocument(url: url) else { throw PrintError.unreadable(name) }
        guard !d.isLocked else { throw PrintError.locked(name) }
        guard d.allowsPrinting else { throw PrintError.notAllowed(name) }
        guard d.pageCount > 0 else { throw PrintError.unreadable(name) }
        return d
    }

    // MARK: Pictures

    /// The first image in the file, turned the way the camera was held.
    static func picture(_ url: URL, _ name: String, _ paper: CGSize) throws -> PDFDocument {
        // About 400 dots per inch on a full page. More only makes the job slower.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4400]
        if let s = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary) {
            return try picture(CGSize(width: image.width, height: image.height), grows: false, name, paper) { ctx, r in ctx.interpolationQuality = .high; ctx.draw(image, in: r) }
        }
        // Drawings such as SVG, which stay sharp at any size.
        guard let image = NSImage(contentsOf: url) else { throw PrintError.unreadable(name) }
        return try picture(image, name, paper)
    }
    static func picture(_ image: NSImage, _ name: String, _ paper: CGSize) throws -> PDFDocument {
        try picture(image.size, grows: true, name, paper) { ctx, r in
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.draw(in: r)
            NSGraphicsContext.current = nil
        }
    }
    /// One picture in the middle of a page that is turned to suit it, as big as fits.
    /// Pictures made of pixels get at least 72 to the inch, so an icon doesn't fill the page with squares.
    private static func picture(_ size: CGSize, grows: Bool, _ name: String, _ paper: CGSize, draw: (CGContext, CGRect) -> Void) throws -> PDFDocument {
        guard size.width > 0, size.height > 0 else { throw PrintError.unreadable(name) }
        let long = max(paper.width, paper.height), short = min(paper.width, paper.height)
        let page = size.width > size.height ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        let fit = min((page.width - margin) / size.width, (page.height - margin) / size.height), scale = grows ? fit : min(fit, 1)
        let w = size.width * scale, h = size.height * scale
        return try make(name, page) { ctx, next in next(); draw(ctx, CGRect(x: (page.width - w) / 2, y: (page.height - h) / 2, width: w, height: h)) }
    }

    // MARK: Text

    /// As in the preview: Markdown as a page, code in its colors.
    static func styled(_ text: String, _ name: String, folder: URL) -> NSAttributedString {
        let language = Language.forFile(name)
        if language?.mode == .markdown, let page = MarkdownRender.render(text, base: folder, size: 11) { return page }
        return CodeStyle.source(text, units: Array(text.utf16), language: language, size: 9).text
    }

    /// Text over as many pages as it needs, with the file's name and the page number under it.
    static func text(_ text: NSAttributedString, _ name: String, _ paper: CGSize) throws -> PDFDocument {
        let area = CGRect(x: margin, y: margin, width: paper.width - margin * 2, height: paper.height - margin * 2 - 14)
        let storage = NSTextStorage(attributedString: wrapped(text, area.width)), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var pages: [NSRange] = [], done = 0
        repeat {
            let box = NSTextContainer(size: area.size)
            box.lineFragmentPadding = 0
            layout.addTextContainer(box)
            let r = layout.glyphRange(for: box)
            // Nothing fitted, which would go on forever.
            if r.length == 0, !pages.isEmpty || layout.numberOfGlyphs > 0 { break }
            pages.append(r)
            done = NSMaxRange(r)
        } while done < layout.numberOfGlyphs
        guard done >= layout.numberOfGlyphs else { throw PrintError.unreadable(name) }
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.darkGray]
        return try make(name, paper) { ctx, next in
            // The colors change with light and dark mode. Paper is light.
            NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
                for (n, glyphs) in pages.enumerated() {
                    next()
                    // Text is laid out from the top down.
                    ctx.translateBy(x: 0, y: paper.height); ctx.scaleBy(x: 1, y: -1)
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                    layout.drawBackground(forGlyphRange: glyphs, at: area.origin)
                    layout.drawGlyphs(forGlyphRange: glyphs, at: area.origin)
                    let number = NSAttributedString(string: "\(n + 1) of \(pages.count)", attributes: small), wide = number.size().width
                    number.draw(at: CGPoint(x: area.maxX - wide, y: area.maxY + 10))
                    let title = NSMutableParagraphStyle(); title.lineBreakMode = .byTruncatingMiddle
                    NSAttributedString(string: name, attributes: small.merging([.paragraphStyle: title]) { $1 }).draw(in: CGRect(x: area.minX, y: area.maxY + 10, width: area.width - wide - 20, height: 12))
                    NSGraphicsContext.current = nil
                }
            }
        }
    }

    /// Very long lines, as in minified code, broken where they would wrap anyway. The layout looks through the whole line
    /// again for each row of it, which took half a minute for a megabyte.
    private static func wrapped(_ text: NSAttributedString, _ width: CGFloat) -> NSAttributedString {
        let s = text.string as NSString
        var cuts: [Int] = [], at = 0
        while at < s.length {
            let line = s.paragraphRange(for: NSRange(location: at, length: 0))
            if line.length > 10_000 {
                let setter = CTTypesetterCreateWithAttributedString(text.attributedSubstring(from: line))
                var n = 0
                while n < line.length - 1 { n += max(1, CTTypesetterSuggestLineBreak(setter, n, width)); if n < line.length - 1 { cuts.append(line.location + n) } }
            }
            at = NSMaxRange(line)
        }
        guard !cuts.isEmpty else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        out.beginEditing()
        for c in cuts.reversed() { out.insert(NSAttributedString(string: "\n", attributes: text.attributes(at: c - 1, effectiveRange: nil)), at: c) }
        out.endEditing()
        return out
    }

    /// A PDF whose pages are all `size`. `draw` calls its second argument to start each page.
    private static func make(_ name: String, _ size: CGSize, draw: (CGContext, () -> Void) -> Void) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size), open = false
        guard let to = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: to, mediaBox: &box, nil) else { throw PrintError.unreadable(name) }
        draw(ctx) { if open { ctx.endPDFPage() }; ctx.beginPDFPage(nil); open = true }
        if open { ctx.endPDFPage() }
        ctx.closePDF()
        guard let d = PDFDocument(data: data as Data) else { throw PrintError.unreadable(name) }
        return d
    }
}

/// Print, under the preview. Shown once a look into the file says it can be printed, which must not hold up the window.
struct PrintButton: View {
    let item: FileItem
    let model: WindowModel
    @State private var can = false
    var body: some View {
        // A clear view while there is no button, because nothing at all would never run the task.
        ZStack {
            if can { Button("Print\u{2026}") { FileActions(model: model).printItems([item]) }.help("Print \(item.name)") } else { Color.clear.frame(width: 0, height: 0) }
        }
        .task(id: item) {
            let source = AppState.shared.source, item = item
            can = await WorkPool.run { _ in PrintRoute.of(item, isText: source.isText) != nil }
        }
    }
}
