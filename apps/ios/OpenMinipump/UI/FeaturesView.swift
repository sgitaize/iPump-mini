// SPDX-License-Identifier: GPL-3.0-or-later
import MiniMedKit
import SwiftUI

/// Switch with a short explanation, bound to one feature.
private struct FeatureToggle: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    /// Estimates can mislead: switching them on needs an explicit confirmation.
    var warning: (title: LocalizedStringKey, text: LocalizedStringKey)?
    @AppStorage private var isOn: Bool
    @State private var asks = false

    init(_ feature: Feature, _ title: LocalizedStringKey, _ text: LocalizedStringKey,
         warning: (title: LocalizedStringKey, text: LocalizedStringKey)? = nil) {
        self.title = title
        self.text = text
        self.warning = warning
        _isOn = AppStorage(wrappedValue: feature.isOnByDefault, feature.key)
    }

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in
            if on, warning != nil { asks = true } else { isOn = on }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ink()
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
        }
        .alert(warning?.title ?? title, isPresented: $asks) {
            Button("Verstanden, einschalten") { isOn = true }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if let warning { Text(warning.text) }
        }
    }
}

/// Weekly review with its day and time.
private struct WeekReviewSection: View {
    @EnvironmentObject private var store: DataStore
    @ObservedObject private var engine = AlarmEngine.shared
    @AppStorage(Feature.weekReview.key) private var isOn = Feature.weekReview.isOnByDefault
    @AppStorage(WeekReminder.weekdayKey) private var weekday = WeekReminder.defaultWeekday
    @AppStorage(WeekReminder.hourKey) private var hour = WeekReminder.defaultHour

    /// In the order of the language: Monday first in German, Sunday first in English.
    private var weekdays: [Int] {
        var c = Calendar.current
        c.locale = L10n.locale
        return (0..<7).map { (c.firstWeekday - 1 + $0) % 7 + 1 }
    }

    private func name(_ weekday: Int) -> String {
        var c = Calendar.current
        c.locale = L10n.locale
        return c.standaloneWeekdaySymbols[weekday - 1]
    }

    var body: some View {
        Section {
            FeatureToggle(.weekReview, "Wochenrückblick", "Einmal pro Woche eine Mitteilung: wie lange du im Zielbereich warst und wie es in der Woche davor war.")
            if isOn {
                Picker("Tag", selection: $weekday) {
                    ForEach(weekdays, id: \.self) { Text(verbatim: name($0)).tag($0) }
                }
                Picker("Uhrzeit", selection: $hour) {
                    ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                }
            }
        } footer: {
            if isOn, !engine.notificationsAllowed {
                Text("Mitteilungen sind in den iPhone-Einstellungen ausgeschaltet.").foregroundStyle(.orange)
            }
        }
        .onAppear { engine.refreshSettings() }
        .onChange(of: [isOn ? 1 : 0, weekday, hour]) { _, _ in WeekReminder.update(store: store) }
    }
}

/// Switch for the watch: tells it right away.
private struct WatchToggle: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage(Feature.watch.key) private var isOn = Feature.watch.isOnByDefault

    var body: some View {
        FeatureToggle(.watch, "Apple Watch", "Zeigt den Wert und den Verlauf auf deiner Apple Watch. Die App installierst du in der Watch-App deines iPhones.")
            .onChange(of: isOn) { _, _ in WatchLink.shared.send(store: store, urgent: true) }
    }
}

/// Settings › Functions: every optional function with its own switch.
struct FeaturesView: View {
    @AppStorage(Feature.mealHint.key) private var mealHint = Feature.mealHint.isOnByDefault
    @AppStorage(Feature.mealSensitivityKey) private var sensitivity = MealSensitivity.medium.rawValue
    @AppStorage(Feature.outOfRange.key) private var outOfRange = Feature.outOfRange.isOnByDefault

    var body: some View {
        DesignForm {
            Section {
                FeatureToggle(.outOfRange, "Unter 50 und über 400",
                              "Zeigt „< 50“ oder „> 400“, wenn die Pumpe keinen genauen Wert mehr anzeigt. Dann kommt auch der Alarm „Dringend niedrig“ oder „Hoch“.")
                if !outOfRange {
                    Label("Wenn du das ausschaltest, bleibt unter 50 der letzte Wert stehen und der Alarm „Dringend niedrig“ kommt nicht.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("Sicherheit")
            }
            Section {
                FeatureToggle(.batteryEstimate, "Batterie-Schätzung", "Zeigt, wann die Batterie der Pumpe etwa schwach wird.")
                FeatureToggle(.statistics, "Statistik", "Zeit im Zielbereich, Mittelwert, Insulin und dein typischer Tag.")
                FeatureToggle(.pumpMessages, "Meldungen der Pumpe", "Alle Alarme und Hinweise der Pumpe zum Nachlesen.")
            } header: {
                Text("Auf der Seite Ausblick")
            }
            Section {
                FeatureToggle(.mealHint, "Essen vergessen", "Meldet sich, wenn dein Wert wie nach dem Essen steigt, aber keine Kohlenhydrate eingegeben sind.",
                              warning: ("„Essen vergessen“ einschalten?", "Der Hinweis ist eine Schätzung. Er kann falsch sein oder ganz ausbleiben. Gib nie Insulin ab, nur weil er kommt. Sieh immer erst auf deiner Pumpe nach, was wirklich eingegeben ist, und miss im Zweifel deinen Blutzucker. Die App ist kein Medizinprodukt."))
                if mealHint {
                    Picker("Empfindlichkeit", selection: $sensitivity) {
                        Text("Niedrig").tag(MealSensitivity.low.rawValue)
                        Text("Mittel").tag(MealSensitivity.medium.rawValue)
                        Text("Hoch").tag(MealSensitivity.high.rawValue)
                        Text("Sehr hoch").tag(MealSensitivity.veryHigh.rawValue)
                    }
                }
            } header: {
                Text("Hinweise")
            } footer: {
                if mealHint {
                    Text("Du bekommst höchstens alle 2 Stunden einen Hinweis, nie einen Vorschlag für eine Dosis. Die App kann sich irren, zum Beispiel bei Stress oder fettem Essen. Je höher die Empfindlichkeit, desto früher kommt der Hinweis, aber desto öfter ist er falsch.")
                }
            }
            WeekReviewSection()
            Section {
                FeatureToggle(.report, "Bericht für den Arzttermin", "Erstellt aus deinen Werten eine Seite als PDF. Du findest ihn in der Statistik.")
                WatchToggle()
            } header: {
                Text("Bericht und Apple Watch")
            }
            Section {
                FeatureToggle(.forecast, "30-Minuten-Prognose", "Zeigt im Verlauf gestrichelt, wo dein Wert in 30 Minuten etwa sein wird. Löst keine Alarme aus.",
                              warning: ("Prognose einschalten?", "Die Prognose ist eine Schätzung und kann deutlich falsch sein. Sie weiß zum Beispiel nichts von Sport oder von Essen, das du nicht eingegeben hast. Entscheide damit nie über Insulin, Essen oder die Behandlung einer Unterzuckerung. Maßgeblich ist immer deine Pumpe, im Zweifel miss deinen Blutzucker. Die App ist kein Medizinprodukt."))
            } header: {
                Text("Vorschau")
            } footer: {
                Text("Die Prognose ist eine Schätzung und kann deutlich falsch sein. Entscheide damit nie über Insulin oder Essen. Kein Medizinprodukt.")
            }
        }
        .navigationTitle("Funktionen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Reminders.
struct RemindersView: View {
    @EnvironmentObject private var store: DataStore
    @ObservedObject private var engine = AlarmEngine.shared
    @AppStorage(ReminderKind.sensor.key) private var sensor = false
    @AppStorage(ReminderKind.infusionSet.key) private var infusionSet = false
    @AppStorage(ReminderKind.reservoir.key) private var reservoir = false
    @AppStorage(ReminderKind.battery.key) private var battery = false
    @AppStorage(Reminders.setDaysKey) private var setDays = 3
    @AppStorage(Reminders.quietFromKey) private var quietFrom = 22
    @AppStorage(Reminders.quietToKey) private var quietTo = 7

    var body: some View {
        DesignForm {
            Section {
                toggle(.sensor, L10n.tr("24 und 3 Stunden vorher"), $sensor)
                toggle(.infusionSet, L10n.tr("Am %d. Tag um 20 Uhr", setDays), $infusionSet)
                if infusionSet {
                    Stepper(L10n.tr("Wechsel alle %d Tage", setDays), value: $setDays, in: 2...7)
                }
                toggle(.reservoir, L10n.tr("Abends, wenn es über Nacht leer wird"), $reservoir)
                toggle(.battery, L10n.tr("Sobald die Batterie der Pumpe schwach ist"), $battery)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !engine.notificationsAllowed, sensor || infusionSet || reservoir || battery {
                        Text("Mitteilungen sind in den iPhone-Einstellungen ausgeschaltet.").foregroundStyle(.orange)
                    }
                    Text("Die App erkennt den Katheterwechsel daran, dass das Reservoir wieder voller ist. Wechselst du nur den Katheter, merkt sie das nicht. Achte weiter auf die Alarme der Pumpe.")
                }
            }
            Section {
                hour("Ruhezeit ab", $quietFrom)
                hour("Ruhezeit bis", $quietTo)
            } footer: {
                Text("In der Ruhezeit kommen keine Erinnerungen. Du bekommst sie danach, oder schon vorher, wenn es danach zu spät wäre. Wenn du keine Ruhezeit willst, stell beide Uhrzeiten gleich ein.")
            }
        }
        .navigationTitle("Erinnerungen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { engine.refreshSettings() }
        .onChange(of: [sensor, infusionSet, reservoir, battery].map { $0 ? 1 : 0 } + [setDays, quietFrom, quietTo]) { _, _ in
            Reminders.update(store: store)
        }
    }

    private func toggle(_ kind: ReminderKind, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).ink()
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func hour(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
        }
    }
}
