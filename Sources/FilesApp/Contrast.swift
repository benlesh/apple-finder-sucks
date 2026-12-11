// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import SwiftUI

/// Colors that stay readable: at least 4.5:1 for words and 3:1 for icons and outlines (WCAG AA).
/// Each one starts from the system color and moves only as far as it has to, in light, dark and Increase Contrast,
/// and with whichever accent color the Mac is set to.
enum Contrast {
    /// Words in the accent color, on the window, on lists and on accent tints such as the search chips.
    static let accentText = readable(.controlAccentColor, on: { [.windowBackgroundColor, .textBackgroundColor, tint(.controlAccentColor, 0.14, on: .windowBackgroundColor)] })
    /// Words about something that went wrong.
    static let errorText = readable(.systemRed, on: { [.windowBackgroundColor, .textBackgroundColor] })
    /// Behind the current find match, darker in dark mode so the white text on it can be read.
    static let currentMatch = readable(NSColor.systemOrange.withAlphaComponent(0.75), behind: .labelColor, on: .textBackgroundColor)

    /// WCAG contrast ratio of two colors, the first one laid over the second.
    static func ratio(_ front: NSColor, _ back: NSColor) -> Double {
        func l(_ c: NSColor) -> Double {
            func f(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
        }
        let b = solid(back), x = l(over(front, b)), y = l(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    /// `c` laid over `back`, as one solid color.
    static func over(_ c: NSColor, _ back: NSColor) -> NSColor {
        let f = srgb(c), b = srgb(back), a = f.alphaComponent
        guard a < 1 else { return f }
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * a + y * (1 - a) }
        return NSColor(srgbRed: mix(f.redComponent, b.redComponent), green: mix(f.greenComponent, b.greenComponent), blue: mix(f.blueComponent, b.blueComponent), alpha: 1)
    }
    private static func srgb(_ c: NSColor) -> NSColor { c.usingColorSpace(.sRGB) ?? .gray }
    /// A background with alpha, such as a tint, is seen over the window.
    private static func solid(_ c: NSColor) -> NSColor { let s = srgb(c); return s.alphaComponent < 1 ? over(s, srgb(.windowBackgroundColor)) : s }
    static func tint(_ c: NSColor, _ alpha: CGFloat, on back: NSColor) -> NSColor { over(c.withAlphaComponent(alpha), back) }

    private static func isDark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    /// In the given appearance, so system colors give their values for it.
    private static func resolved<T>(_ a: NSAppearance, _ make: () -> T) -> T { var t: T?; a.performAsCurrentDrawingAppearance { t = make() }; return t! }

    /// `base` for words: darker in light mode and lighter in dark mode, in steps, until it can be read on every background.
    static func readable(_ base: NSColor, on backgrounds: @escaping () -> [NSColor], ratio need: Double = 4.5) -> NSColor {
        NSColor(name: nil) { a in
            resolved(a) {
                let dark = isDark(a), backs = backgrounds(), toward: NSColor = dark ? .white : .black
                let start = solid(base)
                for n in 0...40 {
                    let c = start.blended(withFraction: CGFloat(n) * 0.025, of: toward) ?? start
                    if backs.allSatisfy({ ratio(c, $0) >= need }) { return c }
                }
                return toward
            }
        }
    }
    /// A background for `text`, moved away from it in steps until the text can be read on it.
    static func readable(_ back: NSColor, behind text: NSColor, on under: NSColor, ratio need: Double = 4.5) -> NSColor {
        NSColor(name: nil) { a in
            resolved(a) {
                let t = solid(text), start = over(back, solid(under))
                let away: NSColor = (t.usingColorSpace(.genericGray)?.whiteComponent ?? 0) > 0.5 ? .black : .white
                for n in 0...40 {
                    let c = start.blended(withFraction: CGFloat(n) * 0.025, of: away) ?? start
                    if ratio(t, c) >= need { return c }
                }
                return away
            }
        }
    }
}

extension Color {
    static let accentText = Color(nsColor: Contrast.accentText)
    static let errorText = Color(nsColor: Contrast.errorText)
}
