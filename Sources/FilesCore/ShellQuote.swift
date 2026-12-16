// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)

/// Paths written so they paste into zsh or bash as they are.
public enum ShellQuote {
    /// Characters no shell reads as special anywhere in a word.
    private static let plain = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+,:@%")

    /// The word as is when nothing in it is special, otherwise in single quotes.
    public static func word(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy(plain.contains) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Several paths as arguments to one command: `cp <paste> dest`.
    public static func line(_ paths: [String]) -> String { paths.map(word).joined(separator: " ") }
}
