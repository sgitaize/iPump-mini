// SPDX-License-Identifier: GPL-3.0-or-later
// Quiet reminders before something runs out. They are planned as local notifications, so they
// also come if the app is not woken any more; every pump update plans them again.
import Foundation
import MiniMedKit
import UserNotifications

enum ReminderKind: String, CaseIterable, Identifiable {
    case sensor, infusionSet, reservoir, battery

    var id: String { rawValue }
    var key: String { "reminder.\(rawValue)" }
    var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    var title: String {
        switch self {
        case .sensor: L10n.tr("Sensor läuft ab")
        case .infusionSet: L10n.tr("Katheter wechseln")
        case .reservoir: L10n.tr("Reservoir reicht nicht")
        case .battery: L10n.tr("Batterie schwach")
        }
    }
}

struct Reminder: Equatable {
    let id: String
    let date: Date
    let title: String
    let body: String
}

/// Decides what to remind of and when. Pure logic, no notifications.
struct ReminderPlan {
    /// "Evening": reminders for the coming night and for the infusion set.
    static let eveningHour = 20

    var now: Date
    var enabled: Set<ReminderKind>
    var quiet: QuietHours
    var setDays = 3
    var calendar: Calendar = .current

    /// Last reservoir change: the level rose by more than 10 units.
    static func lastSetChange(_ history: [SupplySample]) -> Date? {
        let levels = history.compactMap { s in s.reservoir.map { (s.date, $0) } }
        return Array(zip(levels, levels.dropFirst())).last { $1.1 > $0.1 + 10 }?.1.0
    }

    private func evening(of date: Date) -> Date {
        calendar.date(bySettingHour: Self.eveningHour, minute: 0, second: 0, of: date) ?? date
    }

    func sensor(end: Date?) -> [Reminder] {
        guard enabled.contains(.sensor), let end else { return [] }
        let body = L10n.tr("Dein Sensor läuft am %@ ab.", SupplyFormat.day(end, minutes: true))
        return [24, 3].compactMap { hours in
            let wanted = end.addingTimeInterval(-Double(hours) * 3600)
            var date = quiet.after(wanted, calendar: calendar)
            // Waiting until the morning would be too late: the evening before instead.
            if date >= end.addingTimeInterval(-3600) { date = quiet.before(wanted, calendar: calendar) }
            guard date > now else { return nil }
            return Reminder(id: "reminder.sensor.\(hours)", date: date, title: L10n.tr("Sensor läuft bald ab"), body: body)
        }
    }

    func infusionSet(lastChange: Date?) -> [Reminder] {
        guard enabled.contains(.infusionSet), let lastChange else { return [] }
        let due = lastChange.addingTimeInterval(Double(setDays) * 86400)
        var date = evening(of: due)
        if date > due { date = calendar.date(byAdding: .day, value: -1, to: date) ?? date }
        date = quiet.after(date, calendar: calendar)
        guard date > now else { return [] }
        return [Reminder(id: "reminder.infusionSet", date: date, title: L10n.tr("Katheter wechseln"),
                         body: L10n.tr("Letzter Wechsel am %@ (am Reservoir erkannt).", SupplyFormat.day(lastChange)))]
    }

    /// The reservoir will probably be empty before the next morning: say so in the evening.
    func reservoir(_ outcome: SupplyOutcome) -> [Reminder] {
        guard enabled.contains(.reservoir), case .ready(let p) = outcome, p.current > 0, let empty = p.empty else { return [] }
        var date = evening(of: now)
        if date <= now { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
        let morning = date.addingTimeInterval(12 * 3600)
        date = quiet.before(date, calendar: calendar)
        guard date > now, empty.earliest < morning, empty.latest > date else { return [] }
        return [Reminder(id: "reminder.reservoir", date: date, title: L10n.tr("Reservoir reicht nicht bis morgen"),
                         body: L10n.tr("Es ist voraussichtlich am %@ leer.", SupplyFormat.day(empty.date)))]
    }

    /// Once per battery, as soon as the pump reports "low".
    func battery(level: PumpBatteryLevel?) -> [Reminder] {
        guard enabled.contains(.battery), let level, level <= .low else { return [] }
        return [Reminder(id: "reminder.battery", date: quiet.after(now.addingTimeInterval(5), calendar: calendar),
                         title: L10n.tr("Pumpenbatterie schwach"), body: L10n.tr("Bald eine neue Batterie einsetzen."))]
    }
}

@MainActor
enum Reminders {
    static let setDaysKey = "reminder.setDays"
    static let quietFromKey = "reminder.quietFrom"
    static let quietToKey = "reminder.quietTo"
    private static let batteryDoneKey = "reminder.battery.done"
    private static let ids = ["reminder.sensor.24", "reminder.sensor.3", "reminder.infusionSet", "reminder.reservoir"]

    static var quiet: QuietHours {
        let d = UserDefaults.standard
        return QuietHours(from: d.object(forKey: quietFromKey) as? Int ?? 22, to: d.object(forKey: quietToKey) as? Int ?? 7)
    }

    static var activeCount: Int { ReminderKind.allCases.filter(\.isOn).count }

    static func update(store: DataStore, now: Date = Date()) {
        guard !DemoMode.isOn else { return }
        let d = UserDefaults.standard, center = UNUserNotificationCenter.current()
        let plan = ReminderPlan(now: now, enabled: Set(ReminderKind.allCases.filter(\.isOn)), quiet: quiet,
                                setDays: d.object(forKey: setDaysKey) as? Int ?? 3)
        guard !plan.enabled.isEmpty || d.bool(forKey: "reminder.planned") else { return }
        d.set(!plan.enabled.isEmpty, forKey: "reminder.planned")

        var due = plan.sensor(end: store.snapshot.sensorEnd)
        due += plan.infusionSet(lastChange: ReminderPlan.lastSetChange(store.supplyHistory))
        if plan.enabled.contains(.reservoir) {
            due += plan.reservoir(SupplyForecaster().forecast(samples: store.supplyHistory, now: now))
        }
        let planned = Set(due.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: ids.filter { !planned.contains($0) })
        due.forEach { schedule($0, now: now) }

        // The battery reminder has no date of its own: remember that it was given.
        let battery = plan.battery(level: store.snapshot.pumpBatteryPercent.map(PumpBatteryLevel.init(percent:)))
        if let b = battery.first {
            if !d.bool(forKey: batteryDoneKey) { schedule(b, now: now); d.set(true, forKey: batteryDoneKey) }
        } else if !plan.enabled.contains(.battery) || (store.snapshot.pumpBatteryPercent ?? 0) > PumpBatteryLevel.medium.rawValue {
            // Re-arm with a fresh battery only; the step wavers between "medium" and "low".
            center.removePendingNotificationRequests(withIdentifiers: ["reminder.battery"])
            d.set(false, forKey: batteryDoneKey)
        }
    }

    private static func schedule(_ r: Reminder, now: Date) {
        let content = UNMutableNotificationContent()
        content.title = r.title
        content.body = r.body
        content.sound = .default
        content.interruptionLevel = .active
        content.threadIdentifier = "reminders"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, r.date.timeIntervalSince(now)), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
    }
}
