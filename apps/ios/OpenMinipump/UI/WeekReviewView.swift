// SPDX-License-Identifier: GPL-3.0-or-later
import Charts
import MiniMedKit
import SwiftUI

/// Opens pages from outside the view tree (tapped notification).
@MainActor
final class Route: ObservableObject {
    static let shared = Route()
    @Published var week: WeekRoute?
}

struct WeekRoute: Identifiable {
    /// The review ends here: when the notification came, not when it was tapped.
    let end: Date
    var id: Date { end }
}

/// The last seven days next to the seven before. Only figures: no praise, no advice.
struct WeekReviewView: View {
    var end: Date?
    @EnvironmentObject private var store: DataStore
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180
    @State private var review: WeekReview?
    @State private var loaded = false
    @Environment(\.appDesign) private var design
    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let r = review {
                    Text(verbatim: L10n.tr("%@ bis %@", day(r.from), day(r.to))).font(.subheadline).foregroundStyle(.secondary)
                    range(r)
                    bars(r)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        Tile(title: "Tiefs unter \(unit.format(low))", value: "\(r.lows)",
                             detail: r.previousLows.map { L10n.tr("Woche davor: %d", $0) })
                        Tile(title: "Mittelwert", value: "\(unit.format(Int(r.statistics.mean.rounded()))) \(unit.label)",
                             detail: r.previous.map { L10n.tr("Woche davor: %@", unit.format(Int($0.mean.rounded()))) })
                    }
                    notes(r)
                } else if loaded {
                    Text("Keine Werte in diesem Zeitraum").foregroundStyle(.secondary).padding(.top, 40)
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding()
        }
        .pageStyle()
        .navigationTitle("Deine Woche")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: [low, high, store.readings.count, Int(store.latest?.date.timeIntervalSince1970 ?? 0)]) {
            let history = await store.history(), low = low, high = high, end = end ?? Date()
            review = await Task.detached { WeekReview(readings: history.readings, low: low, high: high, now: end) }.value
            loaded = true
        }
    }

    private func day(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .cardStyle()
    }

    private func range(_ r: WeekReview) -> some View {
        card {
            Text("Zeit im Zielbereich").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "\(r.statistics.inRange) %").font(.system(size: 40, weight: .bold, design: design.numberDesign)).monospacedDigit()
                if let p = r.previous {
                    Text(verbatim: L10n.tr("Woche davor: %d %%", p.inRange)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            RangeBar(statistics: r.statistics)
            HStack {
                Text(L10n.tr("%d %% unter %@", r.statistics.below, unit.format(low))).foregroundStyle(design.low)
                Spacer()
                Text(L10n.tr("%d %% über %@", r.statistics.above, unit.format(high))).foregroundStyle(design.high)
            }
            .font(.subheadline)
        }
    }

    private func bars(_ r: WeekReview) -> some View {
        card {
            Text("Tag für Tag").font(.headline)
            Chart(r.days) { d in
                BarMark(x: .value("Tag", d.date, unit: .day), y: .value("", d.inRange ?? 0), width: .ratio(0.62))
                    .foregroundStyle(Color.green.opacity(d.id == r.bestDay?.id ? 1 : 0.55))
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 3) {
                        Text(verbatim: d.inRange.map { "\($0)" } ?? "–").font(.caption2.weight(.semibold)).monospacedDigit()
                    }
                    .accessibilityLabel(Text(verbatim: day(d.date)))
                    .accessibilityValue(Text(verbatim: d.inRange.map { "\($0) %" } ?? "–"))
            }
            .chartYScale(domain: 0...112)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { v in
                    AxisValueLabel(centered: true) {
                        if let d = v.as(Date.self) {
                            Text(verbatim: d.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated)))
                        }
                    }
                }
            }
            .frame(height: 160)
            Text(verbatim: L10n.tr("Prozent der Zeit im Zielbereich")
                 + (r.bestDay.map { ". " + L10n.tr("Bester Tag: %@ mit %d %%", $0.date.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide)), $0.inRange ?? 0) } ?? "") + ".")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func notes(_ r: WeekReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if r.previous == nil {
                Text("Für die Woche davor sind zu wenige Werte da. Den Vergleich siehst du ab nächster Woche.")
            }
            Text("Ein Tief zählt, wenn der Wert mindestens 15 Minuten unter der Grenze liegt. An Tagen mit einem Strich fehlen zu viele Werte.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
