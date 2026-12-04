// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import StateMachine
import SwiftUI

/// Choose files, write a message, commit. Hangs from the window.
@MainActor enum CommitSheet {
    static func show(_ model: WindowModel, root: String, only: [String] = []) {
        guard let window = model.window, window.attachedSheet == nil else { return }
        let run = GitCommitMachine.Runner(GitCommitMachine.machine, context: .init(root: root, only: only))
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: CommitView(run: run)))
        sheet.title = "Commit"; sheet.styleMask = [.titled, .fullSizeContentView]; sheet.titleVisibility = .hidden; sheet.titlebarAppearsTransparent = true
        run.start { [weak model, weak window] e, send in
            switch e {
            case .read(let root, let opening): return job { do { send(.found(try await AppState.shared.source.gitDetails(root, opening: opening))) } catch { send(.failed(error.localizedDescription)) } }
            case .commit(let q):
                return job {
                    do { let r = try await AppState.shared.source.commit(q, in: root); GitWork.changed(root); send(.worked(r)) }
                    catch { GitWork.changed(root); send(.failed(error.localizedDescription)) }
                }
            case .close(let result, let push):
                if let window, window.attachedSheet === sheet { window.endSheet(sheet) }
                guard let model, let result else { return nil }
                model.say(result.message)
                if push { GitWork.on(root).start(.push, model) }
            }
            return nil
        }
        window.beginSheet(sheet) { _ in run.send(.cancel) }
    }
}

struct CommitView: View {
    let run: GitCommitMachine.Runner
    @FocusState private var typing: Bool

    var body: some View {
        let c = run.context, editing = run.state == .editing
        /// Amending a commit that others may already have.
        let rewrites = c.amend && c.details?.upstream != nil && c.details?.ahead == 0
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(title(c)).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer()
                if !c.files.isEmpty {
                    let all = c.files.allSatisfy { c.chosen.contains($0.path) || $0.isRepository }
                    Text("\(c.chosen.count.formatted()) of \(c.files.count.formatted()) \(c.files.count == 1 ? "file" : "files")").monospacedDigit().foregroundStyle(.secondary)
                    Button(all ? "Select None" : "Select All") { run.send(.checkAll(!all)) }.buttonStyle(.link).disabled(!editing || c.files.allSatisfy(c.isLocked))
                }
            }
            files(c, editing)
            VStack(alignment: .leading, spacing: 6) {
                Text("Message").fontWeight(.medium)
                TextEditor(text: Binding(get: { run.context.message }, set: { run.send(.message($0)) }))
                    .font(.system(size: 13)).scrollContentBackground(.hidden).focused($typing).accessibilityLabel("Message")
                    .padding(.horizontal, 6).padding(.vertical, 8).frame(height: 88)
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(typing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator), lineWidth: typing ? 2 : 1))
                    .disabled(run.state == .committing)
            }
            if let e = c.problem ?? c.error {
                ScrollView { Text(e).font(.system(size: 12)).textSelection(.enabled).foregroundStyle(Color(nsColor: GitMark.conflict.color)).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 110).fixedSize(horizontal: false, vertical: true)
            }
            if rewrites {
                Text("The last commit is already pushed. Changing it means the remote won\u{2019}t accept a normal push afterwards.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if run.state == .committing { ProgressView().controlSize(.small); Text("Committing\u{2026}").foregroundStyle(.secondary) }
                else { Toggle("Amend last commit", isOn: Binding(get: { run.context.amend }, set: { run.send(.amend($0)) })).disabled(!editing || !c.canAmend) }
                Spacer()
                Button(run.state == .committing ? "Stop" : "Cancel") { run.send(.cancel) }.keyboardShortcut(.cancelAction)
                if c.details?.remote != nil, c.details?.branch != nil { Button("Commit and Push") { run.send(.commit(push: true)) }.disabled(!editing || !c.canCommit || rewrites) }
                Button("Commit") { run.send(.commit(push: false)) }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent).disabled(!editing || !c.canCommit).help("Commit (\u{2318}\u{21A9})")
            }
        }
        .font(.system(size: 13)).padding(20).frame(width: 560)
        .ignoresSafeArea()
        .onAppear { typing = true }
    }

    private func title(_ c: GitCommitMachine.Context) -> String {
        guard let d = c.details else { return "Commit" }
        if let o = d.operation, o != .rebase { return "Finish the \(o.rawValue)" }
        return d.branch.map { "Commit to \($0)" } ?? "Commit without a branch"
    }

    @ViewBuilder private func files(_ c: GitCommitMachine.Context, _ editing: Bool) -> some View {
        let rows = min(max(c.files.count, 1), 9)
        Group {
            if c.details == nil { if run.state == .reading { ProgressView().controlSize(.small) } }
            else if c.files.isEmpty { Text("No uncommitted files").foregroundStyle(.secondary) }
            else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(c.files) { f in row(f, c, editing) } } }.scrollDisabled(c.files.count <= 9)
            }
        }
        .frame(maxWidth: .infinity).frame(height: CGFloat(rows) * 32).padding(5)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
    }

    private func row(_ f: GitFile, _ c: GitCommitMachine.Context, _ editing: Bool) -> some View {
        Toggle(isOn: Binding(get: { run.context.chosen.contains(f.path) }, set: { run.send(.check(f.path, $0)) })) {
            HStack(spacing: 9) {
                Text(f.name + (f.isFolder ? "/" : "")).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Text(f.folder).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 8)
                if let i = f.mark.image(14) { Image(nsImage: i).accessibilityHidden(true) }
                Text(f.isRepository ? "Other repository" : f.isPartlyStaged ? "Partly staged" : f.mark.title).font(.system(size: 12)).foregroundStyle(Color(nsColor: f.mark.color)).fixedSize()
            }
            .frame(maxWidth: .infinity)
        }
        .toggleStyle(.checkbox).padding(.horizontal, 10).frame(height: 32).disabled(!editing || c.isLocked(f))
        .help(f.isRepository ? "This is a repository of its own, so it is left out" : f.isPartlyStaged ? "Only the staged part of this file is committed" : f.old.map { "Was \($0)" } ?? f.path)
    }
}
