// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// The view that shows a file's text and finds in it.
@MainActor protocol FindTarget: AnyObject {
    /// What to find changed, or the bar opened or closed.
    func findChanged(_ f: FindState)
    func findStep(_ f: FindState, forward: Bool)
}

/// Finding in the text of one previewed file.
@MainActor @Observable final class FindState {
    var open = false
    var query = TextQuery()
    /// "3 of 17", "No results" and so on.
    var status = ""
    var invalid = false
    /// Bumped to put the caret in the field.
    var focus = 0
    @ObservationIgnored weak var target: FindTarget?

    /// Opens already finding `seed`, as when a file search found the file by its contents.
    init(seed: TextQuery? = nil) {
        if let seed { open = true; query = seed }
    }

    func show() { open = true; focus += 1 }
    func close() { open = false }
    func step(_ forward: Bool) { target?.findStep(self, forward: forward) }
    func changed() { target?.findChanged(self) }

    /// Hands finding to `t`, the view now showing the text, and finds in it.
    /// Later, since SwiftUI may be part way through drawing.
    func attach(_ t: FindTarget, view: NSView) {
        target = t
        FindViews.views.setObject(self, forKey: view)
        Task { @MainActor [weak self] in self?.changed() }
    }

    /// Most there can be, so a search for "e" in a big file can't use up the memory.
    static let limit = 100_000

    func report(current: Int?, count: Int, more: Bool) {
        invalid = false
        if count == 0 { status = more ? "Searching\u{2026}" : "No results"; return }
        let of = count.formatted() + (more || count >= Self.limit ? "+" : "")
        status = "\(current.map { ($0 + 1).formatted() } ?? "\u{2013}") of \(of)"
    }
}

/// Which views show a file's text, so ⌘F there finds in the file rather than searching for files.
@MainActor enum FindViews {
    static let views = NSMapTable<NSView, FindState>.weakToWeakObjects()
    /// The find bar whose field is being typed in. Its field sits over the text, not in it, so the walk below misses it.
    static weak var typing: FindState?
    static func state(for responder: NSResponder?) -> FindState? {
        var v = responder as? NSView
        while let x = v { if let f = views.object(forKey: x) { return f }; v = x.superview }
        // A text field being typed in has the window's field editor as its first responder.
        if let typing, typing.open, (responder as? NSTextView)?.isFieldEditor == true { return typing }
        return nil
    }
}

/// A small button in the corner of the text, which opens a small find bar.
struct FindOverlay: View {
    @Bindable var state: FindState
    var body: some View {
        Group {
            if state.open { FindBar(state: state) } else {
                Button { state.show() } label: { Image(systemName: "magnifyingglass").frame(width: 14, height: 14) }
                    .buttonStyle(.borderless).help("Find in this file (\u{2318}F)").accessibilityLabel("Find in this file")
                    .padding(5).background(.regularMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(6)
        .onChange(of: state.open) { state.changed() }
        .onChange(of: state.query) { state.changed() }
    }
}

private struct FindBar: View {
    @Bindable var state: FindState
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 4) {
            TextField("Find", text: $state.query.text)
                .textFieldStyle(.roundedBorder).frame(minWidth: 50, maxWidth: 150).focused($focused)
                .onSubmit { state.step(!NSEvent.modifierFlags.contains(.shift)) }
                .onKeyPress(.escape) { state.close(); return .handled }
                .accessibilityLabel("Find in this file")
            Text(state.status).font(.system(size: 10)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(state.invalid ? Color.red : Color.secondary)
            Toggle(isOn: $state.query.matchCase) { Text("Aa") }.toggleStyle(.button).help("Match case").accessibilityLabel("Match case")
            Toggle(isOn: $state.query.regex) { Text(".*").monospaced() }.toggleStyle(.button).help("Regular expression").accessibilityLabel("Regular expression")
            Button { state.step(false) } label: { Image(systemName: "chevron.up") }.help("Previous match (\u{21E7}\u{21A9})").accessibilityLabel("Previous match")
            Button { state.step(true) } label: { Image(systemName: "chevron.down") }.help("Next match (\u{21A9})").accessibilityLabel("Next match")
            Button { state.close() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close").accessibilityLabel("Close find")
        }
        .controlSize(.small).font(.system(size: 11))
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.regularMaterial, in: .rect(cornerRadius: 7))
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
        // Only when asked for. A bar opened by a file search finding the file leaves the keys with the list of results.
        .onAppear { if state.focus > 0 { focused = true } }
        .onChange(of: state.focus) { focused = true }
        .onChange(of: focused) {
            if focused { FindViews.typing = state } else if FindViews.typing === state { FindViews.typing = nil }
        }
        .onDisappear { if FindViews.typing === state { FindViews.typing = nil } }
    }
}

/// How matches look, in light and dark mode.
enum FindColors {
    static let match = NSColor.systemYellow.withAlphaComponent(0.35)
    static let current = NSColor.systemOrange.withAlphaComponent(0.75)
}
