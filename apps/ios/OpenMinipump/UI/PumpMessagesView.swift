// SPDX-License-Identifier: GPL-3.0-or-later
import MiniMedKit
import SwiftUI

private extension PumpMessage {
    var symbol: String {
        switch source {
        case .stopped: return "pause.circle.fill"
        case .restarted: return "play.circle.fill"
        case .smartGuard: return "shield.lefthalf.filled"
        case .alert: break
        }
        switch category {
        case .delivery: return "exclamationmark.octagon.fill"
        case .supplies: return "battery.25"
        case .sensor: return "sensor.fill"
        case .calibration: return "drop.fill"
        case .smartGuard: return "shield.lefthalf.filled"
        case .reminders: return "bell.fill"
        default: return "info.circle.fill"
        }
    }

    var tint: Color {
        if source == .restarted { return .green }
        if source == .alert, PumpAlarms.info(for: code).urgent { return .red }
        return source == .smartGuard && code == 0 ? .green : .orange
    }
}

private struct PumpMessageRow: View {
    let entry: PumpMessageLog.Entry
    var compact = false
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue

    var body: some View {
        let m = entry.message
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: m.symbol).foregroundStyle(m.tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(PumpMessageText.title(m)).font(.subheadline.weight(.medium))
                if !compact {
                    if let text = PumpMessageText.explanation(m, unit: GlucoseUnit(rawValue: unitRaw) ?? .mgdl) {
                        Text(text).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text(compact ? m.date.formatted(.relative(presentation: .named).locale(L10n.locale)) : m.date.formatted(date: .omitted, time: .shortened))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var status: String {
        let m = entry.message
        var parts: [String] = []
        if m.source == .alert || m.isUnknown { parts.append(PumpMessageText.code(m)) }
        if m.source == .alert, let at = entry.confirmedAt {
            parts.append(at == m.date ? L10n.tr("quittiert") : L10n.tr("quittiert um %@", at.formatted(date: .omitted, time: .shortened)))
        }
        if m.silenced { parts.append(L10n.tr("an der Pumpe stumm")) }
        if m.isUnknown { parts.append(L10n.tr("Bedeutung noch nicht bekannt")) }
        return parts.isEmpty ? L10n.tr(m.category.title) : parts.joined(separator: " · ")
    }
}

/// Latest messages on the outlook page, opens the full log.
struct PumpMessagesCard: View {
    @EnvironmentObject private var store: DataStore

    var body: some View {
        let latest = PumpMessageLog.entries(store.pumpMessages).prefix(2)
        NavigationLink { PumpMessagesView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Meldungen der Pumpe").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if latest.isEmpty {
                    Text("Keine Meldungen in den letzten 30 Tagen").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(latest) { PumpMessageRow(entry: $0, compact: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pumpMessagesCard")
    }
}

struct PumpMessagesView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("pumpMessagesAlertsOnly") private var alertsOnly = false

    var body: some View {
        let entries = PumpMessageLog.entries(store.pumpMessages).filter { !alertsOnly || $0.message.source == .alert }
        let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.message.date) }
        List {
            Section {
                Picker("Anzeigen", selection: $alertsOnly) {
                    Text("Alles").tag(false)
                    Text("Nur Alarme").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("Aus dem Speicher der Pumpe, bis zu 30 Tage. Quittieren musst du Meldungen an der Pumpe.")
            }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section(day.formatted(.dateTime.weekday(.wide).day().month().locale(L10n.locale))) {
                    ForEach(days[day] ?? []) { PumpMessageRow(entry: $0) }
                }
            }
        }
        .overlay {
            if entries.isEmpty { ContentUnavailableView("Keine Meldungen", systemImage: "checkmark.circle") }
        }
        .navigationTitle("Meldungen der Pumpe")
        .navigationBarTitleDisplayMode(.inline)
    }
}
