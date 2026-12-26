// SPDX-License-Identifier: GPL-3.0-or-later
// Details the pump attaches to its alerts (AuxInfo 3–6), by type: OpenMinimed idd-service.md and
// PythonPumpConnector history/data.py; wait times of "sensor updating" from OpenMinimed/PebbleOS.
import Foundation

/// The part of an alert that says more than its title. Values that are not documented yet
/// (occlusion type, calibration type, reminder name) stay raw numbers.
public enum PumpAlarmDetail: Equatable, Sendable {
    /// Time of day on the pump, minutes since midnight (e.g. "delivery resumed at 03:20").
    case at(minuteOfDay: Int)
    case glucose(mgdl: Int)
    case glucoseSuspended(mgdl: Int, minuteOfDay: Int)
    case unitsLeft(Double)
    case unitsDelivered(Double)
    case bolusStopped(programmed: Double, delivered: Double)
    case reservoirLasts(minutes: Int)
    case setAge(days: Int)
    /// Sensor updating: how long it will take, at most or about.
    case wait(minutes: Int, atMost: Bool)
    /// Sensor values stop at this time of day unless calibrated.
    case valuesUntil(minuteOfDay: Int)
    case deliverySuspended
    /// Number with a meaning that is not documented yet.
    case subtype(Int)

    public init?(type: UInt16, aux: [UInt8]) {
        func byte(_ i: Int) -> Int? { i < aux.count ? Int(aux[i]) : nil }
        func u16(_ i: Int) -> Int? { byte(i).flatMap { lo in byte(i + 1).map { lo | $0 << 8 } } }
        func clock(_ i: Int) -> Int? {   // minutes first, then hours
            guard let m = byte(i), let h = byte(i + 1), m < 60, h < 24 else { return nil }
            return h * 60 + m
        }
        func mgdl(_ i: Int) -> Int? {
            guard let raw = u16(i) else { return nil }
            let v = MedFloat.decode16(UInt16(raw))
            guard v >= 20, v <= 600 else { return nil }   // also false for NaN
            return Int(v.rounded())
        }
        func units(_ i: Int) -> Double? {
            guard let lo = u16(i), let hi = u16(i + 2) else { return nil }
            let v = MedFloat.decode32(UInt32(lo) | UInt32(hi) << 16)
            guard v >= 0, v <= 1000 else { return nil }
            return v
        }
        var detail: PumpAlarmDetail?
        switch type {
        case 0x312, 0x327, 0x32F, 0x365: detail = clock(0).map { .at(minuteOfDay: $0) }
        case 0x322, 0x329, 0x330, 0x33B: detail = mgdl(0).map { .glucose(mgdl: $0) }
        case 0x323:
            if let g = mgdl(0) { detail = clock(2).map { .glucoseSuspended(mgdl: g, minuteOfDay: $0) } ?? .glucose(mgdl: g) }
        case 0x069: detail = units(0).map { .unitsLeft($0) }
        case 0x047, 0x048: detail = units(0).map { .unitsDelivered($0) }
        case 0x033:
            if let p = units(0), let d = units(4) { detail = .bolusStopped(programmed: p, delivered: d) }
        case 0x06A:   // hours first here
            if let h = byte(0), let m = byte(1), m < 60 { detail = .reservoirLasts(minutes: h * 60 + m) }
        case 0x06D: detail = byte(0).map { .setAge(days: $0) }
        case 0x321:
            switch byte(0) {
            case 0, 4: detail = .wait(minutes: 180, atMost: true)
            case 1: detail = .wait(minutes: 30, atMost: true)
            case 2: detail = .wait(minutes: 90, atMost: true)
            case 3: detail = .wait(minutes: 90, atMost: false)
            case 5: detail = .wait(minutes: 60, atMost: true)
            case 6: detail = .wait(minutes: 120, atMost: true)
            case 7: detail = .wait(minutes: 120, atMost: false)
            default: break
            }
        case 0x345, 0x34C: detail = clock(0).map { .valuesUntil(minuteOfDay: $0) }
        case 0x34B: detail = clock(4).map { .valuesUntil(minuteOfDay: $0) }
        case 0x334: if byte(2) == 1 { detail = .deliverySuspended }
        case 0x335, 0x336: if byte(0) == 1 { detail = .deliverySuspended }
        case 0x007, 0x06C, 0x307: detail = byte(0).map { .subtype($0) }
        default: break
        }
        guard let detail else { return nil }
        self = detail
    }
}

/// One entry of the pump's message log: alert, stop or restart of the delivery, SmartGuard change.
public struct PumpMessage: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case alert, stopped, restarted, smartGuard }

    /// Pump history sequence number.
    public let id: UInt32
    public let date: Date
    public let source: Source
    /// Alert type, or the reason / state for the other sources.
    public let code: UInt16
    /// Alerts: number of this alert on the pump; the same alert is written again when it is confirmed.
    public let alertID: UInt16?
    public let status: UInt8?
    public let silenced: Bool
    public let aux: [UInt8]

    public init(id: UInt32, date: Date, source: Source, code: UInt16, alertID: UInt16? = nil,
                status: UInt8? = nil, silenced: Bool = false, aux: [UInt8] = []) {
        self.id = id; self.date = date; self.source = source; self.code = code
        self.alertID = alertID; self.status = status; self.silenced = silenced; self.aux = aux
    }

    public init?(_ e: TimedHistoryEvent) {
        switch e.event {
        case .annunciation(let alert, let type, let status, let silenced, let aux):
            guard type != 0 else { return nil }   // no alert, only a placeholder
            self.init(id: e.sequence, date: e.date, source: .alert, code: type, alertID: alert, status: status, silenced: silenced, aux: aux)
        case .deliveryStopped(let reason): self.init(id: e.sequence, date: e.date, source: .stopped, code: UInt16(reason))
        case .deliveryRestarted(let reason): self.init(id: e.sequence, date: e.date, source: .restarted, code: UInt16(reason))
        case .smartGuardTransition(let state): self.init(id: e.sequence, date: e.date, source: .smartGuard, code: UInt16(state))
        default: return nil
        }
    }

    public var detail: PumpAlarmDetail? { source == .alert ? PumpAlarmDetail(type: code, aux: aux) : nil }
    public var isConfirmed: Bool { status == 0x55 }

    /// True if the title is only a number because nobody documented this one yet.
    public var isUnknown: Bool {
        switch source {
        case .alert: !PumpAlarms.isKnown(code)
        default: Self.reasons[source]?[code] == nil
        }
    }

    /// German source text, localised by the app.
    public var title: String {
        if source == .alert { return PumpAlarms.info(for: code).title }
        if let t = Self.reasons[source]?[code] { return t }
        switch source {
        case .stopped: return "Abgabe gestoppt"
        case .restarted: return "Abgabe fortgesetzt"
        default: return "SmartGuard geändert"
        }
    }

    public var category: PumpAlarmCategory {
        switch source {
        case .alert: PumpAlarms.info(for: code).category
        case .stopped, .restarted: .delivery
        case .smartGuard: .smartGuard
        }
    }

    private static let reasons: [Source: [UInt16: String]] = [
        .stopped: [
            0x01: "Abgabe gestoppt: Alarm",
            0x02: "Du hast die Abgabe gestoppt",
            0x03: "Abgabe gestoppt: automatische Abschaltung",
            0x04: "Abgabe gestoppt: niedriger SG-Wert",
            0x05: "Abgabe gestoppt: Reservoir sitzt nicht richtig",
            0x0A: "Abgabe gestoppt: vor einem Tief",
        ],
        .restarted: [
            0x01: "Du hast die Abgabe fortgesetzt",
            0x02: "Abgabe fortgesetzt: Alarm bestätigt",
            0x03: "Du hast die Abgabe nach einer Tief-Abschaltung fortgesetzt",
            0x04: "Abgabe fortgesetzt: maximale Pause erreicht",
            0x05: "Abgabe fortgesetzt: Wert erholt sich",
            0x06: "Abgabe fortgesetzt: Tief-Abschaltung ausgeschaltet",
        ],
        .smartGuard: [
            0x00: "SmartGuard gestartet",
            0x01: "Du hast SmartGuard beendet",
            0x02: "SmartGuard beendet: Alarm",
            0x03: "SmartGuard beendet: zu lange in Sicherheitsbasal",
            0x04: "SmartGuard beendet: hoher SG",
        ],
    ]
}
