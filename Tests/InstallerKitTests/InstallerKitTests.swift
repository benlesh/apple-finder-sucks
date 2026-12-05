// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
@testable import InstallerKit
import Testing

/// Everything here happens in a temporary folder.
@Suite final class InstallerKitTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("installer-tests-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: dir) }

    /// A tiny signed app.
    private func app(_ place: String, id: String = "test.silly", text: String, extra: [String: Any] = [:]) throws -> URL {
        let a = dir.appendingPathComponent(place).appendingPathComponent("Silly.app"), mac = a.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: mac.appendingPathComponent("Silly"))
        let info = extra.merging(["CFBundleIdentifier": id, "CFBundleExecutable": "Silly", "CFBundlePackageType": "APPL", "Note": text]) { $1 }
        try (info as NSDictionary).write(to: a.appendingPathComponent("Contents/Info.plist"))
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); p.arguments = ["--force", "--sign", "-", a.path]; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); #expect(p.terminationStatus == 0)
        return a
    }
    private func note(_ a: URL) -> String? { AppCopy.info(a)["Note"] as? String }

    @Test func installsAndRemovesTheDownloadMark() async throws {
        let new = try app("download", text: "new"), mark = "0181;0;Safari;"
        for f in [new, new.appendingPathComponent("Contents/MacOS/Silly")] { #expect(setxattr(f.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0) }
        let at = try await AppCopy(of: new, into: [dir.appendingPathComponent("Applications")]).install()
        #expect(note(at) == "new")
        for f in [at, at.appendingPathComponent("Contents/MacOS/Silly")] { #expect(getxattr(f.path, "com.apple.quarantine", nil, 0, 0, 0) == -1) }
    }

    @Test func replacesAnOlderCopy() async throws {
        let old = try app("Applications", text: "old"), new = try app("download", text: "new")
        try Data().write(to: old.appendingPathComponent("Contents/leftover"))
        let at = try await AppCopy(of: new, into: [dir.appendingPathComponent("Applications")]).install()
        #expect(note(at) == "new" && !FileManager.default.fileExists(atPath: at.appendingPathComponent("Contents/leftover").path))
    }

    @Test func neverPutsAnOlderVersionOverANewerOne() async throws {
        let newer = try app("Applications", text: "newer", extra: ["CFBundleShortVersionString": "2.0.0"])
        let older = try app("download", text: "older", extra: ["CFBundleShortVersionString": "1.9.9"])
        await #expect(throws: Trouble.self) { try await AppCopy(of: older, into: [self.dir.appendingPathComponent("Applications")]).install() }
        #expect(note(newer) == "newer")
    }

    @Test func leavesSomeoneElsesAppAlone() async throws {
        let other = try app("Applications", id: "someone.else", text: "other"), new = try app("download", text: "new")
        await #expect(throws: Trouble.self) { try await AppCopy(of: new, into: [self.dir.appendingPathComponent("Applications")]).install() }
        #expect(note(other) == "other")
    }

    @Test func aDamagedCopyDoesNotReplaceAGoodOne() async throws {
        let old = try app("Applications", text: "old"), new = try app("download", text: "new")
        try (["CFBundleIdentifier": "test.silly", "CFBundleExecutable": "Silly", "Note": "changed"] as NSDictionary).write(to: new.appendingPathComponent("Contents/Info.plist"))
        await #expect(throws: Trouble.self) { try await AppCopy(of: new, into: [self.dir.appendingPathComponent("Applications")]).install() }
        #expect(note(old) == "old")
    }

    @Test func usesTheNextFolderWhenTheFirstIsLocked() async throws {
        let locked = dir.appendingPathComponent("Locked"); try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        let at = try await AppCopy(of: try app("download", text: "new"), into: [locked, dir.appendingPathComponent("Mine")]).install()
        #expect(at.deletingLastPathComponent().lastPathComponent == "Mine")
    }

    @Test func findsItself() throws {
        let a = try app("here", text: ""), f = try #require(ThisCopy.find(a, zipName: "Silly.zip"))
        #expect(f.app.resolvingSymlinksInPath() == a.resolvingSymlinksInPath() && f.zip?.lastPathComponent == "Silly.zip")
    }

    @Test func installsItselfUnlessItIsInApplications() throws {
        #expect(ThisCopy.shouldInstall(try app("Downloads", text: "")))
        #expect(ThisCopy.shouldInstall(try app("My Applications", text: "")))
        #expect(!ThisCopy.shouldInstall(try app("Applications", text: "")))
        #expect(!ThisCopy.shouldInstall(try app("Applications/Tools", text: "")))
        // Run straight from the compiler's folder, it isn't an app yet.
        #expect(!ThisCopy.shouldInstall(dir.appendingPathComponent("debug")))
        let built = try app("project/build", text: "")
        #expect(ThisCopy.shouldInstall(built))
        try Data().write(to: dir.appendingPathComponent("project/Package.swift"))
        #expect(!ThisCopy.shouldInstall(built))
    }

    @Test func knowsWhereMacOSWillAsk() {
        func ask(_ p: String) -> String? { ThisCopy(app: URL(fileURLWithPath: p), zipName: nil).guardedFolder(home: URL(fileURLWithPath: "/Users/x")) }
        #expect(ask("/Users/x/Downloads/a.app") == "Downloads" && ask("/Users/x/Desktop/b/a.app") == "Desktop")
        #expect(ask("/Users/x/a.app") == nil && ask("/Users/x/Downloads2/a.app") == nil)
    }

    @Test func onlyAsksForSettingsTheAppLists() throws {
        #expect(MacSettings.needed(by: try app("plain", text: "")) == [])
        #expect(MacSettings.needed(by: try app("wants", text: "", extra: [MacSettings.key: ["showInFinder", "nonsense", "drives"]])) == [.showInFinder, .drives])
    }
}
