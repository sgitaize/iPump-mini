// SPDX-License-Identifier: GPL-3.0-or-later
import MiniMedKit
import SwiftUI

/// Below the chart while the forecast is on: what it is, and how good it was for this user.
struct ForecastNote: View {
    let forecast: Int?
    @EnvironmentObject private var store: DataStore
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @State private var score: GlucoseForecast.Score?
    @State private var scored = false

    var body: some View {
        let unit = GlucoseUnit(rawValue: unitRaw) ?? .mgdl
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Forschung")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.purple.opacity(0.18), in: Capsule())
                    .foregroundStyle(.purple)
                if let forecast {
                    Text(L10n.tr("In 30 min etwa %@ %@", unit.format(forecast), unit.label)).font(.subheadline.weight(.medium))
                } else {
                    Text("Keine Prognose: zu viele Lücken").font(.subheadline)
                }
            }
            if let score {
                Text("Treffsicherheit bei dir, bis zu 14 Tage").font(.caption).foregroundStyle(.secondary)
                line("Prognose", score.error, unit)
                line("„Wert bleibt gleich“", score.unchangedError, unit)
            } else if scored {
                Text("Treffsicherheit: noch zu wenige Werte").font(.caption).foregroundStyle(.secondary)
            }
            Text("Kein Medizinprodukt, keine Grundlage für Therapieentscheidungen.").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        // Looks back over two weeks: once an hour is enough, and off the main thread.
        .task(id: store.readings.last.map { Int($0.date.timeIntervalSince1970 / 3600) }) {
            let readings = store.readings, treatments = store.treatments
            score = await Task.detached(priority: .utility) {
                GlucoseForecast.score(readings: readings, treatments: treatments)
            }.value
            scored = true
        }
    }

    private func line(_ title: LocalizedStringKey, _ error: Double, _ unit: GlucoseUnit) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(verbatim: "± \(unit.format(Int(error.rounded()))) \(unit.label)").monospacedDigit()
        }
        .font(.caption)
    }
}
