// SPDX-License-Identifier: GPL-3.0-or-later
// Counts lows as events: ten values below the limit in a row are one low, not ten.
import Foundation

public struct LowEpisode: Equatable, Sendable {
    public let start: Date
    /// First value back at or above the limit, or the last low value if the data ends there.
    public let end: Date
    public let lowest: Int
    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    /// A low starts with at least 15 minutes below `low` and ends with at least 15 minutes back at
    /// or above it (international consensus on CGM metrics). After a gap in the data of more than
    /// 30 minutes nothing is known, so a low never spans one. `readings` sorted by date.
    public static func find(in readings: [GlucoseReading], low: Int) -> [LowEpisode] {
        var out: [LowEpisode] = []
        var start: Date?, last = Date.distantPast, back: Date?, lowest = Int.max
        func close(at end: Date) {
            if let s = start, end.timeIntervalSince(s) >= duration { out.append(LowEpisode(start: s, end: end, lowest: lowest)) }
            start = nil; back = nil; lowest = .max
        }
        for r in readings {
            if start != nil, r.date.timeIntervalSince(last) > maxGap { close(at: back ?? last) }
            if r.mgdl < low {
                if start == nil { start = r.date }
                back = nil
                lowest = min(lowest, r.mgdl)
            } else if start != nil {
                let since = back ?? r.date
                back = since
                if r.date.timeIntervalSince(since) >= duration { close(at: since) }
            }
            last = r.date
        }
        if start != nil { close(at: back ?? last) }
        return out
    }

    /// Clock jitter: three values five minutes apart span a few seconds less than 15 minutes.
    private static let duration: TimeInterval = 14.5 * 60
    private static let maxGap: TimeInterval = 30 * 60
}
