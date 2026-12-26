// SPDX-License-Identifier: GPL-3.0-or-later
import MiniMedKit
import SwiftUI

/// Text building for the supply card (separate from the view so it can be tested).
enum SupplyFormat {
    /// "So. 14 Uhr" (hours) or with minutes ("Mi. 10:34") for exact times.
    static func day(_ date: Date, minutes: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        // German ("Do., 06 Uhr") and English ("Thu, 6 AM") mark a bare hour as a time. In the other
        // languages it would read like a day of the month ("jue, 6"), so they get "6:00".
        let bareHour = !minutes && (L10n.language == .de || L10n.language == .en)
        f.setLocalizedDateFormatFromTemplate(bareHour ? "EEEj" : "EEEjmm")
        let hour = Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
        return f.string(from: minutes ? date : hour)
    }

    /// "± 3 h" style half width of the range.
    static func margin(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 90 { return L10n.tr("%d min", max(5, (minutes + 2) / 5 * 5)) }
        if minutes < 48 * 60 { return L10n.tr("%d h", Int((Double(minutes) / 60).rounded())) }
        return L10n.tr("%d T", Int((Double(minutes) / 1440).rounded()))
    }

    static func learning(days: Double, needed: Double) -> String {
        L10n.tr("lernt noch (%@ von %d Tagen)", String(format: "%.1f", locale: L10n.locale, days), Int(needed))
    }

    static func confidence(_ c: Double) -> String {
        c >= 0.7 ? L10n.tr("ziemlich sicher") : c >= 0.4 ? L10n.tr("ungefähr") : L10n.tr("noch unsicher")
    }

    /// Main line of a row, e.g. "Reservoir reicht bis ca. So. 14 Uhr (± 3 h)".
    static func line(_ outcome: SupplyOutcome) -> String {
        switch outcome {
        case .noData: return L10n.tr("Noch keine Werte")
        case let .learning(days, needed): return learning(days: days, needed: needed)
        case let .ready(p):
            guard let e = p.empty else { return L10n.tr("reicht mehr als 30 Tage") }
            if p.current <= 0 { return L10n.tr("Reservoir ist leer") }
            return L10n.tr("reicht bis ca. %@ (± %@)", day(e.date), margin(e.margin))
        }
    }

    /// Second line: alarm threshold and confidence.
    static func detail(_ outcome: SupplyOutcome) -> String? {
        guard case let .ready(p) = outcome else { return nil }
        let limit = insulinUnits(SupplyForecaster.alarmThreshold, 0)
        var parts: [String] = []
        if let a = p.alarm {
            parts.append(a.date <= p.basis ? L10n.tr("Unter %@ erreicht", limit)
                                           : L10n.tr("Unter %@ ca. %@", limit, day(a.date)))
        }
        parts.append(confidence(p.confidence))
        return parts.joined(separator: " · ")
    }
}

/// Texts of the battery row.
enum BatteryFormat {
    private static func weekday(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate("EEE")
        return f.string(from: date)
    }

    /// "Hoch, seit gestern"
    static func level(_ level: PumpBatteryLevel, since: Date?, now: Date, calendar: Calendar = .current) -> String {
        let name = L10n.tr(level.title)
        guard let since else { return name }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: since), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return L10n.tr("%@, seit heute", name)
        case 1: return L10n.tr("%@, seit gestern", name)
        default: return L10n.tr("%@, seit %d Tagen", name, days)
        }
    }

    /// "Wird etwa zwischen Di. und Fr. schwach"; weeks ahead with dates, weekdays would be ambiguous.
    static func outlook(_ o: BatteryOutlook, now: Date, calendar: Calendar = .current) -> String {
        switch o.state {
        case .replace: return L10n.tr("Bald wechseln")
        case .learning: return L10n.tr("Eine Schätzung gibt es ab der nächsten Batterie")
        case .lowAt(let e):
            let far = e.latest.timeIntervalSince(now) > 6 * 86400
            func text(_ d: Date) -> String { far ? d.formatted(.dateTime.day().month().locale(L10n.locale)) : weekday(d) }
            return calendar.isDate(e.earliest, inSameDayAs: e.latest) ? L10n.tr("Wird etwa ab %@ schwach", text(e.date))
                : L10n.tr("Wird etwa zwischen %@ und %@ schwach", text(e.earliest), text(e.latest))
        }
    }

    static func basis(_ o: BatteryOutlook) -> String? {
        var parts: [String] = []
        if case .lowAt = o.state {
            parts.append(o.batteries == 1 ? L10n.tr("Geschätzt aus deiner letzten Batterie.")
                                          : L10n.tr("Geschätzt aus deinen letzten %d Batterien.", o.batteries))
        }
        if let i = o.inserted { parts.append(L10n.tr("Eingesetzt am %@", i.formatted(.dateTime.weekday().day().month(.defaultDigits).locale(L10n.locale)))) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func symbol(_ level: PumpBatteryLevel) -> String {
        switch level {
        case .full: "battery.100"
        case .high: "battery.75"
        case .medium: "battery.50"
        case .low: "battery.25"
        case .empty: "battery.0"
        }
    }
}

/// Five steps, as many as the pump knows.
struct BatteryBar: View {
    let level: PumpBatteryLevel

    var body: some View {
        let filled = level.rawValue / 25 + 1
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i < filled ? (level <= .low ? Color.orange : .green) : Color(.tertiarySystemFill))
                    .frame(height: 6)
            }
        }
        .frame(maxWidth: 140)
        .accessibilityHidden(true)
    }
}

/// "Vorrat (Beta)": estimated end of reservoir and pump battery, and the exact sensor end.
struct SupplyCard: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage(Feature.batteryEstimate.key) private var estimateBattery = Feature.batteryEstimate.isOnByDefault

    var body: some View {
        let s = store.snapshot
        let hasReservoir = s.status?.reservoirAttached == true
        let hasBattery = s.pumpBatteryPercent != nil
        if hasReservoir || hasBattery || s.sensorEnd != nil {
            let forecaster = SupplyForecaster()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Vorrat").font(.headline)
                    Text("Beta")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
                if hasReservoir {
                    row("drop.fill", "Reservoir", forecaster.forecast(samples: store.supplyHistory, now: Date()))
                }
                if let percent = s.pumpBatteryPercent { battery(PumpBatteryLevel(percent: percent)) }
                if let end = s.sensorEnd {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "dot.radiowaves.left.and.right").frame(width: 22).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sensor").font(.caption).foregroundStyle(.secondary)
                            Text(end > Date() ? L10n.tr("bis %@", SupplyFormat.day(end, minutes: true)) : L10n.tr("abgelaufen"))
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
                Text("Schätzung aus deinem bisherigen Verbrauch, keine Garantie. Die Pumpe zeigt den tatsächlichen Stand.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .cardStyle()
        }
    }

    private func battery(_ level: PumpBatteryLevel) -> some View {
        let now = Date()
        let outlook = estimateBattery ? BatteryModel().outlook(store.batteryRuns, now: now) : nil
        let since = store.batteryRuns.last.flatMap { $0.level == level ? $0.first : nil }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: BatteryFormat.symbol(level)).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Pumpenbatterie").font(.caption).foregroundStyle(.secondary)
                Text(BatteryFormat.level(level, since: since, now: now)).font(.subheadline.weight(.medium))
                BatteryBar(level: level)
                if let outlook {
                    Text(BatteryFormat.outlook(outlook, now: now)).font(.subheadline)
                    if let basis = BatteryFormat.basis(outlook) {
                        Text(basis).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func row(_ icon: String, _ title: LocalizedStringKey, _ outcome: SupplyOutcome) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(SupplyFormat.line(outcome)).font(.subheadline.weight(.medium))
                if let d = SupplyFormat.detail(outcome) {
                    Text(d).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
