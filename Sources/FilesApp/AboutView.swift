// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import SwiftUI

@MainActor enum AboutWindow {
    static private(set) var window: NSWindow?
    static func show() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "About \(AppInfo.name)"; w.isReleasedWhenClosed = false; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        let host = NSHostingView(rootView: AboutView()); host.safeAreaRegions = []
        w.contentView = host; w.setContentSize(host.fittingSize); w.center()
        w.makeKeyAndOrderFront(nil); window = w
    }
}

/// The credit here is the attribution that Exhibit B of the LICENSE requires. Versions of this app must keep it prominent.
struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text(AppInfo.name).font(.system(size: 22, weight: .bold)).padding(.top, 10)
            Text("Version \(AppInfo.version)").font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 2)
            Text(verbatim: "\(AppInfo.credit) <\(AppInfo.email)>").font(.system(size: 15, weight: .semibold)).textSelection(.enabled).padding(.top, 20)
            Text(AppInfo.reason).font(.system(size: 13)).padding(.top, 3)
            Text(verbatim: AppInfo.copyright).font(.system(size: 12)).textSelection(.enabled).padding(.top, 16)
            Text("Open source under the Common Public Attribution License 1.0. Provided as is, without warranty.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            Button("View License") { NSWorkspace.shared.open(AppInfo.license) }.padding(.top, 14)
        }
        .padding(EdgeInsets(top: 40, leading: 32, bottom: 26, trailing: 32)).frame(width: 380)
        .background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
    }
}
