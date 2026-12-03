// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A coding assistant that runs in a terminal. The app only offers the ones that are installed.
public enum CommandLineTool: String, CaseIterable, Sendable {
    case claude, codex
    public var title: String { switch self { case .claude: "Claude"; case .codex: "Codex" } }

    /// Where installers put commands. Apps opened from the Dock don't get the PATH a terminal has, so looking there is not enough.
    public static func searchFolders(home: String, path: String) -> [String] {
        let node = home + "/.nvm/versions/node"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: node)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return [".local/bin", ".claude/local", ".npm-global/bin", ".bun/bin", ".volta/bin"].map { home + "/" + $0 }
            + ["/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init) + versions.map { "\(node)/\($0)/bin" }
    }

    /// The full path of the command, or nil when it is not installed.
    public func find(in folders: [String]) -> String? {
        folders.lazy.map { $0 + "/" + rawValue }.first { p in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: p, isDirectory: &folder) && !folder.boolValue && FileManager.default.isExecutableFile(atPath: p)
        }
    }

    /// A script that removes itself, goes to the folder, and becomes the command.
    public static func script(command: String, folder: String) -> String {
        "#!/bin/zsh -f\nrm -f -- \"$0\"\ncd -- \(quoted(folder)) || exit 1\nclear\nexec \(quoted(command))\n"
    }
    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
