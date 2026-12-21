// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import FilesLogic
import StateMachine
import SwiftUI

/// Extracts archives or makes one, while the window stays usable.
@MainActor final class ArchiveJob: Identifiable {
    let work: ArchiveMachine.Work
    private let runner: ArchiveMachine.Runner
    private weak var model: WindowModel?
    private let tab: BrowserTab

    static func start(_ work: ArchiveMachine.Work, _ model: WindowModel) {
        let j = ArchiveJob(work, model)
        model.archives.append(j)
        j.runner.start { [weak j] e, send in j?.perform(e, send) }
        j.runner.send(.start)
    }
    private init(_ work: ArchiveMachine.Work, _ model: WindowModel) {
        self.work = work; self.model = model; tab = model.tab
        runner = .init(ArchiveMachine.machine, context: .init(work))
    }

    var percent: Int { runner.context.percent }
    var title: String {
        switch work {
        case .extract(let p): "Extracting \(name(p[runner.context.step]))" + (p.count > 1 ? " (\(runner.context.step + 1) of \(p.count.formatted()))" : "")
        case .compress(let p, _, _): "Compressing " + (p.count == 1 ? name(p[0]) : "\(p.count.formatted()) items")
        }
    }
    private func name(_ p: String) -> String { FileActions.short((p as NSString).lastPathComponent, 28) }
    func stop() { runner.send(.stop); left() }
    /// Takes it off the bottom of the window once it is over.
    private func left() { if runner.state == .done { model?.archives.removeAll { $0 === self } } }

    private func perform(_ e: ArchiveMachine.Effect, _ send: @escaping ArchiveMachine.Runner.Send) -> (() -> Void)? {
        // Every answer can be the last one.
        let send: ArchiveMachine.Runner.Send = { [weak self] in send($0); self?.left() }
        switch e {
        case .work(let work, let step, let password):
            let source = AppState.shared.source
            let report = Handed(send)
            let progress: ArchiveTool.Progress = { p in Task { @MainActor in report.value(.progress(Int(p * 100))) } }
            return job {
                do {
                    switch work {
                    case .extract(let paths): send(.worked(try await source.extract(paths[step], password: password, progress: progress)))
                    case .compress(let paths, let folder, let format): send(.worked(try await source.compress(paths, in: folder, as: format, progress: progress)))
                    }
                } catch ArchiveError.needsPassword(let wrong) { send(.needsPassword(wrong: wrong)) } catch { send(.failed(error.localizedDescription)) }
            }
        case .askPassword(let step, let wrong):
            guard case .extract(let paths) = work, let w = model?.window else { send(.stop); return nil }
            let a = Self.passwordAlert((paths[step] as NSString).lastPathComponent, wrong: wrong)
            a.beginSheetModal(for: w) { r in
                let typed = (a.accessoryView as? NSTextField)?.stringValue ?? ""
                send(r == .alertFirstButtonReturn && !typed.isEmpty ? .password(typed) : .stop)
            }
        case .showError(let m):
            guard let model else { send(.dismissed); return nil }
            FileActions(model: model).showError(m) { send(.dismissed) }
        case .finish(let made):
            if let model { FileActions(model: model).made(made, by: work, in: tab) }
        }
        return nil
    }

    static func passwordAlert(_ name: String, wrong: Bool) -> NSAlert {
        let a = NSAlert()
        a.messageText = wrong ? "That password didn\u{2019}t work" : "\u{201C}\(name)\u{201D} needs a password"
        a.informativeText = wrong ? "Try again for \u{201C}\(name)\u{201D}." : "Whoever made the archive chose it. It isn\u{2019}t saved."
        let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24)); f.placeholderString = "Password"; f.setAccessibilityLabel("Password")
        a.accessoryView = f; a.window.initialFirstResponder = f
        a.addButton(withTitle: "Extract"); a.addButton(withTitle: "Cancel")
        return a
    }
}

/// One job in the status bar: what it is doing, how far it is, and a way to stop it.
struct ArchiveProgress: View {
    let job: ArchiveJob
    var body: some View {
        HStack(spacing: 7) {
            Text(job.title).lineLimit(1)
            // Drawn here, because the standard bar slides to each new value and stays far behind the number. VoiceOver still gets the standard one.
            Capsule().fill(Color.primary.opacity(0.14)).frame(width: 90, height: 5)
                .overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: 90 * Double(job.percent) / 100) }
                .clipShape(Capsule())
                .accessibilityRepresentation { ProgressView(value: Double(job.percent), total: 100).accessibilityLabel(job.title).accessibilityValue("\(job.percent) percent") }
            Text("\(job.percent)%").frame(width: 34, alignment: .trailing).accessibilityHidden(true)
            Button { job.stop() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Stop").accessibilityLabel("Stop: \(job.title)")
        }
    }
}
