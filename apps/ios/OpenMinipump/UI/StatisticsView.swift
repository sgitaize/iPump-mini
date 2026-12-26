// SPDX-License-Identifier: GPL-3.0-or-later
import Charts
import MiniMedKit
import SwiftUI

/// Bar with the shares below, in and above the target range.
struct RangeBar: View {
    let statistics: GlucoseStatistics

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                part(statistics.below, .red, geo)
                part(statistics.inRange, .green, geo)
                part(statistics.above, .orange, geo)
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func part(_ percent: Int, _ color: Color, _ geo: GeometryProxy) -> some View {
        if percent > 0 { color.frame(width: max(2, (geo.size.width - 4) * Double(percent) / 100)) }
    }
}

/// Calculated once per new value, not with every redraw of the page.
private struct StatisticsLoader: ViewModifier {
    let days: Int
    @Binding var result: GlucoseStatistics?
    @EnvironmentObject private var store: DataStore
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180

    func body(content: Content) -> some View {
        content.task(id: [days, low, high, store.readings.count, Int(store.readings.last?.date.timeIntervalSince1970 ?? 0), store.treatments.count]) {
            let readings = store.readings, treatments = store.treatments, days = days, low = low, high = high
            result = await Task.detached {
                GlucoseStatistics(readings: readings, treatments: treatments, days: days, low: low, high: high, now: Date())
            }.value
        }
    }
}

/// Summary on the outlook page, opens the full statistics.
struct StatisticsCard: View {
    @State private var statistics: GlucoseStatistics?

    var body: some View {
        NavigationLink { StatisticsView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Statistik").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if let s = statistics {
                    RangeBar(statistics: s)
                    Text(L10n.tr("%d %% im Zielbereich in den letzten 14 Tagen", s.inRange)).font(.subheadline)
                } else {
                    Text("Noch keine Werte").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("statisticsCard")
        .modifier(StatisticsLoader(days: 14, result: $statistics))
    }
}

struct StatisticsView: View {
    @AppStorage("statisticsDays") private var days = 14
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180
    @AppStorage(Feature.report.key) private var showReport = Feature.report.isOnByDefault
    @State private var statistics: GlucoseStatistics?
    @Environment(\.appDesign) private var design
    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Zeitraum", selection: $days) {
                    Text("1 Tag").tag(1)
                    ForEach([3, 7, 14], id: \.self) { Text("\($0) Tage").tag($0) }
                }
                .pickerStyle(.segmented)
                if let s = statistics {
                    range(s)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        Tile(title: "Mittelwert", value: "\(unit.format(Int(s.mean.rounded()))) \(unit.label)")
                        Tile(title: "GMI (geschätzter HbA1c)", value: String(format: "%.1f %%", locale: L10n.locale, s.gmi))
                        Tile(title: "Insulin pro Tag", value: s.insulin.map { insulinUnits($0.total, 1) })
                        Tile(title: "Kohlenhydrate pro Tag", value: s.carbs.map { "\(Int($0.rounded())) g" })
                    }
                    if let i = s.insulin { insulin(i) }
                    if s.typicalDay.count > 3, days > 1 { typicalDay(s) }
                    more
                    notes(s)
                } else {
                    Text("Keine Werte in diesem Zeitraum").foregroundStyle(.secondary).padding(.top, 40)
                }
            }
            .padding()
        }
        .pageStyle()
        .navigationTitle("Statistik")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(StatisticsLoader(days: days, result: $statistics))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .cardStyle()
    }

    private func range(_ s: GlucoseStatistics) -> some View {
        card {
            Text("Zeit im Zielbereich").font(.headline)
            Text(verbatim: "\(s.inRange) %").font(.system(size: 40, weight: .bold, design: design.numberDesign)).monospacedDigit()
            RangeBar(statistics: s)
            HStack {
                Text(L10n.tr("%d %% unter %@", s.below, unit.format(low))).foregroundStyle(design.low)
                Spacer()
                Text(L10n.tr("%d %% über %@", s.above, unit.format(high))).foregroundStyle(design.high)
            }
            .font(.subheadline)
        }
    }

    private func insulin(_ i: GlucoseStatistics.Insulin) -> some View {
        let parts: [(LocalizedStringKey, Double, Color)] = [
            ("Bolus", i.bolus, .blue), ("Autokorrektur", i.autoCorrection, .purple),
            ("Auto-Basal", i.autoBasal, .teal), ("Basalrate ohne SmartGuard", i.basal, .gray),
        ]
        return card {
            Text("Insulin pro Tag").font(.headline)
            ForEach(Array(parts.enumerated()).filter { $0.offset < 3 || $0.element.1 >= 0.05 }, id: \.offset) { _, p in
                HStack {
                    Circle().fill(p.2).frame(width: 8, height: 8)
                    Text(p.0)
                    Spacer()
                    Text(insulinUnits(p.1, 1)).monospacedDigit()
                    Text(verbatim: "\(Int((p.1 / max(i.total, 0.001) * 100).rounded())) %")
                        .foregroundStyle(.secondary).monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                .font(.subheadline)
            }
        }
    }

    private func typicalDay(_ s: GlucoseStatistics) -> some View {
        card {
            Text("Typischer Tag").font(.headline)
            TypicalDayChart(statistics: s, low: low, high: high, unit: unit)
                .frame(height: 190)
                .accessibilityLabel(Text("Typischer Tag"))
            Text("Die Linie zeigt deinen mittleren Verlauf. In der Fläche liegt die Hälfte deiner Werte zu dieser Uhrzeit.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The two pages that belong to the statistics.
    @ViewBuilder
    private var more: some View {
        NavigationLink { WeekReviewView() } label: {
            link("Deine Woche", "Die letzten 7 Tage im Vergleich zur Woche davor", "calendar")
        }
        .accessibilityIdentifier("weekLink")
        if showReport {
            NavigationLink { ReportView() } label: {
                link("Bericht erstellen", "Als PDF für deinen Arzttermin", "doc.text")
            }
            .accessibilityIdentifier("reportLink")
        }
    }

    private func link(_ title: LocalizedStringKey, _ text: LocalizedStringKey, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding()
        .cardStyle()
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func notes(_ s: GlucoseStatistics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if s.coverage < 90 {
                Label(L10n.tr("Für diesen Zeitraum liegen %d %% der Sensorwerte vor.", s.coverage), systemImage: "exclamationmark.circle")
                    .foregroundStyle(s.coverage < 70 ? .orange : .secondary)
            }
            if s.insulin == nil {
                Text("Insulin und Kohlenhydrate siehst du hier nach dem ersten vollen Tag.")
            } else if s.treatmentDays < Double(days) - 0.5 {
                Text(L10n.tr("Insulin und Kohlenhydrate sind der Durchschnitt aus %@ Tagen.", String(format: "%.1f", locale: L10n.locale, s.treatmentDays)))
            }
            Text("Der GMI wird aus deinem Mittelwert geschätzt und ersetzt keinen Laborwert. Er ist keine Therapieempfehlung.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Median and usual spread by time of day, over the target range.
struct TypicalDayChart: View {
    let statistics: GlucoseStatistics
    let low: Int
    let high: Int
    let unit: GlucoseUnit

    var body: some View {
        let slots = statistics.typicalDay
        let top = max(250, (slots.map(\.upper).max() ?? 0) + 20)
        Chart {
            RectangleMark(yStart: .value("", low), yEnd: .value("", high)).foregroundStyle(.green.opacity(0.12))
            ForEach(slots) { p in
                AreaMark(x: .value("Zeit", p.minute), yStart: .value("", p.lower), yEnd: .value("", p.upper))
                    .foregroundStyle(.blue.opacity(0.22))
            }
            ForEach(slots) { p in
                LineMark(x: .value("Zeit", p.minute), y: .value("", p.median))
                    .foregroundStyle(.blue)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
        .chartXScale(domain: 0...1440)
        .chartYScale(domain: 40...top)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, through: 1440, by: 360))) { v in
                AxisGridLine()
                AxisValueLabel { if let m = v.as(Int.self) { Text(verbatim: String(format: "%02d", m / 60)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [low, high, 250].filter { Double($0) <= top }) { v in
                AxisGridLine()
                AxisValueLabel { if let g = v.as(Int.self) { Text(verbatim: unit.format(g)) } }
            }
        }
    }
}
