// SPDX-License-Identifier: GPL-3.0-or-later
// Pump battery outlook. The 780G reports its AA battery in five steps only (100, 75, 50, 25,
// 0 %, OpenMinimed pump-services.md), so there is no curve to extrapolate: for days nothing
// changes, then the value jumps by 25. The model therefore learns how long *this* user's
// batteries stay on each step and adds up the steps that are left until "low".
import Foundation

/// The battery steps the pump reports.
public enum PumpBatteryLevel: Int, CaseIterable, Codable, Comparable, Sendable {
    case empty = 0, low = 25, medium = 50, high = 75, full = 100

    /// Nearest step for a reported percentage.
    public init(percent: Int) {
        self = Self.allCases.min { abs($0.rawValue - percent) < abs($1.rawValue - percent) }!
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// German source text, localised by the app.
    public var title: String {
        switch self {
        case .full: "Voll"
        case .high: "Hoch"
        case .medium: "Mittel"
        case .low: "Schwach"
        case .empty: "Leer"
        }
    }
}

/// A stretch of time in which the pump reported the same step.
public struct BatteryRun: Codable, Equatable, Sendable {
    public var level: PumpBatteryLevel
    public var first: Date
    public var last: Date

    public init(level: PumpBatteryLevel, first: Date, last: Date) {
        self.level = level
        self.first = first
        self.last = last
    }
}

/// Compact log of the battery steps: one entry per change instead of one per reading, so a
/// year fits into a few hundred entries.
public enum BatteryLog {
    public static let retention: TimeInterval = 400 * 86400
    public static let maxRuns = 1000
    /// After a longer pause the same step may belong to another battery: start a new entry.
    static let maxPause: TimeInterval = 2 * 86400

    public static func record(percent: Int, at date: Date, into runs: inout [BatteryRun]) {
        let level = PumpBatteryLevel(percent: percent)
        if let last = runs.last {
            guard date >= last.last else { return }
            if last.level == level, date.timeIntervalSince(last.last) <= maxPause {
                runs[runs.count - 1].last = date
                return
            }
        }
        runs.append(BatteryRun(level: level, first: date, last: date))
        runs.removeAll { $0.last < date.addingTimeInterval(-retention) }
        if runs.count > maxRuns { runs.removeFirst(runs.count - maxRuns) }
    }
}

/// What can honestly be said about the pump battery.
public struct BatteryOutlook: Equatable, Sendable {
    public struct Estimate: Equatable, Sendable {
        public var date: Date
        public var earliest: Date
        public var latest: Date
    }

    public enum State: Equatable, Sendable {
        /// "Low" or "empty" is reached: replace it.
        case replace
        /// The steps still ahead were not observed from start to end yet.
        case learning
        /// When the battery will probably reach "low".
        case lowAt(Estimate)
    }

    public var level: PumpBatteryLevel
    /// When the battery was inserted; nil if that was before the log started.
    public var inserted: Date?
    public var state: State
    /// Batteries the estimate is based on (the least number of observations of a step).
    public var batteries: Int
}

/// Learns the duration of each step from past batteries and predicts when the current one gets low.
public struct BatteryModel: Sendable {
    /// One battery from insertion to replacement.
    struct Cycle: Equatable {
        struct Step: Equatable {
            var level: PumpBatteryLevel
            var entered: Date
            /// Length of the data gap in which the change happened.
            var uncertainty: TimeInterval
        }
        /// false for the first battery in the log: its insertion was not seen.
        var startKnown: Bool
        var steps: [Step]
    }

    /// A rise by one step counts as a new battery only if it lasts this long; the reported step
    /// wavers around a threshold (temperature, load).
    var settle: TimeInterval = 24 * 3600
    /// A larger rise that is gone again after this time was a glitch.
    var glitch: TimeInterval = 2 * 3600
    /// A new battery may need a moment until its final step is reported.
    var afterInsert: TimeInterval = 6 * 3600
    /// Only the latest batteries count (other brand, other backlight habits).
    var memory = 3
    /// Without contact to the pump for longer than this there is no current value.
    var maxStaleness: TimeInterval = 24 * 3600

    public init() {}

    func cycles(_ runs: [BatteryRun]) -> [Cycle] {
        var out: [Cycle] = []
        for (i, run) in runs.enumerated() {
            guard var cycle = out.last, let current = cycle.steps.last else {
                out.append(Cycle(startKnown: false, steps: [.init(level: run.level, entered: run.first, uncertainty: 0)]))
                continue
            }
            guard run.level != current.level else { continue }
            let gap = max(0, run.first.timeIntervalSince(runs[i - 1].last))
            let step = Cycle.Step(level: run.level, entered: run.first.addingTimeInterval(-gap / 2), uncertainty: gap)
            if run.level < current.level {
                cycle.steps.append(step)
                out[out.count - 1] = cycle
                continue
            }
            // A rise: new battery, or just wavering?
            let above = runs[i...].prefix { $0.level > current.level }
            let lasted = above.last!.last.timeIntervalSince(run.first)
            let fellBack = i + above.count < runs.count
            let large = run.level.rawValue - current.level.rawValue >= 50
            if lasted < (large ? glitch : settle), fellBack || !large { continue }
            if cycle.startKnown, cycle.steps.count == 1, run.first.timeIntervalSince(current.entered) < afterInsert {
                cycle.steps[0].level = run.level
                out[out.count - 1] = cycle
            } else {
                out.append(Cycle(startKnown: true, steps: [step]))
            }
        }
        return out
    }

    /// Observed durations per step (latest first, at most `memory`), only steps seen from start to end.
    func durations(_ cycles: [Cycle]) -> [PumpBatteryLevel: [TimeInterval]] {
        var out: [PumpBatteryLevel: [TimeInterval]] = [:]
        for cycle in cycles.reversed() {
            for (k, step) in cycle.steps.enumerated().dropLast() where k > 0 || cycle.startKnown {
                let next = cycle.steps[k + 1]
                let d = next.entered.timeIntervalSince(step.entered)
                guard d > 0, step.uncertainty + next.uncertainty <= max(6 * 3600, 0.3 * d) else { continue }
                if out[step.level, default: []].count < memory { out[step.level, default: []].append(d) }
            }
        }
        return out
    }

    /// nil without a current value.
    public func outlook(_ runs: [BatteryRun], now: Date) -> BatteryOutlook? {
        guard let last = runs.last, now.timeIntervalSince(last.last) <= maxStaleness else { return nil }
        let cycles = cycles(runs)
        guard let cycle = cycles.last, let current = cycle.steps.last else { return nil }
        let inserted = cycle.startKnown ? cycle.steps[0].entered : nil
        // The reported step is shown as it is; the calculation ignores wavering.
        var out = BatteryOutlook(level: last.level, inserted: inserted, state: .learning, batteries: 0)
        if current.level <= .low {
            out.state = .replace
            return out
        }
        let known = durations(cycles)
        let ahead = PumpBatteryLevel.allCases.filter { $0 > .low && $0 <= current.level }
        guard ahead.allSatisfy({ known[$0] != nil }) else { return out }

        var early = 0.0, mid = 0.0, late = 0.0
        for level in ahead {
            let d = known[level]!.sorted()
            // One battery says little about the spread, several show it themselves.
            var lo = d.count == 1 ? d[0] * 0.65 : d.first! * 0.85
            var hi = d.count == 1 ? d[0] * 1.35 : d.last! * 1.15
            var m = d.count % 2 == 1 ? d[d.count / 2] : (d[d.count / 2 - 1] + d[d.count / 2]) / 2
            if level == current.level {
                let typical = m
                let elapsed = max(0, now.timeIntervalSince(current.entered))
                lo = max(0, lo - elapsed)
                hi = max(hi - elapsed, typical * 0.25)   // already longer than ever before
                m = max(m - elapsed, hi / 2)
                m = min(m, hi)
                // Insertion not seen: part of this step passed before the log started.
                if cycle.steps.count == 1, !cycle.startKnown { lo = 0; m = min(m, hi / 2) }
            }
            early += lo; mid += m; late += hi
        }
        out.batteries = ahead.map { known[$0]!.count }.min() ?? 0
        out.state = .lowAt(.init(date: now.addingTimeInterval(mid), earliest: now.addingTimeInterval(early),
                                 latest: now.addingTimeInterval(late)))
        return out
    }
}
