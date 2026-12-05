// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
@testable import InstallerKit
import Testing

/// In a temporary folder that stands in for /usr/local/bin, with a fake app beside it.
@Suite final class TerminalCommandTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("command-tests-\(UUID().uuidString)")
    var bin: URL { root.appendingPathComponent("bin") }
    var app: URL { root.appendingPathComponent("it's here/Apple Finder Sucks.app") }
    init() throws {
        let res = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: res, withIntermediateDirectories: true)
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/finder-sucks.sh").standardizedFileURL
        try FileManager.default.copyItem(at: script, to: res.appendingPathComponent("finder-sucks"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: res.appendingPathComponent("finder-sucks").path)
        let plist = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>9.8.7</string></dict></plist>"
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    private var command: TerminalCommand { TerminalCommand(app: app, folder: bin) }
    private func link(to dest: String) throws {
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: command.link.path, withDestinationPath: dest)
    }

    @Test func installsAndRemoves() throws {
        let c = command
        #expect(c.state == .missing && !c.needsPassword)
        try c.remove(); #expect(c.state == .missing)
        // Makes the folder when there is none.
        try c.install(); #expect(c.state == .installed)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: c.link.path) == c.target)
        try c.install(); #expect(c.state == .installed)
        try c.remove(); #expect(c.state == .missing)
        #expect(FileManager.default.fileExists(atPath: c.target))
    }
    @Test func replacesALinkToAnotherCopy() throws {
        // Also one whose app is gone.
        try link(to: "/Volumes/Old/Apple Finder Sucks.app/Contents/Resources/finder-sucks")
        #expect(command.state == .otherCopy(app: "/Volumes/Old/Apple Finder Sucks.app"))
        try command.install(); #expect(command.state == .installed)
    }
    @Test func leavesEverythingElseAlone() throws {
        for dest in ["/usr/bin/true", "Apple Finder Sucks.app/Contents/Resources/finder-sucks", "/x/Apple Finder Sucks.app/Contents/Resources/finder-sucks-other"] {
            try link(to: dest)
            #expect(command.state == .taken, "\(dest)")
            #expect(throws: Trouble.self) { try self.command.install() }
            #expect(throws: Trouble.self) { try self.command.remove() }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: command.link.path) == dest)
            try FileManager.default.removeItem(at: command.link)
        }
        try Data("mine".utf8).write(to: command.link)
        #expect(command.state == .taken)
        #expect(throws: Trouble.self) { try self.command.install() }
        #expect(try Data(contentsOf: command.link) == Data("mine".utf8))
    }

    /// The administrator's version, run here without a password because the folder is ours.
    private func sh(_ cmd: String) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", cmd]
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }
    @Test func shellCommandDoesTheSame() throws {
        let c = command
        #expect(try sh(c.shellCommand(install: true)) == 0); #expect(c.state == .installed)
        #expect(try sh(c.shellCommand(install: true)) == 0); #expect(c.state == .installed)
        #expect(try sh(c.shellCommand(install: false)) == 0); #expect(c.state == .missing)
        try link(to: "/x/Apple Finder Sucks.app/Contents/Resources/finder-sucks")
        #expect(try sh(c.shellCommand(install: true)) == 0); #expect(c.state == .installed)
        try FileManager.default.removeItem(at: c.link)
        let makers: [() throws -> Void] = [{ try self.link(to: "/usr/bin/true") }, { try Data("mine".utf8).write(to: c.link) }]
        for make in makers {
            try make()
            #expect(try sh(c.shellCommand(install: true)) == TerminalCommand.takenStatus)
            #expect(try sh(c.shellCommand(install: false)) == TerminalCommand.takenStatus)
            #expect(c.state == .taken)
            try FileManager.default.removeItem(at: c.link)
        }
    }

    /// Run through the link, as a terminal would.
    private func run(_ args: [String], in folder: URL? = nil) throws -> (Int32, String) {
        let p = Process(), out = Pipe()
        p.executableURL = command.link; p.arguments = args
        if let folder { p.currentDirectoryURL = folder }
        p.standardOutput = out; p.standardError = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit(); return (p.terminationStatus, text)
    }
    @Test func theCommandFindsTheAppThroughTheLink() throws {
        try command.install()
        let (s1, help) = try run(["--help"]); #expect(s1 == 0 && help.contains("usage: finder-sucks"), "\(help)")
        let (s2, version) = try run(["--version"]); #expect(s2 == 0 && version.contains("9.8.7"), "\(version)")
        let (s3, missing) = try run(["no such thing"], in: root); #expect(s3 == 1 && missing.contains("no such thing"), "\(missing)")
        let (s4, option) = try run(["-x"]); #expect(s4 == 2 && option.contains("unknown option"), "\(option)")
    }
    @Test func aCopyOutsideAnAppSaysSo() throws {
        try link(to: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/finder-sucks.sh").standardizedFileURL.path)
        let (s, text) = try run(["."]); #expect(s == 1 && text.contains("can't find"), "\(text)")
    }
}
