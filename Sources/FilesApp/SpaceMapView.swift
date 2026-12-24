// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

extension SpaceMap.Group {
    /// The three colors stay apart for people who are color blind, and black text reads on all of them.
    var color: Color {
        switch self {
        case .media: Self.color(0x257DE0, dark: 0x338CED)
        case .archives: Self.color(0xF47230, dark: 0xE76624)
        case .apps: Self.color(0x00B894, dark: 0x00A888)
        case .other: Self.color(0xC2C5CA, dark: 0x8A8E95)
        }
    }
    private static func color(_ light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let hex = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

/// The folder showing as boxes sized by the space they take. Click to select, double-click to go in; the list below shows the same selection.
struct SpaceMapView: View {
    var model: DiskSpaceModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    SpaceMapBoxes(tiles: model.tiles).equatable()
                    marks
                    if let t = model.hover { card(t, in: g.size) }
                }
                .contentShape(.rect)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let p): model.pointer = p; model.hover = SpaceMap.tile(at: p, in: model.tiles)
                    case .ended: model.hover = nil
                    }
                }
                .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { tap in
                    let t = SpaceMap.tile(at: tap.location, in: model.tiles)
                    if (NSApp.currentEvent?.clickCount ?? 1) > 1 { if let t { model.open(t) } }
                    else { model.click(t, adding: !NSEvent.modifierFlags.isDisjoint(with: [.command, .shift])) }
                })
                .contextMenu { if let t = model.hover { menu(t) } }
                .onAppear { model.mapSize = g.size }
                .onChange(of: g.size) { _, s in model.mapSize = s }
            }
            legend
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of \(model.current?.name ?? "the folder")")
        .accessibilityValue(model.tiles.filter { $0.depth == 0 }.prefix(3).map { "\(name($0)), \(Format.size($0.bytes))" }.joined(separator: "; "))
        .accessibilityHint("The list after this has the same items.")
    }

    private func name(_ t: SpaceMap.Tile) -> String { if case .smaller(let n) = t.content { Format.count(n, "smaller item") } else { t.name } }

    /// Outlines for what is selected and what the pointer is over. Apart from the boxes, so moving the pointer doesn't draw those again.
    /// Shapes and not a canvas: a canvas could show its new drawing a moment before moving to its new place.
    private var marks: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.tiles.filter { model.selection.contains($0.path) && $0.id == $0.path }) { t in
                outline(t, Color(nsColor: .windowBackgroundColor), 5)
                outline(t, .primary, 3)
            }
            if let t = model.hover { outline(t, .primary.opacity(0.7), 1.5) }
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
    }
    private func outline(_ t: SpaceMap.Tile, _ color: Color, _ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2.5).strokeBorder(color, lineWidth: width)
            .frame(width: t.rect.width, height: t.rect.height).offset(x: t.rect.minX, y: t.rect.minY)
    }

    private func card(_ t: SpaceMap.Tile, in size: CGSize) -> some View {
        let p = model.pointer, below = p.y + 90 < size.height
        return VStack(alignment: .leading, spacing: 2) {
            Text(Format.size(t.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Text(name(t)).lineLimit(2).truncationMode(.middle)
            let within = t.id == t.path ? (t.path as NSString).deletingLastPathComponent : t.path
            Text("In \(model.short(within))").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if t.modified != .distantPast { Text("Changed \(Format.date(t.modified))").foregroundStyle(.secondary) }
        }
        .font(.system(size: 11)).padding(8).frame(width: 240, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        .fixedSize(horizontal: false, vertical: true)
        .offset(x: max(0, min(p.x + 14, size.width - 244)), y: below ? p.y + 16 : max(0, p.y - 90))
        .allowsHitTesting(false)
    }

    @ViewBuilder private func menu(_ t: SpaceMap.Tile) -> some View {
        if t.id == t.path {
            Button("Open") { model.open(t) }
            Button("Show in Browser") { model.click(t, adding: false); if let r = model.selectedRows.first { model.showInFolder(r) } }
            Divider()
            if !model.tools.isEmpty { Button(model.askTitle) { model.click(t, adding: false); model.ask() } }
            Button("Move to Trash\u{2026}") { model.click(t, adding: false); model.trash() }.disabled(!model.mayTrash(t.path))
        }
    }

    private var legend: some View {
        let groups = Set(model.tiles.filter { $0.content != .frame }.map(\.group))
        return HStack(spacing: 14) {
            ForEach(SpaceMap.Group.allCases.filter(groups.contains), id: \.self) { g in
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(g.color).frame(width: 10, height: 10); Text(g.title) }
            }
        }.font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 14)
    }
}

/// The boxes and their names. Drawn again only when they change.
private struct SpaceMapBoxes: View, Equatable {
    var tiles: [SpaceMap.Tile]

    nonisolated static func == (a: Self, b: Self) -> Bool { a.tiles == b.tiles }

    var body: some View {
        Canvas { c, _ in
            for t in tiles {
                let box = Path(roundedRect: t.rect, cornerRadius: 2.5)
                switch t.content {
                case .frame:
                    c.fill(box, with: .color(.primary.opacity(0.07)))
                    let line = CGRect(x: t.rect.minX + 5, y: t.rect.minY + 2, width: t.rect.width - 10, height: 14)
                    let size = c.resolve(Text(Format.size(t.bytes)).font(.system(size: 10)).foregroundStyle(.secondary)), width = size.measure(in: line.size).width
                    let showSize = line.width > width + 60
                    if showSize { c.draw(size, at: CGPoint(x: line.maxX, y: line.midY), anchor: .trailing) }
                    write(t.name, weight: .semibold, color: .primary, in: CGRect(x: line.minX, y: line.minY, width: line.width - (showSize ? width + 6 : 0), height: line.height), c)
                case .item:
                    c.fill(box, with: .color(t.group.color))
                    label(t.name, t, color: .black.opacity(0.88), c)
                case .smaller(let n):
                    c.fill(box, with: .color(t.group.color.opacity(0.45)))
                    label(Format.count(n, "smaller item"), t, color: .primary, c)
                }
            }
        }
    }

    private func label(_ name: String, _ t: SpaceMap.Tile, color: Color, _ c: GraphicsContext) {
        guard t.rect.width >= 46, t.rect.height >= 18 else { return }
        let r = t.rect.insetBy(dx: 5, dy: 2)
        write(name, weight: .medium, color: color, in: CGRect(x: r.minX, y: r.minY, width: r.width, height: 14), c)
        if t.rect.height >= 34 { write(Format.size(t.bytes), weight: .regular, color: color, whole: true, in: CGRect(x: r.minX, y: r.minY + 14, width: r.width, height: 14), c) }
    }

    /// One line, cut in the middle to fit, so the end of a file's name still shows. A size shows whole or not at all.
    private func write(_ s: String, weight: Font.Weight, color: Color, whole: Bool = false, in r: CGRect, _ c: GraphicsContext) {
        func text(_ s: String) -> GraphicsContext.ResolvedText { c.resolve(Text(s).font(.system(size: 11, weight: weight)).foregroundStyle(color)) }
        func fits(_ t: GraphicsContext.ResolvedText) -> Bool { t.measure(in: CGSize(width: 10_000, height: 100)).width <= r.width }
        var out = text(s)
        if !fits(out) {
            if whole { return }
            // Halving finds the most letters that fit in a few steps.
            var low = 0, high = s.count - 1
            while low < high {
                let n = (low + high + 1) / 2
                if fits(text(cut(s, n))) { low = n } else { high = n - 1 }
            }
            guard low >= 3 else { return }
            out = text(cut(s, low))
        }
        c.draw(out, at: CGPoint(x: r.minX, y: r.midY), anchor: .leading)
    }
    private func cut(_ s: String, _ n: Int) -> String { String(s.prefix(n - n / 2)) + "\u{2026}" + String(s.suffix(n / 2)) }
}
