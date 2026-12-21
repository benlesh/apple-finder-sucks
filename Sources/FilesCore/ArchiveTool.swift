// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Runs the archive tools that come with macOS. `bsdtar` reads zip, RAR, 7-Zip, tar and more, so there is nothing to
/// install or to ship. It runs as its own program, so an archive made to crash it can't take the app with it.
public enum ArchiveTool {
    private static let bsdtar = "/usr/bin/bsdtar", gunzip = "/usr/bin/gunzip"
    public typealias Progress = @Sendable (Double) -> Void

    /// Extracts everything into an empty folder. The tool itself refuses names that lead out of it, also by way of a link.
    static func extract(_ archive: String, into folder: String, password: String?, progress: @escaping Progress) async throws {
        let name = (archive as NSString).lastPathComponent, size = Double(max(1, Self.size(archive)))
        if Archive.isSingleFile(name) { return try await expand(archive, into: folder, size: size, progress: progress) }
        // Mac details such as tags come along. Locks, owners and special permissions don't.
        // --no-same-permissions also turns the Mac details off, so --mac-metadata has to come after it.
        let out = try await run(bsdtar, ["-x", "--no-same-owner", "--no-same-permissions", "--no-fflags", "--no-acls", "--mac-metadata", "-f", archive, "-C", folder], password: password) { progress(Double($0) / size) }
        if out.output.prompts > (password == nil ? 0 : 1) { throw ArchiveError.needsPassword(wrong: password != nil) }
        guard out.status == 0 else { throw out.output.problem(extracting: name) }
    }

    /// One compressed file, such as notes.txt.gz.
    private static func expand(_ archive: String, into folder: String, size: Double, progress: @escaping Progress) async throws {
        let name = (archive as NSString).lastPathComponent, to = folder + "/" + (name as NSString).deletingPathExtension
        guard let source = FileHandle(forReadingAtPath: archive) else { throw FileSourceError.notFound(archive) }
        guard FileManager.default.createFile(atPath: to, contents: nil), let made = FileHandle(forWritingAtPath: to) else { throw ArchiveError.noRoom }
        defer { try? source.close(); try? made.close() }
        // Both programs share one place in the file, so it says how far the tool has read.
        let fd = source.fileDescriptor
        let out = try await run(gunzip, ["-c"], input: fd, output: made.fileDescriptor) { _ in progress(Double(lseek(fd, 0, SEEK_CUR)) / size) }
        guard out.status == 0 else { throw out.output.problem(extracting: name) }
        if let date = try? FileManager.default.attributesOfItem(atPath: archive)[.modificationDate] { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: to) }
    }

    /// `list` is a new file for the names, which can be longer than a command line may be.
    static func compress(_ names: [String], in folder: String, as format: ArchiveFormat, to archive: String, list: String, progress: @escaping Progress) async throws {
        try Data((names.joined(separator: "\0") + "\0").utf8).write(to: URL(fileURLWithPath: list))
        let total = Double(max(1, names.reduce(0) { $0 + Self.size(folder == "/" ? "/" + $1 : folder + "/" + $1) }))
        try Task.checkCancellation()
        var args = ["-c"] + format.arguments
        // Without these, people on other systems get a second "._" file next to each one.
        args += ["--no-mac-metadata", "--no-xattrs", "--no-acls", "--no-fflags"]
        if !names.contains(where: { ($0 as NSString).lastPathComponent == ".DS_Store" }) { args += ["--exclude", ".DS_Store"] }
        let out = try await run(bsdtar, args + ["-f", archive, "-C", folder, "--null", "-T", list]) { progress(Double($0) / total) }
        guard out.status == 0 else { throw out.output.problemCompressing }
    }

    /// A file, or everything in a folder. Links are not followed.
    private static func size(_ path: String) -> Int64 {
        var s = stat()
        guard lstat(path, &s) == 0 else { return 0 }
        guard s.st_mode & S_IFMT == S_IFDIR else { return Int64(s.st_size) }
        guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: path, isDirectory: true), includingPropertiesForKeys: [.fileSizeKey], errorHandler: { _, _ in true }) else { return 0 }
        var sum: Int64 = 0
        while !Task.isCancelled, let more = autoreleasepool(invoking: { () -> Int64? in
            guard let u = walk.nextObject() as? URL else { return nil }
            return Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }) { sum += more }
        return sum
    }

    // MARK: Running

    /// Stops whatever is still going when the app quits.
    public static func stopAll() { for r in living.withLock({ $0 }) { r.stop() } }
    private static let living = Living()
    private final class Living: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Running] = []
        func withLock<T>(_ f: (inout [Running]) -> T) -> T { lock.withLock { f(&all) } }
    }

    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var pid: pid_t = 0, stopped = false
        func start(_ launch: () throws -> pid_t) throws -> pid_t {
            try lock.withLock { if stopped { throw CancellationError() }; pid = try launch(); return pid }
        }
        /// Only while it hasn't been waited for. After that the number can belong to another program.
        func send(_ s: Int32) { lock.withLock { if pid > 0 { _ = kill(pid, s) } } }
        func stop() { lock.withLock { stopped = true; if pid > 0 { _ = kill(pid, SIGTERM) } } }
        func ended() { lock.withLock { pid = 0 } }
    }

    /// What was said so far, read by the timer while more comes in.
    private final class Listener: @unchecked Sendable {
        private let lock = NSLock()
        private var said = ArchiveOutput()
        var now: ArchiveOutput { lock.withLock { said } }
        func change(_ f: (inout ArchiveOutput) -> Void) { lock.withLock { f(&said) } }
    }

    private static func run(_ tool: String, _ args: [String], password: String? = nil, input: Int32? = nil, output: Int32? = nil,
                            heard: @escaping @Sendable (Int64) -> Void) async throws -> (status: Int32, output: ArchiveOutput) {
        let r = Running()
        return try await withTaskCancellationHandler {
            let done: (status: Int32, output: ArchiveOutput) = try await withCheckedThrowingContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async {
                    c.resume(with: Result { try wait(for: r, tool, args, password: password, input: input, output: output, heard: heard) })
                }
            }
            try Task.checkCancellation()
            return done
        } onCancel: { r.stop() }
    }

    private static func wait(for r: Running, _ tool: String, _ args: [String], password: String?, input: Int32?, output: Int32?, heard: @escaping @Sendable (Int64) -> Void) throws -> (status: Int32, output: ArchiveOutput) {
        guard let nothing = FileHandle(forUpdatingAtPath: "/dev/null") else { throw CocoaError(.fileReadUnknown) }
        let errors = Pipe(), secret = Pipe()
        if let password { try secret.fileHandleForWriting.write(contentsOf: Data((password.prefix(1000) + "\n").utf8)) }
        try secret.fileHandleForWriting.close()
        let pid = try r.start {
            try spawn(tool, args, input: input ?? (password == nil ? nothing.fileDescriptor : secret.fileHandleForReading.fileDescriptor),
                      output: output ?? nothing.fileDescriptor, errors: errors.fileHandleForWriting.fileDescriptor)
        }
        living.withLock { $0.append(r) }
        try? errors.fileHandleForWriting.close()

        // SIGINFO is what Control-T sends in a terminal: bsdtar answers with how far it is, and programs that don't know it ignore it.
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        let listener = Listener()
        timer.schedule(deadline: .now() + 0.3, repeating: 0.25)
        timer.setEventHandler { r.send(SIGINFO); heard(listener.now.bytes) }
        timer.resume()
        while true {
            let d = errors.fileHandleForReading.availableData
            if d.isEmpty { break }
            listener.change { $0.hear(d) }
            // It would go on asking thousands of times.
            if listener.now.prompts > (password == nil ? 0 : 1) { r.send(SIGTERM) }
        }
        timer.cancel()
        listener.change { $0.finish() }
        r.ended()
        living.withLock { $0.removeAll { $0 === r } }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        // The low bits say which signal ended it, if one did.
        return (status & 0x7F == 0 ? (status >> 8) & 0xFF : -1, listener.now)
    }

    /// Like `Process`, but in a session of its own. bsdtar asks for a password in the terminal the app was started from, if there is one;
    /// with no terminal it reads the password from its input, so it never shows up in the list of running programs.
    private static func spawn(_ tool: String, _ args: [String], input: Int32, output: Int32, errors: Int32) throws -> pid_t {
        var files: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&files); posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&attributes) }
        for (from, to) in [(input, 0), (output, 1), (errors, 2)] as [(Int32, Int32)] { posix_spawn_file_actions_adddup2(&files, from, to) }
        // Nothing else the app has open goes along.
        // The threads this runs on block most signals, and a new program starts with the same ones blocked. It has to hear SIGINFO and SIGTERM.
        var none = sigset_t(), every = sigset_t()
        sigemptyset(&none); sigfillset(&every)
        posix_spawnattr_setsigmask(&attributes, &none); posix_spawnattr_setsigdefault(&attributes, &every)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        // Names with accents need a UTF-8 language. Apps opened from the Dock have none set.
        let env = ["LC_ALL=en_US.UTF-8", "PATH=/usr/bin:/bin", "TMPDIR=" + NSTemporaryDirectory()]
        var argv: [UnsafeMutablePointer<CChar>?] = ([tool] + args).map { strdup($0) } + [nil], envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0) } + [nil]
        defer { for p in argv + envp { free(p) } }
        var pid: pid_t = 0
        let e = posix_spawn(&pid, tool, &files, &attributes, &argv, &envp)
        guard e == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(e)) }
        return pid
    }
}
