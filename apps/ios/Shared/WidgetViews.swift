// SPDX-License-Identifier: GPL-3.0-or-later
// Widget and Live Activity views. Shared with the app for the debug preview gallery.
import Charts
import MiniMedKit
import SwiftUI
import WidgetKit

struct GlucoseWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    @Environment(\.colorScheme) private var colorScheme
    let date: Date
    let snapshot: WidgetSnapshot?
    /// Set by the in-app preview gallery; widgets use the environment.
    var familyOverride: WidgetFamily?

    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    private let unit = Prefs.unit
    private let low = Prefs.low
    private let high = Prefs.high
    private let style = Prefs.widgetStyle
    private let showIOB = Prefs.widgetShowIOB

    private var latest: WidgetSnapshot.Point? { snapshot?.latest }
    private var stale: Bool { latest.map { date.timeIntervalSince($0.date) > 15 * 60 } ?? true }
    private var valueText: String { latest.map { unit.format($0.mgdl) } ?? "–" }
    private var arrow: String { stale ? "" : TrendArrow.text(snapshot?.trendRate) }
    private var deltaText: String { stale ? "" : unit.formatDelta(snapshot?.delta) }

    var body: some View {
        content
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            Text(verbatim: latest == nil ? "–" : "\(valueText) \(arrow) \(deltaText)")
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .systemSmall:
            small
        case .systemMedium:
            medium
        default:
            large
        }
    }

    // MARK: Background and colours

    private var rangeColor: Color {
        guard let v = latest?.mgdl, !stale else { return .secondary }
        return RangeColor.color(v, low: low, high: high, neutral: .green)
    }

    private var valueColor: Color {
        guard let v = latest?.mgdl, !stale else { return .secondary }
        if style == .tinted { return .primary }
        return RangeColor.color(v, low: low, high: high, neutral: .primary)
    }

    @ViewBuilder private var background: some View {
        if style == .tinted, !stale, latest != nil {
            LinearGradient(colors: [rangeColor.opacity(colorScheme == .dark ? 0.35 : 0.22), rangeColor.opacity(0.06)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            Color(.systemBackground)
        }
    }

    // MARK: Lock screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -2) {
                Text(verbatim: valueText)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .strikethrough(stale && latest != nil)
                if arrow.isEmpty {
                    Text(verbatim: unit.label).font(.system(size: 8))
                } else {
                    TrendArrows(rate: snapshot?.trendRate, size: 12)
                }
            }
            .widgetAccentable()
        }
    }

    /// Value, arrow and change in the first line, then a small curve with IOB.
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: valueText)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .strikethrough(stale && latest != nil)
                    .widgetAccentable()
                if !arrow.isEmpty { TrendArrows(rate: snapshot?.trendRate, size: 15) }
                Text(verbatim: deltaText).font(.caption).lineLimit(1)
                Spacer(minLength: 0)
                if let l = latest {
                    Text(l.date, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .center, spacing: 6) {
                Sparkline(points: points(hours: 2), low: low, high: high, lineWidth: 1.5, showRange: false)
                    .frame(maxWidth: .infinity)
                if showIOB, let iob = snapshot?.iob {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("IOB").font(.system(size: 9)).foregroundStyle(.secondary)
                        Text(verbatim: String(format: "%.1f", iob)).font(.caption.weight(.semibold))
                    }
                }
            }
            .frame(height: 24)
        }
    }

    // MARK: Home screen

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: valueText)
                    .font(.system(size: family == .systemSmall ? 46 : 50, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .strikethrough(stale && latest != nil)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                if !arrow.isEmpty {
                    TrendArrows(rate: snapshot?.trendRate, size: 22).foregroundStyle(valueColor).layoutPriority(1)
                }
            }
            HStack(spacing: 6) {
                if !deltaText.isEmpty { Text(verbatim: deltaText).fontWeight(.semibold) }
                if let l = latest { Text(l.date.notInFuture(), style: .relative) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: unit.label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if showIOB, let iob = snapshot?.iob {
                    Text(verbatim: insulinUnits(iob, 1)).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            header
            Spacer(minLength: 0)
            Sparkline(points: points(hours: 2), low: low, high: high, lineWidth: 2, showRange: true)
                .frame(height: 30)
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 0)
                statusLines(compact: true)
            }
            .frame(width: 120, alignment: .leading)
            GlucoseChartView(points: points(hours: 3), from: date.addingTimeInterval(-3 * 3600), to: date,
                             low: low, high: high, unit: unit, compact: true)
        }
    }

    private var large: some View {
        let hours = Prefs.widgetHours
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                header
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: unit.label).font(.caption2).foregroundStyle(.secondary)
                    if let mode = snapshot?.mode { modeBadge(mode) }
                }
            }
            GlucoseChartView(points: points(hours: hours), from: date.addingTimeInterval(-Double(hours) * 3600), to: date,
                             low: low, high: high, unit: unit, compact: false)
            Divider()
            statusLines(compact: false)
        }
    }

    private func statusLines(compact: Bool) -> some View {
        let items: [(String, String, String)] = [
            showIOB ? snapshot?.iob.map { ("syringe", L10n.tr("IOB"), insulinUnits($0, 2)) } : nil,
            snapshot?.reservoir.map { ("cylinder", L10n.tr("Reservoir"), insulinUnits($0, 0)) },
            snapshot?.pumpBattery.map { ("battery.75percent", L10n.tr("Akku"), L10n.tr(PumpBatteryLevel(percent: $0).title)) },
            snapshot?.sensorEnd.map { ("sensor", L10n.tr("Sensor"), sensorLeft($0)) },
        ].compactMap { $0 }
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(items.prefix(2), id: \.1) { item in
                        Label { Text(verbatim: item.2) } icon: { Image(systemName: item.0) }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(items, id: \.1) { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Label { Text(verbatim: item.1) } icon: { Image(systemName: item.0) }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(verbatim: item.2).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func modeBadge(_ mode: String) -> some View {
        let text = mode == "smartguard" ? "SmartGuard" : mode == "safe" ? L10n.tr("Sicherheitsbasal") : L10n.tr("Manuell")
        return Text(verbatim: text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill((mode == "smartguard" ? Color.teal : Color.orange).opacity(0.18)))
            .foregroundStyle(mode == "smartguard" ? Color.teal : Color.orange)
    }

    private func sensorLeft(_ end: Date) -> String {
        let h = Int(end.timeIntervalSince(date) / 3600)
        if h <= 0 { return L10n.tr("abgelaufen") }
        return h >= 24 ? L10n.tr("%d T %d h", h / 24, h % 24) : L10n.tr("%d h", h)
    }

    private func points(hours: Int) -> [WidgetSnapshot.Point] {
        let from = date.addingTimeInterval(-Double(hours) * 3600)
        return (snapshot?.points ?? []).filter { $0.date >= from }
    }
}

/// Minimal curve without axes (small widget, lock screen).
struct Sparkline: View {
    let points: [WidgetSnapshot.Point]
    let low: Int
    let high: Int
    let lineWidth: CGFloat
    let showRange: Bool

    var body: some View {
        let values = points.map(\.mgdl)
        let lo = min(values.min() ?? low, low) - 10
        let hi = max(values.max() ?? high, high) + 10
        Chart {
            if showRange {
                RectangleMark(yStart: .value("", low), yEnd: .value("", high))
                    .foregroundStyle(.green.opacity(0.12))
            }
            ForEach(points, id: \.date) { p in
                LineMark(x: .value("", p.date), y: .value("", p.mgdl))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .foregroundStyle(.primary.opacity(0.75))
            }
            if let last = points.last {
                PointMark(x: .value("", last.date), y: .value("", last.mgdl))
                    .symbolSize(lineWidth * 14)
                    .foregroundStyle(.primary)
            }
        }
        .chartYScale(domain: lo...hi)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }
}

/// Curve with target range and hour axis (medium and large widget).
struct GlucoseChartView: View {
    let points: [WidgetSnapshot.Point]
    let from: Date
    let to: Date
    let low: Int
    let high: Int
    let unit: GlucoseUnit
    let compact: Bool

    var body: some View {
        let yMax = max(250, (points.map(\.mgdl).max() ?? 0) + 20)
        Chart {
            RectangleMark(yStart: .value("", low), yEnd: .value("", high))
                .foregroundStyle(.green.opacity(0.12))
            RuleMark(y: .value("", low)).foregroundStyle(.red.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
            RuleMark(y: .value("", high)).foregroundStyle(.orange.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
            ForEach(points, id: \.date) { p in
                PointMark(x: .value("", p.date), y: .value("", p.mgdl))
                    .symbolSize(compact ? 9 : 14)
                    .foregroundStyle(RangeColor.color(p.mgdl, low: low, high: high, neutral: .primary))
            }
        }
        .chartYScale(domain: 40...yMax)
        .chartXScale(domain: from...to)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [low, high]) { value in
                AxisValueLabel {
                    if let v = value.as(Int.self) { Text(verbatim: unit.format(v)).font(.system(size: 8)) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: to.timeIntervalSince(from) > 4 * 3600 ? 2 : 1)) { value in
                AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                AxisValueLabel {
                    if let d = value.as(Date.self) {
                        Text(d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(.system(size: 8))
                            .fixedSize()
                    }
                }
            }
        }
    }
}

/// Value with trend arrows for the expanded Dynamic Island. The leading region is narrow,
/// so it steps down in size until it fits instead of cutting off the arrows.
struct IslandValue: View {
    let state: GlucoseActivityAttributes.ContentState
    let unit: GlucoseUnit
    let color: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(value: 34, arrows: 20)
            row(value: 28, arrows: 17)
            row(value: 24, arrows: 14)
        }
    }

    private func row(value: CGFloat, arrows: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: unit.format(state.mgdl))
                .font(.system(size: value, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
            TrendArrows(rate: state.trendRate, size: arrows)
        }
    }
}

/// Compact leading view of the Dynamic Island: value and arrows, scaled down if needed.
/// With a second Live Activity (Lieferando, BeReal …) iOS narrows the leading region a lot.
/// Every candidate carries its own leading inset: ViewThatFits measures the candidates only,
/// so an inset added outside made a "fitting" row 4 pt too wide and cut off the arrows or the
/// last digit. Order: all arrows, one arrow, value alone; the last one may shrink to fit.
struct IslandCompactValue: View {
    let state: GlucoseActivityAttributes.ContentState
    let unit: GlucoseUnit
    let color: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(15, arrows: 3)
            row(13, arrows: 3)
            row(13, arrows: 1)
            row(11, arrows: 1)
            value(15).padding(.leading, 4)
            value(12, shrinkable: true).padding(.leading, 3)
        }
        .foregroundStyle(color)
    }

    private func row(_ size: CGFloat, arrows: Int) -> some View {
        HStack(alignment: .center, spacing: 2) {
            value(size)
            TrendArrows(rate: state.trendRate, size: size, maxCount: arrows)
        }
        // The leading region hugs the rounded corner; without inset the first digit was clipped ("I43").
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func value(_ size: CGFloat, shrinkable: Bool = false) -> some View {
        let text = Text(verbatim: unit.format(state.mgdl))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
        if shrinkable { text.minimumScaleFactor(0.6) } else { text.fixedSize() }
    }
}

/// Change since the previous value, right side of the compact Dynamic Island.
struct IslandCompactDelta: View {
    let state: GlucoseActivityAttributes.ContentState
    let unit: GlucoseUnit

    var body: some View {
        Text(verbatim: unit.formatDelta(state.delta))
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.secondary)
            .padding(.trailing, 4)
    }
}

/// Minimal Dynamic Island (another Live Activity is active): a small circle. Value with one
/// arrow when it fits, otherwise the value alone, scaled to fit the circle.
struct IslandMinimalValue: View {
    let state: GlucoseActivityAttributes.ContentState
    let unit: GlucoseUnit
    let color: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                value.fixedSize()
                TrendArrows(rate: state.trendRate, size: 9, weight: .bold, maxCount: 1)
            }
            // A little inset, so wide values ("388", "22,2") shrink instead of touching the circle.
            value.minimumScaleFactor(0.5).padding(.horizontal, 2)
        }
        .foregroundStyle(color)
    }

    private var value: some View {
        Text(verbatim: unit.format(state.mgdl))
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Lock screen banner of the Live Activity.
struct LiveActivityView: View {
    let state: GlucoseActivityAttributes.ContentState
    /// Always-On display: dimmed lock screen. Draw plain white, no colours or fills.
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let unit = Prefs.unit
        let color = dimmed ? Color.white : RangeColor.color(state.mgdl, low: Prefs.low, high: Prefs.high, neutral: .primary)
        VStack(spacing: 8) {
            header(unit: unit, color: color)
            if let curve = state.curve, curve.count > 1 {
                LiveCurve(points: curve, low: Prefs.low, high: Prefs.high, dimmed: dimmed)
                    .frame(height: 46)
            }
        }
    }

    private func header(unit: GlucoseUnit, color: Color) -> some View {
        // The relative date claims as much width as it can; value and arrows get layout
        // priority so they are never truncated, the middle column shrinks instead.
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: unit.format(state.mgdl))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                TrendArrows(rate: state.trendRate, size: 24)
            }
            .layoutPriority(2)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(unit.formatDelta(state.delta)) \(unit.label)").font(.subheadline.weight(.semibold))
                Text(state.date.notInFuture(), style: .relative).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let iob = state.iob {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("IOB").font(.caption2).foregroundStyle(.secondary)
                    Text(verbatim: insulinUnits(iob, 2)).font(.subheadline.weight(.semibold))
                }
                .fixedSize()
                .layoutPriority(1)
            }
        }
    }
}

/// Picks the Live Activity layout: the small family (CarPlay from iOS 26, Apple Watch Smart
/// Stack) or the lock screen banner.
struct LiveActivityRoot: View {
    let state: GlucoseActivityAttributes.ContentState
    /// Set by iOS 15 minutes after the value, also when the app no longer sends updates.
    var isStale = false

    var body: some View {
        if #available(iOS 18.0, *) {
            FamilySwitch(state: state, isStale: isStale)
        } else {
            LiveActivityView(state: state).padding(16)
        }
    }

    @available(iOS 18.0, *)
    private struct FamilySwitch: View {
        let state: GlucoseActivityAttributes.ContentState
        let isStale: Bool
        @Environment(\.activityFamily) private var family

        var body: some View {
            switch family {
            case .small: LiveActivitySmallView(state: state, isStale: isStale)
            default: LiveActivityView(state: state).padding(16)
            }
        }
    }
}

/// Small Live Activity for CarPlay (and the Apple Watch Smart Stack): value and arrows, change
/// and age beside them, and the curve in all the room below. Older than 15 min: value greyed out
/// and struck through, so an outdated value is never mistaken for a current one.
@available(iOS 18.0, *)
struct LiveActivitySmallView: View {
    let state: GlucoseActivityAttributes.ContentState
    var isStale = false

    var body: some View {
        // Re-evaluated every minute, so "outdated" also shows without an update from the app.
        TimelineView(.periodic(from: state.date, by: 60)) { context in
            GeometryReader { geo in
                GlanceView(points: state.points, latest: .init(date: state.date, mgdl: state.mgdl),
                           trendRate: state.trendRate, delta: state.delta,
                           stale: isStale || context.date.timeIntervalSince(state.date) > 15 * 60,
                           size: geo.size)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// Value line and curve for CarPlay, scaled to the room it gets (Live Activity and widget).
@available(iOS 18.0, *)
struct GlanceView: View {
    let points: [WidgetSnapshot.Point]
    let latest: WidgetSnapshot.Point
    let trendRate: Double?
    let delta: Int?
    let stale: Bool
    let size: CGSize
    /// Tall places (the widget) put change and age below the value instead of beside it.
    var stacked = false

    private let unit = Prefs.unit
    private let low = Prefs.low
    private let high = Prefs.high

    var body: some View {
        let number = stacked ? min(46, size.height * 0.3) : min(38, max(24, size.height * 0.4))
        VStack(alignment: .leading, spacing: stacked ? 4 : 1) {
            HStack(alignment: .center, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(verbatim: unit.format(latest.mgdl))
                        .font(.system(size: number, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .strikethrough(stale)
                        .lineLimit(1)
                        .fixedSize()
                    if !stale { TrendArrows(rate: trendRate, size: number * 0.6, weight: .bold) }
                }
                .foregroundStyle(stale ? Color.secondary : RangeColor.color(latest.mgdl, low: low, high: high, neutral: .primary))
                .layoutPriority(1)
                Spacer(minLength: 2)
                if !stacked { details(.trailing) }
            }
            .frame(height: number)
            if stacked { HStack(spacing: 6) { deltaText; age }.font(.system(size: 13, weight: .semibold)) }
            if points.count > 1 {
                GlanceCurve(points: points, to: latest.date, low: low, high: high, unit: unit,
                            labelSize: stacked ? 10 : 9, showsTime: size.height > 64, dimmed: stale)
                    .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func details(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            deltaText.font(.system(size: 14, weight: .bold, design: .rounded))
            age.font(.system(size: 11, weight: .medium))
        }
    }

    @ViewBuilder
    private var deltaText: some View {
        if !stale, delta != nil {
            Text(verbatim: unit.formatDelta(delta)).monospacedDigit().lineLimit(1).fixedSize()
        }
    }

    /// Counts on by itself: neither a Live Activity nor a widget is redrawn every minute.
    private var age: some View {
        Text(TimeDataSource<Date>.currentDate, format: .reference(to: latest.date.notInFuture(), allowedFields: [.hour, .minute], maxFieldCount: 1))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// Second small widget: the same value, but most of the room goes to the curve. Made for CarPlay,
/// where the first one is hard to read; works on the home screen as well.
@available(iOS 18.0, *)
struct CurveWidgetView: View {
    let date: Date
    let snapshot: WidgetSnapshot?

    var body: some View {
        GeometryReader { geo in
            if let s = snapshot, let latest = s.latest {
                GlanceView(points: s.points, latest: latest, trendRate: s.trendRate, delta: s.delta,
                           stale: date.timeIntervalSince(latest.date) > 15 * 60, size: geo.size, stacked: true)
            } else {
                Text(verbatim: "–").font(.system(size: 46, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
}

/// Glucose curve of the last 3 h for the Live Activity. Awake: target range band and
/// points coloured by range. Always-On (dimmed): a thin white line only.
struct LiveCurve: View {
    let points: [GlucoseActivityAttributes.CurvePoint]
    let low: Int
    let high: Int
    let dimmed: Bool

    var body: some View {
        let values = points.map(\.v)
        let lo = Double(min(values.min() ?? low, low) - 10)
        let hi = Double(max(values.max() ?? high, high) + 10)
        Chart {
            if !dimmed {
                RectangleMark(xStart: .value("", -180), xEnd: .value("", 0),
                              yStart: .value("", low), yEnd: .value("", high))
                    .foregroundStyle(.green.opacity(0.18))
            }
            ForEach(points, id: \.self) { p in
                LineMark(x: .value("", -p.m), y: .value("", p.v))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: dimmed ? 1.5 : 2, lineCap: .round))
                    .foregroundStyle(dimmed ? Color.white.opacity(0.85) : Color.primary.opacity(0.35))
            }
            if !dimmed {
                ForEach(points, id: \.self) { p in
                    PointMark(x: .value("", -p.m), y: .value("", p.v))
                        .symbolSize(10)
                        .foregroundStyle(RangeColor.color(p.v, low: low, high: high, neutral: .primary))
                }
            }
            if let last = points.min(by: { $0.m < $1.m }) {
                PointMark(x: .value("", -last.m), y: .value("", last.v))
                    .symbolSize(dimmed ? 22 : 34)
                    .foregroundStyle(dimmed ? Color.white : RangeColor.color(last.v, low: low, high: high, neutral: .primary))
            }
        }
        .chartXScale(domain: -180...0)
        .chartYScale(domain: lo...hi)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }
}

