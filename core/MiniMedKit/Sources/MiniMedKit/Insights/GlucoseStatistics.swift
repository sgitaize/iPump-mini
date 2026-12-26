// SPDX-License-Identifier: GPL-3.0-or-later
// Statistics over the last days: time in range, mean, GMI, insulin and carbs per day and the
// typical day (median with the usual spread).
import Foundation

public struct GlucoseStatistics: Equatable, Sendable {
    /// Values of the same time of day.
    public struct Slot: Equatable, Sendable, Identifiable {
        /// Middle of the slot, minutes since midnight.
        public let minute: Int
        public let median: Double
        /// 25th to 75th percentile: half of all values.
        public let lower: Double
        public let upper: Double
        public var id: Int { minute }
    }

    public struct Insulin: Equatable, Sendable {
        public var bolus = 0.0, autoCorrection = 0.0, autoBasal = 0.0
        /// Profile basal while SmartGuard was off.
        public var basal = 0.0
        public var total: Double { bolus + autoCorrection + autoBasal + basal }
    }

    public let count: Int
    /// Share of the readings that should be there, 0…100.
    public let coverage: Int
    /// Percent; the three always add up to 100.
    public let below: Int
    public let inRange: Int
    public let above: Int
    public let mean: Double
    /// Glucose management indicator in percent (Bergenstal 2018).
    public var gmi: Double { 3.31 + 0.02392 * mean }
    /// Average per day; nil as long as less than a day of pump history is stored.
    public let insulin: Insulin?
    public let carbs: Double?
    /// Days behind `insulin` and `carbs`.
    public let treatmentDays: Double
    public let typicalDay: [Slot]

    private static let slotMinutes = 30

    /// `readings` and `treatments` sorted by date. Nil without readings in the period.
    public init?(readings: [GlucoseReading], treatments: [Treatment], days: Int, low: Int, high: Int,
                 now: Date, calendar: Calendar = .current) {
        let from = now.addingTimeInterval(-Double(days) * 86400)
        let values = readings.filter { $0.date >= from && $0.date <= now }
        guard !values.isEmpty else { return nil }
        count = values.count
        coverage = min(100, Int((Double(values.count) / Double(days * 288) * 100).rounded()))
        mean = Double(values.reduce(0) { $0 + $1.mgdl }) / Double(values.count)

        func percent(_ n: Int) -> Int { Int((Double(n) / Double(values.count) * 100).rounded()) }
        let b = percent(values.filter { $0.mgdl < low }.count)
        let a = percent(values.filter { $0.mgdl > high }.count)
        below = b
        above = min(a, 100 - b)
        inRange = 100 - b - min(a, 100 - b)

        // A new user has less history than the chosen period: divide by what is really there.
        let start = max(from, treatments.first?.date ?? now)
        let span = now.timeIntervalSince(start) / 86400
        treatmentDays = span
        if span >= 0.95 {
            var sum = Insulin(), grams = 0.0
            for t in treatments where t.date >= start && t.date <= now {
                switch t.kind {
                case .bolus: sum.bolus += t.value ?? 0
                case .autoCorrection: sum.autoCorrection += t.value ?? 0
                case .autoBasal: sum.autoBasal += t.value ?? 0
                case .carbs: grams += t.value ?? 0
                default: break
                }
            }
            sum.basal = BasalTimeline(treatments).units(from: start, to: now)
            insulin = Insulin(bolus: sum.bolus / span, autoCorrection: sum.autoCorrection / span,
                              autoBasal: sum.autoBasal / span, basal: sum.basal / span)
            carbs = grams / span
        } else {
            insulin = nil
            carbs = nil
        }

        var slots: [Int: [Int]] = [:]
        for r in values {
            let c = calendar.dateComponents([.hour, .minute], from: r.date)
            slots[((c.hour ?? 0) * 60 + (c.minute ?? 0)) / Self.slotMinutes, default: []].append(r.mgdl)
        }
        typicalDay = slots.keys.sorted().compactMap { slot in
            let v = slots[slot]!.sorted()
            guard v.count >= 3 else { return nil }
            func quantile(_ q: Double) -> Double {
                let pos = q * Double(v.count - 1), i = Int(pos)
                return i + 1 < v.count ? Double(v[i]) + (pos - Double(i)) * Double(v[i + 1] - v[i]) : Double(v[i])
            }
            return Slot(minute: slot * Self.slotMinutes + Self.slotMinutes / 2, median: quantile(0.5),
                        lower: quantile(0.25), upper: quantile(0.75))
        }
    }
}
