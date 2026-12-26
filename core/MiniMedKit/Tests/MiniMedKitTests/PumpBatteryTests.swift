// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import MiniMedKit

final class PumpBatteryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let model = BatteryModel()
    private func day(_ d: Double) -> Date { t0.addingTimeInterval(d * 86400) }

    /// Feeds (days, percent) phases as 15-minute readings; returns the log and its end.
    private func log(_ phases: [(days: Double, percent: Int?)]) -> (runs: [BatteryRun], end: Date) {
        var runs: [BatteryRun] = []
        var t = t0
        for p in phases {
            let end = t.addingTimeInterval(p.days * 86400)
            while t < end {
                if let v = p.percent { BatteryLog.record(percent: v, at: t, into: &runs) }
                t = t.addingTimeInterval(900)
            }
        }
        return (runs, t)
    }

    private func estimate(_ o: BatteryOutlook?) -> BatteryOutlook.Estimate? {
        if case .lowAt(let e)? = o?.state { return e }
        return nil
    }

    func testLevels() {
        XCTAssertEqual(PumpBatteryLevel(percent: 100), .full)
        XCTAssertEqual(PumpBatteryLevel(percent: 70), .high)
        XCTAssertEqual(PumpBatteryLevel(percent: 25), .low)
        XCTAssertEqual(PumpBatteryLevel(percent: 3), .empty)
    }

    func testLogStoresOneEntryPerStep() {
        let (runs, _) = log([(3, 100), (4, 75), (2, 50)])
        XCTAssertEqual(runs.map(\.level), [.full, .high, .medium])
        XCTAssertEqual(runs[1].last.timeIntervalSince(runs[1].first), 4 * 86400, accuracy: 1000)
    }

    /// The old model extrapolated a flat line to "more than 30 days". Without a complete
    /// battery the only honest answer is "still learning".
    func testFirstBatteryOnlyLearns() {
        let (runs, now) = log([(5, 100)])
        let o = model.outlook(runs, now: now)
        XCTAssertEqual(o?.state, .learning)
        XCTAssertNil(o?.inserted)
    }

    func testSecondBatteryIsPredictedFromTheFirst() throws {
        // First battery seen from its insertion (after an old one), then 2 days into the next.
        let (runs, now) = log([(1, 25), (3, 100), (4, 75), (3, 50), (1, 25), (2, 100)])
        let o = try XCTUnwrap(model.outlook(runs, now: now))
        XCTAssertEqual(o.level, .full)
        XCTAssertEqual(o.batteries, 1)
        XCTAssertEqual(try XCTUnwrap(o.inserted).timeIntervalSince(day(12)), 0, accuracy: 1000)
        let e = try XCTUnwrap(estimate(o))
        // 10 days until "low", 2 of them are over.
        XCTAssertEqual(e.date.timeIntervalSince(now) / 86400, 8, accuracy: 0.1)
        XCTAssertLessThan(e.earliest, day(14 + 6)); XCTAssertGreaterThan(e.latest, day(14 + 10))
    }

    func testPredictionInTheMiddleOfAStep() throws {
        let (runs, now) = log([(1, 0), (3, 100), (4, 75), (3, 50), (1, 25), (3, 100), (1.5, 75)])
        let e = try XCTUnwrap(estimate(model.outlook(runs, now: now)))
        XCTAssertEqual(e.date.timeIntervalSince(now) / 86400, 2.5 + 3, accuracy: 0.1)
    }

    func testSeveralBatteriesNarrowTheRange() throws {
        let one: [(Double, Int?)] = [(3, 100), (4, 75), (3, 50), (1, 25)]
        let single = log([(1, 25)] + one + [(1, 100)]), triple = log([(1, 25)] + one + one + one + [(1, 100)])
        let a = try XCTUnwrap(estimate(model.outlook(single.runs, now: single.end)))
        let o = model.outlook(triple.runs, now: triple.end)
        let b = try XCTUnwrap(estimate(o))
        XCTAssertEqual(o?.batteries, 3)
        XCTAssertLessThan(b.latest.timeIntervalSince(b.earliest), a.latest.timeIntervalSince(a.earliest))
    }

    func testWaveringIsNotANewBattery() {
        // One step up and down again around the threshold, up to several hours.
        let (runs, _) = log([(1, 25), (3, 100), (0.2, 75), (0.3, 100), (4, 75), (0.1, 50), (0.4, 75), (2, 50)])
        let c = model.cycles(runs)
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c[1].steps.map(\.level), [.full, .high, .medium])
    }

    func testShortGlitchIsNotANewBattery() {
        let (runs, _) = log([(3, 50), (0.04, 100), (2, 50), (1, 25)])
        XCTAssertEqual(model.cycles(runs).count, 1)
    }

    func testReplacementIsSeenAtOnce() {
        let (runs, now) = log([(3, 50), (1, 25), (0.02, 100)])
        let o = model.outlook(runs, now: now)
        XCTAssertEqual(o?.level, .full)
        XCTAssertNotNil(o?.inserted)
    }

    func testNewBatteryClimbingAfterInsertIsOneBattery() {
        let (runs, _) = log([(1, 25), (0.05, 75), (3, 100), (2, 75)])
        let c = model.cycles(runs)
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c[1].steps.map(\.level), [.full, .high])
    }

    func testEarlyReplacementAtMediumDoesNotTeachAShortStep() {
        // Replaced after 1 day on "medium": that says nothing about how long "medium" lasts.
        let (runs, now) = log([(1, 25), (3, 100), (4, 75), (1, 50), (1, 100)])
        XCTAssertNil(model.durations(model.cycles(runs))[.medium])
        XCTAssertEqual(model.outlook(runs, now: now)?.state, .learning)
    }

    func testChangeInsideALongGapIsNotLearned() {
        let (runs, _) = log([(1, 25), (2, 100), (3, nil), (3, 75), (2, 50)])
        XCTAssertNil(model.durations(model.cycles(runs))[.full])
    }

    func testLowMeansReplaceAndStaleMeansNothing() {
        let (runs, now) = log([(3, 50), (1, 25)])
        XCTAssertEqual(model.outlook(runs, now: now)?.state, .replace)
        XCTAssertNil(model.outlook(runs, now: now.addingTimeInterval(2 * 86400)))
        XCTAssertNil(model.outlook([], now: now))
    }

    func testStepLastingLongerThanEverStaysInTheFuture() throws {
        let (runs, now) = log([(1, 25), (3, 100), (4, 75), (3, 50), (1, 25), (6, 100)])
        let e = try XCTUnwrap(estimate(model.outlook(runs, now: now)))
        XCTAssertGreaterThan(e.earliest, now)
        XCTAssertLessThanOrEqual(e.earliest, e.date)
        XCTAssertLessThanOrEqual(e.date, e.latest)
    }
}
