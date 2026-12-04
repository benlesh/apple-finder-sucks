// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Icons and thumbnails. Icons are the system's own. Thumbnails of real files come from Quick Look;
/// the ones for sample files are drawn here.
@MainActor enum Artwork {
    private static var icons: [String: NSImage] = [:]
    private static var scenes: [Int: NSImage] = [:]

    private static let thumbnails: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 1500; return c }()
    private static var real: Bool { !AppState.shared.source.isSample }
    private static func key(_ i: FileItem) -> NSString { "\(i.modified.timeIntervalSince1970) \(i.path)" as NSString }

    /// Makes the thumbnail if there is none yet, and hands it over when it is ready.
    static func load(_ item: FileItem, then show: @escaping @MainActor (NSImage) -> Void) {
        guard real, [.image, .movie, .pdf].contains(item.kind), thumbnails.object(forKey: key(item)) == nil else { return }
        let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: item.path), size: CGSize(width: 320, height: 220), scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { t, _ in
            guard let image = t?.nsImage else { return }
            Task { @MainActor in thumbnails.setObject(image, forKey: key(item)); show(image) }
        }
    }

    static func icon(_ item: FileItem) -> NSImage {
        // Apps have their own icons.
        if real, item.fileExtension.lowercased() == "app" {
            if let i = icons[item.path] { return i }
            let image = NSWorkspace.shared.icon(forFile: item.path)
            icons[item.path] = image
            return image
        }
        let key = item.isDirectory ? "/folder" : item.fileExtension.lowercased()
        if let i = icons[key] { return i }
        let type = item.isDirectory ? UTType.folder : (UTType(filenameExtension: key) ?? .data)
        let image = NSWorkspace.shared.icon(for: key.isEmpty ? .data : type)
        icons[key] = image
        return image
    }

    static func thumbnail(_ item: FileItem) -> NSImage? {
        if real { return thumbnails.object(forKey: key(item)) }
        guard let s = item.details["art"], let n = Int(s) else { return nil }
        if let i = scenes[n] { return i }
        let image = draw(n)
        scenes[n] = image
        return image
    }

    static func best(_ item: FileItem) -> NSImage { thumbnail(item) ?? icon(item) }

    private static func c(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static func draw(_ n: Int) -> NSImage {
        let size = NSSize(width: 960, height: 660)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 660, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return NSImage(size: size) }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        let t = NSAffineTransform(); t.translateX(by: 0, yBy: 660); t.scaleX(by: 3, yBy: -3); t.concat() // 320 x 220, y down
        paint(n)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size); image.addRepresentation(rep)
        return image
    }

    private static func fill(_ color: Int, _ pts: [(Double, Double)], curve: Bool = false) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: pts[0].0, y: pts[0].1))
        for i in 1..<pts.count {
            let a = NSPoint(x: pts[i - 1].0, y: pts[i - 1].1), b = NSPoint(x: pts[i].0, y: pts[i].1)
            if curve { p.curve(to: b, controlPoint1: NSPoint(x: (a.x + b.x) / 2, y: a.y), controlPoint2: NSPoint(x: (a.x + b.x) / 2, y: b.y)) } else { p.line(to: b) }
        }
        if curve { p.line(to: NSPoint(x: 320, y: 220)); p.line(to: NSPoint(x: 0, y: 220)) }
        p.close(); c(color).setFill(); p.fill()
    }
    private static func rect(_ color: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { c(color).setFill(); NSRect(x: x, y: y, width: w, height: h).fill() }

    private static func paint(_ n: Int) {
        switch n {
        case 1, 2, 3:
            let p: (Int, Int, Int, Int, Int, Int, Double, Double, Double) = n == 1 ? (0xf7b98a, 0xfbe3c0, 0xfff3d6, 0x8a5a78, 0x54406a, 0x2f2a4c, 230, 70, 24)
                : n == 2 ? (0x6fb3e0, 0xd9eef7, 0xffffff, 0x7f97a8, 0x4f7f6a, 0x2d5a45, 70, 50, 18) : (0x0d1b3d, 0x2d5b7a, 0xe8eefc, 0x1c3350, 0x14263f, 0x0a1526, 250, 45, 14)
            NSGradient(starting: c(p.0), ending: c(p.1))?.draw(in: NSRect(x: 0, y: 0, width: 320, height: 220), angle: 90)
            c(p.2).setFill(); NSBezierPath(ovalIn: NSRect(x: p.6 - p.8, y: p.7 - p.8, width: p.8 * 2, height: p.8 * 2)).fill()
            if n == 3 { c(0x5fe0a5).withAlphaComponent(0.45).setFill(); let a = NSBezierPath(); a.move(to: NSPoint(x: 0, y: 60)); a.curve(to: NSPoint(x: 320, y: 25), controlPoint1: NSPoint(x: 90, y: 0), controlPoint2: NSPoint(x: 170, y: 100)); a.line(to: NSPoint(x: 320, y: 50)); a.curve(to: NSPoint(x: 0, y: 90), controlPoint1: NSPoint(x: 170, y: 125), controlPoint2: NSPoint(x: 90, y: 30)); a.close(); a.fill() }
            fill(p.3, [(0, 130), (60, 70), (105, 110), (165, 35), (235, 115), (275, 85), (320, 125), (320, 220), (0, 220)])
            fill(p.4, [(0, 160), (90, 140), (190, 158), (320, 140)], curve: true)
            fill(p.5, [(0, 192), (150, 185), (320, 178)], curve: true)
        case 4:
            rect(0xbfe3ee, 0, 0, 320, 220); rect(0x2f8ea8, 0, 85, 320, 70)
            fill(0x4fb0bf, [(0, 120), (90, 112), (180, 120), (320, 116)], curve: true)
            fill(0xecd6a8, [(0, 162), (130, 170), (320, 150)], curve: true)
            fill(0xd9553f, [(232, 170), (260, 110), (288, 170)])
        case 5:
            rect(0x33413a, 0, 0, 320, 220)
            c(0xe9e2a8).withAlphaComponent(0.35).setFill(); NSBezierPath(ovalIn: NSRect(x: 120, y: 20, width: 80, height: 80)).fill()
            for (x, w, k) in [(20.0, 26.0, 0x5a4a3c), (95, 34, 0x6b5848), (190, 22, 0x54463a), (260, 38, 0x6b5848)] { rect(k, x, 0, w, 220) }
            fill(0x6f9a52, [(0, 172), (160, 180), (320, 158)], curve: true)
        default:
            rect(0xe9c7b5, 0, 0, 320, 220)
            for (x, y, w, k) in [(18.0, 80.0, 60.0, 0xb5564a), (84, 48, 54, 0xe0a04a), (144, 92, 66, 0x4c7f95), (216, 60, 84, 0x8fa36b)] {
                rect(k, x, y, w, 220 - y)
                for row in 0..<3 { for col in 0..<2 { c(0xffffff).withAlphaComponent(0.75).setFill(); NSRect(x: x + w * (0.2 + 0.38 * Double(col)), y: y + 18 + Double(row) * 38, width: w * 0.2, height: 18).fill() } }
            }
        }
    }
}

@MainActor enum Format {
    private static func template(_ t: String) -> DateFormatter { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate(t); return f }
    private static let thisYear = template("MMMdjmm"), otherYear = template("MMMdyyyy"), time = template("jmm")
    private static let relative: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; f.doesRelativeDateFormatting = true; return f }()
    private static let bytes: ByteCountFormatter = { let f = ByteCountFormatter(); f.countStyle = .file; return f }()
    static func date(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) || cal.isDateInYesterday(d) { return "\(relative.string(from: d)), \(time.string(from: d))" }
        return (cal.isDate(d, equalTo: .now, toGranularity: .year) ? thisYear : otherYear).string(from: d)
    }
    static func size(_ n: Int64) -> String { bytes.string(fromByteCount: n) }
    static func size(of i: FileItem, folderSizes: Bool) -> String {
        guard let n = i.size, !i.isDirectory || folderSizes else { return "\u{2013}" }
        return size(n)
    }
    static func count(_ n: Int, _ noun: String) -> String { "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")" }
}
