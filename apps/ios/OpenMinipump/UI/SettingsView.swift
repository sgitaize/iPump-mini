// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Settings: one short list, sorted by what the user wants to do. Everything else is one tap away
/// on its own page (SettingsPages.swift); the right side shows the current state.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: PumpLink
    @EnvironmentObject private var uploader: NightscoutUploader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appDesign) private var design
    /// Only read to redraw the state on the right when coming back from a page.
    @State private var visits = 0

    private func state(_ on: Bool) -> String { on ? L10n.tr("an") : L10n.tr("aus") }

    var body: some View {
        let _ = visits
        NavigationStack {
            DesignList {
                Section {
                    row("Pumpe & Sensor", "cross.vial.fill", .blue, DemoMode.isOn ? L10n.tr("Demo-Modus") : link.phase.label) { PumpSettingsView() }
                }
                Section {
                    row("Funktionen", "sparkles", .purple) { FeaturesView() }
                    row("Alarme", "bell.badge.fill", .red) { AlarmSettingsView() }
                    row("Erinnerungen", "clock.fill", .orange, Reminders.activeCount == 0 ? L10n.tr("aus") : L10n.tr("%d an", Reminders.activeCount)) { RemindersView() }
                }
                Section {
                    row("Aussehen", "paintbrush.fill", .indigo) { AppearanceSettingsView() }
                    row("Widgets & Live-Aktivität", "square.grid.2x2.fill", .teal) { WidgetSettingsView() }
                }
                Section("Daten weitergeben") {
                    row("Nightscout", "icloud.and.arrow.up.fill", .cyan, state(uploader.enabled)) { NightscoutSettingsView() }
                    row("Apple Health", "heart.fill", .pink, state(model.health.enabled)) { HealthSettingsView(health: model.health) }
                    row("Lokale API & Pebble", "network", .gray) { APISettingsView() }
                }
                Section {
                    row("Anleitung", "book.fill", .green) { GuideView() }
                    row("Info", "info.circle.fill", .gray) { InfoSettingsView() }
                }
            }
            .onAppear { visits += 1 }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { model.restartAPI(); dismiss() }
                }
            }
        }
    }

    private func row<Page: View>(_ title: LocalizedStringKey, _ icon: String, _ color: Color, _ value: String? = nil,
                                 @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink {
            page()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(design.accent ?? .white)
                    .frame(width: 29, height: 29)
                    .background(design == .standard ? AnyShapeStyle(color.gradient) : AnyShapeStyle(design.page), in: RoundedRectangle(cornerRadius: design.radius(7) / (design == .standard ? 1 : 2)))
                Text(title).ink()
                Spacer(minLength: 8)
                if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}
