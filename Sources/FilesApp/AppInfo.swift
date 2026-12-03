// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

enum AppInfo {
    /// Also set in scripts/build-app.sh, for the Dock and the app bundle.
    static let name = "Apple Finder Sucks"
    /// The attribution from Exhibit B of the LICENSE. Keep the two the same.
    static let credit = "Created by Ben Lesh"
    static let copyright = "Copyright (c) 2026 Ben Lesh <ben@benlesh.com>"
    /// Missing when run outside the app bundle.
    static var version: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }
    /// The copy in the app bundle, or the standard text online when run outside it.
    static var license: URL { Bundle.main.url(forResource: "LICENSE", withExtension: "txt") ?? URL(string: "https://opensource.org/license/cpal-1-0")! }
}
