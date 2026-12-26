// SPDX-License-Identifier: GPL-3.0-or-later
import Charts
import MiniMedKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var link: PumpLink
    @State private var showPairing = false
    @State private var showSettings = false
    @AppStorage(Feature.statistics.key) private var showStatistics = Feature.statistics.isOnByDefault
    @AppStorage(Feature.pumpMessages.key) private var showMessages = Feature.pumpMessages.isOnByDefault
    /// Selected insulin time block; tapping anywhere else clears it.
    @State private var insulinSelection: Date?
    /// Selected sensor value (its timestamp).
    @State private var glucoseSelection: Date?
    @State private var showOnboarding = Terms.needsOnboarding
    @ObservedObject private var route = Route.shared
    /// Debug: `-screenshot` hides the status card (the simulator has no Bluetooth).
    #if DEBUG
    private static let debugScreen: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-screen"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()
    private static let screenshotMode = ProcessInfo.processInfo.arguments.contains("-screenshot")
    #else
    private static let screenshotMode = false
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-widgetGallery") {
            WidgetGallery()
        } else if let screen = Self.debugScreen {
            // Screenshots: open a screen directly (-screen settings|features|reminders|
            // alarms|statistics|report|week|messages|guide|terms|about).
            switch screen {
            case "settings": SettingsView()
            default:
                NavigationStack {
                    switch screen {
                    case "alarms": AlarmSettingsView()
                    case "features": FeaturesView()
                    case "reminders": RemindersView()
                    case "statistics": StatisticsView()
                    case "report": ReportView()
                    case "week": WeekReviewView()
                    case "appearance": AppearanceSettingsView()
                    case "messages": PumpMessagesView()
                    case "guide": GuideView()
                    case "terms": TermsView()
                    default: AboutView()
                    }
                }
            }
        } else {
            main
        }
        #else
        main
        #endif
    }

    private func pageScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 16) { content() }
                .ink()
                .padding()
                .contentShape(Rectangle())
                .onTapGesture {
                    insulinSelection = nil
                    glucoseSelection = nil
                }
        }
        .refreshable { link.refreshNow() }
    }

    @ViewBuilder
    private var nowPage: some View {
        if DemoMode.isOn && !Self.screenshotMode {
            DemoBanner()
        } else if !Self.screenshotMode {
            StatusBanner(showPairing: $showPairing)
        }
        SensorAlertBanner()
        MuteBanner()
        SensorTypeCard()
        GlucoseHeader()
        GlucoseChart(insulinSelection: $insulinSelection, glucoseSelection: $glucoseSelection)
        OutlookPreview { withAnimation(.snappy) { page = 1 } }
        ValueGrid()
    }

    @ViewBuilder
    private var outlookPage: some View {
        SupplyCard()
        if showStatistics { StatisticsCard() }
        PatternCard()
        if showMessages { PumpMessagesCard() }
        Text("Nur zur Information. Keine Therapieentscheidungen auf Basis dieser App treffen – maßgeblich ist die Anzeige der Pumpe. Kein Medizinprodukt, nicht mit Medtronic verbunden.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        NavigationLink("Über & Impressum") { AboutView() }
            .font(.footnote)
    }

    /// Two pages side by side: "Jetzt" (value, curve, tiles) and "Ausblick" (supplies, patterns,
    /// notes). One long page was too much scrolling. While the finger scrubs the chart,
    /// paging is off, so a sideways move in the curve never flips the page.
    @State private var page: Int? = 0
    @State private var chartScrubbing = false

    private var main: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    pageScroll { nowPage }
                        .containerRelativeFrame(.horizontal)
                        .id(0)
                    pageScroll { outlookPage }
                        .containerRelativeFrame(.horizontal)
                        .id(1)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .scrollDisabled(chartScrubbing)
            .onPreferenceChange(ChartScrubbingKey.self) { chartScrubbing = $0 }
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-selectPoint") {
                    glucoseSelection = store.readings.dropLast(30).last?.date
                }
                if ProcessInfo.processInfo.arguments.contains("-outlook") { page = 1 }
            }
            #endif
            .pageStyle()
            .navigationTitle("iPump-mini")
            // Inline: a large title cannot follow the inner (vertical) scroll views of the
            // pages and was drawn twice, blurred, while scrolling.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Page switcher in the title position: always in view, never covers content.
                ToolbarItem(placement: .principal) { PageSwitcher(page: $page) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Einstellungen")
                }
            }
            .sheet(isPresented: $showPairing) { PairingGuideView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            // Only one sheet can be open: a tapped notification closes the others first.
            .onChange(of: route.week?.id) { _, id in if id != nil { showSettings = false; showPairing = false } }
            .sheet(item: $route.week) { week in
                NavigationStack {
                    WeekReviewView(end: week.end)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { route.week = nil } } }
                }
            }
            .fullScreenCover(isPresented: $showOnboarding) {
                OnboardingView { showOnboarding = false }
            }
        }
    }
}

struct StatusBanner: View {
    @EnvironmentObject private var link: PumpLink
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var uploader: NightscoutUploader
    @Binding var showPairing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(link.phase.label).font(.headline)
                Spacer()
                if let serial = link.pumpSerial { Text(serial).font(.caption).foregroundStyle(.secondary) }
            }
            if let last = store.lastDataAt {
                Text("Letzte Daten \(last.notInFuture().formatted(.relative(presentation: .named).locale(L10n.locale)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if uploader.enabled {
                Label(uploader.lastError ?? uploader.lastSuccess.map { L10n.tr("Nightscout ok, %@", $0.formatted(date: .omitted, time: .shortened)) } ?? L10n.tr("Nightscout wartet"),
                      systemImage: uploader.lastError == nil ? "icloud.and.arrow.up" : "exclamationmark.icloud")
                    .font(.caption)
                    .foregroundStyle(uploader.lastError == nil ? Color.secondary : Color.red)
            }
            switch link.phase {
            case .blocked(let reason), .failed(let reason):
                Text(reason).font(.subheadline).foregroundStyle(.red)
            default:
                EmptyView()
            }
            if link.phase != .connected {
                if link.isPaired || store.lastDataAt != nil {
                    Text("Gekoppelt. Die Pumpe verbindet sich von selbst, sobald sie in Reichweite ist. Die App muss dafür geöffnet bleiben (im Hintergrund ist ok, nicht wegwischen).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        if let since = link.waitingSince, context.date.timeIntervalSince(since) > 3 * 60 {
                            Text("Seit über 3 Minuten keine Verbindung: In den iPhone-Einstellungen Bluetooth kurz aus- und wieder einschalten. Die Pumpe verbindet sich dann neu.")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                        }
                    }
                    Button("Neu koppeln …") { showPairing = true }
                        .font(.footnote)
                } else {
                    Text("Noch keine Pumpe gekoppelt. Die Pumpe muss einmalig mit dieser App gekoppelt werden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button {
                        showPairing = true
                    } label: {
                        Label("Pumpe koppeln", systemImage: "link")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
        .cardStyle()
    }

    private var color: Color {
        switch link.phase {
        case .connected: .green
        case .blocked, .failed, .bluetoothOff: .red
        default: .orange
        }
    }
}

struct GlucoseHeader: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180
    /// Read here so that the header follows the switch.
    @AppStorage(Feature.outOfRange.key) private var outOfRange = Feature.outOfRange.isOnByDefault
    @Environment(\.appDesign) private var design
    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(spacing: 4) {
                if design == .terminal {
                    Text(verbatim: "$ sgv --now").font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let r = store.displayed {
                    let outside = OutOfRange.isMarker(r.mgdl)
                    let age = context.date.timeIntervalSince(r.date)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: unit.format(r.mgdl))
                            .font(.system(size: 72, weight: design.numberWeight, design: design.numberDesign))
                            .monospacedDigit()
                            .foregroundStyle(age > 15 * 60 ? Color.secondary : design.rangeColor(r.mgdl, low: low, high: high))
                            .shadow(color: design == .neon ? design.rangeColor(r.mgdl, low: low, high: high).opacity(0.7) : .clear, radius: 14)
                            .strikethrough(age > 15 * 60)
                        Text(arrow(r.trendMgdlPerMin)).font(.system(size: 40))
                    }
                    HStack(spacing: 12) {
                        Text(verbatim: unit.label)
                        if outside {
                            Text(r.mgdl == OutOfRange.below ? "unter dem Messbereich" : "über dem Messbereich")
                        } else if let d = delta { Text(verbatim: unit.formatDelta(d)) }
                        Text(ageText(age))
                        // The designs have their own colours, so the range is also said in words.
                        if design != .standard, !outside, age <= 15 * 60, r.mgdl < low || r.mgdl > high {
                            Text(r.mgdl < low ? "Niedrig" : "Hoch").bold()
                                .foregroundStyle(design.rangeColor(r.mgdl, low: low, high: high))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else {
                    Text("–").font(.system(size: 72, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                    Text("Noch kein Sensorwert").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private var delta: Int? {
        let r = store.readings
        guard r.count >= 2, r[r.count - 1].date.timeIntervalSince(r[r.count - 2].date) < 15 * 60 else { return nil }
        return r[r.count - 1].mgdl - r[r.count - 2].mgdl
    }

    private func ageText(_ age: TimeInterval) -> String {
        let minutes = Int(age / 60)
        return minutes < 1 ? L10n.tr("gerade eben") : L10n.tr("vor %d min", minutes)
    }

    /// Medtronic arrows: 1 from 1 mg/dL/min, 2 from 2, 3 from 3.
    private func arrow(_ rate: Double?) -> String {
        guard let rate else { return "" }
        let n = min(3, Int(abs(rate)))
        if n == 0 { return "→" }
        return String(repeating: rate > 0 ? "↑" : "↓", count: n)
    }
}

struct GlucoseChart: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("chartHours") private var hours = 3
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180
    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }
    @AppStorage(Feature.forecast.key) private var showForecast = Feature.forecast.isOnByDefault
    @Environment(\.appDesign) private var design
    @Binding var insulinSelection: Date?
    @Binding var glucoseSelection: Date?
    /// What a running drag scrubs through; decided by its first movement.
    @State private var scrub: Scrub?
    /// True only while a finger is down on the chart. Unlike `scrub`, GestureState resets
    /// itself when the system cancels the drag (e.g. the page scroll takes over); onEnded is
    /// not called then, and a stuck `scrub` used to block paging for good.
    @GestureState private var dragging = false
    private enum Scrub { case glucose, insulin, ignore }

    /// Height of the insulin band below the glucose values, in chart units (mg/dL scale).
    private static let band: Double = 36
    private static let bandTop: Double = 40

    private struct InsulinSegment: Identifiable {
        let id: String
        let start: Date
        let end: Date
        let low: Double
        let high: Double
        let color: Color
    }

    private var binSize: TimeInterval { Double((hours <= 3 ? 15 : hours <= 6 ? 30 : 60) * 60) }

    /// Insulin per time block, stacked by kind, scaled into the band at the bottom. Drawn in
    /// the same chart as the glucose values so both share one time axis.
    private func insulinSegments(_ events: [Treatment], from: Date) -> [InsulinSegment] {
        let size = binSize
        let order: [(Treatment.Kind, Color)] = [(.autoBasal, .teal), (.autoCorrection, .purple), (.bolus, .blue)]
        var sums: [Double: [Treatment.Kind: Double]] = [:]
        for t in events where order.contains(where: { $0.0 == t.kind }) {
            let bin = (t.date.timeIntervalSince1970 / size).rounded(.down) * size
            sums[bin, default: [:]][t.kind, default: 0] += t.value ?? 0
        }
        let maxTotal = max(1, sums.values.map { $0.values.reduce(0, +) }.max() ?? 1)
        let scale = (Self.band - 4) / maxTotal
        var out: [InsulinSegment] = []
        for (bin, perKind) in sums where bin + size > from.timeIntervalSince1970 {
            var base = 0.0
            for (kind, color) in order {
                guard let units = perKind[kind], units > 0 else { continue }
                out.append(InsulinSegment(id: "\(bin)-\(kind)",
                                          start: Date(timeIntervalSince1970: max(bin + size * 0.1, from.timeIntervalSince1970)),
                                          end: Date(timeIntervalSince1970: bin + size * 0.9),
                                          low: base * scale, high: (base + units) * scale, color: color))
                base += units
            }
        }
        return out
    }

    /// Date and y value (mg/dL scale) under a point of the overlay.
    private func chartValue(at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> (Date, Double)? {
        guard let frame = proxy.plotFrame else { return nil }
        let origin = geo[frame].origin
        guard let date: Date = proxy.value(atX: location.x - origin.x),
              let y: Double = proxy.value(atY: location.y - origin.y) else { return nil }
        return (date, y)
    }

    /// Nearest sensor value; for taps only if it is close enough to count as "on" it.
    private func nearestPoint(to date: Date, in points: [GlucoseReading], anyDistance: Bool = false) -> GlucoseReading? {
        guard let nearest = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else { return nil }
        return anyDistance || abs(nearest.date.timeIntervalSince(date)) < Double(hours) * 90 ? nearest : nil
    }

    /// Axis lines every 50 mg/dL, or at whole mmol/L steps (3, 6, 9 …) in mmol mode.
    private func axisValues(_ yMax: Int) -> [Double] {
        if unit == .mgdl { return stride(from: 50, through: Double(yMax), by: 50).map { $0 } }
        return stride(from: 3.0, through: Double(yMax) / 18.0182, by: 3).map { $0 * 18.0182 }
    }

    private func block(for date: Date) -> (start: Date, end: Date) {
        let start = (date.timeIntervalSince1970 / binSize).rounded(.down) * binSize
        return (Date(timeIntervalSince1970: start), Date(timeIntervalSince1970: start + binSize))
    }

    var body: some View {
        VStack(spacing: 16) { chart }
            .accessibilityIdentifier("glucoseChart")
            // Tells the page view to hold still while the finger moves along the curve.
            .preference(key: ChartScrubbingKey.self, value: dragging && (scrub == .glucose || scrub == .insulin))
            .onChange(of: dragging) { _, active in if !active { scrub = nil } }
    }

    @ViewBuilder
    private var chart: some View {
        let from = Date().addingTimeInterval(-Double(hours) * 3600)
        let points = store.readings.filter { $0.date >= from }
        let events = store.treatments.filter { $0.date >= from }
        let forecast = showForecast && store.outOfRange == nil
            ? GlucoseForecast.latest(readings: store.readings, treatments: store.treatments, now: Date()) : nil
        let yMax = max(250, max(points.map(\.mgdl).max() ?? 0, forecast?.mgdl ?? 0) + 40)
        let segments = insulinSegments(store.treatments.filter { $0.date >= from.addingTimeInterval(-binSize) }, from: from)
        let selected = insulinSelection.map(block(for:))
        Picker("Zeitraum", selection: $hours) {
            ForEach([3, 6, 12, 24], id: \.self) { Text("\($0) h").tag($0) }
        }
        .pickerStyle(.segmented)
        Chart {
            RectangleMark(yStart: .value("", low), yEnd: .value("", high))
                .foregroundStyle(.green.opacity(0.12))
            RuleMark(y: .value("", Self.bandTop))
                .foregroundStyle(.secondary.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
            if let g = glucoseSelection {
                RuleMark(x: .value("Zeit", g))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let selected {
                RectangleMark(xStart: .value("Von", selected.start), xEnd: .value("Bis", selected.end),
                              yStart: .value("", 0), yEnd: .value("", Self.bandTop))
                    .foregroundStyle(.gray.opacity(0.18))
            }
            ForEach(segments) { s in
                RectangleMark(xStart: .value("Von", s.start), xEnd: .value("Bis", s.end),
                              yStart: .value("IE", s.low), yEnd: .value("IE", s.high))
                    .foregroundStyle(s.color)
            }
            ForEach(points, id: \.date) { r in
                PointMark(x: .value("Zeit", r.date), y: .value("mg/dL", r.mgdl))
                    .symbolSize(r.date == glucoseSelection ? 90 : hours > 6 ? 10 : 24)
                    .foregroundStyle(design.rangeColor(r.mgdl, low: low, high: high))
            }
            if let forecast, let last = points.last {
                ForEach([(last.date, last.mgdl), (forecast.date, forecast.mgdl)], id: \.0) { p in
                    LineMark(x: .value("Zeit", p.0), y: .value("mg/dL", p.1))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                }
                PointMark(x: .value("Zeit", forecast.date), y: .value("mg/dL", forecast.mgdl))
                    .symbol(.circle.strokeBorder(lineWidth: 1.5))
                    .symbolSize(36)
                    .foregroundStyle(.secondary)
            }
            ForEach(events.filter { $0.kind == .suspend || $0.kind == .resume }) { t in
                RuleMark(x: .value("Zeit", t.date))
                    .foregroundStyle(.gray.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            // Only user boluses and carbs as symbols; SmartGuard insulin is in the band.
            ForEach(events.filter { $0.kind == .carbs }) { t in
                PointMark(x: .value("Zeit", t.date), y: .value("mg/dL", yMax - 15))
                    .symbol(.circle)
                    .symbolSize(70)
                    .foregroundStyle(.orange)
                    .annotation(position: .bottom, spacing: 2) {
                        if hours <= 6 { Text("\(Int(t.value ?? 0)) g").font(.system(size: 9)).foregroundStyle(.orange) }
                    }
            }
            ForEach(events.filter { $0.kind == .bolus }) { t in
                PointMark(x: .value("Zeit", t.date), y: .value("mg/dL", yMax - 45))
                    .symbol(.triangle)
                    .symbolSize(70)
                    .foregroundStyle(.blue)
                    .annotation(position: .bottom, spacing: 2) {
                        if hours <= 6 { Text(String(format: "%.1f", t.value ?? 0)).font(.system(size: 9)).foregroundStyle(.blue) }
                    }
            }
            ForEach(events.filter { $0.kind == .bgCheck || $0.kind == .calibration }) { t in
                PointMark(x: .value("Zeit", t.date), y: .value("mg/dL", t.value ?? 0))
                    .symbol(.diamond)
                    .symbolSize(60)
                    .foregroundStyle(.red)
            }
        }
        .chartYScale(domain: 0...yMax)
        .chartYAxis {
            AxisMarks(position: .trailing, values: axisValues(yMax)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(verbatim: unit == .mgdl ? "\(Int(v))" : String(format: "%.0f", v / 18.0182))
                    }
                }
            }
        }
        .chartXScale(domain: from...(forecast.map { max($0.date.addingTimeInterval(120), Date()) } ?? Date()))
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hours <= 6 ? 1 : hours <= 12 ? 2 : 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let d = value.as(Date.self) {
                        Text(d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))).fixedSize()
                    }
                }
            }
        }
        .chartPlotStyle { $0.clipped() }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let (date, y) = chartValue(at: location, proxy: proxy, geo: geo) else { return }
                        // Taps in the insulin band select a block, taps above select the
                        // nearest sensor value; tapping the selection again or anywhere else clears it.
                        if y <= Self.bandTop, segments.contains(where: { block(for: $0.start).start == block(for: date).start }) {
                            glucoseSelection = nil
                            if let current = insulinSelection, block(for: current).start == block(for: date).start {
                                insulinSelection = nil
                            } else {
                                insulinSelection = date
                            }
                        } else if y > Self.bandTop, let nearest = nearestPoint(to: date, in: points) {
                            insulinSelection = nil
                            glucoseSelection = glucoseSelection == nearest.date ? nil : nearest.date
                        } else {
                            insulinSelection = nil
                            glucoseSelection = nil
                        }
                    }
                    // Sliding the finger sideways moves the selection along the values (or the
                    // insulin blocks if the drag starts in the band); the last one stays selected.
                    // Vertical drags are left to the page scroll.
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .updating($dragging) { _, state, _ in state = true }
                            .onChanged { drag in
                                if scrub == nil {
                                    let horizontal = abs(drag.translation.width) > abs(drag.translation.height)
                                    let startY = chartValue(at: drag.startLocation, proxy: proxy, geo: geo)?.1 ?? 0
                                    scrub = !horizontal ? .ignore : startY <= Self.bandTop ? .insulin : .glucose
                                }
                                guard let (date, _) = chartValue(at: drag.location, proxy: proxy, geo: geo) else { return }
                                switch scrub {
                                case .glucose:
                                    if let nearest = nearestPoint(to: date, in: points, anyDistance: true) {
                                        insulinSelection = nil
                                        glucoseSelection = nearest.date
                                    }
                                case .insulin:
                                    if segments.contains(where: { block(for: $0.start).start == block(for: date).start }) {
                                        glucoseSelection = nil
                                        insulinSelection = date
                                    }
                                default:
                                    break
                                }
                            }
                            .onEnded { _ in scrub = nil }
                    )
            }
        }
        .sensoryFeedback(.selection, trigger: glucoseSelection)
        .sensoryFeedback(.selection, trigger: insulinSelection.map { block(for: $0).start })
        .frame(height: 240)
        .overlay {
            if points.isEmpty { Text("Keine Werte in diesem Zeitraum").font(.caption).foregroundStyle(.secondary) }
        }
        if let g = glucoseSelection, let r = store.readings.first(where: { $0.date == g }) {
            GlucosePointDetail(reading: r, unit: unit, iob: store.iob(at: r.date),
                               insulin: store.treatments.filter {
                                   [.autoBasal, .autoCorrection, .bolus].contains($0.kind)
                                       && $0.date > r.date.addingTimeInterval(-300) && $0.date <= r.date
                               },
                               carbs: store.treatments.filter {
                                   $0.kind == .carbs && $0.date > r.date.addingTimeInterval(-300) && $0.date <= r.date
                               })
        } else if let selected {
            InsulinBlockDetail(start: selected.start, end: selected.end,
                               items: store.treatments.filter {
                                   [.autoBasal, .autoCorrection, .bolus].contains($0.kind) && $0.date >= selected.start && $0.date < selected.end
                               })
        } else if !segments.isEmpty {
            Text("Wert oder Insulin-Balken antippen für Details").font(.caption2).foregroundStyle(.secondary)
        }
        ChartLegend()
        if showForecast { ForecastNote(forecast: forecast?.mgdl) }
    }
}

/// Details of one insulin time block: sums per kind and the single deliveries.
struct InsulinBlockDetail: View {
    let start: Date
    let end: Date
    let items: [Treatment]

    var body: some View {
        let time = start.formatted(date: .omitted, time: .shortened) + "–" + end.formatted(date: .omitted, time: .shortened)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(time).font(.subheadline.weight(.semibold))
                Spacer()
                Text(insulinUnits(items.reduce(0) { $0 + ($1.value ?? 0) }, 2)).font(.subheadline.monospacedDigit())
            }
            if items.isEmpty {
                Text("Keine Abgaben in diesem Zeitraum").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 14) {
                    sum(.bolus, "Bolus", .blue)
                    sum(.autoCorrection, "Autokorrektur", .purple)
                    sum(.autoBasal, "Auto-Basal", .teal)
                }
                .font(.caption)
                ForEach(items.sorted { $0.date < $1.date }) { t in
                    HStack {
                        Circle().fill(color(t.kind)).frame(width: 6, height: 6)
                        Text(t.date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        Text(label(t.kind)).foregroundStyle(.secondary)
                        Spacer()
                        Text(insulinUnits(t.value ?? 0, 3)).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        }
        .padding(10)
        .cardStyle(10)
    }

    private func sum(_ kind: Treatment.Kind, _ title: LocalizedStringKey, _ c: Color) -> some View {
        let total = items.filter { $0.kind == kind }.reduce(0) { $0 + ($1.value ?? 0) }
        return HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(title)
            Text(verbatim: String(format: "%.2f", total))
        }
        .opacity(total > 0 ? 1 : 0.4)
    }

    private func color(_ k: Treatment.Kind) -> Color { k == .bolus ? .blue : k == .autoCorrection ? .purple : .teal }
    private func label(_ k: Treatment.Kind) -> String { k == .bolus ? L10n.tr("Bolus") : k == .autoCorrection ? L10n.tr("Autokorrektur") : L10n.tr("Auto-Basal") }
}

struct ChartLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            legend("triangle.fill", .blue, "Bolus")
            legend("circle.fill", .orange, "KH")
            legend("diamond.fill", .red, "BZ/Kalibr.")
            legend("square.fill", .purple, "Autokorr.")
            legend("square.fill", .teal, "Auto-Basal")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func legend(_ symbol: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 3) { Image(systemName: symbol).foregroundStyle(color); Text(text) }
    }
}

struct ValueGrid: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var link: PumpLink

    var body: some View {
        let s = store.snapshot
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            Tile(title: "Aktives Insulin", value: s.iob.map { insulinUnits($0.units, 2) })
            Tile(title: "Reservoir", value: s.status.map { insulinUnits($0.reservoirUnits, 0) })
            Tile(title: "Modus", value: s.algorithm.map { L10n.tr($0.modeDescription) },
                 detail: s.status.map { $0.isSuspended ? L10n.tr("Abgabe angehalten") : L10n.tr("Abgabe läuft") })
            Tile(title: "Basalrate", value: basalText(s),
                 detail: s.basal?.tempBasalUnitsPerHour != nil ? L10n.tr("temporär") : s.algorithm?.shieldState == .autoBasal ? L10n.tr("von SmartGuard gesteuert") : nil)
            Tile(title: "Zeit im Zielbereich", value: s.timeInRange.map { "\($0.inRangePercent) %" },
                 detail: s.timeInRange.map { "↑ \($0.abovePercent) %  ↓ \($0.belowPercent) %" })
            Tile(title: "Pumpenbatterie", value: s.pumpBatteryPercent.map { L10n.tr(PumpBatteryLevel(percent: $0).title) })
            Tile(title: "Sensor", value: s.status.map { $0.sensorOK ? L10n.tr("Sensor ok") : L10n.tr($0.sensorMessage) },
                 detail: s.sensorEnd.map { expiry(Int($0.timeIntervalSinceNow / 60)) },
                 systemImage: s.status.map { $0.sensorOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill" },
                 tint: s.status.map { $0.sensorOK ? .green : .orange })
            if SensorType.current.hasTransmitter {
                Tile(title: "Transmitter", value: s.transmitterBatteryPercent.map { "\($0) %" })
            }
        }
        if s.updatedAt > .distantPast {
            Text("Pumpenstatus aktualisiert \(s.updatedAt.formatted(date: .omitted, time: .shortened))\(link.pumpFirmware.map { " · FW \($0)" } ?? "")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func basalText(_ s: PumpSnapshot) -> String? {
        guard let basal = s.basal else { return nil }
        if let temp = basal.tempBasalUnitsPerHour { return insulinUnits(temp, 3) + "/h" }
        if s.algorithm?.shieldState == .autoBasal { return L10n.tr("Auto") }
        return insulinUnits(basal.unitsPerHour, 3) + "/h"
    }

    private func expiry(_ minutes: Int) -> String {
        if minutes <= 0 { return L10n.tr("abgelaufen") }
        let h = minutes / 60
        return h >= 24 ? L10n.tr("noch %d T %d h", h / 24, h % 24) : L10n.tr("noch %d h %d min", h, minutes % 60)
    }
}

struct Tile: View {
    let title: LocalizedStringKey
    let value: String?
    var detail: String?
    var systemImage: String?
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(tint ?? .primary) }
                Text(value ?? "–").font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.7)
            }
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .padding(12)
        .cardStyle(12)
    }
}

/// Sensor generation: Guardian 4 has a separate transmitter (with battery), Simplera Sync
/// is an all-in-one sensor without one.
enum SensorType: String, CaseIterable, Identifiable {
    case unknown = ""
    case simplera
    case guardian

    var id: String { rawValue }
    static let key = "sensorType"
    static var current: SensorType { SensorType(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .unknown }
    var hasTransmitter: Bool { self != .simplera }

    var label: String {
        switch self {
        case .unknown: L10n.tr("Nicht festgelegt")
        case .simplera: L10n.tr("Simplera Sync (ohne Transmitter)")
        case .guardian: L10n.tr("Guardian 4 (mit Transmitter)")
        }
    }
}

/// Asked once after pairing; also changeable in the settings.
struct SensorTypeCard: View {
    @AppStorage(SensorType.key) private var sensorType = ""
    @EnvironmentObject private var link: PumpLink
    @EnvironmentObject private var store: DataStore

    var body: some View {
        if sensorType.isEmpty, link.isPaired || store.lastDataAt != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Welchen Sensor verwendest du?").font(.headline)
                Text("Damit nur passende Werte angezeigt werden. Später änderbar in den Einstellungen.")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach([SensorType.simplera, .guardian]) { type in
                    Button { sensorType = type.rawValue } label: {
                        Text(type.label).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
            .cardStyle()
        }
    }
}

/// Shows a global alarm mute with a way to lift it.
struct MuteBanner: View {
    @ObservedObject private var engine = AlarmEngine.shared

    var body: some View {
        if let until = engine.mutedUntil, until > Date() {
            HStack {
                Image(systemName: "bell.slash")
                Text("Alarme stumm bis \(until.formatted(date: .omitted, time: .shortened))")
                Spacer()
                Button("Aufheben") { engine.muteAll(minutes: nil) }
            }
            .font(.subheadline)
            .padding(12)
            .cardStyle(12)
        }
    }
}

/// Details of one sensor value: time, value, trend, IOB at that time and what was
/// delivered in its 5-minute window.
struct GlucosePointDetail: View {
    let reading: GlucoseReading
    let unit: GlucoseUnit
    let iob: Double?
    let insulin: [Treatment]
    let carbs: [Treatment]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(reading.date.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: "\(unit.format(reading.mgdl)) \(unit.label)").font(.title3.weight(.semibold)).monospacedDigit()
                Text(TrendArrow.text(reading.trendMgdlPerMin))
            }
            HStack(spacing: 14) {
                Label(unit == .mgdl ? String(format: "%.1f mmol/L", Double(reading.mgdl) / 18.0182) : "\(reading.mgdl) mg/dL", systemImage: "drop")
                if let rate = reading.trendMgdlPerMin {
                    Label(String(format: "%+.1f/min", rate), systemImage: "arrow.up.right")
                }
                Label(iob.map { "IOB " + insulinUnits($0, 2) } ?? "IOB –", systemImage: "syringe")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            let total = insulin.reduce(0) { $0 + ($1.value ?? 0) }
            if insulin.isEmpty && carbs.isEmpty {
                Text("In diesen 5 Minuten keine Abgabe").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(insulin.sorted { $0.date < $1.date }) { t in
                    HStack {
                        Text(t.date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        Text(t.kind == .bolus ? L10n.tr("Bolus") : t.kind == .autoCorrection ? L10n.tr("Autokorrektur") : L10n.tr("Auto-Basal")).foregroundStyle(.secondary)
                        Spacer()
                        Text(insulinUnits(t.value ?? 0, 3)).monospacedDigit()
                    }
                    .font(.caption)
                }
                ForEach(carbs) { t in
                    HStack {
                        Text(t.date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        Text("Kohlenhydrate").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(t.value ?? 0)) g").monospacedDigit()
                    }
                    .font(.caption)
                }
                if insulin.count > 1 {
                    Text(L10n.tr("Summe %@", insulinUnits(total, 3))).font(.caption.weight(.semibold))
                }
            }
        }
        .padding(10)
        .cardStyle(10)
    }
}

/// Shown instead of the connection status while demo mode is on.
struct DemoBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "play.rectangle.on.rectangle").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Demo-Modus").font(.headline)
                Text("Simulierte Werte, keine Pumpe verbunden. Beenden unter Einstellungen › Info.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Prominent hint when the pump reports a sensor problem (e.g. "change sensor").
struct SensorAlertBanner: View {
    @EnvironmentObject private var store: DataStore

    var body: some View {
        if let status = store.snapshot.status, !status.sensorOK, !DemoMode.isOn, store.outOfRange == nil {
            let alert = PumpMessageLog.latestSensorAlert(store.pumpMessages, now: Date())
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sensor.fill").foregroundStyle(.orange).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: L10n.tr("Sensor: %@", L10n.tr(AlarmEngine.sensorText(status)))).font(.headline)
                    Text(status.sensorMessageState == 0x02
                         ? L10n.tr("Der Sensor wird aktualisiert und liefert vorübergehend keine Werte. Bitte abwarten, die Pumpe meldet sich, wenn er wieder bereit ist.")
                         : L10n.tr("Die Pumpe meldet ein Problem mit dem Sensor. Bitte an der Pumpe prüfen."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let alert {
                        let parts = [PumpMessageText.title(alert), alert.detail.map { PumpMessageText.detail($0, unit: Prefs.unit) }]
                        Text(verbatim: "\(alert.date.formatted(date: .omitted, time: .shortened)): \(parts.compactMap { $0 }.joined(separator: ". "))")
                            .font(.subheadline)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding()
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// True while the chart is scrubbed sideways (see GlucoseChart).
struct ChartScrubbingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Page indicator below the two home pages; the labels can also be tapped.
struct PageSwitcher: View {
    @Binding var page: Int?
    @Environment(\.appDesign) private var design

    var body: some View {
        HStack(spacing: 6) {
            item(0, "Jetzt")
            item(1, "Ausblick")
        }
        .padding(3)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private func item(_ index: Int, _ title: LocalizedStringKey) -> some View {
        let active = (page ?? 0) == index
        return Button {
            withAnimation(.snappy) { page = index }
        } label: {
            Text(title)
                .font(.footnote.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(active ? AnyShapeStyle(design.card ?? Color(.systemBackground)) : AnyShapeStyle(.clear), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
