// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Finder settings this app can change to get Finder out of the way. Each is one of Finder's own hidden settings,
/// the same ones `defaults write com.apple.finder …` changes, and each is put back exactly as it was.
/// Nothing here needs System Integrity Protection turned off. Finder's Dock icon can't be removed without that, so it stays.
public enum FinderTweak: String, CaseIterable, Sendable {
    /// Finder accepts Quit, and gets a Quit Finder menu item. Off when missing.
    case quittable = "QuitMenuItem"
    /// Finder draws the icons on the desktop. On when missing, so "changed" is false.
    case desktop = "CreateDesktop"

    /// The value this app writes.
    public var changed: Bool { self == .quittable }
    /// Finder's value when the setting is missing.
    var standard: Bool { !changed }
}

/// Where the settings live. A dictionary in the tests.
public protocol PreferenceStore: AnyObject {
    func value(_ key: String) -> Any?
    /// nil removes the key.
    func set(_ key: String, _ value: Any?)
}

/// Finder's own settings, com.apple.finder. Finder reads them when it starts.
public final class FinderPreferences: PreferenceStore {
    public static let domain = "com.apple.finder"
    public init() {}
    public func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, Self.domain as CFString) }
    public func set(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value.map { $0 as AnyObject }, Self.domain as CFString)
        CFPreferencesAppSynchronize(Self.domain as CFString)
    }
}

/// This app's own settings, where the values Finder had before are kept.
public final class DefaultsStore: PreferenceStore {
    let defaults: UserDefaults
    public init(_ d: UserDefaults = .standard) { defaults = d }
    public func value(_ key: String) -> Any? { defaults.object(forKey: key) }
    public func set(_ key: String, _ value: Any?) { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } }
}

public struct FinderTweaks {
    let finder: any PreferenceStore, memory: any PreferenceStore
    public init(finder: any PreferenceStore = FinderPreferences(), memory: any PreferenceStore = DefaultsStore()) { self.finder = finder; self.memory = memory }

    private func memoryKey(_ t: FinderTweak) -> String { "finderTweak.before.\(t.rawValue)" }

    public func isOn(_ t: FinderTweak) -> Bool { (Self.bool(finder.value(t.rawValue)) ?? t.standard) == t.changed }
    /// True when this app made the change, so turning it off has something to put back.
    public func madeByUs(_ t: FinderTweak) -> Bool { memory.value(memoryKey(t)) != nil }

    /// Remembers what Finder had, the first time only, then changes it.
    public func turnOn(_ t: FinderTweak) {
        guard !isOn(t) else { return }
        if !madeByUs(t) { memory.set(memoryKey(t), finder.value(t.rawValue).map { ["value": $0] } ?? [String: Any]()) }
        finder.set(t.rawValue, t.changed)
    }

    /// Puts back what Finder had before this app changed it. A setting the person had made by hand is set to Finder's standard.
    public func turnOff(_ t: FinderTweak) {
        let before = (memory.value(memoryKey(t)) as? [String: Any])?["value"]
        if let before, Self.bool(before) != t.changed { finder.set(t.rawValue, before) } else { finder.set(t.rawValue, nil) }
        memory.set(memoryKey(t), nil)
    }

    /// Reads a setting the way Finder does: `defaults write -bool`, `-int` and `-string YES` all count.
    static func bool(_ v: Any?) -> Bool? {
        switch v {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        case let s as String:
            switch s.lowercased() { case "1", "yes", "true": return true; case "0", "no", "false": return false; default: return nil }
        default: return nil
        }
    }
}
