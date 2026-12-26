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
                Text("Vorschau")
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
                Text(L10n.tr("Lag in den letzten 2 Wochen meist um etwa %@ daneben.",
                             "\(unit.format(Int(score.error.rounded()))) \(unit.label)"))
                    .font(.caption).foregroundStyle(.secondary)
                // Only worth a line when the forecast does not help this user.
                if score.error >= score.unchangedError {
                    Text("Bei dir zurzeit nicht genauer als der aktuelle Wert.").font(.caption).foregroundStyle(.secondary)
                }
            } else if scored {
                Text("Wie genau das bei dir ist, zeigt sich nach etwa einem Tag.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Kein Medizinprodukt, keine Grundlage für Therapieentscheidungen.").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardStyle(12)
        // Looks back over two weeks: once an hour is enough, and off the main thread.
        .task(id: store.readings.last.map { Int($0.date.timeIntervalSince1970 / 3600) }) {
            let readings = store.readings, treatments = store.treatments
            score = await Task.detached(priority: .utility) {
                GlucoseForecast.score(readings: readings, treatments: treatments)
            }.value
            scored = true
        }
    }
}
