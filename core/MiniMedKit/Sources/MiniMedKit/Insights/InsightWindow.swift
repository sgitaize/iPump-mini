// SPDX-License-Identifier: GPL-3.0-or-later
// Input of the meal and forecast nets: the last four hours in 5-minute cells. Window layout after
// OpenMinimed/PebbleOS minimed_predict.c, but built from the stored readings and treatments.
import Foundation

/// Basal insulin delivered by the pump's own profile. While SmartGuard runs, the basal insulin
/// comes as micro boluses (`.autoBasal`) and this is 0. Unknown before the first rate change.
struct BasalTimeline {
    private let steps: [(date: Date, rate: Double)]
    private let automatic: [Date]

    /// `treatments` sorted by date.
    init(_ treatments: [Treatment]) {
        var steps: [(Date, Double)] = [], rate = 0.0, suspended = false
        for t in treatments {
            switch t.kind {
            case .basalChange: rate = max(0, t.value ?? 0)
            case .suspend: suspended = true
            case .resume: suspended = false
            default: continue
            }
            steps.append((t.date, suspended ? 0 : rate))
        }
        self.steps = steps.map { (date: $0.0, rate: $0.1) }
        automatic = treatments.filter { $0.kind == .autoBasal }.map(\.date)
    }

    /// Units per hour at `date`.
    func rate(at date: Date) -> Double {
        let i = steps.partitionIndex { $0.date > date }
        guard i > 0, steps[i - 1].rate > 0 else { return 0 }
        let a = automatic.partitionIndex { $0 > date }
        if a > 0, date.timeIntervalSince(automatic[a - 1]) < 30 * 60 { return 0 }
        return steps[i - 1].rate
    }

    /// Units between two times, in 5-minute steps.
    func units(from: Date, to: Date) -> Double {
        guard steps.contains(where: { $0.rate > 0 }) else { return 0 }
        var sum = 0.0, t = from
        while t < to {
            sum += rate(at: t) * min(300, to.timeIntervalSince(t)) / 3600
            t += 300
        }
        return sum
    }
}

extension RandomAccessCollection where Index == Int {
    /// First index for which `after` is true; the collection must be ordered by it.
    func partitionIndex(where after: (Element) -> Bool) -> Int {
        var lo = startIndex, hi = endIndex
        while lo < hi {
            let mid = (lo + hi) / 2
            if after(self[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}

public struct InsightWindow: Sendable {
    public static let cells = 48
    static let cellSeconds = 300.0
    /// Insulin and carbs before the window still count: the slowest sum fades with 180 min.
    private static let warmUp = 288

    /// Oldest first; the last cell is the newest reading.
    var bg: [Float]
    var insulin: [Float]
    var carbs: [Float]
    var todSin: Float
    var todCos: Float
    /// Decaying insulin (2) and carb (2) sums at the start of the window.
    var ema: [Float]

    /// Time of the newest reading.
    public internal(set) var newest: Date
    /// Cells with a real reading: whole window and last hour.
    public internal(set) var filled: Int
    public internal(set) var filledLastHour: Int

    /// Few enough gaps for the nets.
    public var isComplete: Bool { filled >= 40 && filledLastHour >= 10 }

    init(bg: [Float], insulin: [Float], carbs: [Float], todSin: Float, todCos: Float, ema: [Float]) {
        self.bg = bg; self.insulin = insulin; self.carbs = carbs
        self.todSin = todSin; self.todCos = todCos; self.ema = ema
        newest = .distantPast; filled = Self.cells; filledLastHour = 12
    }

    /// Window that ends at `readings[end]`. Both arrays sorted by date, oldest first.
    init(readings: [GlucoseReading], end: Int, treatments: [Treatment], basal: BasalTimeline, calendar: Calendar) {
        let n = Self.cells, last = readings[end].date
        func cell(_ date: Date) -> Int { n - 1 + Int((date.timeIntervalSince(last) / Self.cellSeconds).rounded()) }

        var seen = [Float?](repeating: nil, count: n)
        var i = end
        while i >= 0 {
            let k = cell(readings[i].date)
            if k < 0 { break }
            if seen[k] == nil { seen[k] = Float(readings[i].mgdl) }   // newest value of a cell
            i -= 1
        }
        var fill = seen.compactMap { $0 }.first ?? 0
        bg = seen.map { v in fill = v ?? fill; return fill }
        filled = seen.filter { $0 != nil }.count
        filledLastHour = seen.suffix(12).filter { $0 != nil }.count
        newest = last

        let total = Self.warmUp + n
        var ins = [Float](repeating: 0, count: total), carb = ins
        let start = last.addingTimeInterval(-(Double(total) - 0.5) * Self.cellSeconds)
        for t in treatments[treatments.partitionIndex { $0.date >= start }...] {
            let k = cell(t.date) + Self.warmUp
            if k >= total { break }
            guard k >= 0, let v = t.value, v > 0 else { continue }
            switch t.kind {
            case .bolus, .autoCorrection, .autoBasal: ins[k] += Float(v)
            case .carbs: carb[k] += Float(v)
            default: break
            }
        }
        for k in 0..<total {
            let date = last.addingTimeInterval(Double(k - total + 1) * Self.cellSeconds)
            ins[k] += Float(basal.rate(at: date) * Self.cellSeconds / 3600)
        }
        var sums = [Float](repeating: 0, count: 4)
        for k in 0..<Self.warmUp { GlucoseForecast.step(&sums, insulin: ins[k], carbs: carb[k]) }
        ema = sums
        insulin = Array(ins[Self.warmUp...])
        carbs = Array(carb[Self.warmUp...])

        let c = calendar.dateComponents([.hour, .minute], from: last)
        let angle = 2 * Double.pi * Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) / 1440
        todSin = Float(sin(angle))
        todCos = Float(cos(angle))
    }

    /// Window of the newest reading; nil without readings.
    public static func latest(readings: [GlucoseReading], treatments: [Treatment], calendar: Calendar = .current) -> InsightWindow? {
        guard !readings.isEmpty else { return nil }
        return InsightWindow(readings: readings, end: readings.count - 1, treatments: treatments,
                             basal: BasalTimeline(treatments), calendar: calendar)
    }
}
