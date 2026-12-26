// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import MiniMedKit

final class GlucoseReportTests: XCTestCase {
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    /// A Sunday, 18:00 UTC.
    private let sunday = Date(timeIntervalSince1970: 1_760_292_000)

    private func series(_ values: [Int], from start: Date = Date(timeIntervalSince1970: 1_760_000_000)) -> [GlucoseReading] {
        values.enumerated().map { GlucoseReading(date: start.addingTimeInterval(Double($0) * 300), mgdl: $1, trendMgdlPerMin: nil, sessionOffsetMinutes: nil) }
    }

    /// One value every 5 minutes for `days` until `now`.
    private func history(days: Double, now: Date, _ value: (Date) -> Int) -> [GlucoseReading] {
        let n = Int(days * 288)
        return (0..<n).map { i in
            let d = now.addingTimeInterval(-Double(n - 1 - i) * 300)
            return GlucoseReading(date: d, mgdl: value(d), trendMgdlPerMin: nil, sessionOffsetMinutes: nil)
        }
    }

    func testRunOfLowValuesIsOneLow() {
        let e = LowEpisode.find(in: series([100, 65, 60, 58, 66, 80, 90, 95, 100, 110]), low: 70)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].minutes, 20)
        XCTAssertEqual(e[0].lowest, 58)
    }

    func testShortDipDoesNotCount() {
        XCTAssertTrue(LowEpisode.find(in: series([100, 65, 66, 80, 90, 95, 100]), low: 70).isEmpty)
    }

    func testBriefRecoveryDoesNotSplitALow() {
        let e = LowEpisode.find(in: series([100, 65, 60, 62, 72, 66, 60, 64, 90, 95, 100, 105]), low: 70)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].minutes, 35)
    }

    func testTwoLows() {
        let e = LowEpisode.find(in: series([65, 60, 62, 65, 90, 95, 100, 105, 65, 60, 62, 65, 90, 95, 100, 110]), low: 70)
        XCTAssertEqual(e.count, 2)
    }

    func testLowDoesNotSpanAGap() {
        let a = series([65, 60, 62, 65])
        let b = series([60, 62, 65, 64], from: a.last!.date.addingTimeInterval(3 * 3600))
        let e = LowEpisode.find(in: a + b, low: 70)
        XCTAssertEqual(e.map(\.minutes), [15, 15])
    }

    func testOpenLowAtTheEndCounts() {
        XCTAssertEqual(LowEpisode.find(in: series([100, 65, 60, 62, 61]), low: 70).count, 1)
        XCTAssertTrue(LowEpisode.find(in: [], low: 70).isEmpty)
    }

    func testReportOfNinetyDays() throws {
        // Older than 30 days: 200, afterwards 120; a night low (2:00–2:30) every day.
        let cal = utc
        let r = history(days: 90, now: sunday) { d in
            let c = cal.dateComponents([.hour, .minute], from: d)
            if c.hour == 2, c.minute! < 30 { return 60 }
            return d < self.sunday.addingTimeInterval(-30 * 86400) ? 200 : 120
        }
        let report = try XCTUnwrap(GlucoseReport(readings: r, treatments: [], days: 90, low: 70, high: 180, now: sunday, calendar: cal))
        XCTAssertEqual(report.parts.count, 3)
        XCTAssertEqual(report.parts.map { $0.statistics!.inRange }, [0, 0, 98])
        XCTAssertEqual(report.parts.last?.to, sunday)
        XCTAssertEqual(report.lows.count, 90)
        XCTAssertEqual(report.nightLows, 90)
        XCTAssertEqual(report.dayLows, 0)
        XCTAssertEqual(report.longestLow?.minutes, 30)
    }

    func testPartsDependOnThePeriod() throws {
        let r = history(days: 20, now: sunday) { _ in 120 }
        func parts(_ days: Int) throws -> [GlucoseReport.Part] {
            try XCTUnwrap(GlucoseReport(readings: r, treatments: [], days: days, low: 70, high: 180, now: sunday, calendar: utc)).parts
        }
        XCTAssertTrue(try parts(14).isEmpty)
        XCTAssertEqual(try parts(30).map { $0.statistics != nil }, [false, true, true, true])
        XCTAssertEqual(try parts(90).map { $0.statistics != nil }, [false, false, true])
        XCTAssertNil(GlucoseReport(readings: [], treatments: [], days: 14, low: 70, high: 180, now: sunday))
    }

    func testWeekReview() throws {
        let start = utc.date(byAdding: .day, value: -6, to: utc.startOfDay(for: sunday))!
        let r = history(days: 20, now: sunday) { d in
            if d < start { return self.utc.component(.hour, from: d) < 12 ? 120 : 220 }   // half in range
            return self.utc.isDate(d, inSameDayAs: start) ? 220 : 120                    // Monday out, rest in
        }
        let w = try XCTUnwrap(WeekReview(readings: r, low: 70, high: 180, now: sunday, calendar: utc))
        XCTAssertEqual(w.from, start)
        XCTAssertEqual(w.days.count, 7)
        XCTAssertEqual(w.days.first?.inRange, 0)
        XCTAssertEqual(w.days.last?.inRange, 100)
        XCTAssertEqual(w.statistics.inRange, 85)
        XCTAssertEqual(w.previous?.inRange, 52)
        XCTAssertEqual(w.lows, 0)
        XCTAssertEqual(w.previousLows, 0)
        XCTAssertNotEqual(w.bestDay?.date, start)
    }

    func testWeekWithoutHistoryHasNoComparison() throws {
        let w = try XCTUnwrap(WeekReview(readings: history(days: 1, now: sunday) { _ in 120 }, low: 70, high: 180, now: sunday, calendar: utc))
        XCTAssertNil(w.previous)
        XCTAssertNil(w.previousLows)
        XCTAssertNil(w.days.first?.inRange)
        XCTAssertNil(WeekReview(readings: [], low: 70, high: 180, now: sunday, calendar: utc))
    }
}
