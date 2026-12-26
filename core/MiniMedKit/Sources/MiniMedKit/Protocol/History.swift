// SPDX-License-Identifier: GPL-3.0-or-later
// IDD History Data records (IDS + Medtronic events), read via the IDD RACP.
// Record layout and event formats from OpenMinimed (PythonPumpConnector history/data.py,
// Documentation/idd-service.md). Records arrive SAKE-encrypted and are decrypted first.
import Foundation

/// Decoded IDD history event types the app uses (Medtronic types 0xF0xx and IDS types).
public enum HistoryEvent: Equatable, Sendable {
    /// Pump clock reference (local time, no time zone). Later records count their
    /// relative offset (seconds) from the latest reference.
    case referenceTime(DateComponents)
    case bolusDelivered(id: UInt16, fastUnits: Double, extendedUnits: Double, durationMinutes: UInt16)
    /// Second part of a delivered bolus (follows part 1). Activation type (IDS): 0x33 manual,
    /// 0x3C recommended (bolus wizard), 0x55 recommendation changed by the user,
    /// 0x5A commanded (SmartGuard auto correction).
    case bolusDeliveredDetails(activationType: UInt8?)
    /// SmartGuard auto basal (micro bolus).
    case autoBasal(units: Double)
    case meal(grams: Double)
    case bgReading(mgdl: Double)
    case calibration(mgdl: Double, accepted: Bool)
    /// `byAlgorithm`: SmartGuard took over the basal delivery; it then arrives as `autoBasal`
    /// micro boluses and the rate of this record is not delivered on top.
    case basalRateChanged(oldUnitsPerHour: Double, newUnitsPerHour: Double, byAlgorithm: Bool = false)
    case deliveryStopped(reason: UInt8)
    case deliveryRestarted(reason: UInt8)
    /// Sensor value from the pump history; nil for special states (warm-up, out of range…).
    case sensorGlucose(mgdl: Int?)
    /// Pump alert/alarm (Annunciation Consolidated). Status: 0x33 pending, 0x3C snoozed,
    /// 0x55 confirmed. Type without the 0xF000 marker.
    /// `silenced`: the pump raised it quietly (its own alert settings). `aux`: details that
    /// depend on the type, see `PumpAlarmDetail`.
    case annunciation(id: UInt16, type: UInt16, status: UInt8, silenced: Bool = false, aux: [UInt8] = [])
    /// SmartGuard started (0) or ended (1 user, 2 alarm, 3 safe basal timeout, 4 high SG).
    case smartGuardTransition(state: UInt8)
    case other(type: UInt16)
}

/// One IDD history record: event type, sequence number, offset to the reference time and the decoded event.
public struct HistoryRecord: Equatable, Sendable {
    public let eventType: UInt16
    public let sequence: UInt32
    /// Seconds since the latest reference time event.
    public let relativeOffset: UInt16
    public let event: HistoryEvent
    /// Sensor values only: minutes from the reference time to the measurement. The pump writes
    /// values it received late (transmitter out of range) behind a newer reference time, so this
    /// can be negative while `relativeOffset` only says when the record was written.
    public let sampleOffsetMinutes: Int16?

    /// Parses a decrypted history record (after the E2E-CRC check).
    public init(_ data: [UInt8]) throws {
        var r = ByteReader(data)
        eventType = try r.u16()
        sequence = try r.u32()
        relativeOffset = try r.u16()
        event = try Self.parseEvent(type: eventType, &r)
        sampleOffsetMinutes = eventType == 0xF00C ? Int16(bitPattern: UInt16(data[8]) | UInt16(data[9]) << 8) : nil
    }

    /// kg/L as used by the pump for BG values → mg/dL.
    static func mgdl(fromKgPerL value: Double) -> Double { (value * 100_000).rounded() }

    private static func parseEvent(type: UInt16, _ r: inout ByteReader) throws -> HistoryEvent {
        switch type {
        case 0xF00E: // NGP reference time: recording reason + date-time
            _ = try r.u8()
            var c = DateComponents()
            c.year = Int(try r.u16())
            c.month = Int(try r.u8())
            c.day = Int(try r.u8())
            c.hour = Int(try r.u8())
            c.minute = Int(try r.u8())
            c.second = Int(try r.u8())
            try r.expectEnd()
            return .referenceTime(c)
        case 0x0069: // Bolus Delivered P1
            let id = try r.u16()
            _ = try r.u8() // bolus type
            let fast = try r.float32()
            let ext = try r.float32()
            let duration = try r.u16()
            try r.expectEnd()
            return .bolusDelivered(id: id, fastUnits: fast, extendedUnits: ext, durationMinutes: duration)
        case 0x0096: // Bolus Delivered P2: flags, start time offset, [activation], [end reason], [annunciation]
            let flags = try r.u8()
            _ = try r.u32()
            let activation: UInt8? = flags & 0x01 != 0 ? try r.u8() : nil
            if flags & 0x02 != 0 { _ = try r.u8() }
            if flags & 0x04 != 0 { _ = try r.u16() }
            try r.expectEnd()
            return .bolusDeliveredDetails(activationType: activation)
        case 0xF001: // Auto basal delivery
            _ = try r.u8()
            let units = try r.float32()
            try r.expectEnd()
            return .autoBasal(units: units)
        case 0xF005: // Meal
            let grams = try r.sfloat()
            try r.expectEnd()
            return .meal(grams: grams)
        case 0xF007: // BG reading
            _ = try r.u16() // time offset
            let bg = try r.sfloat()
            try r.expectEnd()
            return .bgReading(mgdl: mgdl(fromKgPerL: bg))
        case 0xF008, 0xF009: // Calibration complete / rejected
            _ = try r.u16()
            let bg = try r.sfloat()
            try r.expectEnd()
            return .calibration(mgdl: mgdl(fromKgPerL: bg), accepted: type == 0xF008)
        case 0x0099: // Delivered basal rate changed
            let flags = try r.u8()
            let old = try r.float32()
            let new = try r.float32()
            let context: UInt8? = flags & 0x01 != 0 ? try r.u8() : nil
            try r.expectEnd()
            return .basalRateChanged(oldUnitsPerHour: old, newUnitsPerHour: new, byAlgorithm: context == 0x55)
        case 0xF00A:
            let reason = try r.u8()
            try r.expectEnd()
            return .deliveryStopped(reason: reason)
        case 0xF00B:
            let reason = try r.u8()
            try r.expectEnd()
            return .deliveryRestarted(reason: reason)
        case 0xF00C: // SG measurement: time offset, SG, ISIG, V counter
            _ = try r.u16() // see sampleOffsetMinutes
            let sg = try r.u16()
            _ = try r.u16()
            _ = try r.u16()
            try r.expectEnd()
            // Values from 0x0300 on encode sensor states, not glucose.
            return .sensorGlucose(mgdl: sg < 0x0300 && sg >= 40 && sg <= 400 ? Int(sg) : nil)
        case 0xF010: // Annunciation Consolidated: flags, id, type (0xF…), status, timestamp, aux…
            let flags = try r.u8()
            let id = try r.u16()
            let annType = try r.u16()
            let status = try r.u8()
            // Flag bits 0–5: AuxInfo 1–6 present (2 bytes each). The first two are the pump's
            // own timestamp, the others depend on the type. Shorter records stay readable.
            let fields = (0..<6).last { flags & (1 << $0) != 0 }.map { $0 + 1 } ?? 0
            var aux: [UInt8] = []
            if fields > 2, r.remaining > 4 {
                _ = try r.u32()
                while aux.count < 2 * (fields - 2), r.remaining > 0 { aux.append(try r.u8()) }
            }
            return .annunciation(id: id, type: annType & 0x0FFF, status: status, silenced: flags & 0x40 != 0, aux: aux)
        case 0xF002: // CL1 transition
            return .smartGuardTransition(state: try r.u8())
        default:
            return .other(type: type)
        }
    }
}

/// A history event with its absolute time.
public struct TimedHistoryEvent: Equatable, Sendable {
    public let sequence: UInt32
    public let date: Date
    public let event: HistoryEvent
}

/// Turns relative history offsets into absolute dates using the NGP reference time events.
public enum HistoryTimeline {
    /// Resolves absolute times. `reference` is the latest reference time known before the
    /// first record (sequence + pump clock). Records before any reference are dropped.
    public static func resolve(_ records: [HistoryRecord], reference: (sequence: UInt32, date: Date)?,
                               timeZone: TimeZone = .current) -> (events: [TimedHistoryEvent], reference: (sequence: UInt32, date: Date)?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var ref = reference
        var out: [TimedHistoryEvent] = []
        for record in records.sorted(by: { $0.sequence < $1.sequence }) {
            if case .referenceTime(let c) = record.event {
                // Calendar rolls invalid fields over (month 13 becomes January of the next year):
                // a corrupt clock must not shift all following events, so keep the old reference.
                if let d = calendar.date(from: c),
                   calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
                    == DateComponents(year: c.year, month: c.month, day: c.day, hour: c.hour, minute: c.minute, second: c.second) {
                    ref = (record.sequence, d)
                }
                continue
            }
            guard let ref, record.sequence > ref.sequence, let seconds = secondsAfterReference(record) else { continue }
            out.append(TimedHistoryEvent(sequence: record.sequence,
                                         date: ref.date.addingTimeInterval(seconds),
                                         event: record.event))
        }
        return (out, ref)
    }

    /// Older late values than this are not trusted.
    static let maxLateMinutes = 24 * 60

    /// Seconds from the reference time to the event. For sensor values that were delivered late
    /// this is the time of the measurement, not of the record. nil: implausible, drop the record.
    static func secondsAfterReference(_ record: HistoryRecord) -> Double? {
        let written = Double(record.relativeOffset)
        guard let minutes = record.sampleOffsetMinutes else { return written }
        guard Int(minutes) >= -maxLateMinutes else { return nil }
        let measured = Double(minutes) * 60
        // Values that came in on time keep the exact seconds; the offset only has whole minutes.
        // A measurement after its own record is impossible.
        return measured > written - 90 ? written : measured
    }
}
