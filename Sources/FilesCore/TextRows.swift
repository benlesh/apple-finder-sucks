// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// A text file too big to hold, read a few rows at a time, however big it is.
///
/// A row is a line, or a piece of a line too long to show in one go, so no row is longer than `maxRowBytes`.
/// `index()` reads the file once from start to end and keeps where every `rowsPerBlock`th row starts,
/// which is a few bytes for each block. After that any block can be read straight from the disk.
/// Only the most recently read blocks are kept, so memory stays small for a file of any size.
public final class TextRows: @unchecked Sendable {
    public static let maxRowBytes = 2000
    public static let rowsPerBlock = 256
    static let chunk = 1 << 20

    public struct Progress: Equatable, Sendable {
        /// Rows found so far.
        public var rows = 0
        /// Lines found so far. A long line is more than one row.
        public var lines = 0
        /// The longest row so far, in bytes.
        public var widest = 0
        /// How far into the file the reading is.
        public var scanned: Int64 = 0
        public var done = false
        public init() {}
    }

    public let size: Int64
    private let fd: Int32
    private let lock = NSLock()
    /// Where each block starts.
    private var starts: [Int64] = [0]
    private var state = Progress()
    private var stopped = false, started = false
    private var cache: [Int: [String]] = [:]
    private var recent: [Int] = []
    private let keep = 32

    public init?(path: String) {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { close(fd); return nil }
        self.fd = fd
        size = Int64(s.st_size)
    }
    deinit { close(fd) }

    public var progress: Progress { lock.withLock { state } }
    /// Stops the reading `index()` does, when nobody is looking any more.
    public func stop() { lock.withLock { stopped = true } }

    /// Starts `index()` on a worker thread, once.
    public func begin() {
        let first: Bool = lock.withLock { defer { started = true }; return !started }
        if first { WorkPool.start { [self] in index() } }
    }

    /// Reads the whole file once to find where the blocks start. Slow for a big file, so it runs on a worker thread.
    public func index() {
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        var at: Int64 = 0
        var p = Progress()
        var found: [Int64] = []
        while true {
            if lock.withLock({ stopped }) { return }
            let got = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, Self.chunk, off_t(at)) }
            let atEnd = got < Self.chunk
            var from = 0
            if got > 0 {
                buffer.withUnsafeBytes { all in
                    let b = UnsafeRawBufferPointer(rebasing: all[0..<got])
                    while let end = Self.rowEnd(b, from: from, atEnd: atEnd) {
                        p.widest = max(p.widest, end - from)
                        if b[end - 1] == 0x0A || end == got && atEnd { p.lines += 1 }
                        p.rows += 1
                        from = end
                        if p.rows % Self.rowsPerBlock == 0 { found.append(at + Int64(end)) }
                    }
                }
            }
            at += Int64(from)
            p.scanned = at
            p.done = atEnd
            let now = p
            lock.withLock { starts += found; state = now }
            found.removeAll(keepingCapacity: true)
            if atEnd { return }
        }
    }

    /// Where the row that starts at `from` ends, counting its line break.
    /// Nil when `b` runs out first and more of the file follows.
    static func rowEnd(_ b: UnsafeRawBufferPointer, from: Int, atEnd: Bool) -> Int? {
        let n = b.count
        guard n > from, let base = b.baseAddress else { return nil }
        let look = min(n, from + maxRowBytes + 1)
        if let nl = memchr(base + from, 0x0A, look - from) { return base.distance(to: UnsafeRawPointer(nl)) + 1 }
        if from + maxRowBytes < n {
            // Cut the long line, but not inside a character.
            var cut = from + maxRowBytes
            while cut > from + maxRowBytes - 3, b[cut] & 0xC0 == 0x80 { cut -= 1 }
            return cut
        }
        return atEnd ? n : nil
    }

    /// The rows of a block if they are kept. Quick, so the main thread can ask.
    public func kept(_ block: Int) -> [String]? { lock.withLock { cache[block] } }

    /// The rows of a block, read from the disk when they aren't kept. Nil when the reading hasn't got that far yet.
    /// Reads the disk, so call it on a worker thread.
    public func block(_ n: Int) -> [String]? {
        if let k = kept(n) { return k }
        guard let out = read(n) else { return nil }
        lock.withLock {
            cache[n] = out
            recent.removeAll { $0 == n }
            recent.append(n)
            if recent.count > keep { cache[recent.removeFirst()] = nil }
        }
        return out
    }

    /// The rows of a block, read from the disk and not kept. Call it on a worker thread.
    func read(_ n: Int) -> [String]? {
        guard let bytes = raw(n) else { return nil }
        var out: [String] = []
        out.reserveCapacity(Self.rowsPerBlock)
        bytes.withUnsafeBytes { b in
            var from = 0
            while let end = Self.rowEnd(b, from: from, atEnd: true) { out.append(Self.decode(UnsafeRawBufferPointer(rebasing: b[from..<end]))); from = end }
        }
        return out
    }

    /// The text of some rows, as it is in the file, line breaks included. Reads the disk, so call it on a worker thread.
    public func text(_ rows: Range<Int>) -> String {
        guard !rows.isEmpty else { return "" }
        var out: [UInt8] = []
        for n in rows.lowerBound / Self.rowsPerBlock...(rows.upperBound - 1) / Self.rowsPerBlock {
            guard let bytes = raw(n) else { break }
            bytes.withUnsafeBytes { b in
                var from = 0, row = n * Self.rowsPerBlock
                while let end = Self.rowEnd(b, from: from, atEnd: true) {
                    if rows.contains(row) { out.append(contentsOf: b[from..<end]) }
                    from = end; row += 1
                }
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func raw(_ n: Int) -> [UInt8]? {
        let (start, end): (Int64?, Int64?) = lock.withLock {
            (n < starts.count ? starts[n] : nil, n + 1 < starts.count ? starts[n + 1] : state.done ? state.scanned : nil)
        }
        guard let start, let end, end >= start else { return nil }
        let count = Int(end - start)
        var bytes = [UInt8](repeating: 0, count: count)
        guard count > 0 else { return bytes }
        let got = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, count, off_t(start)) }
        return got == count ? bytes : nil
    }

    static func decode(_ b: UnsafeRawBufferPointer) -> String {
        var n = b.count
        if n > 0, b[n - 1] == 0x0A { n -= 1 }
        if n > 0, b[n - 1] == 0x0D { n -= 1 }
        return String(decoding: UnsafeRawBufferPointer(rebasing: b[0..<n]), as: UTF8.self)
    }
}
