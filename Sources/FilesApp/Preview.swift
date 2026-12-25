// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import Quartz
import SwiftUI

struct PreviewPanel: View {
    let model: WindowModel
    var body: some View {
        let items = model.tab.selectedItems, sides = model.panelFiles?.sides ?? [], panel = model.gitPanel
        let side = panel.state != .preview && sides.contains(panel.context.side) ? panel.context.side : .preview
        VStack(spacing: 0) {
            if !sides.isEmpty {
                Picker("Show", selection: Binding(get: { side }, set: { model.show($0) })) { ForEach([.preview] + sides, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.top, 14)
            }
            if side != .preview, let s = model.gitSelection { GitPanel(model: model, selection: s, side: side) }
            else if items.count == 1 { ScrollView { one(items[0]) }.id(items[0].path) }
            else if items.count > 1 { many(items) }
            else { Text("Select a file to preview it").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func one(_ i: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PreviewContent(item: i, height: [.pdf, .code, .document, .model, .other].contains(i.kind) ? 340 : 184, seed: seed(i), open: { FileActions(model: model).open([i]) })
            VStack(alignment: .leading, spacing: 2) {
                Text(i.name).font(.system(size: 15, weight: .semibold)).textSelection(.enabled)
                Text(i.kindName + (i.size.map { ", " + Format.size($0) } ?? "")).foregroundStyle(.secondary)
            }
            Details(item: i)
            Flow(spacing: 8) {
                let a = FileActions(model: model)
                if Archive.canExtract(i) { Button("Extract") { a.extract([i]) } } else { Button("Open") { a.open([i]) } }
                if model.tab.search != nil { Button("Show in folder") { a.showInFolder(i) } } else { Button("Share") { a.notYet("Sharing") } }
                Button("Copy path") { a.copyPath() }
                PrintButton(item: i, model: model)
            }
        }
        .font(.system(size: 13)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// When a file search found this file by what is in it, the preview opens finding the same thing, at the first match.
    private func seed(_ i: FileItem) -> TextQuery? {
        guard let s = model.tab.search, s.hits.contains(where: { $0.item.path == i.path && $0.place == .contents }) else { return nil }
        return TextQuery(s.query)
    }
    private func many(_ items: [FileItem]) -> some View {
        VStack(spacing: 14) {
            ZStack {
                ForEach(Array(items.prefix(4).enumerated().reversed()), id: \.element.id) { n, i in
                    Image(nsImage: Artwork.best(i)).resizable().scaledToFit().frame(width: 130, height: 100).clipShape(.rect(cornerRadius: 6))
                        .rotationEffect(.degrees(Double(n) * 6 - 6)).offset(x: CGFloat(n) * 9 - 12).shadow(color: .black.opacity(0.2), radius: 5, y: 2)
                }
            }.frame(height: 150).accessibilityHidden(true)
            Text("\(items.count.formatted()) items").font(.system(size: 15, weight: .semibold))
            let bytes = items.compactMap(\.size).reduce(0, +)
            if bytes > 0 { Text(Format.size(bytes)).foregroundStyle(.secondary) }
            Spacer()
        }.font(.system(size: 13)).padding(16).frame(maxWidth: .infinity)
    }
}

/// Lays buttons out in rows, wrapping when the panel is narrow.
struct Flow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).0 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, place(b.width, subviews).1) { s.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
    private func place(_ width: CGFloat, _ subs: Subviews) -> (CGSize, [CGPoint]) {
        var at = CGPoint.zero, row: CGFloat = 0, widest: CGFloat = 0, out: [CGPoint] = []
        for s in subs {
            let z = s.sizeThatFits(.unspecified)
            if at.x > 0, at.x + z.width > width { at = CGPoint(x: 0, y: at.y + row + spacing); row = 0 }
            out.append(at); at.x += z.width + spacing; row = max(row, z.height); widest = max(widest, at.x - spacing)
        }
        return (CGSize(width: widest, height: at.y + row), out)
    }
}

struct Details: View {
    let item: FileItem
    var body: some View {
        let order = ["Dimensions", "Duration", "Codec", "Camera", "Sample rate", "Bit rate", "Pages", "Permissions"]
        var rows = order.compactMap { k in item.details[k].map { (k, $0) } }
        rows += [("Modified", Format.date(item.modified)), ("Created", Format.date(item.created)), ("Where", PathInput.abbreviate(item.parent, home: AppState.shared.source.home))]
        return Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
            ForEach(rows, id: \.0) { r in GridRow { Text(r.0).foregroundStyle(.secondary); Text(r.1).textSelection(.enabled) } }
        }.font(.system(size: 12)).monospacedDigit()
    }
}

/// The picture, player, page or text for one file. Used by the panel and by Quick Look.
struct PreviewContent: View {
    let item: FileItem
    let height: CGFloat
    /// What to find in the text as soon as it shows.
    var seed: TextQuery? = nil
    /// Opens the file in its app. Double-clicking a picture does it.
    var open: (() -> Void)? = nil
    @State private var text: String?
    /// For real files: nil while a worker thread reads the file.
    @State private var load: TextLoad?
    var body: some View {
        Group {
            if !AppState.shared.source.isSample {
                if item.isDirectory { symbol }
                else if item.kind == .model, ModelLoader.canPreview(item.fileExtension) { ModelPreview(item: item).frame(height: max(height, 240)) }
                else if TextLoader.mightBeText(item) {
                    switch load {
                    case nil: ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: height)
                    case .text(let source, let formatted, let variables)?: TextPreview(source: source, formatted: formatted, variables: variables, height: height, seed: seed)
                    case .rows(let rows, let language)?: RowsPreview(rows: rows, language: language, height: height, seed: seed)
                    case .notText?: system
                    }
                }
                else { system }
            } else { switch item.kind {
            case .movie where Artwork.thumbnail(item) != nil:
                picture.overlay(alignment: .bottom) { Player(item: item, wave: false).padding(8) }
            case .audio: Player(item: item, wave: true).frame(height: min(height, 190))
            case .pdf: page
            default:
                if Artwork.thumbnail(item) != nil { picture }
                else if let text { code(text) }
                else { symbol }
            } }
        }
        .task(id: item.path) {
            guard AppState.shared.source.isSample else {
                guard TextLoader.mightBeText(item) else { return }
                // Reading, colouring and laying out happen on a worker thread, so a big file never holds up the window.
                load = nil
                let path = item.path, size: CGFloat = height > 400 ? 13 : 11
                let loaded = await WorkPool.run { TextLoader.load(path, fontSize: size, flag: $0) }
                if !Task.isCancelled { load = loaded }
                return
            }
            text = await AppState.shared.source.text(item.path)
        }
    }
    /// Only pictures open on a double-click. Other previews use it themselves, to select text or play a movie.
    private var opensOnDoubleClick: (() -> Void)? { item.kind == .image ? open : nil }
    private var system: some View { SystemPreview(path: item.path, onDoubleClick: opensOnDoubleClick).frame(maxWidth: .infinity).frame(height: max(height, 240)) }
    private var symbol: some View { Image(nsImage: Artwork.icon(item)).resizable().scaledToFit().frame(maxWidth: 128, maxHeight: 128).accessibilityHidden(true).frame(maxWidth: .infinity).frame(height: min(height, 184)) }
    private var picture: some View {
        let open = opensOnDoubleClick
        return Image(nsImage: Artwork.best(item)).resizable().scaledToFit().clipShape(.rect(cornerRadius: 9))
            .onTapGesture(count: 2) { open?() }.help(open == nil ? "" : "Double-click to open \(item.name)")
            .frame(maxWidth: .infinity).accessibilityLabel("Preview of \(item.name)")
            .accessibilityAction(named: "Open") { open?() }
    }
    private var page: some View {
        VStack(spacing: 8) {
            let lines = (text ?? "").split(separator: "\n").map(String.init)
            VStack(alignment: .leading, spacing: 9) {
                Text(lines.first ?? item.name).font(.system(size: height > 400 ? 24 : 15, weight: .bold))
                ForEach(Array(lines.dropFirst().enumerated()), id: \.offset) { Text($0.element) }
                Spacer(minLength: 0)
            }
            .font(.system(size: height > 400 ? 15 : 11)).lineSpacing(3).foregroundStyle(.black)
            .padding(22).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: height)
            .background(.white, in: .rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)).shadow(color: .black.opacity(0.12), radius: 5, y: 2)
            if let n = item.details["Pages"] { Text("Page 1 of \(n)").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }
    private func code(_ s: String) -> some View {
        ScrollView([.vertical, .horizontal]) {
            Text(s).font(.system(size: height > 400 ? 13 : 11, design: .monospaced)).lineSpacing(5).textSelection(.enabled).fixedSize().padding(14)
        }
        .defaultScrollAnchor(.topLeading)
        .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: height).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
    }
}

/// The system's own preview, with its players and page controls.
private struct SystemPreview: NSViewRepresentable {
    let path: String
    /// Called for a double-click anywhere on the preview, instead of the preview handling it.
    var onDoubleClick: (() -> Void)? = nil

    /// The preview view takes its own clicks, so a double-click is caught on its way to the window.
    @MainActor final class Coordinator {
        weak var view: NSView?
        var action: (() -> Void)?
        var monitor: Any?
        func watch() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                guard e.clickCount == 2, let self, let action = self.action, let v = self.view, let w = v.window, e.window === w, !v.isHiddenOrHasHiddenAncestor,
                      v.bounds.contains(v.convert(e.locationInWindow, from: nil)) else { return e }
                action()
                return nil
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .compact)!
        v.autostarts = false; v.shouldCloseWithWindow = false
        context.coordinator.view = v; context.coordinator.watch()
        return v
    }
    func updateNSView(_ v: QLPreviewView, context: Context) {
        let url = NSURL(fileURLWithPath: path)
        if (v.previewItem as? NSURL) != url { v.previewItem = url }
        context.coordinator.action = onDoubleClick
        v.toolTip = onDoubleClick == nil ? nil : "Double-click to open \((path as NSString).lastPathComponent)"
    }
    static func dismantleNSView(_ v: QLPreviewView, coordinator: Coordinator) { coordinator.stop(); v.close() }
}

/// Looks and behaves like a player, but there is no sound or video behind sample files.
private struct Player: View {
    let item: FileItem, wave: Bool
    @State private var machine: PlayerMachine.Runner
    init(item: FileItem, wave: Bool) {
        self.item = item; self.wave = wave
        let p = (item.details["Duration"] ?? "0:30").split(separator: ":").compactMap { Int($0) }
        _machine = State(initialValue: .init(PlayerMachine.machine, context: .init(length: p.reduce(0) { $0 * 60 + $1 } * 10)))
    }
    private var playing: Bool { machine.state == .playing }
    private var at: Double { Double(machine.context.at) / 10 }
    private var length: Double { Double(machine.context.length) / 10 }
    private func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    var body: some View {
        Group {
            if wave {
                VStack(spacing: 12) {
                    GeometryReader { g in
                        HStack(spacing: 3) {
                            ForEach(0..<42, id: \.self) { i in
                                Capsule().fill(Double(i) / 42 < at / length ? Color.accentColor : Color.secondary.opacity(0.6))
                                    .frame(height: g.size.height * (0.14 + 0.7 * abs(sin(Double(i) * 1.7) * cos(Double(i) * 0.31))))
                            }
                        }.frame(maxHeight: .infinity).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { machine.send(.seek($0.location.x / g.size.width)) })
                    }
                    HStack { button.frame(width: 30, height: 30).background(Color.accentColor, in: .circle).foregroundStyle(.white); Text(clock(at)); Spacer(); Text(clock(length)).foregroundStyle(.secondary) }
                }
                .padding(14).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 9))
            } else {
                HStack(spacing: 8) {
                    button; Text(clock(at))
                    GeometryReader { g in
                        ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.35)); Capsule().fill(.white).frame(width: g.size.width * at / length) }
                            .frame(height: 3).frame(maxHeight: .infinity).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { machine.send(.seek($0.location.x / g.size.width)) })
                    }
                    Text(clock(length))
                }
                .font(.system(size: 11)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 30).background(.black.opacity(0.7), in: .rect(cornerRadius: 8))
            }
        }
        .monospacedDigit()
        .onAppear { machine.start() }
    }
    private var button: some View {
        Button { machine.send(.toggle) } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 12)).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(playing ? "Pause" : "Play").accessibilityLabel(playing ? "Pause" : "Play")
    }
}

/// The big preview that Space opens. It follows the selection.
@MainActor enum QuickLook {
    private static var panel: NSPanel?
    static var isOpen: Bool { panel?.isVisible == true }
    static func close() { panel?.close(); panel = nil }
    static func toggle(_ model: WindowModel) {
        if isOpen { close(); return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        p.isFloatingPanel = true; p.becomesKeyOnlyIfNeeded = true; p.isReleasedWhenClosed = false; p.title = "Quick Look"
        p.contentView = NSHostingView(rootView: Content(model: model))
        p.setContentSize(NSSize(width: 820, height: 620))
        if let f = model.window?.frame { p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.midY - p.frame.height / 2)) } else { p.center() }
        p.orderFront(nil); panel = p
    }
    private struct Content: View {
        let model: WindowModel
        var body: some View {
            let items = model.tab.selectedItems
            VStack(spacing: 14) {
                if let i = items.first {
                    PreviewContent(item: i, height: 500, open: { FileActions(model: model).open([i]) }).id(i.path).frame(maxHeight: .infinity)
                    HStack(spacing: 12) {
                        Text(items.count > 1 ? "\(i.name) and \(items.count - 1) more" : i.name).font(.system(size: 13, weight: .medium))
                        if items.count == 1 { PrintButton(item: i, model: model) }
                    }
                } else { Text("Nothing selected").foregroundStyle(.secondary) }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@MainActor enum InfoWindow {
    private static var open: [String: NSPanel] = [:]
    static func show(_ i: FileItem) {
        if let p = open[i.path], p.isVisible { p.makeKeyAndOrderFront(nil); return }
        let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = "\(i.name) Info"; p.isReleasedWhenClosed = false
        let v = NSHostingView(rootView: VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: Artwork.best(i)).resizable().scaledToFit().frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading) { Text(i.name).font(.system(size: 14, weight: .semibold)); Text(i.kindName + (i.size.map { ", " + Format.size($0) } ?? "")).foregroundStyle(.secondary) }
            }
            Divider(); Details(item: i)
        }.padding(18).frame(width: 320, alignment: .leading))
        p.contentView = v; p.setContentSize(v.fittingSize)
        if let f = NSApp.keyWindow?.frame { p.setFrameTopLeftPoint(NSPoint(x: f.midX + CGFloat(open.count % 5) * 24, y: f.maxY - 120 - CGFloat(open.count % 5) * 24)) } else { p.center() }
        p.makeKeyAndOrderFront(nil); open[i.path] = p
    }
}
