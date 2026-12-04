// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesLogic
import SwiftUI

/// Steve Jobs, leaning in from the right. The pictures are cut out of Ben's reaction meme and are in assets/installer.
struct Jobs: View {
    let face: InstallerFace?
    @State private var started: Date?
    @Environment(\.accessibilityReduceMotion) private var still
    private static let pictures = Dictionary(uniqueKeysWithValues: InstallerFace.allCases.map { ($0, Bundle.main.image(forResource: "jobs-\($0.rawValue)") ?? NSImage()) })

    /// How far to the right, so the folder doesn't cover his eyes.
    private static func aside(_ f: InstallerFace) -> Double { switch f { case .glowing: 42; case .pleased: 18; case .aroused: 14; default: 0 } }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if let face {
                TimelineView(.animation(paused: started == nil || still)) { now in
                    let s = Shake(still ? 0 : started.map { now.date.timeIntervalSince($0) } ?? 0)
                    Image(nsImage: Self.pictures[face]!).resizable().scaledToFit().frame(width: 250)
                        .shadow(color: face == .glowing ? .red : .clear, radius: 22)
                        .rotationEffect(.degrees(s.turn), anchor: .bottom).offset(x: s.x + Self.aside(face), y: s.y + (face == .glowing ? 10 : 0))
                }
                .transition(still ? .opacity : .move(edge: .trailing))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: face == nil)
        .onChange(of: face, initial: true) { started = face == .glowing ? .now : nil }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Starts at 2 shakes a second and gets to 16, three seconds later.
    private struct Shake {
        var x = 0.0, y = 0.0, turn = 0.0
        init(_ seconds: Double) {
            guard seconds > 0 else { return }
            let t = min(seconds, 3), size = 2 + 3 * t
            let round = 2 * Double.pi * (2 * t + 14 * t * t * t / 27)
            x = size * sin(round); y = size * 0.4 * sin(round * 1.3); turn = size * 0.35 * cos(round)
        }
    }
}
