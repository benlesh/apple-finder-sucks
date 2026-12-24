// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// Where the list of the newest files is scrolled to when its rows change.
///
/// At its top it stays there, so a new file comes into view. Scrolled down, the rows someone is looking at stay where they are.
/// SwiftUI can only scroll to a row, and the date heading that floats over the list then covers it, so this asks the table inside.
@MainActor final class ListPlace {
    fileprivate weak var probe: NSView?
    private var table: NSTableView? {
        func find(_ v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(find).first }
        var v = probe?.superview
        while let u = v { if let t = find(u) { return t }; v = u.superview }
        return nil
    }

    func goToTop() { DispatchQueue.main.async { [self] in if let t = table { scroll(t, to: 0) } } }

    /// What was in view: how many rows there were, how far down the list was, and where each row in view began.
    private var seen: (count: Int, top: CGFloat, rows: [(row: Int, y: CGFloat)])?

    /// Call while the view is being made. The table still has its old rows then, and no longer does in `onChange`.
    func note() {
        guard let t = table, let clip = t.enclosingScrollView?.contentView else { seen = nil; return }
        let r = t.rows(in: t.visibleRect)
        seen = (t.numberOfRows, clip.bounds.minY + clip.contentInsets.top, (r.location..<NSMaxRange(r)).map { ($0, t.rect(ofRow: $0).minY) })
    }

    /// Call when the rows have changed. The groups are what the list shows, each with a heading.
    func keep(_ old: [SearchHit.AgeGroup], _ new: [SearchHit.AgeGroup]) {
        guard let seen, let t = table else { return }
        if seen.top < 2 { return goToTop() }
        let before = Self.rows(old), after = Self.rows(new)
        guard seen.count == before.count, t.numberOfRows == after.count else { return }
        // A file that was just changed moves to the top. Its neighbors are the ones to hold on to.
        let same = Set(new.flatMap(\.hits))
        guard let r = seen.rows.first(where: { before[$0.row].map(same.contains) ?? false }), let n = after.firstIndex(of: before[r.row]) else { return }
        scroll(t, to: t.rect(ofRow: n).minY - (r.y - seen.top))
    }
    /// The list's rows. A heading is nil.
    private static func rows(_ g: [SearchHit.AgeGroup]) -> [SearchHit?] { g.flatMap { [nil] + $0.hits.map(Optional.some) } }
    private func scroll(_ t: NSTableView, to y: CGFloat) {
        guard let s = t.enclosingScrollView else { return }
        s.contentView.scroll(to: NSPoint(x: s.contentView.bounds.minX, y: max(0, y) - s.contentView.contentInsets.top))
        s.reflectScrolledClipView(s.contentView)
    }
}

/// Put behind the list, so its table can be found.
struct ListProbe: NSViewRepresentable {
    let place: ListPlace
    func makeNSView(context: Context) -> NSView { let v = NSView(); place.probe = v; return v }
    func updateNSView(_ v: NSView, context: Context) { place.probe = v }
}
