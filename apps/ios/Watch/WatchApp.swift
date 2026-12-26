// SPDX-License-Identifier: GPL-3.0-or-later
// Apple Watch app: shows what the iPhone sends. No connection to the pump, nothing to operate.
import SwiftUI
import WatchConnectivity
import WatchKit
import WidgetKit

@main
struct WatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
    @StateObject private var model = WatchModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(model)
                .environment(\.locale, L10n.locale)
                .id(model.language)
        }
        .onChange(of: phase) { _, p in if p == .active { model.askPhone() } }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-complications") { ComplicationGallery() } else { WatchView() }
        #else
        WatchView()
        #endif
    }
}

@MainActor
final class WatchModel: NSObject, ObservableObject {
    static let shared = WatchModel()
    @Published private(set) var snapshot = SharedStore.read()
    @Published private(set) var enabled = WatchPayload.storedEnabled
    @Published private(set) var language = L10n.code

    override init() {
        super.init()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoData") {
            var s = WidgetSnapshot.placeholder
            let old: Double = ProcessInfo.processInfo.arguments.contains("-old") ? 22 : 2
            s.points = s.points.map { .init(date: $0.date.addingTimeInterval(-old * 60), mgdl: $0.mgdl + 20) }
            apply(WatchPayload(enabled: true, snapshot: s, unit: "mgdl", low: 70, high: 180,
                               language: UserDefaults.standard.string(forKey: "appLanguage") ?? "de"))
            return
        }
        #endif
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The app was opened: do not wait until the iPhone sends the next value.
    func askPhone() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(WatchPayload.request) { reply in
            Task { @MainActor in self.receive(reply) }
        } errorHandler: { _ in }
    }

    fileprivate func receive(_ message: [String: Any]) {
        if let p = WatchPayload(message: message), p.isNewer(than: snapshot) { apply(p) }
    }

    private func apply(_ p: WatchPayload) {
        p.store()
        enabled = p.enabled
        snapshot = p.enabled ? (p.snapshot ?? snapshot) : nil
        language = p.language
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in self.receive(context); self.askPhone() }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in if self.snapshot.map({ Date().timeIntervalSince($0.updatedAt) > 60 }) ?? true { self.askPhone() } }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        Task { @MainActor in self.receive(context) }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        Task { @MainActor in self.receive(info) }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.receive(message) }
    }
}

/// Background: takes over values the iPhone has sent, so that the complications stay current.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        Task { @MainActor in _ = WatchModel.shared }
        scheduleRefresh()
    }

    /// Fallback next to the transfers of the iPhone: watchOS allows a few wake-ups per hour while
    /// a complication is on the watch face, and hands over waiting data then.
    private func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(15 * 60), userInfo: nil) { _ in }
    }

    func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
        for task in tasks {
            if task is WKApplicationRefreshBackgroundTask { scheduleRefresh() }
            Task { @MainActor in
                _ = WatchModel.shared
                // The delegate methods run as soon as the session is up; give them a moment.
                for _ in 0..<10 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
                    try? await Task.sleep(for: .milliseconds(300))
                }
                try? await Task.sleep(for: .milliseconds(300))
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

#if DEBUG
/// Launch argument -complications: the complications at about their real size.
private struct ComplicationGallery: View {
    var body: some View {
        let s = SharedStore.read(), now = Date(), old = now.addingTimeInterval(25 * 60)
        ScrollView {
            VStack(spacing: 6) {
                HStack {
                    ComplicationView(date: now, snapshot: s, familyOverride: .accessoryCircular).frame(width: 46, height: 46).clipShape(Circle())
                    ComplicationView(date: old, snapshot: s, familyOverride: .accessoryCircular).frame(width: 46, height: 46).clipShape(Circle())
                }
                ComplicationView(date: now, snapshot: s, familyOverride: .accessoryRectangular).frame(width: 156, height: 66)
                ComplicationView(date: old, snapshot: s, familyOverride: .accessoryRectangular).frame(width: 156, height: 66)
                ComplicationView(date: now, snapshot: s, familyOverride: .accessoryInline)
                ComplicationView(date: old, snapshot: s, familyOverride: .accessoryInline)
            }
        }
    }
}
#endif
