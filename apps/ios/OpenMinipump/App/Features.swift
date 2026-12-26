// SPDX-License-Identifier: GPL-3.0-or-later
// Optional functions of the app, each with its own switch (Settings › Functions).
import Foundation
import MiniMedKit

enum Feature: String, CaseIterable, Identifiable {
    /// "< 50" / "> 400" instead of the last value, plus the low alarm for it.
    case outOfRange
    case batteryEstimate
    case statistics
    case report
    /// Notification once a week, see `WeekReminder`.
    case weekReview
    case watch
    case pumpMessages
    case mealHint
    /// Research, see `GlucoseForecast`: never feeds an alarm.
    case forecast

    var id: String { rawValue }
    var key: String { "feature.\(rawValue)" }

    /// Notifications and research are off until the user turns them on.
    var isOnByDefault: Bool { self != .mealHint && self != .forecast && self != .weekReview }

    var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? isOnByDefault }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static let mealSensitivityKey = "mealSensitivity"
    static var mealSensitivity: MealSensitivity {
        MealSensitivity(rawValue: UserDefaults.standard.integer(forKey: mealSensitivityKey)) ?? .medium
    }
}

/// Hours of the day (0–23) without notifications; equal values mean none.
struct QuietHours: Equatable {
    var from: Int
    var to: Int

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard from != to else { return false }
        let hour = calendar.component(.hour, from: date)
        return from < to ? (hour >= from && hour < to) : (hour >= from || hour < to)
    }

    /// Moves `date` to the end of the quiet hours, if it falls into them.
    func after(_ date: Date, calendar: Calendar = .current) -> Date {
        guard contains(date, calendar: calendar) else { return date }
        var end = calendar.date(bySettingHour: to, minute: 0, second: 0, of: date) ?? date
        if end <= date { end = calendar.date(byAdding: .day, value: 1, to: end) ?? date }
        return end
    }

    /// Moves `date` to just before the quiet hours, if it falls into them.
    func before(_ date: Date, calendar: Calendar = .current) -> Date {
        guard contains(date, calendar: calendar) else { return date }
        var start = calendar.date(bySettingHour: from, minute: 0, second: 0, of: date) ?? date
        if start > date { start = calendar.date(byAdding: .day, value: -1, to: start) ?? date }
        return start.addingTimeInterval(-60)
    }
}
