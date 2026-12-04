// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesLogic

/// `--install-snapshots <folder>` writes a picture of every screen, in light and dark, using the rehearsal.
@MainActor enum InstallerSnapshots {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func save(_ w: NSWindow, _ name: String, _ out: URL) {
        // Pictures of this app's own windows need no permission. The call is only missing from newer headers.
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let i = unsafeBitCast(f, to: Capture.self)(.null, 1 << 3, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { print("no picture of \(name)"); return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }

    static func run(_ out: URL) async {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        typealias I = InstallerMachine
        func c(_ s: [InstallerSetting] = [], error: String? = nil) -> I.Context { var c = I.Context(); c.settings = s; c.error = error; return c }
        let screens: [(String, I.State, I.Context)] = [
            ("0-choosing", .choosing, c()), ("0-glowing", .glowing, c()), ("0-sulking", .sulking, c()), ("1-installing", .installing, c()), ("2-not-installed", .notInstalled, c(error: "\(AppInfo.name) is open. Quit it, then try again.")),
            ("5-popup", .explaining, c([.drives])), ("6-popup-again", .explaining, c([.drives], error: "That didn\u{2019}t stick. Try again, or skip it.")), ("7-silent-setting", .changing, c([.showInFinder])),
            ("8-download-left", .stuck, c(error: "I couldn\u{2019}t throw away the download. You can drag it to the Trash yourself. Sorry about the dragging.")),
        ]
        for dark in [false, true] {
            for (name, state, context) in screens {
                let r = I.Runner(I.machine, state: state, context: context), w = InstallerDelegate.makeWindow(r, Rehearsal())
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.setFrameOrigin(NSPoint(x: 80, y: 80)); w.orderFront(nil)
                try? await Task.sleep(for: .milliseconds(350))
                save(w, name + (dark ? "-dark" : ""), out)
                w.close()
            }
        }
    }
}
