// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// The `finder-sucks` command: a link in a folder on the PATH to the script inside the app (scripts/finder-sucks.sh).
/// A link rather than a copy, so it follows the app when it updates and does nothing when the app is deleted.
/// Only a link into a copy of this app is ever replaced or removed. Anything else with the name is someone else's and stays.
public struct TerminalCommand: Sendable {
    public static let name = "finder-sucks"
    static let script = "/Contents/Resources/finder-sucks"
    /// On the PATH of every terminal on a Mac (/etc/paths). It belongs to the system unless Homebrew for Intel took it over.
    public static let standardFolder = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
    public let app: URL, folder: URL
    public init(app: URL, folder: URL = standardFolder) { self.app = app; self.folder = folder }

    public var link: URL { folder.appendingPathComponent(Self.name) }
    /// The script inside the app that the link points to.
    public var target: String { app.path + Self.script }

    public enum State: Equatable, Sendable {
        /// Nothing has the name.
        case missing
        /// A link to this copy.
        case installed
        /// A link to another copy of the app, or to one that was moved or deleted, at this path. Installing points it here.
        case otherCopy(app: String)
        /// Something that isn't from this app. Never touched.
        case taken
    }

    /// Reads the link itself, never what it points to, so a dead link still counts.
    public var state: State {
        var s = stat()
        guard lstat(link.path, &s) == 0 else { return .missing }
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return .taken }
        if dest == target { return .installed }
        return Self.isOurs(dest) ? .otherCopy(app: String(dest.dropLast(Self.script.count))) : .taken
    }
    static func isOurs(_ dest: String) -> Bool { dest.hasPrefix("/") && dest.hasSuffix("/Apple Finder Sucks.app" + script) }

    /// Whether macOS has to ask for an administrator's password to change the folder.
    public var needsPassword: Bool {
        var f = folder
        while !FileManager.default.fileExists(atPath: f.path), f.path != "/" { f.deleteLastPathComponent() }
        return !FileManager.default.isWritableFile(atPath: f.path)
    }

    /// Only where the folder is the person's own. Otherwise see `shellCommand`.
    public func install() throws {
        let fm = FileManager.default
        switch state {
        case .installed: return
        case .taken: throw Self.takenTrouble(link)
        case .otherCopy: do { try fm.removeItem(at: link) } catch { throw Trouble("I couldn\u{2019}t replace \(link.path).") }
        case .missing: break
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
        } catch { throw Trouble("I couldn\u{2019}t make \(link.path).") }
    }

    /// Removes the link to this app or another copy of it, and nothing else.
    public func remove() throws {
        switch state {
        case .missing: return
        case .taken: throw Self.takenTrouble(link)
        case .installed, .otherCopy: do { try FileManager.default.removeItem(at: link) } catch { throw Trouble("I couldn\u{2019}t remove \(link.path).") }
        }
    }
    static func takenTrouble(_ link: URL) -> Trouble { Trouble("\(link.path) is not from this app, so I left it alone.") }

    /// The same as `install` or `remove`, as one command for an administrator to run. It looks again before it changes anything,
    /// so something that turned up in the meantime is still left alone, and then exits with `takenStatus`.
    public func shellCommand(install: Bool) -> String {
        let l = Self.quoted(link.path)
        let check = "if [ -L \(l) ]; then case \"$(/usr/bin/readlink \(l))\" in /*\(Self.quoted("/Apple Finder Sucks.app" + Self.script))) ;; *) exit \(Self.takenStatus);; esac; elif [ -e \(l) ]; then exit \(Self.takenStatus); fi"
        let change = install
            ? "/bin/mkdir -p \(Self.quoted(folder.path)) && /bin/rm -f \(l) && /bin/ln -s \(Self.quoted(target)) \(l)"
            : "/bin/rm -f \(l)"
        return check + "; " + change
    }
    public static let takenStatus: Int32 = 3
    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    public struct Cancelled: Error {}
    /// Runs a command as an administrator. macOS asks for the password in its own window, which shows `reason`.
    /// Throws `Cancelled` when the person clicks Cancel. Waits for them, so not for the main thread.
    public static func runAsAdministrator(_ command: String, reason: String) throws {
        let p = Process(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // As arguments, so nothing in them is read as AppleScript.
        p.arguments = ["-e", "on run argv", "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges", "-e", "end run", command, reason]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = err
        do { try p.run() } catch { throw Trouble("I couldn\u{2019}t ask macOS for permission.") }
        let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus != 0 else { return }
        // AppleScript's number for "User canceled."
        if text.contains("(-128)") { throw Cancelled() }
        throw Trouble("macOS said: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    /// Installs or removes, asking for a password only when the folder needs one. Not for the main thread.
    public func set(_ on: Bool, reason: String) throws {
        if !needsPassword { return try on ? install() : remove() }
        if state == .taken { throw Self.takenTrouble(link) }
        if (on && state == .installed) || (!on && state == .missing) { return }
        try Self.runAsAdministrator(shellCommand(install: on), reason: reason)
        if state == .taken { throw Self.takenTrouble(link) }
    }
}
