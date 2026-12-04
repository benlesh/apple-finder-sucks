// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import SwiftUI

/// A picture of a macOS popup, with the right button circled.
/// It can't be photographed without changing a setting, so it is drawn to match, with the words from macOS 26.
struct Popup: View {
    let title: String, text: String
    /// Top to bottom.
    let buttons: [String]
    let press: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit().frame(width: 56, height: 56)
            Text(title).font(.system(size: 13, weight: .bold)).padding(.top, 8)
            Text(text).font(.system(size: 11)).padding(.top, 5)
            VStack(spacing: 6) { ForEach(buttons, id: \.self, content: button) }.padding(.top, 12)
        }
        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.black)
        .padding(14).frame(width: 236, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color(white: 0.702)).shadow(color: .black.opacity(0.28), radius: 12, y: 5))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.black.opacity(0.12)))
        .accessibilityElement(children: .ignore).accessibilityLabel("Picture of the popup: \(title) Click \(press).")
    }

    private func button(_ name: String) -> some View {
        let blue = name == buttons.first
        return Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(blue ? .white : .black).frame(maxWidth: .infinity).frame(height: 26)
            .background(Capsule().fill(blue ? Color(red: 0.2, green: 0.47, blue: 0.96) : .black.opacity(0.1)))
            .overlay { if name == press { Capsule().strokeBorder(.red, lineWidth: 3).padding(-4) } }
    }

    static var drives: Popup { Popup(title: "Do you want all \u{201C}volume\u{201D} documents to open with \u{201C}\(AppInfo.name)\u{201D} or to keep using \u{201C}Finder\u{201D}?", text: "The application \u{201C}\(AppInfo.name)\u{201D} requested this change.", buttons: ["Use \u{201C}\(AppInfo.name)\u{201D}", "Keep \u{201C}Finder\u{201D}"], press: "Use \u{201C}\(AppInfo.name)\u{201D}") }
}
