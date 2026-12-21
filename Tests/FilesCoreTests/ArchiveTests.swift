// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// Names, and what the tool says. No files.
@Suite struct ArchiveNames {
    @Test func splitting() {
        #expect(Archive.split("a.zip") == ("a", ".zip"))
        #expect(Archive.split("my.photos.tar.gz") == ("my.photos", ".tar.gz"))
        #expect(Archive.split("notes.txt.gz") == ("notes.txt", ".gz"))
        #expect(Archive.split(".env") == (".env", "") && Archive.split("Makefile") == ("Makefile", ""))
        #expect(Archive.isSingleFile("notes.txt.gz") && !Archive.isSingleFile("a.TAR.GZ") && !Archive.isSingleFile("a.tgz"))
    }
    @Test func whatCanBeExtracted() {
        func can(_ n: String, folder: Bool = false) -> Bool { Archive.canExtract(FileItem(path: "/" + n, isDirectory: folder, size: 1, modified: .now)) }
        for n in ["a.zip", "a.RAR", "a.7z", "a.tar", "a.tar.gz", "a.tgz", "a.tar.xz", "a.txt.bz2", "a.cab"] { #expect(can(n), "\(n)") }
        for n in ["a.txt", "a.dmg", "a.docx", "a.jar", "zip"] { #expect(!can(n), "\(n)") }
        #expect(!can("a.zip", folder: true))
        for e in Archive.extensions { #expect(FileKind.from(extension: e) == .archive, "\(e)") }
    }
    @Test func newNames() {
        #expect(Archive.name(for: ["/a/notes.txt"], as: .zip) == "notes.txt.zip")
        #expect(Archive.name(for: ["/a/b", "/a/c"], as: .tarGzip) == "Archive.tar.gz")
    }
    @Test func layout() {
        func layout(_ p: [String]) -> String { let l = Archive.layout(p); return l.folder + " " + l.inside.joined(separator: ",") }
        #expect(layout(["/a/x", "/a/y"]) == "/a x,y")
        #expect(layout(["/a/b/x", "/a/c/x"]) == "/a b/x,c/x", "same names from different folders stay apart")
        #expect(layout(["/a/b", "/a/b/x", "/a/bc"]) == "/a b,bc", "nothing is put in twice")
        #expect(layout(["/x", "/a/y"]) == "/ a/y,x")
    }
    @Test func pieces() {
        let there: (String) -> Bool = { ["old.r00", "big.z01"].contains($0) }
        for n in ["film.part1.rar", "film.part02.RAR", "old.rar", "big.zip"] { #expect(Archive.isPiece(n, exists: there), "\(n)") }
        for n in ["film.rar", "part1.rar", "small.zip", "a.part1.zip"] { #expect(!Archive.isPiece(n, exists: there), "\(n)") }
    }
    /// The lines are what bsdtar 3.5.3 on macOS 26 wrote.
    @Test func listening() {
        var o = ArchiveOutput()
        o.hear(Data("Enter pass".utf8)); #expect(o.prompts == 0)
        o.hear(Data("phrase:".utf8)); #expect(o.prompts == 1)
        o.hear(Data("In: 212541440 bytes, compression 0%;  Out: 2 files, 212541440 bytes\nCurrent: ./big.bin (629145600 bytes)\n".utf8)); #expect(o.bytes == 212_541_440)
        o.hear(Data("In: 2 files, 77594759 bytes; Out: 1 bytes, compression 0%\n".utf8)); #expect(o.bytes == 77_594_759 && o.errors.isEmpty)
        o.hear(Data("Enter passphrase:Enter passphrase:./two.txt: Incorrect passphrase: Unknown error: -1\nbsdtar: Error exit delayed from previous errors.".utf8)); o.finish()
        #expect(o.prompts == 3 && o.reason == "./two.txt: Incorrect passphrase.", "\(o.reason)")
        var locked = ArchiveOutput(); locked.hear(Data("bsdtar: The archive header is encrypted, but currently not supported\n".utf8))
        #expect(locked.problem(extracting: "a.7z") == .lockedFormat("a.7z"))
        var unsure = ArchiveOutput(); unsure.hear(Data("Enter passphrase:a.txt: ZIP bad CRC: Unknown error: -1\n".utf8))
        #expect(unsure.problem(extracting: "a.zip") == .damaged("a.zip", reason: "a.txt: ZIP bad CRC. The password can also be wrong."))
    }
}

/// Real archives, made and extracted with the Mac's own tool in a throwaway folder.
@Suite final class ArchiveFiles {
    let root: String, disk: DiskFileSource, fm = FileManager.default
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        root = String(cString: p) + "/archive-tests-" + UUID().uuidString
        for d in ["/in/docs/deep", "/out"] { try fm.createDirectory(atPath: root + d, withIntermediateDirectories: true) }
        disk = DiskFileSource(home: root, watching: root)
        for (n, s) in [("@odd", "at"), ("-C", "dash"), ("caf\u{E9}.txt", "accent"), ("docs/a.txt", "a"), ("docs/deep/.hidden", "h"), ("docs/.DS_Store", "junk")] { try write("in/" + n, s) }
        try fm.createSymbolicLink(atPath: root + "/in/docs/link", withDestinationPath: "a.txt")
    }
    deinit { try? fm.removeItem(atPath: root) }
    private func write(_ p: String, _ s: String) throws { try s.write(toFile: root + "/" + p, atomically: false, encoding: .utf8) }
    private func read(_ p: String) -> String? { try? String(contentsOfFile: root + "/" + p, encoding: .utf8) }
    private func names(_ p: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: root + p)) ?? []).sorted() }
    private func extract(_ p: String, _ password: String? = nil) async throws -> String { String(try await disk.extract(root + p, password: password) { _ in }.dropFirst(root.count)) }
    @discardableResult private func sh(_ tool: String, _ args: String...) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.currentDirectoryURL = URL(fileURLWithPath: root + "/in"); p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    @Test(arguments: ArchiveFormat.allCases) func thereAndBack(_ f: ArchiveFormat) async throws {
        let made = try await disk.compress(["@odd", "-C", "caf\u{E9}.txt", "docs"].map { root + "/in/" + $0 }, in: root + "/out", as: f) { _ in }
        #expect(made == root + "/out/Archive.\(f.fileExtension)")
        #expect(try await extract("/out/Archive.\(f.fileExtension)") == "/out/Archive")
        #expect(names("/out/Archive").map(\.precomposedStringWithCanonicalMapping) == ["-C", "@odd", "caf\u{E9}.txt", "docs"])
        #expect(read("out/Archive/docs/a.txt") == "a" && read("out/Archive/docs/deep/.hidden") == "h" && read("out/Archive/-C") == "dash")
        #expect(try fm.destinationOfSymbolicLink(atPath: root + "/out/Archive/docs/link") == "a.txt")
        #expect(names("/out/Archive/docs") == ["a.txt", "deep", "link"], "no .DS_Store")
        #expect(names("/out") == ["Archive", "Archive.\(f.fileExtension)"], "no leftovers")
        #expect(read("in/docs/a.txt") == "a", "the originals stay")
    }
    @Test func oneItemComesOutAsItselfAndNothingIsReplaced() async throws {
        let zip = try await disk.compress([root + "/in/docs"], in: root + "/in", as: .zip) { _ in }
        #expect(zip == root + "/in/docs.zip")
        try write("in/docs/a.txt", "newer")
        #expect(try await extract("/in/docs.zip") == "/in/docs 2")
        #expect(read("in/docs/a.txt") == "newer" && read("in/docs 2/a.txt") == "a")
        for n in ["", " 2"] { #expect(try await disk.compress([root + "/in/@odd"], in: root + "/out", as: .tarGzip) { _ in } == root + "/out/@odd\(n).tar.gz") }
    }
    @Test func finderZips() async throws {
        #expect(try sh("/usr/bin/xattr", "-w", "com.example.tag", "blue", "docs/a.txt") == 0)
        #expect(try sh("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", "docs", root + "/out/f.zip") == 0)
        #expect(try await extract("/out/f.zip") == "/out/docs")
        #expect(names("/out") == ["docs", "f.zip"] && names("/out/docs") == [".DS_Store", "a.txt", "deep", "link"], "no __MACOSX and no ._ files")
        #expect(getxattr(root + "/out/docs/a.txt", "com.example.tag", nil, 0, 0, 0) == 4)
    }
    @Test func singleFiles() async throws {
        for (tool, ext) in [("/usr/bin/gzip", "gz"), ("/usr/bin/bzip2", "bz2")] {
            #expect(try sh(tool, "-k", "docs/a.txt") == 0)
            #expect(try await extract("/in/docs/a.txt.\(ext)") == (ext == "gz" ? "/in/docs/a 2.txt" : "/in/docs/a 3.txt"))
        }
        #expect(read("in/docs/a 2.txt") == "a" && read("in/docs/a 3.txt") == "a")
        // Made with Python's lzma: macOS has no xz command, but its gunzip reads the format.
        let xz = Data(base64Encoded: "/Td6WFoAAATm1rRGAgAhARYAAAB0L+WjAQAFaGVsbG8KAAAApWCX8ZT2/eAAAR4GwS+kHR+2830BAAAAAARZWg==")!
        try xz.write(to: URL(fileURLWithPath: root + "/out/h.txt.xz"))
        #expect(try await extract("/out/h.txt.xz") == "/out/h.txt"); #expect(read("out/h.txt") == "hello\n")
    }
    @Test func rar() async throws {
        // The same line 200 times, packed with rar 7.00 at its best level. macOS can't make these.
        let rar = Data(base64Encoded: "UmFyIRoHAQDz4YLrCwEFBwAGAQGAgIAAlfMv/B8CAqEABrgXpIMCALlVaZY87tKABQEJaGVsbG8udHh0woYeMwMvsy/EVlqcBDjE0mf6j3d7rp7CUNa8O3Uy9NrAHXdWUQMFBAA=")!
        try rar.write(to: URL(fileURLWithPath: root + "/out/r.rar"))
        #expect(try await extract("/out/r.rar") == "/out/hello.txt"); #expect(read("out/hello.txt") == String(repeating: "hello from rar\n", count: 200))
    }
    @Test(arguments: ["zipcrypt", "aes256"]) func passwords(_ kind: String) async throws {
        // The shell writes the \u{E9}: `Process` would hand it over as an e and a separate accent, which is another password.
        #expect(try sh("/bin/sh", "-c", #"exec /usr/bin/bsdtar -c --format zip --options "zip:encryption=$1" --passphrase "$(printf 'caf\303\251 1')" -f "$2" docs"#, "sh", kind, root + "/out/p.zip") == 0)
        await #expect(throws: ArchiveError.needsPassword(wrong: false)) { try await extract("/out/p.zip") }
        await #expect(throws: ArchiveError.needsPassword(wrong: true)) { try await extract("/out/p.zip", "nope") }
        #expect(names("/out") == ["p.zip"], "a wrong password leaves nothing")
        #expect(try await extract("/out/p.zip", "caf\u{E9} 1") == "/out/docs"); #expect(read("out/docs/a.txt") == "a")
    }
    @Test func badArchivesLeaveNothing() async throws {
        try write("out/not.zip", "just text\n"); try write("out/not.gz", "just text\n"); try write("out/empty.zip", "")
        try write("out/a.part1.rar", "x")
        await #expect(throws: ArchiveError.piece("a.part1.rar")) { try await extract("/out/a.part1.rar") }
        await #expect(throws: ArchiveError.nothingInside("empty.zip")) { try await extract("/out/empty.zip") }
        for n in ["not.zip", "not.gz"] { await #expect(throws: ArchiveError.self) { try await extract("/out/" + n) } }
        // Cut short: some files are whole, but none are kept.
        try Data((0..<300_000).map { _ in UInt8.random(in: 0...255) }).write(to: URL(fileURLWithPath: root + "/in/big"))
        _ = try await disk.compress([root + "/in/docs", root + "/in/big"], in: root + "/out", as: .tarGzip) { _ in }
        #expect(truncate(root + "/out/Archive.tar.gz", 100_000) == 0)
        await #expect(throws: ArchiveError.self) { try await extract("/out/Archive.tar.gz") }
        #expect(names("/out") == ["Archive.tar.gz", "a.part1.rar", "empty.zip", "not.gz", "not.zip"])
    }
    /// A name that climbs out with "..", and one that goes out through a link the archive made itself.
    @Test func nothingLandsOutside() async throws {
        #expect(try sh("/usr/bin/bsdtar", "-c", "-P", "-f", root + "/out/up.tar", "-s", "|^docs/a.txt|../../evil|", "docs/a.txt") == 0)
        await #expect(throws: ArchiveError.self) { try await extract("/out/up.tar") }
        try fm.createSymbolicLink(atPath: root + "/in/l", withDestinationPath: root + "/in/docs")
        #expect(try sh("/usr/bin/bsdtar", "-c", "-P", "-f", root + "/out/link.tar", "-s", "|^./@odd|l/evil|", "l", "./@odd") == 0)
        await #expect(throws: ArchiveError.self) { try await extract("/out/link.tar") }
        #expect(names("/out") == ["link.tar", "up.tar"] && names("/") == ["in", "out"] && !names("/in/docs").contains("evil"))
    }
    @Test func downloadedArchivesPassOnTheirMark() async throws {
        chmod(root + "/in/docs/a.txt", 0o444)
        _ = try await disk.compress([root + "/in/docs"], in: root + "/out", as: .zip) { _ in }
        let mark = "0083;00000000;Safari;"
        #expect(setxattr(root + "/out/docs.zip", "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)
        _ = try await extract("/out/docs.zip")
        for p in ["/out/docs", "/out/docs/a.txt", "/out/docs/deep/.hidden"] { #expect(getxattr(root + p, "com.apple.quarantine", nil, 0, 0, 0) > 0, "\(p)") }
        #expect((try fm.attributesOfItem(atPath: root + "/out/docs/a.txt")[.posixPermissions] as? Int) == 0o444, "still read-only")
    }
    @Test func aFolderThatCantBeWrittenTo() async throws {
        _ = try await disk.compress([root + "/in/docs"], in: root + "/out", as: .zip) { _ in }
        chmod(root + "/out", 0o500); defer { chmod(root + "/out", 0o700) }
        await #expect(throws: ArchiveError.cantWrite("out")) { try await extract("/out/docs.zip") }
    }
    @Test func progressAndStopping() async throws {
        // Real data, a few seconds of work. bsdtar says nothing while it goes through the empty parts of a file made with truncate.
        #expect(fm.createFile(atPath: root + "/in/big", contents: nil))
        let piece = Data((0..<1_000_000).map { _ in UInt8.random(in: 0...255) }), big = try #require(FileHandle(forWritingAtPath: root + "/in/big"))
        for _ in 0..<400 { try big.write(contentsOf: piece) }
        try big.close()
        let seen = Seen(), folder = root
        let work = Task { try await disk.compress([folder + "/in/big"], in: folder + "/out", as: .zip) { seen.add($0) } }
        for _ in 0..<200 where seen.last == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(seen.last > 0 && seen.last <= 1.01, "\(seen.last)")
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(names("/out") == [], "stopping leaves nothing")
    }
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock(); private var value = 0.0
        var last: Double { lock.withLock { value } }
        func add(_ v: Double) { lock.withLock { value = max(value, v) } }
    }
}
