// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesLogic
import SwiftUI

/// The window behind "Check for Updates…". Closing it cancels, unless a version is on offer (the toolbar button keeps it) or already being put in place.
@MainActor enum UpdateWindow {
    static private(set) var window: NSWindow?
    private static let closing = Closing()
    private final class Closing: NSObject, NSWindowDelegate { func windowWillClose(_ n: Notification) { Updater.runner.send(.cancel) } }

    static func check() { Updater.runner.send(.check); show(Updater.runner).delegate = closing }
    /// From the toolbar button, after a quiet check found a version.
    static func offer() { show(Updater.runner).delegate = closing }

    @discardableResult static func show(_ runner: UpdateMachine.Runner) -> NSWindow {
        let w = window ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if window == nil || runner !== Updater.runner {
            w.title = "Software Update"; w.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: UpdateView(runner: runner) { [weak w] in w?.close() })
            host.sizingOptions = .preferredContentSize // the window follows the text
            w.contentViewController = host; w.setContentSize(host.view.fittingSize); w.center()
        }
        w.makeKeyAndOrderFront(nil); window = w
        return w
    }
}

struct UpdateView: View {
    let runner: UpdateMachine.Runner
    let close: () -> Void
    private var c: UpdateMachine.Context { runner.context }
    private var new: String { c.release?.version.description ?? "" }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 14, weight: .bold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                middle
                HStack(spacing: 10) { Spacer(); buttons }.padding(.top, 18)
            }
        }
        .padding(20).frame(width: 460)
    }

    private var title: String {
        switch runner.state {
        case .idle, .checkingQuietly, .checking: "Checking for updates\u{2026}"
        case .upToDate: "You\u{2019}re up to date"
        case .available: "Version \(new) is available"
        case .downloading: "Downloading version \(new)\u{2026}"
        case .installing, .restarting: "Installing version \(new)\u{2026}"
        case .failed: c.release == nil ? "Couldn\u{2019}t check for updates" : "Couldn\u{2019}t update"
        }
    }
    private var detail: String {
        switch runner.state {
        case .failed: c.error ?? ""
        case .available: "You have version \(c.current). The app restarts to finish the update."
        case .downloading, .installing, .restarting: "The app restarts by itself when this is done."
        case .idle, .checkingQuietly, .checking, .upToDate: "You have version \(c.current)."
        }
    }

    @ViewBuilder private var middle: some View {
        switch runner.state {
        case .checkingQuietly, .checking, .installing, .restarting: ProgressView().progressViewStyle(.linear).accessibilityLabel(title).padding(.top, 12)
        case .downloading: ProgressView(value: Double(c.percent), total: 100).accessibilityLabel(title).padding(.top, 12)
        case .available:
            if let notes = c.release?.notes, !notes.isEmpty {
                ScrollView {
                    Text(Self.styled(notes)).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(height: 150).background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor))).padding(.top, 12)
            }
        case .idle, .upToDate, .failed: EmptyView()
        }
    }

    @ViewBuilder private var buttons: some View {
        switch runner.state {
        case .idle, .checkingQuietly, .checking, .downloading: Button("Cancel", action: close).keyboardShortcut(.cancelAction)
        // As wide as the buttons in macOS alerts, and too wide to be taken for an icon without words.
        case .upToDate: Button(action: close) { Text("OK").frame(minWidth: 44) }.keyboardShortcut(.defaultAction)
        case .available:
            Button("Skip This Version") { runner.send(.skip); close() }
            Button("Not Now", action: close).keyboardShortcut(.cancelAction)
            Button("Update") { runner.send(.update) }.keyboardShortcut(.defaultAction)
        case .failed:
            if let page = c.release?.page { Button("Open Download Page") { NSWorkspace.shared.open(page) } }
            Button("Close", action: close).keyboardShortcut(.cancelAction)
            Button("Try Again") { runner.send(.check) }.keyboardShortcut(.defaultAction)
        case .installing, .restarting: EmptyView()
        }
    }

    /// Release notes are Markdown. Headings become bold lines; the rest keeps its line breaks.
    private static func styled(_ notes: String) -> AttributedString {
        let lines = notes.components(separatedBy: .newlines).map { l in
            l.hasPrefix("#") ? "**" + l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) + "**" : l.hasPrefix("* ") || l.hasPrefix("- ") ? "\u{2022} " + l.dropFirst(2) : l
        }
        let s = lines.joined(separator: "\n")
        var out = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        // Links stay clickable only to web pages. Anything else, such as a file or another app's address, stays plain text.
        for run in out.runs { if let u = run.link, !["https", "http"].contains(u.scheme?.lowercased() ?? "") { out[run.range].link = nil } }
        return out
    }
}
