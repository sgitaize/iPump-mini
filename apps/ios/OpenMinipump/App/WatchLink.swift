// SPDX-License-Identifier: GPL-3.0-or-later
// Sends the current value and the curve to the Apple Watch. The watch never talks to the pump,
// and nothing it sends reaches the pump: its only message asks for the current value.
import Foundation
import WatchConnectivity

@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()
    private weak var store: DataStore?
    private var log: EventLog?

    func start(store: DataStore, log: EventLog) {
        self.store = store
        self.log = log
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(store: DataStore, urgent: Bool) { send(WidgetBridge.makeSnapshot(store: store), urgent: urgent) }

    /// The application context always holds the latest value; the system hands it over when the
    /// watch has time. `urgent` also wakes the watch for its complications, about 50 times a day,
    /// so only for what matters (see `WidgetBridge.shouldReloadWidgets`).
    func send(_ snapshot: WidgetSnapshot, urgent: Bool) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let message = payload(snapshot).message
        do { try session.updateApplicationContext(message) } catch {
            log?.add("Apple Watch: \(error.localizedDescription)", .warning)
        }
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil)   // watch app is open: show it at once
        } else if urgent, session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(message)
        }
    }

    private func payload(_ snapshot: WidgetSnapshot) -> WatchPayload {
        let on = Feature.watch.isOn
        return WatchPayload(enabled: on, snapshot: on ? snapshot : nil)
    }

    private func currentMessage() -> [String: Any] {
        guard let store else { return [:] }
        return payload(WidgetBridge.makeSnapshot(store: store)).message
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.sendCurrent() }
    }

    /// Watch app installed or removed, complication added.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.sendCurrent() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Another watch was paired: start over with it.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    /// The watch app was opened and asks for the current value.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in replyHandler(self.currentMessage()) }
    }

    private func sendCurrent() {
        if let store { send(store: store, urgent: true) }
    }
}
