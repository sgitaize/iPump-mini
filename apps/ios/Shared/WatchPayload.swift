// SPDX-License-Identifier: GPL-3.0-or-later
// What the iPhone sends to the Apple Watch: the widget snapshot and the settings for showing it.
import Foundation

struct WatchPayload: Codable, Equatable {
    /// false: switched off on the iPhone. The watch then forgets its values.
    var enabled: Bool
    var snapshot: WidgetSnapshot?
    var unit: String
    var low: Int
    var high: Int
    var language: String

    private static let key = "payload"
    /// Message from the watch: send me the current value.
    static let request = ["request": "now"]

    var message: [String: Any] {
        (try? JSONEncoder().encode(self)).map { [Self.key: $0] } ?? [:]
    }

    init(enabled: Bool, snapshot: WidgetSnapshot?, unit: String = Prefs.unit.rawValue, low: Int = Prefs.low, high: Int = Prefs.high,
         language: String = L10n.code) {
        self.enabled = enabled; self.snapshot = snapshot; self.unit = unit; self.low = low; self.high = high; self.language = language
    }

    init?(message: [String: Any]) {
        guard let data = message[Self.key] as? Data, let p = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = p
    }

    /// Transfers arrive in any order: an older value never replaces a newer one.
    func isNewer(than old: WidgetSnapshot?) -> Bool {
        guard enabled, let new = snapshot, let old else { return true }
        return new.updatedAt >= old.updatedAt
    }

    /// On the watch: into the App Group, where app and complications read it.
    func store() {
        let d = Prefs.defaults
        d.set(enabled, forKey: Self.enabledKey)
        d.set(unit, forKey: Prefs.unitKey)
        d.set(low, forKey: Prefs.lowKey)
        d.set(high, forKey: Prefs.highKey)
        d.set(language, forKey: Prefs.languageKey)
        if enabled, let snapshot { SharedStore.write(snapshot) } else if !enabled { SharedStore.clear() }
    }

    private static let enabledKey = "watchEnabled"
    static var storedEnabled: Bool { Prefs.defaults.object(forKey: enabledKey) as? Bool ?? true }
}
