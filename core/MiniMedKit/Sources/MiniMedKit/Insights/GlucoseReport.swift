// SPDX-License-Identifier: GPL-3.0-or-later
// Figures for the report for the doctor and for the weekly review. Describes what was, never
// suggests what to do.
import Foundation

public struct GlucoseReport: Equatable, Sendable {
    /// Part of the period, for the comparison over time.
    public struct Part: Equatable, Sendable, Identifiable {
        public let from: Date
        public let to: Date
        /// Nil without values in this part.
        public let statistics: GlucoseStatistics?
        public var id: Date { from }
    }

    public let from: Date
    public let to: Date
    public let days: Int
    public let statistics: GlucoseStatistics
    public let lows: [LowEpisode]
    /// Lows that started between midnight and 6 o'clock.
    public let nightLows: Int
    public var dayLows: Int { lows.count - nightLows }
    public var longestLow: LowEpisode? { lows.max { $0.minutes < $1.minutes } }
    /// 90 days: three parts of 30 days; 28 days or more: weeks; otherwise empty. Oldest first.
    public let parts: [Part]

    public static let nightEnd = 6

    public init?(readings: [GlucoseReading], treatments: [Treatment], days: Int, low: Int, high: Int,
                 now: Date, calendar: Calendar = .current) {
        guard let s = GlucoseStatistics(readings: readings, treatments: treatments, days: days, low: low, high: high,
                                        now: now, calendar: calendar) else { return nil }
        statistics = s
        self.days = days
        to = now
        from = now.addingTimeInterval(-Double(days) * 86400)
        let start = from
        lows = LowEpisode.find(in: readings.filter { $0.date >= start && $0.date <= now }, low: low)
        nightLows = lows.filter { calendar.component(.hour, from: $0.start) < Self.nightEnd }.count
        let length = days >= 90 ? 30 : days >= 28 ? 7 : 0
        parts = length == 0 ? [] : (0..<(days / length)).reversed().map { i in
            let end = now.addingTimeInterval(-Double(i * length) * 86400)
            return Part(from: end.addingTimeInterval(-Double(length) * 86400), to: end,
                        statistics: GlucoseStatistics(readings: readings, treatments: treatments, days: length,
                                                      low: low, high: high, now: end, calendar: calendar))
        }
    }
}

/// The last seven days next to the seven days before.
public struct WeekReview: Equatable, Sendable {
    public struct Day: Equatable, Sendable, Identifiable {
        public let date: Date
        /// Percent in range; nil if less than half of the day was recorded.
        public let inRange: Int?
        public var id: Date { date }
    }

    /// First and last day, both at midnight.
    public let from: Date
    public let to: Date
    public let statistics: GlucoseStatistics
    /// Nil if less than half of that week was recorded: no fair comparison.
    public let previous: GlucoseStatistics?
    public let lows: Int
    public let previousLows: Int?
    public let days: [Day]
    public var bestDay: Day? {
        let known = days.filter { $0.inRange != nil }
        return known.count < 2 ? nil : known.max { $0.inRange! < $1.inRange! }
    }

    /// The seven calendar days up to and including the day of `now`.
    public init?(readings: [GlucoseReading], low: Int, high: Int, now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -6, to: today),
              let before = calendar.date(byAdding: .day, value: -7, to: first) else { return nil }
        let week = readings.filter { $0.date >= first && $0.date <= now }
        // Same point in time one week earlier, so that a Sunday evening is compared with one.
        let beforeEnd = calendar.date(byAdding: .day, value: -7, to: now) ?? first
        let old = readings.filter { $0.date >= before && $0.date <= beforeEnd }
        func statistics(_ r: [GlucoseReading], until: Date) -> GlucoseStatistics? {
            GlucoseStatistics(readings: r, treatments: [], days: 7, low: low, high: high, now: until, calendar: calendar)
        }
        guard let s = statistics(week, until: now) else { return nil }
        let expected = now.timeIntervalSince(first) / 300
        self.statistics = s
        from = first
        to = today
        lows = LowEpisode.find(in: week, low: low).count
        let comparable = Double(old.count) >= expected / 2
        previous = comparable ? statistics(old, until: beforeEnd) : nil
        previousLows = comparable ? LowEpisode.find(in: old, low: low).count : nil
        days = (0..<7).compactMap { i in
            guard let day = calendar.date(byAdding: .day, value: i, to: first),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let values = week.filter { $0.date >= day && $0.date < next }
            let slots = min(next, now).timeIntervalSince(day) / 300
            guard Double(values.count) >= slots / 2, !values.isEmpty else { return Day(date: day, inRange: nil) }
            let good = values.filter { $0.mgdl >= low && $0.mgdl <= high }.count
            return Day(date: day, inRange: Int((Double(good) / Double(values.count) * 100).rounded()))
        }
    }
}
