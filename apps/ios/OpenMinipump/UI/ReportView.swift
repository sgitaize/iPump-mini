// SPDX-License-Identifier: GPL-3.0-or-later
// Report for the doctor: one A4 page as PDF, made on the iPhone. Nothing is uploaded; the user
// shares, prints or saves the file.
import MiniMedKit
import PDFKit
import SwiftUI

/// The page itself, always light and in the standard look: it is made for paper.
struct ReportPage: View {
    /// A4 in points.
    static let size = CGSize(width: 595, height: 842)

    let report: GlucoseReport
    /// First stored value; later than the start of the period if the app has not run long enough.
    let firstValue: Date?
    let name: String
    let low: Int
    let high: Int
    let unit: GlucoseUnit
    let created: Date

    private var s: GlucoseStatistics { report.statistics }

    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: L10n.locale))
    }

    private static func shortDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: L10n.locale).day().month(.abbreviated))
    }

    private func percent(_ v: Double) -> String { String(format: "%.1f %%", locale: L10n.locale, v) }
    private func glucose(_ v: Double) -> String { "\(unit.format(Int(v.rounded()))) \(unit.label)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            HStack(alignment: .top, spacing: 10) {
                figure("Im Zielbereich", "\(s.inRange) %", L10n.tr("%@ bis %@", unit.format(low), "\(unit.format(high)) \(unit.label)"))
                figure("Mittelwert", unit.format(Int(s.mean.rounded())), unit.label)
                figure("GMI (geschätzter HbA1c)", percent(s.gmi), L10n.tr("aus dem Mittelwert"))
                figure("Insulin pro Tag", s.insulin.map { insulinUnits($0.total, 1) } ?? "–",
                       s.carbs.map { L10n.tr("%d g Kohlenhydrate", Int($0.rounded())) } ?? "")
            }
            section("Zeit im Zielbereich") {
                RangeBar(statistics: s)
                HStack {
                    Text(L10n.tr("%d %% unter %@", s.below, unit.format(low))).foregroundStyle(Color(hex: 0xB3261E))
                    Spacer()
                    Text(L10n.tr("%d %% im Zielbereich", s.inRange)).foregroundStyle(Color(hex: 0x1B6E3A))
                    Spacer()
                    Text(L10n.tr("%d %% über %@", s.above, unit.format(high))).foregroundStyle(Color(hex: 0x9A5B00))
                }
                .font(.system(size: 10.5, weight: .semibold))
            }
            if s.typicalDay.count > 3 {
                section("Typischer Tag") {
                    TypicalDayChart(statistics: s, low: low, high: high, unit: unit).frame(height: 240)
                    Text("Die Linie zeigt den mittleren Verlauf. In der Fläche liegt die Hälfte der Werte zu dieser Uhrzeit.")
                        .font(.system(size: 9)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .top, spacing: 24) {
                if !report.parts.isEmpty { section("Vergleich") { comparison } }
                section("Tiefs unter \(unit.format(low))") { lows }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                Divider()
                Text("Ein Tief zählt, wenn der Wert mindestens 15 Minuten unter der Grenze liegt. Der GMI ersetzt keinen Laborwert.")
                Text("Erstellt mit iPump-mini am \(Self.day(created)). Kein Medizinprodukt, keine Therapieempfehlung.")
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .foregroundStyle(.black)
        .padding(40)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(.white)
        .environment(\.colorScheme, .light)
        .environment(\.appDesign, .standard)
        .environment(\.locale, L10n.locale)
        .environment(\.dynamicTypeSize, .medium)
        .fontDesign(.default)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Glukosebericht").font(.system(size: 24, weight: .bold))
                Spacer()
                if !name.isEmpty { Text(verbatim: name).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
            }
            Text(verbatim: L10n.tr("%@ bis %@", Self.day(report.from), Self.day(report.to)) + " · " + L10n.tr("%d Tage", report.days))
                .font(.system(size: 12))
            Group {
                if let firstValue, firstValue > report.from.addingTimeInterval(86400) {
                    Text(verbatim: L10n.tr("Werte liegen erst seit dem %@ vor.", Self.day(firstValue)))
                } else {
                    Text(verbatim: L10n.tr("Für diesen Zeitraum liegen %d %% der Sensorwerte vor.", s.coverage))
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func figure(_ title: LocalizedStringKey, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7).frame(height: 11)
            Text(verbatim: value).font(.system(size: 21, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: detail).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: 0xF3F5F6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 13, weight: .bold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            GridRow {
                Text("Zeitraum")
                Text("Im Zielbereich").gridColumnAlignment(.trailing)
                Text("Mittelwert").gridColumnAlignment(.trailing)
            }
            .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            ForEach(report.parts) { p in
                GridRow {
                    Text(verbatim: "\(Self.shortDay(p.from)) – \(Self.shortDay(p.to))").fixedSize()
                    Text(verbatim: p.statistics.map { "\($0.inRange) %" } ?? "–").fontWeight(.semibold)
                    Text(verbatim: p.statistics.map { glucose($0.mean) } ?? "–")
                }
                .font(.system(size: 10.5))
                .monospacedDigit()
                .lineLimit(1)
            }
        }
    }

    private var lows: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            row("Insgesamt", "\(report.lows.count)")
            row("Nachts (0 bis 6 Uhr)", "\(report.nightLows)")
            row("Tagsüber", "\(report.dayLows)")
            if let l = report.longestLow {
                row("Längstes Tief", L10n.tr("%d Min.", l.minutes))
                row("Niedrigster Wert", glucose(Double(report.lows.map(\.lowest).min() ?? l.lowest)))
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title)
            Text(verbatim: value).fontWeight(.semibold).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    /// Writes the page as PDF (text and curves stay sharp when printed).
    @MainActor
    func pdf() -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let renderer = ImageRenderer(content: self)
        renderer.proposedSize = ProposedViewSize(Self.size)
        renderer.render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data.length > 0 ? data as Data : nil
    }
}

/// Statistics › Create report.
struct ReportView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("reportDays") private var days = 14
    @AppStorage("reportName") private var name = ""
    @AppStorage(Prefs.unitKey, store: Prefs.defaults) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @AppStorage(Prefs.lowKey, store: Prefs.defaults) private var low = 70
    @AppStorage(Prefs.highKey, store: Prefs.defaults) private var high = 180
    @State private var file: URL?
    @State private var loaded = false
    @State private var firstValue: Date?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Zeitraum", selection: $days) {
                    ForEach([14, 30, 90], id: \.self) { Text("\($0) Tage").tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("Name (freiwillig)", text: $name)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .padding(12)
                    .cardStyle(12)
                if let file {
                    PDFPreview(url: file)
                        .aspectRatio(ReportPage.size.width / ReportPage.size.height, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                        .accessibilityLabel(Text("Vorschau des Berichts"))
                    ShareLink(item: file) {
                        Label("Teilen, drucken oder sichern", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("shareReport")
                } else if loaded {
                    Text("Keine Werte in diesem Zeitraum").foregroundStyle(.secondary).padding(.top, 40)
                } else {
                    ProgressView().padding(.top, 60)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if let firstValue, firstValue > Date().addingTimeInterval(-Double(days - 1) * 86400) {
                        Text(L10n.tr("Die App hat erst Werte seit dem %@. Sie speichert sie jetzt 90 Tage lang, der Bericht wird also mit der Zeit vollständiger.", ReportPage.day(firstValue)))
                    }
                    Text("Der Bericht entsteht auf deinem iPhone. Er wird nirgends hochgeladen, du entscheidest, wem du ihn gibst.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
        }
        .pageStyle()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Bericht")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: [String(days), name, unitRaw, String(low), String(high)]) {
            // Typing a name: only build the page once the user pauses.
            if loaded { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            await build()
        }
    }

    private func build() async {
        let history = await store.history(), days = days, low = low, high = high, now = Date()
        let report = await Task.detached {
            GlucoseReport(readings: history.readings, treatments: history.treatments, days: days, low: low, high: high, now: now)
        }.value
        guard !Task.isCancelled else { return }
        firstValue = history.readings.first?.date
        if let report {
            let page = ReportPage(report: report, firstValue: firstValue, name: name.trimmingCharacters(in: .whitespaces), low: low, high: high,
                                  unit: GlucoseUnit(rawValue: unitRaw) ?? .mgdl, created: now)
            file = page.pdf().flatMap { ReportFile.write($0, date: now) }
        } else {
            file = nil
        }
        loaded = true
    }
}

/// The PDF lies in the temporary folder only as long as it is needed for sharing.
enum ReportFile {
    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("report", isDirectory: true) }

    static func write(_ data: Data, date: Date) -> URL? {
        clear()
        // A folder per version: the preview then notices that the file changed.
        let dir = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let day = date.formatted(.iso8601.year().month().day())
        let url = dir.appendingPathComponent("\(L10n.tr("Glukosebericht")) \(day).pdf")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch { return nil }
    }

    static func clear() { try? FileManager.default.removeItem(at: folder) }
}

private struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePage
        v.pageShadowsEnabled = false
        v.pageBreakMargins = .zero
        v.backgroundColor = .white
        v.isUserInteractionEnabled = false   // the page scrolls, not the preview
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        guard v.document?.documentURL != url else { return }
        v.document = PDFDocument(url: url)
        v.autoScales = true
    }
}
