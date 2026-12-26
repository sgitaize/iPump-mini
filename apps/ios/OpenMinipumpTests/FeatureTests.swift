// SPDX-License-Identifier: GPL-3.0-or-later
// Out-of-range display and alarm, meal hint, pump message log, reminders, switches.
import XCTest
import MiniMedKit
@testable import OpenMinipump

@MainActor
final class FeatureTests: XCTestCase {
    private var file: URL!
    private var store: DataStore!
    private var engine: AlarmEngine!
    private let now = Date()
    private static let keys = Feature.allCases.map(\.key) + [
        Feature.mealSensitivityKey, "alarmConfig", "alarmMutedUntil", "alarmSnoozes", "alarmLastFired", "alarmSeenPump", "alarmSensorState",
    ]

    override func setUp() async throws {
        Fixtures.useGerman()
        for k in Self.keys { UserDefaults.standard.removeObject(forKey: k) }
        UserDefaults.standard.set(false, forKey: DemoMode.key)
        file = Fixtures.tempFile()
        store = DataStore(fileURL: file)
        engine = AlarmEngine()
    }

    override func tearDown() async throws {
        for k in Self.keys { UserDefaults.standard.removeObject(forKey: k) }
        try? FileManager.default.removeItem(at: file)
    }

    private func status(_ state: Int, connectivity: Int = 1) -> PumpStatus {
        Fixtures.decode(#"{"therapyControlState":85,"operationalState":150,"reservoirUnits":142,"reservoirAttached":true,"sensorConnectivity":\#(connectivity),"sensorMessageState":\#(state)}"#)
    }

    func testDefaults() {
        XCTAssertTrue(Feature.outOfRange.isOn)
        XCTAssertFalse(Feature.mealHint.isOn)
        XCTAssertFalse(Feature.forecast.isOn)
        XCTAssertEqual(Feature.mealSensitivity, .medium)
    }

    // MARK: Out of range

    func testBelowRangeReplacesTheLastValue() {
        store.add(Fixtures.reading(58, minutesAgo: 5, offset: 1))
        store.setStatus(status(0x00))
        XCTAssertEqual(store.displayed?.mgdl, 58)
        store.setStatus(status(0x09))
        XCTAssertEqual(store.displayed?.mgdl, OutOfRange.below)
        XCTAssertEqual(store.latest?.mgdl, 58, "the marker is never stored as a value")
        XCTAssertEqual(GlucoseUnit.mgdl.format(OutOfRange.below), "< 50")
        XCTAssertEqual(GlucoseUnit.mmol.format(OutOfRange.below), "< 2,8")
        XCTAssertEqual(GlucoseUnit.mgdl.format(OutOfRange.above), "> 400")
        let s = WidgetBridge.makeSnapshot(store: store)
        XCTAssertEqual(s.latest?.mgdl, OutOfRange.below)
        XCTAssertNil(s.delta); XCTAssertNil(s.trendRate)
        XCTAssertTrue(GlucoseSpeech.sentence(s, unit: .mgdl).hasPrefix("Unter 50 mg/dL"))
        XCTAssertFalse(store.shared.get().readings.contains { OutOfRange.isMarker($0.mgdl) }, "API and upload never see the marker")
        store.setStatus(status(0x09, connectivity: 5))
        XCTAssertNil(store.outOfRange, "signal lost: nothing is known")
        store.setStatus(status(0x09))
        Feature.outOfRange.isOn = false
        XCTAssertEqual(store.displayed?.mgdl, 58)
    }

    func testNewValueEndsOutOfRange() {
        store.setStatus(status(0x09), at: now.addingTimeInterval(-300))
        XCTAssertNotNil(store.outOfRange)
        store.add(Fixtures.reading(62, minutesAgo: 0, offset: 2))
        XCTAssertEqual(store.displayed?.mgdl, 62)
    }

    private func marker(_ v: Int, at date: Date) -> GlucoseReading {
        GlucoseReading(date: date, mgdl: v, trendMgdlPerMin: nil, sessionOffsetMinutes: nil)
    }

    func testBelowRangeAlarmsUrgentlyAndRepeats() {
        engine.muteAll(minutes: 60)
        engine.outOfRange(marker(OutOfRange.below, at: now), now: now)
        XCTAssertEqual(engine.lastFired["urgentLow"], now, "not silenced by the global mute")
        let soon = now.addingTimeInterval(120), later = now.addingTimeInterval(300)
        engine.outOfRange(marker(OutOfRange.below, at: soon), now: soon)
        XCTAssertEqual(engine.lastFired["urgentLow"], now)
        engine.outOfRange(marker(OutOfRange.below, at: later), now: later)
        XCTAssertEqual(engine.lastFired["urgentLow"], later)
        engine.evaluate(marker(110, at: later), now: later)
        XCTAssertNil(engine.lastFired["urgentLow"])
    }

    func testOutOfRangeFollowsTheAlarmSettings() {
        engine.config.glucose[.urgentLow]?.enabled = false
        engine.outOfRange(marker(OutOfRange.below, at: now), now: now)
        XCTAssertNotNil(engine.lastFired["low"], "the plain low alarm steps in")
        engine.outOfRange(marker(OutOfRange.above, at: now), now: now)
        XCTAssertNotNil(engine.lastFired["high"])
        XCTAssertNil(engine.lastFired["low"])
        engine.sensorStatus(status(0x09), now: now)
        XCTAssertNil(engine.lastFired["sensor"], "no second alarm as a sensor problem")
        Feature.outOfRange.isOn = false
        UserDefaults.standard.removeObject(forKey: "alarmSensorState")
        engine.sensorStatus(status(0x09), now: now)
        XCTAssertNotNil(engine.lastFired["sensor"])
    }

    // MARK: Meal

    func testMealHintOnlyWhenSwitchedOn() {
        let now = Calendar.current.date(bySettingHour: 12, minute: 30, second: 0, of: now)!   // the net knows the time of day
        let values = [Int](repeating: 110, count: 40) + [114, 121, 131, 143, 157, 172, 187, 201]
        let r = values.enumerated().map { i, v in marker(v, at: now.addingTimeInterval(Double(i - 47) * 300)) }
        let t = (0..<200).map { Treatment(id: UInt32($0), date: now.addingTimeInterval(Double($0 - 199) * 300), kind: .autoBasal, value: 0.07) }
        engine.checkMeal(readings: r, treatments: t, now: now)
        XCTAssertNil(engine.lastFired["meal"])
        Feature.mealHint.isOn = true
        engine.checkMeal(readings: r, treatments: t, now: now)
        XCTAssertEqual(engine.lastFired["meal"], now)
    }

    // MARK: Pump messages

    private func alert(_ seq: UInt32, _ id: UInt16, _ code: UInt16, _ status: UInt8, hoursAgo: Double, aux: [UInt8] = []) -> PumpMessage {
        PumpMessage(id: seq, date: now.addingTimeInterval(-hoursAgo * 3600), source: .alert, code: code, alertID: id, status: status, aux: aux)
    }

    func testMessageLogMergesAndGroups() {
        store.addMessages([alert(2, 7, 0x321, 0x55, hoursAgo: 1), alert(1, 7, 0x321, 0x33, hoursAgo: 2, aux: [6, 0])])
        store.addMessages([alert(2, 7, 0x321, 0x55, hoursAgo: 1), alert(3, 8, 0x069, 0x33, hoursAgo: 0.5), alert(4, 9, 0x069, 0x33, hoursAgo: 31 * 24)])
        XCTAssertEqual(store.pumpMessages.map(\.id), [1, 2, 3], "no duplicates, nothing older than 30 days")
        let e = PumpMessageLog.entries(store.pumpMessages)
        XCTAssertEqual(e.map(\.id), [3, 1])
        XCTAssertNotNil(e[1].confirmedAt)
        XCTAssertEqual(PumpMessageText.explanation(e[1].message, unit: .mgdl),
                       "Dauert bis zu 2 h. Vorübergehend keine Sensorwerte. Bitte abwarten, die Pumpe meldet sich.")
        XCTAssertEqual(PumpMessageText.code(e[1].message), "Code 801")
        XCTAssertEqual(PumpMessageLog.latestSensorAlert(store.pumpMessages, now: now)?.id, 2)
        XCTAssertEqual(DataStore(fileURL: file).pumpMessages, store.pumpMessages)
    }

    // MARK: Battery

    func testBatteryLogIsBuiltFromTheOldHistory() throws {
        store.setStatus(status(0))
        store.setPumpBattery(75)
        XCTAssertEqual(store.batteryRuns.map(\.level), [.high])
        // A store written by an older version has no battery log yet.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["batteryRuns"] = nil; json["pumpMessages"] = nil; json["statusAt"] = nil
        json["supplyHistory"] = [["date": now.addingTimeInterval(-7200).timeIntervalSinceReferenceDate, "battery": 100],
                                 ["date": now.addingTimeInterval(-3600).timeIntervalSinceReferenceDate, "battery": 75]]
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        XCTAssertEqual(DataStore(fileURL: file).batteryRuns.map(\.level), [.full, .high])
    }

    func testBatteryTexts() {
        XCTAssertEqual(BatteryFormat.level(.high, since: now.addingTimeInterval(-86400), now: now), "Hoch, seit gestern")
        let o = BatteryModel().outlook(DataStore.demoBatteryRuns(now: now), now: now)!
        XCTAssertEqual(o.batteries, 2)
        XCTAssertTrue(BatteryFormat.outlook(o, now: now).hasPrefix("Schwach ab ca. "))
        XCTAssertTrue(BatteryFormat.basis(o)!.hasPrefix("Geschätzt aus deinen letzten 2 Batterien. Eingesetzt am "))
    }

    // MARK: Reminders

    private let berlin: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }
    private func plan(_ now: Date, _ kinds: Set<ReminderKind> = Set(ReminderKind.allCases)) -> ReminderPlan {
        ReminderPlan(now: now, enabled: kinds, quiet: QuietHours(from: 22, to: 7), calendar: berlin)
    }

    func testSensorReminders() {
        XCTAssertEqual(plan(at(2, 12)).sensor(end: at(5, 15)).map(\.date), [at(4, 15), at(5, 12)])
        // Ends at 06:00: 3 h before is at night, the morning is too late, so the evening before.
        XCTAssertEqual(plan(at(2, 12)).sensor(end: at(5, 6)).map(\.date), [at(4, 7), at(4, 21, 59)])
        XCTAssertEqual(plan(at(5, 0)).sensor(end: at(5, 15)).map(\.date), [at(5, 12)], "nothing for the past")
        XCTAssertTrue(plan(at(2, 12), []).sensor(end: at(5, 15)).isEmpty)
    }

    func testInfusionSetReminder() {
        let h = [(at(1, 9), 40.0), (at(2, 10), 12), (at(2, 11), 250), (at(3, 9), 210), (at(3, 10), 213)]
            .map { SupplySample(date: $0.0, reservoir: $0.1, battery: nil) }
        let change = ReminderPlan.lastSetChange(h)
        XCTAssertEqual(change, at(2, 11), "a small rise is no change")
        XCTAssertEqual(plan(at(3, 12)).infusionSet(lastChange: change).map(\.date), [at(4, 20)])
        XCTAssertTrue(plan(at(4, 21)).infusionSet(lastChange: change).isEmpty)
        XCTAssertNil(ReminderPlan.lastSetChange([]))
    }

    func testReservoirReminder() {
        func outcome(_ empty: Date) -> SupplyOutcome {
            .ready(SupplyPrediction(current: 20, basis: at(3, 12), empty: SupplyEstimate(date: empty, earliest: empty.addingTimeInterval(-3600), latest: empty.addingTimeInterval(3600)),
                                    alarm: nil, confidence: 1, daysOfData: 5))
        }
        XCTAssertEqual(plan(at(3, 12)).reservoir(outcome(at(4, 3))).map(\.date), [at(3, 20)])
        XCTAssertTrue(plan(at(3, 12)).reservoir(outcome(at(4, 15))).isEmpty, "lasts the night")
        XCTAssertTrue(plan(at(3, 12)).reservoir(outcome(at(3, 16))).isEmpty, "empty before the evening: the pump warns")
        XCTAssertTrue(plan(at(3, 12)).reservoir(.noData).isEmpty)
    }

    func testBatteryReminderWaitsForTheMorning() {
        XCTAssertEqual(plan(at(3, 23)).battery(level: .low).map(\.date), [at(4, 7)])
        XCTAssertTrue(plan(at(3, 12)).battery(level: .medium).isEmpty)
    }

    func testQuietHours() {
        let q = QuietHours(from: 22, to: 7)
        XCTAssertEqual(q.after(at(3, 23), calendar: berlin), at(4, 7))
        XCTAssertEqual(q.after(at(3, 2), calendar: berlin), at(3, 7))
        XCTAssertEqual(q.after(at(3, 12), calendar: berlin), at(3, 12))
        XCTAssertEqual(q.before(at(3, 2), calendar: berlin), at(2, 21, 59))
        XCTAssertEqual(QuietHours(from: 7, to: 7).after(at(3, 2), calendar: berlin), at(3, 2))
    }
}
