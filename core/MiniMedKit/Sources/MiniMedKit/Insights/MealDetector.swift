// SPDX-FileCopyrightText: 2026 Pal Marci
// SPDX-License-Identifier: Apache-2.0
//
// Forgotten meal detector: features, net and conditions ported from OpenMinimed/PebbleOS
// minimed_meal.c. Changed for iPump-mini: Swift, and extra conditions (gaps, recent manual bolus,
// a clear rise) in `check`.
import Foundation

/// How early the hint comes; the raw value is the threshold in percent.
public enum MealSensitivity: Int, CaseIterable, Codable, Sendable {
    case low = 21, medium = 15, high = 12, veryHigh = 10
}

public struct MealHint: Equatable, Sendable {
    /// Time of the reading that triggered the hint.
    public let date: Date
    public let mgdl: Int
    /// Rise within the last 30 minutes, mg/dL.
    public let rise: Int
    /// Output of the net in percent, for the log.
    public let percent: Double
}

public enum MealDetector {
    /// Time between two hints.
    public static let pause: TimeInterval = 2 * 3600
    static let manualBolusPause: TimeInterval = 3600
    static let minimumRise: Float = 10

    /// Hint if the newest reading looks like a meal nobody entered. `readings` and `treatments`
    /// sorted by date; the pump history must have been read completely right before.
    public static func check(readings: [GlucoseReading], treatments: [Treatment], sensitivity: MealSensitivity,
                             lastHint: Date?, now: Date, calendar: Calendar = .current) -> MealHint? {
        guard let last = readings.last, abs(now.timeIntervalSince(last.date)) < 10 * 60 else { return nil }
        if let lastHint, now.timeIntervalSince(lastHint) < pause { return nil }
        // Someone who just gave insulin by hand has the meal in mind.
        if treatments.contains(where: { $0.kind == .bolus && $0.date > now.addingTimeInterval(-manualBolusPause) }) { return nil }
        guard let w = InsightWindow.latest(readings: readings, treatments: treatments, calendar: calendar),
              w.isComplete, gateOpen(w) else { return nil }
        let rise = w.bg[47] - w.bg[41]
        let percent = percent(score(w))
        // One high reading alone may be a sensor jump: the one before must have risen too.
        guard rise >= minimumRise, w.bg[46] - w.bg[41] >= minimumRise / 2, percent >= Double(sensitivity.rawValue) else { return nil }
        return MealHint(date: last.date, mgdl: last.mgdl, rise: Int(rise), percent: percent)
    }

    /// The rise is not explained by an entry, a treated low or a normal morning rise.
    static func gateOpen(_ w: InsightWindow) -> Bool {
        let new = InsightWindow.cells - 1
        guard w.bg[new] >= 126 else { return false }
        for k in 0...new where w.carbs[k] > 15 || (w.carbs[k] > 0 && k >= new - 9) { return false }
        return !w.bg[(new - 6)...].contains { $0 < 70 }
    }

    static func percent(_ score: Float) -> Double { 100 / (1 + exp(-Double(score))) }

    static func score(_ w: InsightWindow) -> Float {
        let h1 = dense(MealModel.w1, MealModel.s1, MealModel.b1, features(w), relu: true)
        let h2 = dense(MealModel.w2, MealModel.s2, MealModel.b2, h1, relu: true)
        return dense(MealModel.w3, MealModel.s3, MealModel.b3, h2, relu: false)[0]
    }

    private static func dense(_ w: [Int8], _ scale: Float, _ b: [Float], _ x: [Float], relu: Bool) -> [Float] {
        b.indices.map { o in
            var acc: Float = 0
            for i in x.indices { acc += Float(w[o * x.count + i]) * x[i] }
            let y = acc * scale + b[o]
            return relu ? max(0, y) : y
        }
    }

    private static func features(_ w: InsightWindow) -> [Float] {
        let new = InsightWindow.cells - 1, lag = 9
        let g = w.bg[new]
        func rise(_ k: Int) -> Float { g - w.bg[new - k] }
        func ins(_ j: Int) -> Float { min(20, max(0, w.insulin[new - lag - j])) }

        var f: [Float] = [(g - 120) / 60]
        for k in [1, 2, 3, 4, 6, 9, 12] { f.append(rise(k) / 30) }
        f.append((2 * rise(2) - rise(4)) / 20)
        f.append((2 * rise(3) - rise(6)) / 30)
        f.append((2 * rise(6) - rise(12)) / 40)

        // The last two hours against the newest reading: highest, lowest, age of the lowest.
        var hi: Float = -1e9, lo: Float = 1e9, lowest = 1
        for k in 1...24 {
            let d = -rise(k)
            hi = max(hi, d)
            if d < lo { lo = d; lowest = k }
        }
        f += [hi / 60, -lo / 60, Float(lowest) / 24]

        // Four hours: mean and standard deviation of the difference to the newest reading.
        let diffs = (1...new).map { -rise($0) }
        let mean = diffs.reduce(0, +) / Float(new)
        let variance = diffs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(new)
        f += [mean / 60, variance.squareRoot() / 60]

        // Insulin 45–60, 60–90, 90–120, 120–180 and more than 180 minutes ago.
        for (a, b) in [(0, 3), (3, 9), (9, 15), (15, 27), (27, 39)] {
            f.append(log1p((a..<b).reduce(0) { $0 + ins($1) } * 2) / 2)
        }
        let first = (0..<39).first { ins($0) >= 0.5 } ?? 39
        let biggest = (0..<39).map(ins).max() ?? 0
        f += [Float(first + lag) / 48, log1p(biggest * 2) / 2, w.todSin, w.todCos]
        return f
    }
}
