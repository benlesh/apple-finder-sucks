// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesLogic
import UniformTypeIdentifiers

/// Changes Mac settings, and checks each one afterwards, because these calls can report success and do nothing.
/// The app lists the ones it needs in its Info.plist. docs/installer.md says what has to be true before adding one.
public enum MacSettings {
    public static let key = "InstallerSettings"

    /// The settings this app needs that aren't set yet.
    public static func needed(by app: URL) -> [InstallerSetting] {
        (AppCopy.info(app)[key] as? [String] ?? []).compactMap(InstallerSetting.init).filter { !isSet($0, app) }
    }

    static func isSet(_ s: InstallerSetting, _ app: URL) -> Bool {
        guard let id = AppCopy.info(app)["CFBundleIdentifier"] as? String else { return false }
        switch s {
        case .showInFinder: return CFPreferencesCopyValue("NSFileViewer" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == id
        case .drives: return NSWorkspace.shared.urlForApplication(toOpen: .volume).map { AppCopy.info($0)["CFBundleIdentifier"] as? String == id } ?? false
        }
    }

    public static func set(_ s: InstallerSetting, for app: URL) async throws {
        switch s {
        case .showInFinder:
            guard let id = AppCopy.info(app)["CFBundleIdentifier"] as? String else { break }
            CFPreferencesSetValue("NSFileViewer" as CFString, id as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        case .drives:
            try? await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .volume)
        }
        // A change can show up a moment later.
        for _ in 0..<10 { if isSet(s, app) { return }; try await Task.sleep(for: .milliseconds(300)) }
        throw Trouble("That didn\u{2019}t stick. Try again, or skip it.")
    }
}
