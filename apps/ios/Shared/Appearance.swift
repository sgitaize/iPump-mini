// SPDX-License-Identifier: GPL-3.0-or-later
// Language and appearance settings, shared between the app and its widgets
// (App Group user defaults; falls back to the app's own defaults without App Group).
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, de, en, es, it, nl, ru
    var id: String { rawValue }

    /// The language's own name; not translated, so that it can always be found again.
    var ownName: String {
        switch self {
        case .system: L10n.tr("Wie System")
        case .de: "Deutsch"
        case .en: "English"
        case .es: "Español"
        case .it: "Italiano"
        case .nl: "Nederlands"
        case .ru: "Русский"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .system, .en: "en_US"
        case .de: "de_DE"
        case .es: "es_ES"
        case .it: "it_IT"
        case .nl: "nl_NL"
        case .ru: "ru_RU"
        }
    }

    /// The first language in the device's order that the app offers, otherwise English.
    static func resolve(_ preferred: [String]) -> AppLanguage {
        for lang in preferred {
            let code = lang.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? ""
            if let match = AppLanguage(rawValue: code), match != .system { return match }
        }
        return .en
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Marker values for "below 50" and "above 400", where the pump sends no number. Real values are
/// 40–400 (`DataStore.plausibleRange`), so they cannot be confused. Display only: never stored,
/// uploaded or evaluated as a glucose value.
enum OutOfRange {
    static let below = 39
    static let above = 401

    static func marker(sensorMessageState: UInt8) -> Int? {
        switch sensorMessageState {
        case 0x09: below
        case 0x0A: above
        default: nil
        }
    }

    static func isMarker(_ mgdl: Int) -> Bool { mgdl == below || mgdl == above }
}

/// Glucose unit for display. Upload and API stay in mg/dL (Nightscout convention).
enum GlucoseUnit: String, CaseIterable, Identifiable {
    case mgdl, mmol
    var id: String { rawValue }
    var label: String { self == .mgdl ? "mg/dL" : "mmol/L" }

    func format(_ mgdl: Int) -> String {
        if mgdl == OutOfRange.below { return "< " + number(50) }
        if mgdl == OutOfRange.above { return "> " + number(400) }
        return number(mgdl)
    }

    private func number(_ mgdl: Int) -> String {
        self == .mgdl ? "\(mgdl)" : String(format: "%.1f", locale: L10n.locale, Double(mgdl) / 18.0182)
    }

    func formatDelta(_ d: Int?) -> String {
        guard let d else { return "" }
        if self == .mgdl { return d > 0 ? "+\(d)" : d == 0 ? "±0" : "\(d)" }
        let v = Double(d) / 18.0182
        return abs(v) < 0.05 ? "±" + String(format: "%.1f", locale: L10n.locale, 0.0) : String(format: "%+.1f", locale: L10n.locale, v)
    }
}

/// Colours by target range: low red, high orange, in range neutral.
enum RangeColor {
    static func color(_ mgdl: Int, low: Int, high: Int, neutral: Color) -> Color {
        mgdl < low ? .red : mgdl > high ? .orange : neutral
    }
}

/// Widget look: plain system background or tinted by the current range.
enum WidgetStyle: String, CaseIterable, Identifiable {
    case plain, tinted
    var id: String { rawValue }
}

enum Prefs {
    static let languageKey = "appLanguage"
    static let themeKey = "appTheme"
    static let unitKey = "glucoseUnit"
    static let lowKey = "rangeLow"
    static let highKey = "rangeHigh"
    static let widgetStyleKey = "widgetStyle"
    static let widgetShowIOBKey = "widgetShowIOB"
    static let widgetHoursKey = "widgetHours"

    /// App Group defaults so the widgets see the same settings.
    static let defaults: UserDefaults = {
        if let id = SharedStore.groupID, let d = UserDefaults(suiteName: id),
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil {
            return d
        }
        return .standard
    }()

    static var language: AppLanguage { AppLanguage(rawValue: defaults.string(forKey: languageKey) ?? "") ?? .system }
    static var theme: AppTheme { AppTheme(rawValue: defaults.string(forKey: themeKey) ?? "") ?? .system }
    static var unit: GlucoseUnit { GlucoseUnit(rawValue: defaults.string(forKey: unitKey) ?? "") ?? .mgdl }
    static var low: Int { (defaults.object(forKey: lowKey) as? Int) ?? 70 }
    static var high: Int { (defaults.object(forKey: highKey) as? Int) ?? 180 }
    static var widgetStyle: WidgetStyle { WidgetStyle(rawValue: defaults.string(forKey: widgetStyleKey) ?? "") ?? .plain }
    static var widgetShowIOB: Bool { (defaults.object(forKey: widgetShowIOBKey) as? Bool) ?? true }
    static var widgetHours: Int { (defaults.object(forKey: widgetHoursKey) as? Int) ?? 3 }
}

/// Localisation with an in-app language switch. SwiftUI texts follow the `locale`
/// environment set at the root; strings built in code use `L10n.tr`.
/// German is the development language: the keys are the German texts.
enum L10n {
    /// Never `.system`: that follows the device, see `AppLanguage.resolve`.
    static var language: AppLanguage {
        Prefs.language == .system ? .resolve(Locale.preferredLanguages) : Prefs.language
    }
    static var code: String { language.rawValue }
    static var locale: Locale { Locale(identifier: language.localeIdentifier) }

    private static var cache: (String, Bundle?)?
    private static var bundle: Bundle? {
        if let cache, cache.0 == code { return cache.1 }
        let b = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
        cache = (code, b)
        return b
    }

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return args.isEmpty ? format : String(format: format, locale: locale, arguments: args)
    }
}

extension View {
    /// Applies the language from the settings.
    func appPreferences(language: String) -> some View {
        environment(\.locale, L10n.locale)
            .id(language)
    }
}

/// Insulin amount with unit: "1.25 IE" in German, "1.25 U" in English.
func insulinUnits(_ value: Double, _ digits: Int) -> String {
    String(format: "%.\(digits)f", locale: L10n.locale, value) + " " + L10n.tr("IE")
}
