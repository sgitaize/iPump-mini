// SPDX-License-Identifier: GPL-3.0-or-later
import ActivityKit
import Charts
import SwiftUI
import WidgetKit

/// iOS 18 and later get the Live Activity with the small family (CarPlay, Apple Watch).
/// WidgetBundleBuilder has no `if #available`, so the entry point picks one of two bundles.
@main
enum WidgetsEntry {
    static func main() {
        if #available(iOS 18.0, *) {
            OpenMinipumpWidgets18.main()
        } else {
            OpenMinipumpWidgets.main()
        }
    }
}

struct OpenMinipumpWidgets: WidgetBundle {
    var body: some Widget {
        GlucoseWidget()
        GlucoseLiveActivity()
        #if DEBUG
        DummyLiveActivity()
        #endif
    }
}

@available(iOS 18.0, *)
struct OpenMinipumpWidgets18: WidgetBundle {
    var body: some Widget {
        GlucoseWidget()
        GlucoseCurveWidget()
        GlucoseLiveActivityWithSmall()
        #if DEBUG
        DummyLiveActivity()
        #endif
    }
}

// MARK: - Timeline

struct GlucoseEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> GlucoseEntry { GlucoseEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (GlucoseEntry) -> Void) {
        completion(GlucoseEntry(date: Date(), snapshot: context.isPreview ? .placeholder : SharedStore.read()))
    }

    /// The app reloads the timeline on every new value; entries every 5 min keep the
    /// "age"/staleness correct in between.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlucoseEntry>) -> Void) {
        Task {
            // App Group file first; without App Groups (free developer team) fall back to the
            // app's local Nightscout-compatible server (answers while the app is not suspended).
            let snapshot: WidgetSnapshot?
            if let shared = SharedStore.read() { snapshot = shared } else { snapshot = await LocalAPI.snapshot() }
            let now = Date()
            let entries = (0..<7).map { GlucoseEntry(date: now.addingTimeInterval(Double($0) * 300), snapshot: snapshot) }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(snapshot == nil ? 5 * 60 : 30 * 60))))
        }
    }
}

// MARK: - Home and lock screen widget

struct GlucoseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "glucose", provider: Provider()) { entry in
            GlucoseWidgetView(date: entry.date, snapshot: entry.snapshot)
                .environment(\.locale, L10n.locale)
        }
        .configurationDisplayName("Glukose")
        .description("Aktueller Sensorwert mit Trend, groß mit Verlauf.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// Small widget with a large curve, meant for CarPlay (iOS 26, Settings › General › CarPlay).
@available(iOS 18.0, *)
struct GlucoseCurveWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "glucose.curve", provider: Provider()) { entry in
            CurveWidgetView(date: entry.date, snapshot: entry.snapshot)
                .environment(\.locale, L10n.locale)
        }
        .configurationDisplayName("Glukose mit Verlauf")
        .description("Klein, mit großem Verlauf. Gut für CarPlay.")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: - Live Activity / Dynamic Island

/// From iOS 18 the Live Activity also offers the small family: CarPlay (iOS 26) and the
/// Apple Watch Smart Stack then show LiveActivitySmallView instead of the compact island.
@available(iOS 18.0, *)
struct GlucoseLiveActivityWithSmall: Widget {
    var body: some WidgetConfiguration {
        GlucoseLiveActivity.configuration().supplementalActivityFamilies([.small])
    }
}

struct GlucoseLiveActivity: Widget {
    var body: some WidgetConfiguration { Self.configuration() }

    static func configuration() -> some WidgetConfiguration {
        ActivityConfiguration(for: GlucoseActivityAttributes.self) { context in
            LiveActivityRoot(state: context.state, isStale: context.isStale)
                .environment(\.locale, L10n.locale)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            let unit = Prefs.unit
            let s = context.state
            let color = RangeColor.color(s.mgdl, low: Prefs.low, high: Prefs.high, neutral: .primary)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandValue(state: s, unit: unit, color: color)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: unit.formatDelta(s.delta)).font(.headline)
                        Text(verbatim: unit.label).font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let curve = s.curve, curve.count > 1 {
                        LiveCurve(points: curve, low: Prefs.low, high: Prefs.high, dimmed: false)
                            .frame(height: 34)
                            .padding(.horizontal, 4)
                    }
                    HStack {
                        Text(s.date.notInFuture(), style: .relative)
                        Spacer()
                        if let iob = s.iob { Text(verbatim: "IOB " + insulinUnits(iob, 2)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                IslandCompactValue(state: s, unit: unit, color: color)
            } compactTrailing: {
                IslandCompactDelta(state: s, unit: unit)
            } minimal: {
                IslandMinimalValue(state: s, unit: unit, color: color)
            }
        }
    }
}

/// Reads the last 3 h from the app's local server (http://127.0.0.1:17580).
enum LocalAPI {
    static func snapshot() async -> WidgetSnapshot? {
        guard let url = URL(string: "http://127.0.0.1:17580/api/v1/entries.json?count=40") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let points = entries.compactMap { e -> WidgetSnapshot.Point? in
            guard let sgv = (e["sgv"] as? NSNumber)?.intValue, let ms = (e["date"] as? NSNumber)?.doubleValue else { return nil }
            return WidgetSnapshot.Point(date: Date(timeIntervalSince1970: ms / 1000), mgdl: sgv)
        }
        .filter { $0.date > Date().addingTimeInterval(-3 * 3600) }
        .sorted { $0.date < $1.date }
        guard !points.isEmpty else { return nil }
        let rate = (entries.first?["trendRate"] as? NSNumber)?.doubleValue
        var iob: Double?
        if let dsURL = URL(string: "http://127.0.0.1:17580/api/v1/devicestatus.json"),
           let (dsData, _) = try? await URLSession.shared.data(from: dsURL),
           let ds = (try? JSONSerialization.jsonObject(with: dsData) as? [[String: Any]])?.first,
           let pump = ds["pump"] as? [String: Any], let i = pump["iob"] as? [String: Any] {
            iob = (i["iob"] as? NSNumber)?.doubleValue
        }
        return WidgetSnapshot(points: points, trendRate: rate, iob: iob, updatedAt: Date())
    }
}

#if DEBUG
/// Debug builds only: stands in for another app's Live Activity (BeReal, delivery apps …).
struct DummyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DummyActivityAttributes.self) { context in
            Text(verbatim: "Test-Aktivität \(context.state.text)").padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Text(verbatim: "Test-Aktivität") }
            } compactLeading: {
                Image(systemName: "camera.fill").foregroundStyle(.yellow)
            } compactTrailing: {
                Text(verbatim: context.state.text).monospacedDigit().foregroundStyle(.yellow)
            } minimal: {
                Image(systemName: "camera.fill").foregroundStyle(.yellow)
            }
        }
    }
}
#endif
