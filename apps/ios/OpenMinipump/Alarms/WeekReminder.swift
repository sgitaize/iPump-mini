// SPDX-License-Identifier: GPL-3.0-or-later
// The weekly review as a notification. A repeating one without figures is always planned, so it
// also comes if the app is not running; shortly before, it is replaced by one with the figures.
import Foundation
import MiniMedKit
import UserNotifications

/// Pure logic: when the next review is due and what it says.
struct WeekPlan {
    /// 1 = Sunday … 7 = Saturday (Calendar).
    var weekday: Int
    var hour: Int
    var calendar: Calendar = .current

    /// The figures are at most this old when the notification comes.
    static let lead: TimeInterval = 3600

    func next(after now: Date) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, weekday: weekday), matchingPolicy: .nextTime)
    }

    static func text(_ review: WeekReview?) -> String {
        guard let r = review, r.statistics.coverage >= 50 else { return L10n.tr("Tippe hier, um deine Woche anzusehen.") }
        guard let p = r.previous else { return L10n.tr("Du warst %d %% der Zeit im Zielbereich.", r.statistics.inRange) }
        return L10n.tr("Du warst %d %% der Zeit im Zielbereich, letzte Woche waren es %d %%.", r.statistics.inRange, p.inRange)
    }
}

@MainActor
enum WeekReminder {
    static let id = "weekReview"
    static let weekdayKey = "weekReview.weekday"
    static let hourKey = "weekReview.hour"
    static let defaultWeekday = 1
    static let defaultHour = 18
    /// What is planned right now: nil = nothing, else the settings plus, with figures, the values.
    private static var planned: String?

    static var plan: WeekPlan {
        let d = UserDefaults.standard
        return WeekPlan(weekday: d.object(forKey: weekdayKey) as? Int ?? defaultWeekday, hour: d.object(forKey: hourKey) as? Int ?? defaultHour)
    }

    /// Called after every pump update and when the settings change.
    static func update(store: DataStore, now: Date = Date()) {
        guard !DemoMode.isOn else { return }
        let center = UNUserNotificationCenter.current(), plan = plan
        guard Feature.weekReview.isOn, let next = plan.next(after: now) else {
            if planned != "" { center.removePendingNotificationRequests(withIdentifiers: [id]); planned = "" }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = L10n.tr("Deine Woche")
        content.sound = .default
        content.interruptionLevel = .active
        content.threadIdentifier = id
        content.userInfo = ["open": "week"]
        let trigger: UNNotificationTrigger
        if next.timeIntervalSince(now) <= WeekPlan.lead {
            // The store keeps 14 days, the comparison needs up to 13.
            content.body = WeekPlan.text(WeekReview(readings: store.readings, low: Prefs.low, high: Prefs.high, now: now))
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, next.timeIntervalSince(now)), repeats: false)
        } else {
            content.body = WeekPlan.text(nil)
            trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: plan.hour, minute: 0, weekday: plan.weekday), repeats: true)
        }
        let key = "\(plan.weekday)-\(plan.hour)-\(L10n.code)-\(content.body)"
        guard key != planned else { return }
        planned = key
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
