// SPDX-FileCopyrightText: 2026 Morten Fyhn Amundsen
// SPDX-FileCopyrightText: 2026 Pal Marci
// SPDX-License-Identifier: Apache-2.0
//
// 30-minute glucose forecast, ported from OpenMinimed/PebbleOS minimed_predict.c. Changed for
// iPump-mini: Swift, and the score is calculated from the stored readings.
//
// Research only: not a medical device, no basis for therapy decisions. Never feed it into alarms.
import Foundation

public enum GlucoseForecast {
    public static let horizon: TimeInterval = 30 * 60

    /// Forecast for 30 minutes after the newest reading, in mg/dL. Nil with too many gaps or if
    /// that reading is older than 10 minutes.
    public static func latest(readings: [GlucoseReading], treatments: [Treatment], now: Date,
                              calendar: Calendar = .current) -> (date: Date, mgdl: Int)? {
        guard let w = InsightWindow.latest(readings: readings, treatments: treatments, calendar: calendar),
              w.isComplete, abs(now.timeIntervalSince(w.newest)) < 10 * 60 else { return nil }
        return (w.newest.addingTimeInterval(horizon), Int(clamped(predict(w)).rounded()))
    }

    private static func clamped(_ v: Float) -> Float { min(400, max(40, v)) }

    /// One 5-minute step of the decaying insulin and carb sums.
    static func step(_ ema: inout [Float], insulin: Float, carbs: Float) {
        let d = PredictModel.emaDecay
        ema[0] = ema[0] * d[0] + insulin
        ema[1] = ema[1] * d[1] + insulin
        ema[2] = ema[2] * d[2] + carbs
        ema[3] = ema[3] * d[3] + carbs
    }

    static func predict(_ w: InsightWindow) -> Float {
        var ema = w.ema
        for k in 0..<(InsightWindow.cells - 1) { step(&ema, insulin: w.insulin[k], carbs: w.carbs[k]) }
        return net(bg: Array(w.bg.suffix(13)), todSin: w.todSin, todCos: w.todCos, ema: ema)
    }

    /// `bg`: 13 readings, oldest first. `ema`: sums including the last finished cell.
    static func net(bg b: [Float], todSin: Float, todCos: Float, ema: [Float]) -> Float {
        let now = b[12]
        let d5 = now - b[11], d10 = now - b[10], d30 = now - b[6]
        let mean = b[1...].reduce(0, +) / 12
        let variance = b[1...].reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / 12
        var t: [Float] = [d5, d10, now - b[9], d30, now - b[0]]
        t += [d5 - (b[11] - b[10]), now - 120, max(0, 70 - now), max(0, now - 180), abs(d5)]
        t += [d5 * d10 / 10, (now - 120) * d5 / 100, (now - 120) * d30 / 100, variance.squareRoot()]
        t += [todSin, todCos] + ema

        let m = PredictModel.self
        var out = m.b2
        for j in m.b1.indices {
            var acc: Float = 0
            for i in t.indices { acc += Float(m.w1[j * t.count + i]) * ((t[i] - m.mu[i]) * m.isd[i]) }
            acc = acc * m.sW1 + Float(m.b1[j]) * m.sB1
            if acc > 0 { out += acc * Float(m.w2[j]) * m.sW2 }
        }
        return out * m.ys + m.ym + now
    }

    // MARK: Score

    /// Typical error (RMSE) of past forecasts against "the value stays as it is".
    public struct Score: Equatable, Sendable {
        public let count: Int
        public let error: Double
        public let unchangedError: Double
    }

    /// Repeats the forecast for the stored readings (at most one per 15 minutes) and compares it
    /// with what the sensor showed 30 minutes later. Slow for two weeks: not on the main thread.
    public static func score(readings: [GlucoseReading], treatments: [Treatment], minimum: Int = 50,
                             calendar: Calendar = .current) -> Score? {
        let basal = BasalTimeline(treatments)
        var sum = 0.0, flat = 0.0, count = 0, next = Date.distantPast
        for end in readings.indices {
            let r = readings[end]
            guard r.date >= next else { continue }
            let due = r.date.addingTimeInterval(horizon)
            let i = readings.partitionIndex { $0.date >= due.addingTimeInterval(-150) }
            guard i < readings.count, readings[i].date <= due.addingTimeInterval(150) else { continue }
            let w = InsightWindow(readings: readings, end: end, treatments: treatments, basal: basal, calendar: calendar)
            guard w.isComplete else { continue }
            next = r.date.addingTimeInterval(15 * 60 - 30)
            let actual = Double(readings[i].mgdl)
            sum += pow(Double(clamped(predict(w))) - actual, 2)
            flat += pow(Double(r.mgdl) - actual, 2)
            count += 1
        }
        guard count >= max(1, minimum) else { return nil }
        return Score(count: count, error: (sum / Double(count)).squareRoot(), unchangedError: (flat / Double(count)).squareRoot())
    }
}
