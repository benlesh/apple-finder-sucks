// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A small pool of worker threads for slow reading and parsing, so the main thread never waits on a file.
/// Work that blocks on the disk doesn't belong on Swift's own pool, which has one thread per core and expects never to wait.
public enum WorkPool {
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "Apple Finder Sucks work"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        return q
    }()

    /// Says whether the one who asked for the work has stopped waiting for it.
    public final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        public init() {}
        public var isCancelled: Bool { lock.withLock { cancelled } }
        public func cancel() { lock.withLock { cancelled = true } }
    }

    /// Runs `work` on a worker thread and waits for it without holding a thread.
    /// When the task is cancelled, `work` sees it on its flag and can stop early.
    public static func run<T: Sendable>(_ work: @escaping @Sendable (Flag) -> T) async -> T {
        let flag = Flag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<T, Never>) in
                queue.addOperation { c.resume(returning: work(flag)) }
            }
        } onCancel: { flag.cancel() }
    }

    /// Runs `work` on a worker thread, without waiting for it.
    public static func start(_ work: @escaping @Sendable () -> Void) { queue.addOperation(work) }
}

/// Hands a value that isn't marked safe to share to another thread, by someone who knows nothing else touches it meanwhile.
public struct Handed<Value>: @unchecked Sendable {
    public let value: Value
    public init(_ value: Value) { self.value = value }
}
