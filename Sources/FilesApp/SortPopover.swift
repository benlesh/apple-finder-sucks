// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import FilesCore
import FilesLogic
import SwiftUI

struct SortPopover: View {
    @Bindable var tab: BrowserTab
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sort by").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(tab.sort.levels.indices, id: \.self) { n in level(n) }
                if tab.sort.levels.count < SortField.allCases.count {
                    Button { if let f = unused(nil).first { tab.sort.levels.append(SortLevel(f)) } } label: { Label("Add another level", systemImage: "plus") }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor).padding(.leading, 20).padding(.top, 2)
                }
            }
            Divider()
            HStack {
                Text("Group by"); Spacer()
                Picker("Group by", selection: $tab.sort.group) { ForEach(GroupField.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 160)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Folders first", isOn: $tab.sort.foldersFirst)
                Toggle("Natural numbers (2 before 10)", isOn: $tab.sort.naturalNumbers)
                Toggle("Include folder sizes", isOn: $tab.sort.folderSizes)
                Toggle("Dot files last", isOn: $tab.sort.dotFilesLast)
            }
            Divider()
            Picker("Where this applies", selection: $tab.sortScope) {
                Text("Remember for this folder").tag(FolderMachine.SortScope.folder)
                Text("Use for every folder").tag(FolderMachine.SortScope.everywhere)
            }.pickerStyle(.radioGroup).labelsHidden()
        }
        .font(.system(size: 13)).padding(16).frame(width: 340)
    }

    private func unused(_ keep: SortField?) -> [SortField] { SortField.allCases.filter { f in f == keep || !tab.sort.levels.contains { $0.field == f } } }

    private func level(_ n: Int) -> some View {
        let l = tab.sort.levels[n]
        return HStack(spacing: 8) {
            Text("\(n + 1)").foregroundStyle(.secondary).frame(width: 12)
            Picker("Level \(n + 1)", selection: Binding(get: { l.field }, set: { tab.sort.levels[n] = SortLevel($0) })) {
                ForEach(unused(l.field), id: \.self) { Text($0.label).tag($0) }
            }.labelsHidden()
            Button(l.field.directionLabel(ascending: l.ascending)) { tab.sort.levels[n].ascending.toggle() }.frame(width: 106).help("Reverse the order")
            if tab.sort.levels.count > 1 {
                Button { tab.sort.levels.remove(at: n) } label: { Image(systemName: "minus.circle").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Remove this level").accessibilityLabel("Remove level \(n + 1)")
            }
        }
    }
}
