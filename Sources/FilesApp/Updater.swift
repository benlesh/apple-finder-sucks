// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import CryptoKit
import FilesCore
import FilesLogic
import Security
import StateMachine

/// Carries out what the update machine asks for: talks to GitHub, checks the download, swaps the app and restarts it.
@MainActor enum Updater {
    static let runner: UpdateMachine.Runner = {
        let skipped = UserDefaults.standard.string(forKey: skipKey).flatMap(AppVersion.init)
        let r = UpdateMachine.Runner(UpdateMachine.machine, context: .init(current: AppVersion(AppInfo.version)!, skipped: skipped))
        r.start { effect, send in
            @MainActor func attempt(_ work: @escaping @MainActor () async throws -> UpdateMachine.Event) -> (() -> Void) {
                job { do { send(try await work()) } catch { send(.failed(error.localizedDescription)) } }
            }
            switch effect {
            case .check: return attempt { .latest(try await latest()) }
            case .download(let release): return attempt { .downloaded(try await AppReplacement.fetch(release) { p in Task { @MainActor in send(.progress(p)) } }) }
            case .install(let new): return attempt { try await AppReplacement.install(new); return .installed }
            case .restart: return attempt { try restart(); return .installed }
            case .skip(let v): UserDefaults.standard.set(v.description, forKey: skipKey); return nil
            }
        }
        return r
    }()

    private static let skipKey = "skippedUpdate"
    /// Settings > General. On unless turned off.
    static let autoKey = "checksForUpdates"
    static var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoKey) }
    }

    /// Looks quietly a little after launch, then once a day. Only the installed app does, never test runs or builds run from the project.
    static func startChecking() {
        guard Bundle.main.bundleURL.pathExtension == "app", AppState.shared.persists else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            while !Task.isCancelled {
                if checksAutomatically { runner.send(.checkQuietly) }
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    private static var feed: URL {
        #if DEBUG
        // Lets a test build read a made-up release.
        if let s = ProcessInfo.processInfo.environment["FILES_UPDATE_FEED"], let u = URL(string: s) { return u }
        #endif
        return URL(string: "https://api.github.com/repos/\(AppInfo.repository)/releases/latest")!
    }

    /// GitHub's last answer. Asking again with its ETag gets "nothing changed", which doesn't count against the hourly limit.
    private static var cached: (etag: String, release: Release)?

    private static func latest() async throws -> Release {
        var q = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let cached { q.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        let (data, answer) = try await URLSession.shared.data(for: q)
        let http = answer as? HTTPURLResponse
        switch http?.statusCode {
        case 304 where cached != nil: return cached!.release
        case 200:
            let r = try Release(github: data)
            #if !DEBUG
            // A debug build may read a made-up release from anywhere (FILES_UPDATE_FEED). The real app only takes GitHub's.
            guard r.isOnGitHub else { throw UpdateError("GitHub\u{2019}s answer points somewhere other than GitHub, so it wasn\u{2019}t used.") }
            #endif
            if let tag = http?.value(forHTTPHeaderField: "ETag") { cached = (tag, r) }
            return r
        case 404: throw UpdateError("No releases have been published on GitHub yet.")
        case 403, 429: throw UpdateError("GitHub is getting too many requests from your network. Try again in an hour.")
        case let code: throw UpdateError("GitHub answered with error \(code ?? 0). Try again later.")
        }
    }

    /// A small shell waits for this copy to be gone, then opens the new one.
    private static func restart() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open -n \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        do { try p.run() } catch { throw UpdateError("The update is installed. Quit and open the app again to use it.") }
        NSApp.terminate(nil)
    }
}

/// The file work of an update. Runs off the main thread. The running app is untouched until `install`.
enum AppReplacement {
    private static var app: URL { Bundle.main.bundleURL }

    /// Downloads, unpacks and checks a release. The result is on the same disk as the running app.
    static func fetch(_ release: Release, progress: @escaping @Sendable (Int) -> Void) async throws -> URL {
        try checkPlace()
        let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let zip = dir.appendingPathComponent("update.zip")
            try await Download(to: zip, progress: progress).run(release.download)
            guard try hash(zip) == release.sha256 else { throw UpdateError("The download is damaged. Try again.") }
            let out = dir.appendingPathComponent("new")
            try unpack(zip, to: out)
            let apps = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
            guard apps.count == 1 else { throw UpdateError("The download doesn\u{2019}t contain the app.") }
            try check(apps[0], is: release.version)
            try Task.checkCancellation()
            return apps[0]
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    /// Puts the new app where the running one is. If that fails, the old one stays.
    static func install(_ new: URL) async throws {
        defer { try? FileManager.default.removeItem(at: new.deletingLastPathComponent().deletingLastPathComponent()) }
        // Again, right before the swap: the checked copy sat in a folder that other programs of this user can write to.
        try checkSignature(new, as: "the new version")
        do { _ = try FileManager.default.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly) }
        catch { throw UpdateError("The new version couldn\u{2019}t be put in place. \(error.localizedDescription)") }
    }

    private static func checkPlace() throws {
        guard app.pathExtension == "app" else { throw UpdateError("This copy runs straight from the build folder. Only the finished app can update itself.") }
        // macOS runs a freshly downloaded app from a hidden read-only copy until it is moved.
        guard !app.path.contains("/AppTranslocation/") else { throw UpdateError("Move the app to your Applications folder, open it from there, and try again.") }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path), FileManager.default.isWritableFile(atPath: app.path) else {
            throw UpdateError("You don\u{2019}t have permission to change the app in \u{201C}\(app.deletingLastPathComponent().lastPathComponent)\u{201D}.")
        }
    }

    private static func hash(_ file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        var sum = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { sum.update(data: d) }
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func unpack(_ zip: URL, to out: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", zip.path, out.path]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError("The download couldn\u{2019}t be unpacked.") }
    }

    /// The right app, the promised version, runnable on this Mac, with an intact signature from the same developer.
    private static func check(_ new: URL, is version: AppVersion) throws {
        let plist = new.appendingPathComponent("Contents/Info.plist")
        let info = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == version else {
            throw UpdateError("The download isn\u{2019}t version \(version) of this app.")
        }
        if let needs = info["LSMinimumSystemVersion"] as? String {
            let n = needs.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: n[0], minorVersion: n[1], patchVersion: n[2])) else { throw UpdateError("Version \(version) needs macOS \(needs) or later.") }
        }
        try checkSignature(new, as: "version \(version)")
    }

    /// Intact, the same app, and, once the app is signed by a developer or knows its developer (AppInfo.developerTeam), from that developer.
    private static func checkSignature(_ new: URL, as what: String) throws {
        guard let id = Bundle.main.bundleIdentifier, (NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String) == id else { throw UpdateError("The download isn\u{2019}t \(what) of this app.") }
        var code: SecStaticCode?, rule: SecRequirement?
        if let team = try team() ?? AppInfo.developerTeam {
            // Only a Developer ID Application certificate from that team, for this app: Apple's own requirement for Developer ID apps.
            guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }),
                  SecRequirementCreateWithString("anchor apple generic and identifier \"\(id)\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &rule) == errSecSuccess
            else { throw UpdateError("The signature of \(what) can\u{2019}t be checked.") }
        } else if let own = try ownCertificateRequirement() {
            // Signed with the project's own certificate: only an update signed with the same one, so nobody else's build can replace it.
            rule = own
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code, SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else {
            throw UpdateError("The signature of \(what) isn\u{2019}t valid, so it wasn\u{2019}t installed.")
        }
    }

    /// The running app's designated requirement when it is signed with a certificate (the project's own, without a Developer ID):
    /// this bundle ID and that certificate. nil when it is signed ad hoc, which pins one exact build and so can't describe an update.
    private static func ownCertificateRequirement() throws -> SecRequirement? {
        var me: SecCode?, file: SecStaticCode?, info: CFDictionary?, rule: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { throw UpdateError("This copy\u{2019}s own signature can\u{2019}t be read.") }
        let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any] ?? []
        guard !certificates.isEmpty else { return nil }
        guard SecCodeCopyDesignatedRequirement(file, [], &rule) == errSecSuccess, let rule else { throw UpdateError("This copy\u{2019}s own signature can\u{2019}t be read.") }
        return rule
    }

    /// Who signed the running app. nil for builds without a developer certificate.
    private static func team() throws -> String? {
        var me: SecCode?, file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { throw UpdateError("This copy\u{2019}s own signature can\u{2019}t be read.") }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

/// One file, with progress in whole percents. Cancelling the task stops it.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let target: URL, progress: @Sendable (Int) -> Void
    // Only touched on the session's own queue, one call at a time.
    private var last = -1, problem: Error?, done: CheckedContinuation<Void, Error>?
    init(to target: URL, progress: @escaping @Sendable (Int) -> Void) { self.target = target; self.progress = progress }

    func run(_ url: URL) async throws {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in done = c; task.resume() }
        } onCancel: { task.cancel() }
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite all: Int64) {
        guard all > 0 else { return }
        let p = Int(n * 100 / all)
        if p != last { last = p; progress(p) }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        // The file is deleted as soon as this returns.
        do {
            guard (t.response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub didn\u{2019}t send the download. Try again later.") }
            try FileManager.default.moveItem(at: file, to: target)
        } catch { problem = error }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e = e ?? problem { done?.resume(throwing: e) } else { done?.resume() }
        done = nil
    }
}
