// SPDX-License-Identifier: GPL-3.0-or-later
// Complications: round, corner, one line, and wide with the curve.
import SwiftUI
import WidgetKit

@main
struct WatchWidgets: WidgetBundle {
    var body: some Widget { GlucoseComplication() }
}

struct WatchEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { WatchEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(WatchEntry(date: Date(), snapshot: context.isPreview ? .placeholder : SharedStore.read()))
    }

    /// The app reloads with every value it receives. In between only one thing changes by
    /// itself: after 15 minutes the value counts as outdated.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let s = SharedStore.read(), now = Date()
        var entries = [WatchEntry(date: now, snapshot: s)]
        if let old = s?.latest?.date.addingTimeInterval(15 * 60 + 1), old > now { entries.append(WatchEntry(date: old, snapshot: s)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(20 * 60))))
    }
}

struct GlucoseComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "glucose.watch", provider: WatchProvider()) { entry in
            ComplicationView(date: entry.date, snapshot: entry.snapshot)
                .environment(\.locale, L10n.locale)
        }
        .configurationDisplayName("Glukose")
        .description("Aktueller Sensorwert mit Trend, breit mit Verlauf.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}
