// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// Where someone goes most, Firefox style: each visit counts, and recent visits count more.
/// It says where a person has been, so it stays on this Mac and is never synced.
public struct Frecency: Codable, Hashable, Sendable {
    public struct Place: Codable, Hashable, Sendable {
        public var count = 0
        /// The latest visits, newest last. Enough to weigh by age.
        public var visits: [Date] = []
    }
    public private(set) var places: [String: Place] = [:]
    public init() {}

    static let sampled = 10, kept = 400

    public mutating func visit(_ path: String, at now: Date = Date()) {
        var p = places[path] ?? Place()
        p.count += 1; p.visits.append(now)
        if p.visits.count > Self.sampled { p.visits.removeFirst(p.visits.count - Self.sampled) }
        places[path] = p
        if places.count > Self.kept, let worst = places.keys.min(by: { score($0, now: now) < score($1, now: now) }) { places[worst] = nil }
    }

    public mutating func forget(_ path: String) { places[path] = nil }

    /// Keeps the history of a folder that was renamed or moved, and of what is inside it.
    public mutating func moved(from: String, to: String) {
        for (k, v) in places where k == from || k.hasPrefix(from + "/") {
            places[k] = nil
            places[to + k.dropFirst(from.count)] = v
        }
    }

    /// 100 for a visit today, 70 this week, 50 this month, 30 this quarter, 10 older, scaled up by how many visits there were in all.
    public func score(_ path: String, now: Date = Date()) -> Double {
        guard let p = places[path], !p.visits.isEmpty else { return 0 }
        let sum = p.visits.reduce(0.0) { total, d in
            let days = now.timeIntervalSince(d) / 86400
            return total + (days < 1 ? 100 : days < 7 ? 70 : days < 30 ? 50 : days < 90 ? 30 : 10)
        }
        return Double(p.count) * sum / Double(p.visits.count)
    }

    /// The best places first.
    public func top(_ n: Int, now: Date = Date(), except: Set<String> = []) -> [String] {
        places.keys.filter { !except.contains($0) }
            .map { ($0, score($0, now: now)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .prefix(n).map(\.0)
    }
}
