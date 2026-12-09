// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import SwiftUI

/// The variables in a .env file or a shell startup file, each one easy to copy. Values that look secret are hidden until asked for.
struct EnvVariablesView: View {
    let variables: [EnvVariable]
    let height: CGFloat
    @State private var revealed: Set<Int> = []
    @State private var revealAll = false
    @State private var filter = ""
    @State private var copied: Int?

    var body: some View {
        let hasSecrets = variables.contains(where: \.isSecret), wantsFilter = variables.count > 6
        let f = filter.trimmingCharacters(in: .whitespaces)
        let shown = Array(variables.enumerated()).filter { f.isEmpty || $0.element.name.localizedCaseInsensitiveContains(f) }
        VStack(alignment: .leading, spacing: 6) {
            if hasSecrets || wantsFilter {
                HStack(spacing: 8) {
                    if wantsFilter { TextField("Filter variables", text: $filter).textFieldStyle(.roundedBorder).controlSize(.small) }
                    Spacer(minLength: 0)
                    if hasSecrets { Toggle("Show secrets", isOn: $revealAll).toggleStyle(.checkbox).controlSize(.small) }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.offset) { n, v in
                        row(n, v)
                        if n != shown.last?.offset { Divider() }
                    }
                    if shown.isEmpty {
                        Text("No variables match").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
                }
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            .clipShape(.rect(cornerRadius: 8))
        }
        .font(.system(size: 12))
    }

    private func row(_ n: Int, _ v: EnvVariable) -> some View {
        let hidden = v.isSecret && !revealAll && !revealed.contains(n)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(v.name).font(.system(size: 12, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    .strikethrough(v.isOverridden).foregroundStyle(v.isOverridden ? Color.secondary : Color.primary)
                if v.isOverridden {
                    Text("set again below").font(.system(size: 10)).foregroundStyle(.secondary)
                        .help("A later line sets \(v.name) again, and that is the value programs get.")
                }
                Spacer(minLength: 4)
                if v.isSecret {
                    Button { if revealed.contains(n) { revealed.remove(n) } else { revealed.insert(n) } } label: {
                        Image(systemName: hidden ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.borderless).disabled(revealAll)
                    .help(hidden ? "Show the value" : "Hide the value").accessibilityLabel(hidden ? "Show \(v.name)" : "Hide \(v.name)")
                }
                Menu { copyItems(n, v) } label: { Image(systemName: copied == n ? "checkmark" : "doc.on.doc") } primaryAction: {
                    copy(v.value, n, secret: v.isSecret)
                }
                .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                .help("Copy the value. Use the arrow to copy the name or the whole line.").accessibilityLabel("Copy \(v.name)")
            }
            Group {
                if hidden { Text(String(repeating: "•", count: 12)).foregroundStyle(.secondary).accessibilityLabel("Hidden value") }
                else if v.value.isEmpty { Text("empty").italic().foregroundStyle(.tertiary) }
                else { Text(Self.visible(v.value)).textSelection(.enabled).lineLimit(6) }
            }
            .font(.system(size: 12, design: .monospaced))
            // Spaces at the edges are said aloud even while the value is hidden: they are what goes wrong when pasting.
            if v.droppedTrailingSpace {
                Label("Spaces after the value are left out", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10)).foregroundStyle(.orange)
                    .help("This line has spaces after the value. dotenv tools drop them, so they aren't part of the value or copied with it. Put the value in quotes to keep them.")
            }
            if v.hasEdgeSpace, let note = Self.edgeNote(v.value) {
                Label(note, systemImage: "info.circle").font(.system(size: 10)).foregroundStyle(.secondary)
                    .help("The quotes keep these spaces, so they are part of the value and are copied with it. They are shown as dots.")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .contextMenu { copyItems(n, v) }
    }

    @ViewBuilder private func copyItems(_ n: Int, _ v: EnvVariable) -> some View {
        Button("Copy Value") { copy(v.value, n, secret: v.isSecret) }
        Button("Copy Name") { copy(v.name, n, secret: false) }
        Button("Copy \(v.name)=…") { copy(v.assignment, n, secret: v.isSecret) }
    }

    private func copy(_ s: String, _ n: Int, secret: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        // Clipboard history apps skip anything marked concealed (see nspasteboard.org).
        if secret { pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
        copied = n
        Task { try? await Task.sleep(for: .seconds(1.5)); if copied == n { copied = nil } }
    }

    /// The value with spaces and tabs at its start and end drawn as visible marks, so a stray space can't hide.
    static func visible(_ s: String) -> AttributedString {
        let lead = s.prefix(while: \.isWhitespace), rest = s.dropFirst(lead.count)
        let trailing = rest.reversed().prefix(while: \.isWhitespace).count
        var out = marked(lead)
        out += AttributedString(String(rest.dropLast(trailing)))
        out += marked(rest.suffix(trailing))
        return out
    }

    private static func marked(_ s: Substring) -> AttributedString {
        var a = AttributedString(s.map { ch -> String in ch == "\t" ? "→" : ch.isNewline ? "↵" : "·" }.joined())
        a.swiftUI.foregroundColor = .orange
        a.swiftUI.backgroundColor = .orange.opacity(0.15)
        return a
    }

    static func edgeNote(_ s: String) -> String? {
        let starts = s.first?.isWhitespace == true, ends = s.last?.isWhitespace == true
        switch (starts, ends) {
        case (true, true): return "Starts and ends with spaces"
        case (true, false): return "Starts with a space"
        case (false, true): return "Ends with a space"
        default: return nil
        }
    }
}
