// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct WatchView: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        if let s = model.snapshot, let latest = s.latest {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(s, latest, age: context.date.timeIntervalSince(latest.date))
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary)
                Text(model.enabled ? "Noch keine Werte. Öffne iPump-mini einmal auf dem iPhone."
                                   : "Die Anzeige auf der Apple Watch ist in iPump-mini auf dem iPhone ausgeschaltet.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    private func content(_ s: WidgetSnapshot, _ latest: WidgetSnapshot.Point, age: TimeInterval) -> some View {
        let unit = Prefs.unit, low = Prefs.low, high = Prefs.high
        let stale = age > 15 * 60
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: unit.format(latest.mgdl))
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .strikethrough(stale)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !stale { TrendArrows(rate: s.trendRate, size: 28, weight: .bold) }
                Spacer(minLength: 0)
            }
            .foregroundStyle(stale ? Color.secondary : RangeColor.color(latest.mgdl, low: low, high: high, neutral: .primary))
            .accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                if !stale, s.delta != nil { Text(verbatim: unit.formatDelta(s.delta)).fontWeight(.semibold) }
                Text(verbatim: Self.ageText(age)).foregroundStyle(.secondary)
            }
            .font(.footnote)
            .lineLimit(1)
            GlanceCurve(points: s.points, to: latest.date, low: low, high: high, unit: unit, labelSize: 10, dimmed: stale || dimmed)
                .frame(maxHeight: .infinity)
                .padding(.top, 2)
            if !stale, let iob = s.iob {
                HStack {
                    Text("Aktives Insulin").foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: insulinUnits(iob, 1)).fontWeight(.semibold)
                }
                .font(.footnote)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 6)
    }

    static func ageText(_ age: TimeInterval) -> String {
        let minutes = Int(max(0, age) / 60)
        if minutes == 0 { return L10n.tr("gerade eben") }
        return minutes < 60 ? L10n.tr("vor %d Min.", minutes) : L10n.tr("vor %d Std.", minutes / 60)
    }
}
