// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import WidgetKit

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    let date: Date
    let snapshot: WidgetSnapshot?
    /// Set by the debug gallery; complications use the environment.
    var familyOverride: WidgetFamily?

    private var family: WidgetFamily { familyOverride ?? environmentFamily }
    private let unit = Prefs.unit
    private var latest: WidgetSnapshot.Point? { snapshot?.latest }
    private var stale: Bool { latest.map { date.timeIntervalSince($0.date) > 15 * 60 } ?? true }
    private var value: String { latest.map { unit.format($0.mgdl) } ?? "–" }
    private var color: Color {
        guard let v = latest?.mgdl, !stale else { return .secondary }
        return RangeColor.color(v, low: Prefs.low, high: Prefs.high, neutral: .primary)
    }

    var body: some View {
        content.containerBackground(.clear, for: .widget)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            // One line has no strike-through: an outdated value carries its time instead.
            Text(verbatim: stale ? latest.map { "\(value) (\($0.date.formatted(date: .omitted, time: .shortened)))" } ?? "–" : "\(value) \(TrendArrow.text(snapshot?.trendRate)) \(unit.formatDelta(snapshot?.delta))")
        case .accessoryCorner:
            number(22)
                .widgetCurvesContent()
                .widgetLabel { Text(verbatim: stale ? "" : "\(TrendArrow.text(snapshot?.trendRate)) \(unit.formatDelta(snapshot?.delta))") }
        case .accessoryRectangular:
            rectangular
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -3) {
                    number(20).minimumScaleFactor(0.6)
                    if !stale { TrendArrows(rate: snapshot?.trendRate, size: 13) }
                }
                .padding(.horizontal, 3)
            }
        }
    }

    private func number(_ size: CGFloat) -> some View {
        Text(verbatim: value)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .strikethrough(stale && latest != nil)
            .foregroundStyle(color)
            .lineLimit(1)
            .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                number(22)
                if !stale {
                    TrendArrows(rate: snapshot?.trendRate, size: 15)
                    Text(verbatim: unit.formatDelta(snapshot?.delta)).font(.system(size: 13, weight: .semibold))
                }
                Spacer(minLength: 0)
                if let l = latest { Text(l.date, style: .time).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            if let s = snapshot, let l = latest {
                GlanceCurve(points: s.points, to: l.date, low: Prefs.low, high: Prefs.high, unit: unit, labelSize: 9, showsTime: false, dimmed: stale)
                    .widgetAccentable()
            }
        }
    }
}
