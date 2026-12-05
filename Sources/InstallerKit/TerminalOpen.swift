// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Makes `open <folder>` in a terminal open this app, with one line in the shell's settings file that loads scripts/open.sh from the app.
/// The file is the truth about whether it is on, because people edit it themselves.
public struct TerminalOpen: Sendable {
    public let app: URL, file: URL
    static let note = "# Apple Finder Sucks: `open <folder>` opens the folder there. You can turn this off in its Settings."
    private static let script = "/Contents/Resources/open.sh"

    /// nil for shells this doesn't know.
    public init?(app: URL, shell: String, home: URL, zshFolder: URL? = nil) {
        self.app = app
        switch (shell as NSString).lastPathComponent {
        case "zsh": file = (zshFolder ?? home).appendingPathComponent(".zshrc")
        case "bash":
            // Terminal windows read only the first one there is, so making a new one would turn off the others.
            let names = [".bash_profile", ".bash_login", ".profile"].map(home.appendingPathComponent)
            file = names.first { FileManager.default.fileExists(atPath: $0.path) } ?? names[0]
        default: return nil
        }
    }

    /// Any settings file a shell like zsh or bash reads.
    public init(app: URL, file: URL) { self.app = app; self.file = file }

    /// The files the person can choose from: zsh's, the one bash reads in a new Terminal window, and ~/.bashrc.
    /// Asks zsh where its settings are, because ~/.zshenv can move them. Not for the main thread.
    public static func choices(app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [TerminalOpen] {
        let zsh = FileManager.default.isExecutableFile(atPath: "/bin/zsh") ? zshFolder("/bin/zsh") : nil
        let files = [(zsh ?? home).appendingPathComponent(".zshrc")]
            + [TerminalOpen(app: app, shell: "bash", home: home)?.file, home.appendingPathComponent(".bashrc")].compactMap { $0 }
        var seen = Set<String>()
        return files.filter { seen.insert($0.path).inserted }.map { TerminalOpen(app: app, file: $0) }
    }
    /// The shell the person's account starts, such as /bin/zsh.
    public static var loginShell: String? { getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) } }
    /// Whether this shell reads the file.
    public func isFor(shell: String) -> Bool {
        let n = file.lastPathComponent
        return (shell as NSString).lastPathComponent == "zsh" ? n == ".zshrc" : (shell as NSString).lastPathComponent == "bash" && n != ".zshrc"
    }
    public var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
    /// The path, with ~ for the home folder.
    public func label(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        file.path.hasPrefix(home.path + "/") ? "~" + file.path.dropFirst(home.path.count) : file.path
    }

    /// For the person using this Mac. Asks zsh where its settings are, because ~/.zshenv can move them. Not for the main thread.
    public static func forThisMac(app: URL) -> TerminalOpen? {
        guard let user = getpwuid(getuid()), let s = user.pointee.pw_shell else { return nil }
        let shell = String(cString: s), home = FileManager.default.homeDirectoryForCurrentUser
        return TerminalOpen(app: app, shell: shell, home: home, zshFolder: shell.hasSuffix("/zsh") ? zshFolder(shell) : nil)
    }
    private static func zshFolder(_ shell: String) -> URL? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: shell); p.arguments = ["-c", "print -r -- \"AFS:$ZDOTDIR\""]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        // Someone's own settings could wait forever.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { p.terminate() } }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix("AFS:/") }) else { return nil }
        return URL(fileURLWithPath: String(line.dropFirst(4)), isDirectory: true)
    }

    /// Only an app that stays where it is may be named in the settings. Not a build, a download or a test.
    public static func isInstalled(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        ["/Applications/", home.path + "/Applications/"].contains { app.path.hasPrefix($0) }
    }

    /// Says nothing when the app is gone.
    var line: String {
        let s = "'" + (app.path + Self.script).replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "[ ! -f \(s) ] || . \(s)"
    }
    public var isOn: Bool { (try? lines())?.contains(where: Self.isOurs) ?? false }

    public func turnOn() throws {
        let now = try lines()
        if now.contains(Data(line.utf8)) { return }
        // An older line can name a place the app was moved from.
        if now.contains(where: Self.isOurs) { try turnOff() }
        let old = try read()
        let gap = old.isEmpty ? "" : old.last == UInt8(ascii: "\n") ? "\n" : "\n\n"
        try write(old + Data("\(gap)\(Self.note)\n\(line)\n".utf8))
    }

    public func turnOff() throws {
        var kept: [Data] = []
        for l in try lines() {
            guard Self.isOurs(l) else { kept.append(l); continue }
            if kept.last == Data(Self.note.utf8) {
                kept.removeLast()
                if kept.last?.isEmpty == true { kept.removeLast() }
            }
        }
        let new = Data(kept.joined(separator: [UInt8(ascii: "\n")]))
        if try new != read() { try write(new) }
    }

    private static func isOurs(_ l: Data) -> Bool {
        let s = String(decoding: l, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return !s.hasPrefix("#") && s.contains("Apple Finder Sucks.app" + script)
    }
    // Bytes, not text, so whatever else is in the file comes back exactly as it was.
    private func lines() throws -> [Data] { try read().split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) } }
    private func read() throws -> Data {
        guard FileManager.default.fileExists(atPath: file.path) else { return Data() }
        do { return try Data(contentsOf: file) } catch { throw Trouble("I couldn\u{2019}t read \(file.path).") }
    }
    /// Keeps the file's permissions, and the link if it is one, as it is for people who keep their settings in a repository.
    /// Written in full beside it and then swapped in, so a full disk or a crash never leaves half of someone's settings.
    private func write(_ d: Data) throws {
        let target = file.resolvingSymlinksInPath(), fm = FileManager.default
        do {
            let mode = try? fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
            // Swapping would get around a file the person made read-only.
            if fm.fileExists(atPath: target.path), !fm.isWritableFile(atPath: target.path) { throw CocoaError(.fileWriteNoPermission) }
            try d.write(to: target, options: .atomic)
            if let mode { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
        } catch { throw Trouble("I couldn\u{2019}t change \(file.path).") }
    }
}

