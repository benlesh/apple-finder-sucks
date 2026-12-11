// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

enum AppInfo {
    /// Also set in scripts/build-app.sh, for the Dock and the app bundle.
    static let name = "Apple Finder Sucks"
    /// The attribution from Exhibit B of the LICENSE. Keep the two the same.
    static let credit = "Created by Ben Lesh"
    static let email = "ben@benlesh.com"
    /// Follows the credit in the About window. Not part of the license's attribution, which is limited to 10 words.
    static let reason = "out of frustration with Apple Finder (which sucks)"
    static let copyright = "Copyright (c) 2026 Ben Lesh <ben@benlesh.com>"
    /// The only place the version is set. scripts/build-app.sh and scripts/release.sh read it from this line.
    static let version = "0.7.1"
    /// The bundle identifier before December 2026. Copies with it can't update to newer versions; they are reinstalled once.
    static let oldIdentifier = "dev.local.apple-finder-sucks"
    /// The Apple Developer team that signs releases (10 characters, shown as "Team ID" on developer.apple.com/account).
    /// nil until the first signed release. Once set, every copy built from here, signed or not, only installs updates
    /// signed with a Developer ID from this team, and scripts/release.sh refuses to publish a release that isn't.
    static let developerTeam: String? = nil
    /// Where updates come from.
    static let repository = "benlesh/apple-finder-sucks"
    /// The copy in the app bundle, or the standard text online when run outside it.
    static var license: URL { Bundle.main.url(forResource: "LICENSE", withExtension: "txt") ?? URL(string: "https://opensource.org/license/cpal-1-0")! }
}
