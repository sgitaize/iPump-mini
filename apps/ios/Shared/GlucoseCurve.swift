// SPDX-License-Identifier: GPL-3.0-or-later
// Curve and trend arrows without any phone-only framework: used by the CarPlay views and by the
// Apple Watch app.
import Charts
import SwiftUI

/// Large curve for a quick look (CarPlay, Apple Watch): target range, its two limits with their
/// numbers, the time below, points coloured by range.
struct GlanceCurve: View {
    let points: [WidgetSnapshot.Point]
    let to: Date
    var hours = 3
    let low: Int
    let high: Int
    let unit: GlucoseUnit
    var labelSize: CGFloat = 10
    /// The time labels cost height; very flat places leave them out.
    var showsTime = true
    /// Outdated value: the curve steps back, so nobody takes its end for "now".
    var dimmed = false

    var body: some View {
        let from = to.addingTimeInterval(-Double(hours) * 3600)
        let shown = points.filter { $0.date >= from && $0.date <= to.addingTimeInterval(60) }
        let values = shown.map(\.mgdl)
        let bottom = min(values.min() ?? low, low) - 14
        let top = max(values.max() ?? high, high) + 14
        Chart {
            RectangleMark(yStart: .value("", low), yEnd: .value("", high))
                .foregroundStyle(.green.opacity(0.16))
            RuleMark(y: .value("", low)).foregroundStyle(.red.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            RuleMark(y: .value("", high)).foregroundStyle(.orange.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            ForEach(shown, id: \.date) { p in
                PointMark(x: .value("", p.date), y: .value("", p.mgdl))
                    .symbolSize(16)
                    .foregroundStyle(RangeColor.color(p.mgdl, low: low, high: high, neutral: .primary))
            }
            if let last = shown.last {
                PointMark(x: .value("", last.date), y: .value("", last.mgdl))
                    .symbolSize(52)
                    .foregroundStyle(RangeColor.color(last.mgdl, low: low, high: high, neutral: .primary))
            }
        }
        // A little room on the right, so the big last point is not cut in half.
        .chartXScale(domain: from...to.addingTimeInterval(Double(hours) * 100))
        .chartYScale(domain: bottom...top)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [low, high]) { value in
                AxisValueLabel {
                    if let v = value.as(Int.self) {
                        Text(verbatim: unit.format(v)).font(.system(size: labelSize, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartXAxis {
            if showsTime {
                AxisMarks(values: Self.fullHours(from: from, to: to)) { value in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        if let d = value.as(Date.self) {
                            Text(d.formatted(Date.FormatStyle(locale: L10n.locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                                .font(.system(size: labelSize, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                }
            }
        }
        .opacity(dimmed ? 0.4 : 1)
    }

    /// Full hours in the range, without those so close to an edge that their label would be cut.
    static func fullHours(from: Date, to: Date, calendar: Calendar = .current) -> [Date] {
        var out: [Date] = []
        var next = calendar.nextDate(after: from.addingTimeInterval(12 * 60 - 1), matching: DateComponents(minute: 0), matchingPolicy: .nextTime)
        while let d = next, d <= to.addingTimeInterval(-8 * 60) {
            out.append(d)
            next = calendar.date(byAdding: .hour, value: 1, to: d)
        }
        return out
    }
}

/// Trend arrows drawn tightly packed, so two or three arrows stay narrow and never get cut
/// off or wrapped in small widget and Live Activity regions.
struct TrendArrows: View {
    let rate: Double?
    let size: CGFloat
    var weight: Font.Weight = .semibold
    /// Narrow places (Dynamic Island next to another Live Activity) show a single arrow only.
    var maxCount = 3

    var body: some View {
        let text = String(TrendArrow.text(rate).prefix(maxCount))
        HStack(spacing: -size * 0.2) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, glyph in
                Text(verbatim: String(glyph))
            }
        }
        .font(.system(size: size, weight: weight))
        .lineLimit(1)
        .fixedSize()
    }
}
