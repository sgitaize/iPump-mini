// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import MiniMedKit

final class InsightTests: XCTestCase {
    private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private let noon = Date(timeIntervalSince1970: 1_790_000_000 - 1_790_000_000.truncatingRemainder(dividingBy: 86400) + 12 * 3600)

    private func readings(_ values: [Int], end: Date) -> [GlucoseReading] {
        values.enumerated().map { i, v in
            GlucoseReading(date: end.addingTimeInterval(Double(i - values.count + 1) * 300), mgdl: v, trendMgdlPerMin: nil, sessionOffsetMinutes: nil)
        }
    }

    /// Same synthetic windows through the original C code (OpenMinimed/PebbleOS): meal score and forecast.
    func testNetsMatchTheOriginal() {
        let expected: [(Float, Float)] = [
            (-7.1552, 97.082), (-4.5806, 143.354), (-3.7833, 159.177), (-1.5916, 214.251), (-1.5947, 242.249),
            (-1.8683, 240.239), (-1.2903, 289.747), (-1.2002, 325.505), (-0.9004, 347.946), (-1.5071, 388.020),
        ]
        for (s, want) in expected.enumerated() {
            let bg = (0..<48).map { k -> Float in
                let rise = k > 40 ? (k - 40) * s : 0
                let wiggle = (k * k * (s + 1) + 7 * k) % (9 + s)
                return Float(100 + 5 * s + 3 * rise + wiggle)
            }
            let angle = 2 * Double.pi * Double(s * 143) / 1440
            let f = Float(s)
            let w = InsightWindow(bg: bg, insulin: (0..<48).map { (7 * $0 + s) % 11 == 0 ? 1.5 : 0.05 },
                                  carbs: (0..<48).map { $0 == 10 + 3 * s ? 30 : 0 },
                                  todSin: Float(sin(angle)), todCos: Float(cos(angle)), ema: [0.5 * f, f, 3 * f, 5 * f])
            XCTAssertEqual(MealDetector.score(w), want.0, accuracy: 0.01)
            XCTAssertEqual(GlucoseForecast.predict(w), want.1, accuracy: 0.05)
        }
    }

    func testWindowPlacesValuesInCells() {
        var r = readings((0..<48).map { 100 + $0 }, end: noon)
        r.remove(at: 20)                                   // gap: previous value stays
        r.removeFirst(3)                                   // unknown start: first value
        let t = [
            Treatment(id: 1, date: noon.addingTimeInterval(-600), kind: .carbs, value: 20),
            Treatment(id: 2, date: noon.addingTimeInterval(-590), kind: .bolus, value: 2),
            Treatment(id: 3, date: noon.addingTimeInterval(-300), kind: .autoBasal, value: 0.1),
        ]
        let w = InsightWindow.latest(readings: r, treatments: t, calendar: utc)!
        XCTAssertEqual(w.bg[0], 103); XCTAssertEqual(w.bg[20], 119); XCTAssertEqual(w.bg[47], 147)
        XCTAssertEqual(w.filled, 44); XCTAssertEqual(w.filledLastHour, 12)
        XCTAssertEqual(w.carbs[45], 20); XCTAssertEqual(w.insulin[45], 2); XCTAssertEqual(w.insulin[46], 0.1)
        XCTAssertEqual(w.ema, [0, 0, 0, 0])
        XCTAssertEqual(w.todCos, -1, accuracy: 0.001)
    }

    func testProfileBasalOnlyWithoutSmartGuard() {
        let t = [
            Treatment(id: 1, date: noon.addingTimeInterval(-4 * 3600), kind: .basalChange, value: 1.2),
            Treatment(id: 2, date: noon.addingTimeInterval(-3 * 3600), kind: .suspend, value: nil),
            Treatment(id: 3, date: noon.addingTimeInterval(-2 * 3600), kind: .resume, value: nil),
            Treatment(id: 4, date: noon.addingTimeInterval(-3600), kind: .basalChange, value: 0),
        ]
        let b = BasalTimeline(t)
        XCTAssertEqual(b.units(from: noon.addingTimeInterval(-5 * 3600), to: noon), 2.4, accuracy: 0.001)
        let auto = [t[0], Treatment(id: 9, date: noon.addingTimeInterval(-600), kind: .autoBasal, value: 0.1)]
        XCTAssertEqual(BasalTimeline(auto).rate(at: noon), 0)
    }

    // MARK: Meals

    /// Flat, then a steep rise that ends at `noon`.
    private let meal = [Int](repeating: 110, count: 40) + [114, 121, 131, 143, 157, 172, 187, 201]
    private func hint(_ values: [Int], _ t: [Treatment] = [], last: Date? = nil, now: Date? = nil) -> MealHint? {
        MealDetector.check(readings: readings(values, end: noon), treatments: t, sensitivity: .veryHigh, lastHint: last,
                           now: now ?? noon, calendar: utc)
    }

    func testMealHint() {
        let h = hint(meal)
        XCTAssertEqual(h?.mgdl, 201)
        XCTAssertEqual(h?.rise, 80)
        XCTAssertNil(hint([Int](repeating: 160, count: 48)))
        XCTAssertNil(hint([Int](repeating: 110, count: 47) + [140]), "a single jump")
    }

    func testMealHintStaysQuiet() {
        func t(_ kind: Treatment.Kind, _ minutes: Double, _ v: Double) -> [Treatment] {
            [Treatment(id: 1, date: noon.addingTimeInterval(-minutes * 60), kind: kind, value: v)]
        }
        XCTAssertNil(hint(meal, t(.carbs, 40, 40)), "meal entered")
        XCTAssertNil(hint(meal, t(.carbs, 20, 8)), "snack just entered")
        XCTAssertNil(hint(meal, t(.bolus, 30, 2)), "manual bolus")
        XCTAssertNotNil(hint(meal, t(.autoCorrection, 10, 0.5)), "auto correction does not explain the rise")
        XCTAssertNil(hint(meal, last: noon.addingTimeInterval(-3600)), "one hint in two hours")
        XCTAssertNil(hint(meal, now: noon.addingTimeInterval(900)), "old value")
        var low = meal; low[43] = 65
        XCTAssertNil(hint(low), "low treated")
        XCTAssertNil(hint(Array(meal.suffix(20))), "too many gaps")
    }

    // MARK: Forecast score

    func testForecastScore() {
        let r = readings((0..<600).map { Int(150 + 50 * sin(Double($0) / 9)) }, end: noon)
        let s = GlucoseForecast.score(readings: r, treatments: [], calendar: utc)
        XCTAssertNotNil(s)
        XCTAssertLessThan(s!.error, s!.unchangedError)
        XCTAssertNil(GlucoseForecast.score(readings: Array(r.suffix(60)), treatments: [], calendar: utc))
        XCTAssertNil(GlucoseForecast.latest(readings: r, treatments: [], now: noon.addingTimeInterval(1200), calendar: utc))
        XCTAssertEqual(GlucoseForecast.latest(readings: r, treatments: [], now: noon, calendar: utc)?.date, noon.addingTimeInterval(1800))
    }

    // MARK: Statistics

    func testStatistics() throws {
        let values = (0..<(3 * 288)).map { i in i % 10 == 0 ? 60 : i % 10 == 1 ? 200 : 125 }
        let t = [
            Treatment(id: 1, date: noon.addingTimeInterval(-2 * 86400), kind: .bolus, value: 10),
            Treatment(id: 2, date: noon.addingTimeInterval(-86400), kind: .autoBasal, value: 6),
            Treatment(id: 3, date: noon.addingTimeInterval(-3600), kind: .carbs, value: 100),
        ]
        let s = try XCTUnwrap(GlucoseStatistics(readings: readings(values, end: noon), treatments: t, days: 3, low: 70, high: 180, now: noon, calendar: utc))
        XCTAssertEqual([s.below, s.inRange, s.above], [10, 80, 10])
        XCTAssertEqual(s.coverage, 100)
        XCTAssertEqual(s.mean, 126, accuracy: 0.2)
        XCTAssertEqual(s.gmi, 6.32, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.insulin).total, 8, accuracy: 0.001)   // two days of history
        XCTAssertEqual(try XCTUnwrap(s.carbs), 50, accuracy: 0.001)
        XCTAssertEqual(s.typicalDay.count, 48)
        XCTAssertEqual(s.typicalDay[0].median, 125)
        XCTAssertNil(GlucoseStatistics(readings: [], treatments: t, days: 3, low: 70, high: 180, now: noon))
        let week = try XCTUnwrap(GlucoseStatistics(readings: readings(values, end: noon), treatments: [], days: 7, low: 70, high: 180, now: noon, calendar: utc))
        XCTAssertEqual(week.coverage, 43)
        XCTAssertNil(week.insulin)
    }

    // MARK: Pump messages

    func testAlarmDetails() {
        XCTAssertEqual(PumpAlarmDetail(type: 0x321, aux: [6, 0]), .wait(minutes: 120, atMost: true))
        XCTAssertNil(PumpAlarmDetail(type: 0x321, aux: [9, 0]))
        XCTAssertNil(PumpAlarmDetail(type: 0x321, aux: []))
        XCTAssertEqual(PumpAlarmDetail(type: 0x312, aux: [20, 3]), .at(minuteOfDay: 200))
        XCTAssertNil(PumpAlarmDetail(type: 0x312, aux: [70, 3]))
        XCTAssertEqual(PumpAlarmDetail(type: 0x06A, aux: [5, 30]), .reservoirLasts(minutes: 330))
        XCTAssertEqual(PumpAlarmDetail(type: 0x323, aux: [64, 0, 5, 2]), .glucoseSuspended(mgdl: 64, minuteOfDay: 125))
        XCTAssertEqual(PumpAlarmDetail(type: 0x069, aux: [0xC8, 0, 0, 0xFF]), .unitsLeft(20))
        XCTAssertEqual(PumpAlarmDetail(type: 0x34B, aux: [1, 2, 3, 4, 5, 6]), .valuesUntil(minuteOfDay: 365))
        XCTAssertEqual(PumpAlarmDetail(type: 0x335, aux: [1, 0]), .deliverySuspended)
        XCTAssertNil(PumpAlarmDetail(type: 0x335, aux: [0, 0]))
    }

    func testAnnunciationWithDetails() throws {
        // flags: AuxInfo 1–3 present, silenced. Sensor updating, up to 2 h.
        let raw: [UInt8] = [0x10, 0xF0, 5, 0, 0, 0, 10, 0] + [0x47, 7, 0, 0x21, 0xF3, 0x33, 1, 2, 3, 4, 6, 0]
        let r = try HistoryRecord(raw)
        XCTAssertEqual(r.event, .annunciation(id: 7, type: 0x321, status: 0x33, silenced: true, aux: [6, 0]))
        let m = try XCTUnwrap(PumpMessage(TimedHistoryEvent(sequence: 5, date: noon, event: r.event)))
        XCTAssertEqual(m.title, "Sensor wird aktualisiert")
        XCTAssertEqual(m.detail, .wait(minutes: 120, atMost: true))
        XCTAssertTrue(m.silenced)
        XCTAssertFalse(m.isConfirmed)
    }

    func testMessageSources() throws {
        func message(_ e: HistoryEvent) -> PumpMessage? { PumpMessage(TimedHistoryEvent(sequence: 1, date: noon, event: e)) }
        XCTAssertEqual(message(.deliveryStopped(reason: 0x0A))?.title, "Abgabe gestoppt: vor einem Tief")
        XCTAssertEqual(message(.deliveryStopped(reason: 8))?.isUnknown, true)
        XCTAssertEqual(message(.smartGuardTransition(state: 3))?.category, .smartGuard)
        XCTAssertEqual(message(.annunciation(id: 1, type: 0x999, status: 0x33))?.isUnknown, true)
        XCTAssertNil(message(.meal(grams: 20)))
        XCTAssertEqual(PumpAlarms.info(for: 0x02B).urgent, true)
    }
}
