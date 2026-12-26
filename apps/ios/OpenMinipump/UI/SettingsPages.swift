// SPDX-License-Identifier: GPL-3.0-or-later
// The pages behind the rows of the settings.
import SwiftUI
import UIKit
import WidgetKit

struct PumpSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: PumpLink
    @AppStorage(SensorType.key) private var sensorType = ""

    var body: some View {
        DesignForm {
            Section("Pumpe") {
                LabeledContent("Name in der Pumpe", value: "Mobile \(link.advertisedName)")
                LabeledContent("Seriennummer", value: link.pumpSerial ?? "–")
                LabeledContent("Firmware", value: link.pumpFirmware ?? "–")
                LabeledContent("Verbindung", value: DemoMode.isOn ? L10n.tr("Demo-Modus") : link.phase.label)
                if model.config.devGuard.devMode {
                    LabeledContent("Entwicklermodus", value: L10n.tr("an (nur Testpumpe)"))
                }
                NavigationLink("Schlüsseldatenbank") { KeyImportView() }
            }
            Section("Sensor") {
                Picker("Sensor", selection: $sensorType) {
                    ForEach(SensorType.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
        }
        .settingsPage("Pumpe & Sensor")
    }
}

struct NightscoutSettingsView: View {
    @EnvironmentObject private var uploader: NightscoutUploader
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        DesignForm {
            Section {
                Toggle("Zu Nightscout hochladen", isOn: $uploader.enabled)
                if uploader.enabled {
                    TextField("https://dein-nightscout.example", text: $uploader.url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API-Secret (oder token=…)", text: $uploader.secret)
                    Toggle("Pumpenstatus (devicestatus)", isOn: $uploader.uploadDeviceStatus)
                    Toggle("Behandlungen (Bolus, Autokorrektur, KH, BZ)", isOn: $uploader.uploadTreatments)
                    if uploader.uploadTreatments {
                        Toggle("Auch Auto-Basal-Mikroboli", isOn: $uploader.uploadAutoBasal)
                    }
                    Button(testing ? L10n.tr("Teste…") : L10n.tr("Verbindung testen")) {
                        testing = true
                        Task {
                            testResult = await uploader.test()
                            testing = false
                        }
                    }
                    .disabled(testing || uploader.url.isEmpty)
                    if let testResult { Text(testResult).font(.caption) }
                    LabeledContent("Letzter Upload", value: uploader.lastSuccess.map { $0.formatted(date: .omitted, time: .shortened) } ?? "–")
                    if let error = uploader.lastError { Text(error).font(.caption).foregroundStyle(.red) }
                    Button("Jetzt hochladen") { Task { await uploader.sync() } }
                    Button("Letzte 24 h erneut hochladen") {
                        uploader.resetUploadMarker()
                        Task { await uploader.sync() }
                    }
                }
            } footer: {
                Text("Lädt neue Sensorwerte sofort hoch, dazu Pumpenstatus und Behandlungen aus der Pumpenhistorie. Funktioniert auch im Hintergrund, weil die Pumpe die App alle 5 Minuten weckt. Fehlende Werte liest die App aus der Pumpenhistorie nach und lädt sie gesammelt hoch. Das Secret liegt im Schlüsselbund.")
            }
        }
        .settingsPage("Nightscout")
    }
}

struct HealthSettingsView: View {
    let health: HealthSync

    var body: some View {
        DesignForm { HealthRows(health: health) }
            .settingsPage("Apple Health")
    }
}

struct APISettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var pebbleMonitor = PebbleMonitor.enabled
    @State private var pebbleMinutes = PebbleMonitor.minutes

    var body: some View {
        DesignForm {
            Section {
                LabeledContent("Status", value: model.apiState)
                URLRow(title: "Auf diesem iPhone", url: "http://127.0.0.1:\(LocalAPIServer.port)/status.html")
                Toggle("Im WLAN freigeben", isOn: $model.apiAllowLAN)
                    .onChange(of: model.apiAllowLAN) { _, _ in model.restartAPI() }
                if model.apiAllowLAN {
                    SecureField("API-Secret (Pflicht für WLAN)", text: $model.apiSecret)
                        .onSubmit { model.restartAPI() }
                    if model.apiSecret.isEmpty {
                        Text("Ohne API-Secret bleibt die API auf dieses iPhone beschränkt.").font(.caption).foregroundStyle(.orange)
                    } else {
                        TimelineView(.periodic(from: .now, by: 10)) { _ in
                            if let ip = NetworkInfo.wifiIPv4() {
                                URLRow(title: "Im WLAN", url: "http://\(ip):\(LocalAPIServer.port)/status.html")
                                URLRow(title: "Pebble / Nightscout-Clients", url: "http://\(ip):\(LocalAPIServer.port)")
                            } else {
                                Text("Kein WLAN verbunden – im WLAN nicht erreichbar.").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Text("Startseite: Benutzername beliebig, Passwort = API-Secret.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Endpunkte wie Nightscout: /api/v1/entries.json, /api/v1/treatments.json, /api/v1/devicestatus.json, /pebble?count=N&units=mmol. iOS pausiert die App im Hintergrund zwischen den Bluetooth-Ereignissen; dann antwortet die API nicht.")
            }
            Section("Pebble") {
                Toggle("Pebble nutzt die lokale API", isOn: $pebbleMonitor)
                    .onChange(of: pebbleMonitor) { _, on in PebbleMonitor.enabled = on }
                if pebbleMonitor {
                    Stepper(value: $pebbleMinutes, in: 10...60, step: 5) {
                        LabeledContent("Mitteilung nach", value: L10n.tr("%d min ohne Abruf", pebbleMinutes))
                    }
                    .onChange(of: pebbleMinutes) { _, m in PebbleMonitor.minutes = m }
                    Text("Meldet sich, wenn deine Pebble so lange keinen Wert abgerufen hat, etwa weil die Pebble-App beendet wurde. Geprüft wird bei jedem Pumpen-Update, auch im Hintergrund.")
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent("Letzter Abruf der Pebble",
                                   value: PebbleMonitor.lastRequest.map { $0.formatted(date: .omitted, time: .shortened) } ?? "–")
                }
            }
        }
        .settingsPage("Lokale API & Pebble")
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(Prefs.languageKey, store: Prefs.defaults) private var language = AppLanguage.system.rawValue
    @AppStorage(Prefs.themeKey, store: Prefs.defaults) private var theme = AppTheme.system.rawValue
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unit = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180

    @Environment(\.appDesign) private var design

    var body: some View {
        DesignForm {
            Section("Design") {
                DesignPicker()
                if design == .standard {
                    Picker("Darstellung", selection: $theme) {
                        Text("Wie System").tag(AppTheme.system.rawValue)
                        Text("Hell").tag(AppTheme.light.rawValue)
                        Text("Dunkel").tag(AppTheme.dark.rawValue)
                    }
                } else {
                    Text("Dieses Design hat feste Farben. Hell und Dunkel gibt es im Design Standard. Widgets und Live-Aktivität behalten ihr Aussehen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("Sprache", selection: $language) {
                    Text("Wie System").tag(AppLanguage.system.rawValue)
                    Text("Deutsch").tag(AppLanguage.de.rawValue)
                    Text("English").tag(AppLanguage.en.rawValue)
                }
                Picker("Einheit", selection: $unit) {
                    ForEach(GlucoseUnit.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Stepper(value: $low, in: 60...100, step: 5) {
                    LabeledContent("Zielbereich unten", value: "\(GlucoseUnit(rawValue: unit)?.format(low) ?? "\(low)")")
                }
                Stepper(value: $high, in: 120...250, step: 10) {
                    LabeledContent("Zielbereich oben", value: "\(GlucoseUnit(rawValue: unit)?.format(high) ?? "\(high)")")
                }
            } footer: {
                Text("Zielbereich und Einheit gelten für Anzeige, Graph und Widgets. Alarmgrenzen stellst du unter Alarme ein. Nightscout und die lokale API bleiben in mg/dL.")
            }
            .onChange(of: unit) { _, _ in reloadWidgets() }
            .onChange(of: low) { _, _ in reloadWidgets() }
            .onChange(of: high) { _, _ in reloadWidgets() }
            .onChange(of: language) { _, _ in reloadWidgets() }
        }
        .settingsPage("Aussehen")
    }
}

struct WidgetSettingsView: View {
    @AppStorage(Prefs.widgetStyleKey, store: Prefs.defaults) private var widgetStyle = WidgetStyle.plain.rawValue
    @AppStorage(Prefs.widgetShowIOBKey, store: Prefs.defaults) private var widgetShowIOB = true
    @AppStorage(Prefs.widgetHoursKey, store: Prefs.defaults) private var widgetHours = 3
    @State private var liveActivity = WidgetBridge.liveActivityEnabled
    @State private var expiryReminder = WidgetBridge.expiryReminderEnabled
    @State private var quietFrom = WidgetBridge.quietFrom
    @State private var quietTo = WidgetBridge.quietTo

    var body: some View {
        DesignForm {
            Section("Widgets") {
                Picker("Stil", selection: $widgetStyle) {
                    Text("Schlicht").tag(WidgetStyle.plain.rawValue)
                    Text("Farbig nach Bereich").tag(WidgetStyle.tinted.rawValue)
                }
                .onChange(of: widgetStyle) { _, _ in reloadWidgets() }
                Picker("Verlauf im großen Widget", selection: $widgetHours) {
                    Text("3 h").tag(3)
                    Text("6 h").tag(6)
                }
                .onChange(of: widgetHours) { _, _ in reloadWidgets() }
                Toggle("Aktives Insulin anzeigen", isOn: $widgetShowIOB)
                    .onChange(of: widgetShowIOB) { _, _ in reloadWidgets() }
            }
            Section {
                Toggle("Live-Aktivität (Dynamic Island)", isOn: $liveActivity)
                    .onChange(of: liveActivity) { _, on in WidgetBridge.liveActivityEnabled = on }
                if liveActivity {
                    Toggle("Hinweis, wenn sie abläuft", isOn: $expiryReminder)
                        .onChange(of: expiryReminder) { _, on in WidgetBridge.expiryReminderEnabled = on }
                    if expiryReminder {
                        Picker("Ruhezeit ab", selection: $quietFrom) {
                            ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                        }
                        .onChange(of: quietFrom) { _, h in WidgetBridge.quietFrom = h }
                        Picker("Ruhezeit bis", selection: $quietTo) {
                            ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                        }
                        .onChange(of: quietTo) { _, h in WidgetBridge.quietTo = h }
                    }
                }
            } header: {
                Text("Live-Aktivität")
            } footer: {
                Text("Wert, Trend und Änderung auf dem Sperrbildschirm und in der Dynamic Island. iOS beendet Live-Aktivitäten nach 8 Stunden und erlaubt den Neustart nur, wenn die App geöffnet wird. Beim Öffnen startet sie neu (nach 4 Stunden vorsorglich frisch). Der Hinweis erinnert dich daran; in der Ruhezeit wartet er bis zu ihrem Ende, bei Schlafen und Nicht stören hält iOS ihn zurück. Gleiche Uhrzeiten = keine Ruhezeit. Widgets fügst du wie gewohnt über den Home-Bildschirm hinzu.")
            }
        }
        .settingsPage("Widgets & Live-Aktivität")
    }
}

struct InfoSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var demoChanged = false

    var body: some View {
        DesignForm {
            Section {
                NavigationLink("Nutzungsbedingungen") { TermsView() }
                NavigationLink("Protokoll") { LogView() }
                NavigationLink("Über & Impressum") { AboutView() }
            }
            Section {
                Toggle("Demo-Modus", isOn: Binding(
                    get: { DemoMode.isOn },
                    set: { on in
                        if on { model.enterDemo() } else { DemoMode.isOn = false }
                        demoChanged = true
                    }))
                if demoChanged || DemoMode.isOn {
                    Text("Simulierte Werte ohne Pumpe, zum Ausprobieren. Im Demo-Modus nutzt die App kein Bluetooth, speichert nichts, lädt nichts hoch und gibt keine Alarme. Ein- und Ausschalten mit gekoppelter Pumpe wirkt beim nächsten Start der App (im App-Umschalter schließen und neu öffnen).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .settingsPage("Info")
    }
}

extension View {
    func settingsPage(_ title: LocalizedStringKey) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

func reloadWidgets() {
    WidgetCenter.shared.reloadAllTimelines()
}

struct LogView: View {
    @EnvironmentObject private var log: EventLog

    var body: some View {
        List(log.entries.reversed()) { e in
            VStack(alignment: .leading, spacing: 2) {
                Text(e.date.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                Text(e.text)
                    .font(.caption.monospaced())
                    .foregroundStyle(e.level == .error || e.level == .blocked ? .red : e.level == .warning ? .orange : .primary)
            }
        }
        .pageStyle()
        .navigationTitle("Protokoll")
        .toolbar {
            ShareLink(item: EventLog.fileURL) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Protokolldatei teilen")
        }
    }
}

struct URLRow: View {
    let title: LocalizedStringKey
    let url: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(url).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.6)
                Spacer()
                Button {
                    UIPasteboard.general.string = url
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("URL kopieren")
            }
        }
    }
}

/// Rows of the "Apple Health" section (own view: it observes `HealthSync`, which `AppModel` only holds).
struct HealthRows: View {
    @ObservedObject var health: HealthSync

    var body: some View {
        Toggle("Werte in Health schreiben", isOn: Binding(
            get: { health.enabled },
            set: { on in Task { await health.setEnabled(on) } }
        ))
        if health.enabled {
            LabeledContent("Zuletzt geschrieben", value: health.lastWrite.map {
                L10n.tr("%@ (%d Proben)", $0.formatted(date: .abbreviated, time: .shortened), health.lastCount)
            } ?? "–")
        }
        if let error = health.lastError { Text(error).font(.caption).foregroundStyle(.red) }
        Text("Schreibt Glukose, Bolus (auch Autokorrekturen) und Kohlenhydrate nach Apple Health, nur schreibend. Es wird nichts aus Health gelesen. Beim Einschalten werden die letzten 14 Tage nachgetragen, danach höchstens alle 5 Minuten. Im Demo-Modus wird nie geschrieben.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
