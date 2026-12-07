// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
@testable import InstallerKit
import Testing

private final class Store: PreferenceStore {
    var values: [String: Any] = [:]
    init(_ v: [String: Any] = [:]) { values = v }
    func value(_ key: String) -> Any? { values[key] }
    func set(_ key: String, _ value: Any?) { values[key] = value }
}

@Suite struct FinderTweaksTests {
    /// Every way Finder's setting can start out: missing, set either way, and the odd forms `defaults` can write.
    static let starts: [Any?] = [nil, true, false, 0, 1, "YES", "no", "garbage"]

    @Test(arguments: FinderTweak.allCases) func onThenOffPutsBackWhatWasThere(_ t: FinderTweak) {
        for start in Self.starts {
            let finder = Store(start.map { [t.rawValue: $0] } ?? [:]), tweaks = FinderTweaks(finder: finder, memory: Store())
            let wasOn = tweaks.isOn(t)
            tweaks.turnOn(t); #expect(tweaks.isOn(t))
            tweaks.turnOn(t); #expect(tweaks.isOn(t))
            tweaks.turnOff(t); #expect(!tweaks.isOn(t))
            let after = finder.values[t.rawValue]
            if wasOn {
                // The person had it on already, so there was nothing of theirs to keep: Finder's standard.
                #expect(after == nil)
            } else if let start {
                #expect("\(after ?? "missing")" == "\(start)")
            } else {
                #expect(after == nil)
            }
            #expect(!tweaks.madeByUs(t))
        }
    }

    @Test func standardsMatchFinder() {
        let tweaks = FinderTweaks(finder: Store(), memory: Store())
        #expect(!tweaks.isOn(.quittable) && !tweaks.isOn(.desktop))
        let finder = Store(); FinderTweaks(finder: finder, memory: Store()).turnOn(.desktop)
        #expect(finder.values["CreateDesktop"] as? Bool == false)
    }

    @Test func survivesARestartOfThisApp() {
        let finder = Store(["QuitMenuItem": "no"]), memory = Store()
        FinderTweaks(finder: finder, memory: memory).turnOn(.quittable)
        // Turned on again later, for example by hand: the first value is kept.
        finder.values["QuitMenuItem"] = false
        FinderTweaks(finder: finder, memory: memory).turnOn(.quittable)
        FinderTweaks(finder: finder, memory: memory).turnOff(.quittable)
        #expect(finder.values["QuitMenuItem"] as? String == "no")
    }
}
