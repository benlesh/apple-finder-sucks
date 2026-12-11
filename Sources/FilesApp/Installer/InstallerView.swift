// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesLogic
import SwiftUI

/// The app installing itself: one window with the choice, and then only how it is going. A setting with a popup would get its own page, but the app has none of those yet.
struct InstallerView: View {
    let runner: InstallerMachine.Runner, work: InstallerWork
    @State private var move = CGSize.zero
    @State private var dragging = false
    @State private var pointing = false
    private var c: InstallerMachine.Context { runner.context }
    /// Jobs reacts before the choice goes away.
    private var choosing: Bool { [.choosing, .glowing, .sulking].contains(runner.state) }
    private var onSetting: Bool { [.explaining, .changing].contains(runner.state) }

    var body: some View {
        Group {
            if onSetting { setting } else if choosing { VStack(spacing: 0) { weird; normal.frame(maxHeight: .infinity, alignment: .top) } } else { progress }
        }
        .frame(width: Self.width, height: onSetting ? 530 : 460).background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: choosing)
    }

    // MARK: The dragging

    static let width = 760.0, from = CGPoint(x: 230, y: 145), to = CGPoint(x: 530, y: 145)
    private var distance: Double { hypot(Self.from.x + move.width - Self.to.x, Self.from.y + move.height - Self.to.y) }
    private var overFolder: Bool { distance < 85 }
    private var face: InstallerFace? { .showing(runner.state, pointing: pointing, dragged: dragging ? 1 - distance / (Self.to.x - Self.from.x) : nil) }
    private var inFolder: Bool { runner.state == .glowing }

    private var weird: some View {
        ZStack {
            Jobs(face: face).frame(width: Self.width, height: 270).position(x: Self.width / 2, y: 135)
            Text("Whatever This Weird Folder Dragging Thing Is").font(.system(size: 22, weight: .bold)).position(x: Self.width / 2, y: 54)
            Image(systemName: "arrow.right").font(.system(size: 46, weight: .semibold)).foregroundStyle(.quaternary).position(x: Self.width / 2, y: 145).accessibilityHidden(true)
            Image(nsImage: NSWorkspace.shared.icon(forFile: "/Applications")).resizable().frame(width: 120, height: 120)
                .scaleEffect(dragging && overFolder ? 1.1 : 1).animation(.spring(duration: 0.2), value: dragging && overFolder).position(Self.to).accessibilityHidden(true)
            Text("Applications").position(x: Self.to.x, y: 220)
            Text(AppInfo.name).opacity(inFolder ? 0 : 1).position(x: Self.from.x, y: 220)
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 120, height: 120).contentShape(Rectangle())
                .shadow(color: .black.opacity(dragging ? 0.3 : 0), radius: 10, y: 6)
                .scaleEffect(inFolder ? 0.02 : dragging ? 1.06 : 1).opacity(inFolder ? 0 : 1)
                .offset(inFolder ? CGSize(width: Self.to.x - Self.from.x, height: 0) : move)
                .animation(.easeInOut(duration: 0.35), value: inFolder)
                .onHover { pointing = $0 }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { dragging = true; move = $0.translation }
                    .onEnded { _ in
                        dragging = false
                        if overFolder { runner.send(.drop) }
                        withAnimation(.spring(duration: 0.45, bounce: 0.35)) { move = .zero }
                    }, isEnabled: runner.state == .choosing)
                .position(Self.from).accessibilityHidden(true)
            HStack(spacing: 14) { line; Text("OR").font(.system(size: 15, weight: .bold)); line }.foregroundStyle(.secondary).frame(width: 660).position(x: Self.width / 2, y: 270)
        }
        .font(.system(size: 13)).frame(width: Self.width, height: 290)
    }
    private var line: some View { Rectangle().fill(.quaternary).frame(height: 1) }

    // MARK: The button

    private var normal: some View {
        VStack(spacing: 0) {
            title("Something More Normal")
            Button("Click To Install") { runner.send(.click) }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(runner.state != .choosing).padding(.top, 18)
        }.padding(.top, 14)
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 22, weight: .bold)) }

    // MARK: After choosing, nothing but how it is going

    private var progress: some View {
        VStack(spacing: 0) {
            switch runner.state {
            case .notInstalled:
                title("It didn\u{2019}t install"); problem
                Button("Try Again") { runner.send(.retry) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).padding(.top, 18)
            case .stuck:
                title("It\u{2019}s installed"); problem
                Button("Open App") { runner.send(.open) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).padding(.top, 18)
            default:
                title("Installing\u{2026}")
                ProgressView().progressViewStyle(.linear).accessibilityLabel("Installing").frame(width: 260).padding(.top, 22)
                if work.guardedFolder != nil {
                    (Text("If your Mac asks about a folder, click ") + Text("Allow").bold() + Text(".")).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 14)
                }
            }
        }.controlSize(.large)
    }

    // MARK: A setting with a popup

    private var setting: some View {
        VStack(spacing: 0) {
            let busy = runner.state == .changing
            if c.settings.first?.hasPopup == true {
                Text("Your Mac is about to ask you this").font(.system(size: 24, weight: .bold)).padding(.top, 52)
                Popup.drives.padding(.top, 24)
                (Text("Click ") + Text("Use \u{201C}\(AppInfo.name)\u{201D}").bold() + Text(".")).font(.system(size: 18)).padding(.top, 24)
                Text("Then drives you plug in open in \(AppInfo.name).").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 4)
            } else {
                Text(c.error == nil ? "Changing a setting\u{2026}" : "One setting didn\u{2019}t change").font(.system(size: 24, weight: .bold)).padding(.top, 60)
                Text("This makes \u{201C}Show in Finder\u{201D} open \(AppInfo.name).").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 8)
            }
            problem
            Spacer()
            HStack {
                Button("Skip") { runner.send(.skip) }
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Changing the setting").padding(.trailing, 8) }
                Button(c.error == nil ? "OK, Ask Me" : "Try Again") { runner.send(.change) }.keyboardShortcut(.defaultAction)
            }.controlSize(.large).disabled(busy).padding(20)
        }
    }

    @ViewBuilder private var problem: some View {
        if let e = c.error { Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).symbolRenderingMode(.multicolor).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520).padding(.top, 6) }
    }
}
