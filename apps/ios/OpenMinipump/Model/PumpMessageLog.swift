// SPDX-License-Identifier: GPL-3.0-or-later
// Log of the pump's own messages and the texts for their details.
import Foundation
import MiniMedKit

enum PumpMessageLog {
    static let retention: TimeInterval = 30 * 86400
    static let maxMessages = 500

    /// Merges messages from a history read (deduplicated by sequence number). True if something is new.
    static func merge(_ incoming: [PumpMessage], into log: inout [PumpMessage], now: Date) -> Bool {
        let known = Set(log.map(\.id)), oldest = now.addingTimeInterval(-retention)
        let new = incoming.filter { !known.contains($0.id) && $0.date >= oldest }
        guard !new.isEmpty else { return false }
        log = Array((log + new).filter { $0.date >= oldest }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.suffix(maxMessages))
        return true
    }

    /// One alert as the user sees it: the pump writes it again when its state changes.
    struct Entry: Identifiable, Equatable {
        var message: PumpMessage
        var confirmedAt: Date?
        var id: UInt32 { message.id }
    }

    /// Newest first.
    static func entries(_ log: [PumpMessage]) -> [Entry] {
        var out: [Entry] = []
        var open: [UInt16: Int] = [:]
        for m in log {
            if let alert = m.alertID, let i = open[alert], out[i].message.code == m.code,
               m.date.timeIntervalSince(out[i].message.date) < 86400 {
                if m.isConfirmed, out[i].confirmedAt == nil { out[i].confirmedAt = m.date }
                continue
            }
            out.append(Entry(message: m, confirmedAt: m.isConfirmed ? m.date : nil))
            if let alert = m.alertID { open[alert] = out.count - 1 }
        }
        return out.reversed()
    }

    /// Latest sensor alert of the last hours, for more than "sensor problem".
    static func latestSensorAlert(_ log: [PumpMessage], now: Date) -> PumpMessage? {
        log.last { $0.source == .alert && $0.category == .sensor && now.timeIntervalSince($0.date) < 3 * 3600 }
    }
}

enum PumpMessageText {
    static func title(_ m: PumpMessage) -> String { L10n.tr(m.title) }

    /// Decimal, as the pump and its manual write it.
    static func code(_ m: PumpMessage) -> String { L10n.tr("Code %d", Int(m.code)) }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return L10n.tr("%d min", minutes) }
        return minutes % 60 == 0 ? L10n.tr("%d h", minutes / 60) : L10n.tr("%d h %d min", minutes / 60, minutes % 60)
    }

    static func time(_ minuteOfDay: Int) -> String {
        let day = Calendar.current.startOfDay(for: Date())
        let date = Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day) ?? day
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func detail(_ d: PumpAlarmDetail, unit: GlucoseUnit) -> String {
        func glucose(_ v: Int) -> String { unit.format(v) + " " + unit.label }
        switch d {
        case .at(let m): return L10n.tr("Zeitpunkt: %@", time(m))
        case .glucose(let v): return L10n.tr("Sensorwert %@", glucose(v))
        case .glucoseSuspended(let v, let m): return L10n.tr("Sensorwert %@, Zeitpunkt %@", glucose(v), time(m))
        case .unitsLeft(let u): return L10n.tr("Noch %@ im Reservoir", insulinUnits(u, 0))
        case .unitsDelivered(let u): return L10n.tr("%@ abgegeben", insulinUnits(u, 2))
        case .bolusStopped(let p, let d): return L10n.tr("%@ von %@ abgegeben", insulinUnits(d, 2), insulinUnits(p, 2))
        case .reservoirLasts(let m): return L10n.tr("Reservoir reicht noch %@", duration(m))
        case .setAge(let days): return L10n.tr("Letzter Katheterwechsel vor %d Tagen", days)
        case .wait(let m, let atMost): return atMost ? L10n.tr("Dauert bis zu %@", duration(m)) : L10n.tr("Dauert etwa %@", duration(m))
        case .valuesUntil(let m): return L10n.tr("Sensorwerte nur noch bis %@", time(m))
        case .deliverySuspended: return L10n.tr("Die Insulinabgabe ist gestoppt")
        case .subtype(let n): return L10n.tr("Unterart %d (Bedeutung noch nicht bekannt)", n)
        }
    }

    /// What the pump's documentation says about the alert, if it helps.
    static func advice(_ m: PumpMessage) -> String? {
        guard m.source == .alert else { return nil }
        switch m.code {
        case 0x321: return L10n.tr("Gerade kommen keine Sensorwerte. Warte, bis sich die Pumpe meldet.")
        case 0x346: return L10n.tr("Sensorwerte können bis zu 2 Stunden fehlen.")
        case 0x31B: return L10n.tr("Verbindung zwischen Transmitter und Sensor prüfen.")
        case 0x30D: return L10n.tr("Abstand zu anderen elektronischen Geräten halten. Die Signalsuche dauert bis zu 15 Minuten.")
        case 0x335, 0x336: return L10n.tr("Zeitgrenze der automatischen Abgabe erreicht. Blutzucker messen und in die Pumpe eingeben.")
        default: return nil
        }
    }

    /// Detail and advice in one line, nil if the title already says everything.
    static func explanation(_ m: PumpMessage, unit: GlucoseUnit) -> String? {
        let parts = [m.detail.map { detail($0, unit: unit) + "." }, advice(m)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
