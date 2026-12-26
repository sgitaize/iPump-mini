// SPDX-License-Identifier: GPL-3.0-or-later
import MiniMedKit
import PDFKit
import XCTest
@testable import OpenMinipump

final class GlucoseArchiveTests: XCTestCase {
    private let now = Fixtures.t0

    private func days(_ from: Int, _ to: Int, _ mgdl: Int = 120) -> [GlucoseReading] {
        stride(from: from, to: to, by: -1).map { Fixtures.reading(mgdl, minutesAgo: Double($0) * 1440, now: now) }
    }

    func testMergeKeepsOldValuesAndReplacesTheRest() {
        let old = GlucoseArchive.Content(readings: days(100, 5), treatments: [])
        let new = old.merged(readings: days(14, 0, 150), treatments: [], now: now)
        XCTAssertEqual(new.readings.count, 92, "nothing older than 92 days, no duplicates")
        XCTAssertEqual(new.readings.filter { $0.mgdl == 150 }.count, 14)
        XCTAssertEqual(new.readings, new.readings.sorted { $0.date < $1.date })
    }

    func testEmptyStoreDoesNotEraseTheArchive() {
        let old = GlucoseArchive.Content(readings: days(50, 0), treatments: [Treatment(id: 1, date: now.addingTimeInterval(-86400), kind: .bolus, value: 2)])
        XCTAssertEqual(old.merged(readings: [], treatments: [], now: now), old)
    }

    func testSavesTwiceADayAtMost() async {
        let url = Fixtures.tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let a = GlucoseArchive(url: url)
        a.saveIfDue(readings: days(14, 0), treatments: [], now: now)
        a.saveIfDue(readings: days(14, 0, 200), treatments: [], now: now.addingTimeInterval(3600))
        let first = await a.load()
        XCTAssertEqual(Set(first.readings.map(\.mgdl)), [120])
        a.saveIfDue(readings: days(14, 0, 200), treatments: [], now: now.addingTimeInterval(13 * 3600))
        let second = await a.load()
        XCTAssertEqual(Set(second.readings.map(\.mgdl)), [200])
    }

    func testDamagedFileIsNotOverwritten() async throws {
        let url = Fixtures.tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("broken".utf8).write(to: url)
        let a = GlucoseArchive(url: url)
        a.saveIfDue(readings: days(14, 0), treatments: [], now: Date().addingTimeInterval(86400))
        let c = await a.load()
        XCTAssertTrue(c.readings.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), Data("broken".utf8))
    }

    @MainActor
    func testStoreHandsItsHistoryToTheArchive() async {
        let url = Fixtures.tempFile()
        let archive = url.deletingPathExtension().appendingPathExtension("archive.json")
        defer { [url, archive].forEach { try? FileManager.default.removeItem(at: $0) } }
        let store = DataStore(fileURL: url)
        store.add(Fixtures.reading(110, minutesAgo: 5))
        let h = await store.history()
        XCTAssertEqual(h.readings.map(\.mgdl), [110])
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
    }

    @MainActor
    func testDemoHistoryCoversNinetyDaysWithoutTouchingTheDisk() async throws {
        let url = Fixtures.tempFile()
        let store = DataStore(fileURL: url)
        store.loadDemoData()
        let h = await store.history()
        let r = try XCTUnwrap(GlucoseReport(readings: h.readings, treatments: h.treatments, days: 90, low: 70, high: 180, now: Date()))
        XCTAssertGreaterThanOrEqual(r.statistics.coverage, 99)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("archive.json").path))
    }
}

final class ReportPDFTests: XCTestCase {
    override func setUp() { Fixtures.useGerman() }
    override func tearDown() { Prefs.defaults.removeObject(forKey: Prefs.languageKey) }

    @MainActor
    private func page(days: Int, name: String = "") async throws -> PDFDocument {
        let store = DataStore(fileURL: Fixtures.tempFile())
        store.loadDemoData()
        let h = await store.history(), now = Date()
        let r = try XCTUnwrap(GlucoseReport(readings: h.readings, treatments: h.treatments, days: days, low: 70, high: 180, now: now))
        let p = ReportPage(report: r, firstValue: h.readings.first?.date, name: name, low: 70, high: 180, unit: .mgdl, created: now)
        return try XCTUnwrap(PDFDocument(data: try XCTUnwrap(p.pdf())))
    }

    @MainActor
    func testOnePageA4WithText() async throws {
        let pdf = try await page(days: 90, name: "Max Mustermann")
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertEqual(pdf.page(at: 0)?.bounds(for: .mediaBox).size, ReportPage.size)
        let text = try XCTUnwrap(pdf.string)
        for part in ["Glukosebericht", "Max Mustermann", "Vergleich", "Kein Medizinprodukt"] {
            XCTAssertTrue(text.contains(part), "\(part) missing in: \(text)")
        }
    }

    @MainActor
    func testShortReportHasNoComparison() async throws {
        let text = try await page(days: 14).string ?? ""
        XCTAssertFalse(text.contains("Vergleich"))
    }
}

final class WeekPlanTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    override func setUp() { Fixtures.useGerman() }
    override func tearDown() { Prefs.defaults.removeObject(forKey: Prefs.languageKey) }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testNextSundayEvening() {
        let plan = WeekPlan(weekday: 1, hour: 18, calendar: cal)
        XCTAssertEqual(plan.next(after: date("2026-12-26T10:00:00+01:00")), date("2026-12-27T18:00:00+01:00"))
        XCTAssertEqual(plan.next(after: date("2026-12-27T18:00:00+01:00")), date("2027-01-03T18:00:00+01:00"))
        // Across the change to summer time it stays 18 o'clock.
        XCTAssertEqual(plan.next(after: date("2027-03-27T10:00:00+01:00")), date("2027-03-28T18:00:00+02:00"))
    }

    func testText() {
        let now = date("2026-12-27T18:00:00+01:00")
        func values(_ days: Double) -> [GlucoseReading] {
            (0..<Int(days * 288)).reversed().map { i in
                Fixtures.reading(Double(i) > 7 * 288 && i % 2 == 0 ? 220 : 120, minutesAgo: Double(i) * 5, now: now)
            }
        }
        func text(_ r: [GlucoseReading]) -> String { WeekPlan.text(WeekReview(readings: r, low: 70, high: 180, now: now, calendar: cal)) }
        XCTAssertTrue(text(values(14)).hasPrefix("Du warst 100 % der Zeit im Zielbereich, letzte Woche waren es 5"), text(values(14)))
        XCTAssertEqual(text(values(6.7)), "Du warst 100 % der Zeit im Zielbereich.")
        XCTAssertEqual(text(values(1)), "Tippe hier, um deine Woche anzusehen.", "too few values for a figure")
        XCTAssertEqual(text([]), "Tippe hier, um deine Woche anzusehen.")
    }

    func testOffByDefault() { XCTAssertFalse(Feature.weekReview.isOnByDefault) }
}

final class WatchPayloadTests: XCTestCase {
    private func snapshot(_ updated: Date) -> WidgetSnapshot {
        WidgetSnapshot(points: [.init(date: updated, mgdl: 120)], trendRate: 0.4, iob: 1.2, updatedAt: updated)
    }

    func testRoundTripAsPropertyList() throws {
        let p = WatchPayload(enabled: true, snapshot: snapshot(Fixtures.t0), unit: "mmol", low: 80, high: 160, language: "it")
        XCTAssertTrue(PropertyListSerialization.propertyList(p.message, isValidFor: .binary), "WatchConnectivity only takes such values")
        XCTAssertEqual(WatchPayload(message: p.message), p)
        XCTAssertNil(WatchPayload(message: WatchPayload.request))
    }

    func testOlderValueNeverReplacesANewerOne() {
        let old = snapshot(Fixtures.t0), new = snapshot(Fixtures.t0.addingTimeInterval(300))
        XCTAssertFalse(WatchPayload(enabled: true, snapshot: old).isNewer(than: new))
        XCTAssertTrue(WatchPayload(enabled: true, snapshot: new).isNewer(than: old))
        XCTAssertTrue(WatchPayload(enabled: true, snapshot: old).isNewer(than: nil))
        XCTAssertTrue(WatchPayload(enabled: false, snapshot: nil).isNewer(than: new), "switching off always counts")
    }

    /// Six hours of values have to fit into one transfer (65 KB).
    func testSizeOfSixHours() throws {
        var s = snapshot(Fixtures.t0)
        s.points = (0..<72).map { .init(date: Fixtures.t0.addingTimeInterval(Double($0) * 300), mgdl: 120) }
        let data = try XCTUnwrap(WatchPayload(enabled: true, snapshot: s).message.values.first as? Data)
        XCTAssertLessThan(data.count, 20_000)
    }
}
