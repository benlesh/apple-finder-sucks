// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import SwiftUI

/// The branch at the right end of the path bar. Takes no room outside a repository.
struct GitControl: View {
    @Bindable var model: WindowModel
    @State private var hover = false

    var body: some View {
        let c = model.tab.git.context
        if let info = c.info {
            Button { model.toggleGit() } label: { label(info) }
                .buttonStyle(.plain).onHover { hover = $0 }.help(Self.tip(info))
                .accessibilityLabel("Git: \(info.label), \(info.summary)")
                .popover(isPresented: $model.gitOpen, arrowEdge: .bottom) { GitPopover(model: model, info: info) }
                .onChange(of: info) { model.gitMenu.send(.changed) }
        } else if let error = c.error {
            HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color(nsColor: GitMark.conflict.color)); Text("Git").foregroundStyle(.secondary) }
                .font(.system(size: 13)).padding(.horizontal, 11).frame(maxHeight: .infinity).overlay(alignment: .leading) { divider }.contentShape(Rectangle())
                .help(error).accessibilityElement(children: .ignore).accessibilityLabel("Git: \(error)")
        }
    }

    private func label(_ i: GitInfo) -> some View {
        HStack(spacing: 0) {
            if let a = GitWork.on(i.root).running { ProgressView().controlSize(.mini).frame(width: 14).accessibilityLabel(a.title) }
            else {
                Image(systemName: i.conflicts > 0 ? "exclamationmark.triangle" : "arrow.triangle.branch").font(.system(size: 12))
                    .foregroundStyle(i.conflicts > 0 ? Color(nsColor: GitMark.conflict.color) : .secondary)
            }
            Text(i.label).fontWeight(.medium).lineLimit(1).truncationMode(.tail).frame(maxWidth: 170).fixedSize(horizontal: true, vertical: false).padding(.leading, 6)
            if i.changes > 0 {
                Text("*").fontWeight(.medium)
                Text("(\(String(i.changes)))").monospacedDigit().foregroundStyle(.secondary).padding(.leading, 5)
            }
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 7)
        }
        .font(.system(size: 13)).padding(.leading, 11).padding(.trailing, 10).frame(maxHeight: .infinity)
        .background(model.gitOpen ? Color.accentColor.opacity(0.14) : hover ? Color.primary.opacity(0.07) : .clear, in: .rect(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 8, topTrailingRadius: 8))
        .overlay(alignment: .leading) { divider }
        .contentShape(Rectangle())
    }
    private var divider: some View { Rectangle().fill(.separator).frame(width: 1) }

    static func tip(_ i: GitInfo) -> String {
        let commit = i.commit.map { "\($0.shortSHA)  \($0.subject), \(age($0.date, .full))" } ?? "No commits yet"
        return [i.branch ?? "No branch is checked out", commit, i.summary].joined(separator: "\n")
    }
    static func age(_ d: Date, _ style: RelativeDateTimeFormatter.UnitsStyle) -> String {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = style
        return f.localizedString(for: min(d, .now), relativeTo: .now)
    }
}

/// The Git menu: the branch and commit to copy, then everything that can be done.
struct GitPopover: View {
    let model: WindowModel, info: GitInfo
    @State private var stopWatching: (() -> Void)?
    private static let rowHeight: CGFloat = 28

    var body: some View {
        let c = model.gitMenu.context, work = GitWork.on(info.root)
        VStack(alignment: .leading, spacing: 0) {
            top.padding(.horizontal, 9).padding(.top, 4)
            line
            if let a = work.running {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(a.title).lineLimit(1)
                    Spacer()
                    if a.canStop { Button("Stop") { work.stop() }.controlSize(.small) }
                }.padding(.horizontal, 9).frame(height: 32)
            } else if let d = c.details { actions(d).disabled(work.busy) }
            else {
                heading(info.summary)
                if let e = c.error { Text(e).font(.system(size: 12)).foregroundStyle(Color(nsColor: GitMark.conflict.color)).padding(.horizontal, 9).padding(.bottom, 6) }
                else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 10) }
            }
        }
        .font(.system(size: 13)).padding(7).frame(width: 320, alignment: .leading)
        .onAppear { stopWatching = model.watchForEscape { model.gitMenu.send(.escape) } }
        .onDisappear { stopWatching?(); stopWatching = nil }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                Text(info.branch ?? "No branch is checked out").fontWeight(.semibold).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3)
                if let b = info.branch { CopyButton(title: "Copy branch name", text: b) }
            }
            if let c = info.commit {
                HStack(spacing: 8) {
                    Text(c.shortSHA).font(.system(size: 12, design: .monospaced))
                    Text("\(c.subject), \(GitControl.age(c.date, .short))").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    CopyButton(title: "Copy commit SHA", text: c.sha)
                }.font(.system(size: 12))
            } else { Text("No commits yet").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func actions(_ d: GitDetails) -> some View {
        // Git can't stash, switch or pull while it is in the middle of something else.
        let free = d.operation == nil && d.conflicts == 0, canSave = free && d.hasCommit && d.usable > 0
        heading(info.summary)
        if let o = d.operation {
            Text(o == .rebase ? "A rebase is in progress. Finish it in Terminal, or cancel it here." : "A \(o.rawValue) is in progress. " + (d.conflicts > 0 ? "Fix the conflicts, choose Add All, then commit." : "Commit to finish it."))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 9).padding(.bottom, 5)
        }
        GitRow(symbol: "smallcircle.filled.circle", title: "Commit\u{2026}", detail: d.conflicts > 0 ? (d.conflicts == 1 ? "1 conflict" : "\(d.conflicts) conflicts") : "",
               enabled: d.conflicts == 0 && d.operation != .rebase && (d.hasCommit || d.usable > 0)) { model.openCommit() }
        GitRow(symbol: "plus", title: "Add All", detail: d.notStaged > 0 ? "\(d.notStaged.formatted()) not staged" : "", enabled: d.notStaged > 0) { model.git(.addAll) }
        GitRow(symbol: "archivebox", title: "Stash Changes", enabled: canSave) { model.git(.stash) }
        GitRow(symbol: "tray.and.arrow.up", title: "Restore Stash", detail: d.stashes > 0 ? "\(d.stashes) saved" : "", enabled: free && d.stashes > 0) { model.git(.restoreStash) }
            .help(d.stashes > 1 ? "Restores the newest stash" : "")
        if let o = d.operation { GitRow(symbol: "xmark", title: "Cancel the \(o.rawValue.capitalized)\u{2026}", destructive: true) { model.git(.cancel(o)) } }
        if let remote = d.remote {
            let same = d.branch.map { d.upstream == "\(remote)/\($0)" } ?? false
            line
            heading(d.upstream ?? (d.upstreamGone ? "Deleted from \(remote)" : d.branch == nil ? remote : "Not on \(remote) yet"))
            GitRow(symbol: "arrow.down.to.line", title: "Pull", detail: d.upstream == nil ? "" : d.behind > 0 ? "\(d.behind) behind" : "up to date", enabled: free && d.upstream != nil) { model.git(.pull) }
            GitRow(symbol: "arrow.up.to.line", title: "Push", detail: d.branch == nil ? "" : d.isNewToRemote ? "new branch" : d.ahead > 0 ? "\(d.ahead) ahead" : same ? "nothing to push" : "",
                   enabled: free && d.branch != nil && d.hasCommit && (d.isNewToRemote || d.ahead > 0 || !same)) { model.git(.push) }
                .help(d.branch.map { "Pushes to \(remote)/\($0)" } ?? "")
            GitRow(symbol: "arrow.clockwise", title: "Fetch", detail: d.fetched.map { GitControl.age($0, .short) } ?? "") { model.git(.fetch) }
            if let web = info.web { GitRow(symbol: "arrow.up.forward.square", title: "View on \(web.name)") { model.gitMenu.send(.chosen); model.openWeb(info, path: nil) } }
        }
        line
        heading("Switch branch")
        branches(d, enabled: free)
        line
        GitRow(symbol: "arrow.uturn.backward", title: "Discard All Changes\u{2026}", enabled: canSave, destructive: true) { model.git(.discardAll) }
    }

    @ViewBuilder private func branches(_ d: GitDetails, enabled: Bool) -> some View {
        let menu = model.gitMenu, list = menu.context.branches
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
            CommandField(text: Binding(get: { menu.context.search }, set: { menu.send(.search($0)) }), onCommand: { sel in
                guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
                if enabled, let b = menu.context.firstMatch { model.switchBranch(b) }
                return true
            }, onEnd: {}, label: "Find a branch", placeholder: "Find a branch")
        }
        .padding(.horizontal, 8).frame(height: 28).background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
        .padding(.horizontal, 4).padding(.bottom, 5)
        if list.isEmpty { Text(d.branches.isEmpty ? "No branches yet" : "No branch matches").foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: Self.rowHeight) }
        else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { b in
                        let current = b.remote == nil && b.name == d.branch
                        GitRow(symbol: current ? "checkmark" : "", title: b.name, detail: current ? "" : b.remote.map { "on \($0)" } ?? (b.elsewhere == nil ? Self.day(b.date) : "other folder"),
                               enabled: current || enabled && b.elsewhere == nil) { if current { menu.send(.chosen) } else { model.switchBranch(b) } }
                            .help(b.elsewhere.map { "\(b.name) is checked out in \(PathInput.abbreviate($0, home: AppState.shared.source.home))" } ?? b.id)
                            .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }
            .scrollDisabled(list.count <= 6).frame(height: CGFloat(min(list.count, 6)) * Self.rowHeight)
        }
        GitRow(symbol: "plus", title: "New Branch\u{2026}", enabled: enabled) { model.git(.newBranch(menu.context.search)) }
    }

    private static func day(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "today" }
        if c.isDateInYesterday(d) { return "yesterday" }
        return d.formatted(c.isDate(d, equalTo: .now, toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).year())
    }
    private func heading(_ s: String) -> some View { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).padding(.horizontal, 9).padding(.top, 4).padding(.bottom, 5) }
    private var line: some View { Divider().padding(.vertical, 6).padding(.horizontal, 9) }
}

private struct GitRow: View {
    let symbol: String, title: String
    var detail = ""
    var enabled = true
    var destructive = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var outer
    var body: some View {
        let on = hover && enabled && outer
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol.isEmpty ? "circle" : symbol).font(.system(size: 12)).frame(width: 15).opacity(symbol.isEmpty ? 0 : 1).foregroundStyle(on ? .white : destructive ? Color(nsColor: GitMark.conflict.color) : .secondary)
                Text(title).lineLimit(1).truncationMode(.middle).foregroundStyle(on ? .white : destructive ? Color(nsColor: GitMark.conflict.color) : .primary)
                Spacer(minLength: 8)
                Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(on ? .white : .secondary).fixedSize()
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(on ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 6)).contentShape(Rectangle())
            .opacity(enabled && outer ? 1 : 0.4)
        }
        .buttonStyle(.plain).disabled(!enabled).onHover { hover = $0 }
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
    }
}

private struct CopyButton: View {
    let title: String, text: String
    @State private var copied = 0
    @State private var showsCheck = false
    var body: some View {
        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied += 1 } label: {
            Image(systemName: showsCheck ? "checkmark" : "doc.on.doc").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .task(id: copied) { guard copied > 0 else { return }; showsCheck = true; try? await Task.sleep(for: .seconds(1.2)); if !Task.isCancelled { showsCheck = false } }
    }
}

extension GitMark {
    private static func color(_ light: Int, _ dark: Int) -> NSColor {
        func rgb(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) }
    }
    private static let amber = color(0xb45309, 0xffb357), gray = color(0x5f6368, 0xb4b4b8), green = color(0x1f7a3a, 0x62d07f), red = color(0xc62828, 0xff7b72), glyph = color(0xffffff, 0x1a1a1a)
    var color: NSColor {
        switch self {
        case .changed, .inside: Self.amber
        case .untracked: Self.gray
        case .staged: Self.green
        case .conflict: Self.red
        case .ignored: .secondaryLabelColor
        }
    }

    /// A disc with a sign in it, or a plain dot for a folder. Ignored files have none.
    /// `ring` goes around it, to set it off from the icon it sits on. On a selected row it is white.
    func image(_ size: CGFloat, ring: CGFloat = 0, selected: Bool = false) -> NSImage? {
        if self == .ignored { return nil }
        let image = NSImage(size: NSSize(width: size + ring * 2, height: size + ring * 2), flipped: true) { r in
            if ring > 0 { NSColor.textBackgroundColor.setFill(); NSBezierPath(ovalIn: r).fill() }
            (selected ? .alternateSelectedControlTextColor : self.color).setFill()
            let disc = r.insetBy(dx: ring, dy: ring)
            if case .inside = self { NSBezierPath(ovalIn: ring > 0 ? disc : disc.insetBy(dx: size * 0.28, dy: size * 0.28)).fill(); return true }
            NSBezierPath(ovalIn: disc).fill()
            let p = NSBezierPath(); p.lineWidth = 1.7; p.lineCapStyle = .round; p.lineJoinStyle = .round
            func line(_ pts: (CGFloat, CGFloat)...) { p.move(to: NSPoint(x: pts[0].0, y: pts[0].1)); for q in pts.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) } }
            switch self {
            case .changed: line((4.5, 11.5), (5.1, 9.2), (9.8, 4.5), (11.5, 6.2), (6.8, 10.9)); p.close()
            case .staged: line((4.8, 8.3), (7, 10.5), (11.3, 5.8))
            case .conflict: line((8, 4.3), (8, 8.5)); line((8, 11.5), (8, 11.51))
            default: // a question mark
                p.move(to: NSPoint(x: 6, y: 6.3))
                p.curve(to: NSPoint(x: 9, y: 8), controlPoint1: NSPoint(x: 6, y: 3.6), controlPoint2: NSPoint(x: 11.4, y: 4.2))
                p.curve(to: NSPoint(x: 8, y: 9.4), controlPoint1: NSPoint(x: 8.3, y: 8.4), controlPoint2: NSPoint(x: 8, y: 8.7))
                line((8, 11.7), (8, 11.71))
            }
            var t = AffineTransform(translationByX: ring, byY: ring); t.scale(size / 16); p.transform(using: t); p.lineWidth *= size / 16
            (selected ? NSColor.selectedContentBackgroundColor : Self.glyph).setStroke(); p.stroke()
            return true
        }
        image.accessibilityDescription = title
        return image
    }
}
