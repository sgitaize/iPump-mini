// SPDX-License-Identifier: GPL-3.0-or-later
// Values of the last 90 days in a file of their own. The data store keeps 14 days and writes its
// file with every change; the archive only takes over from it now and then, for the report.
import Foundation
import MiniMedKit

final class GlucoseArchive: @unchecked Sendable {
    struct Content: Codable, Equatable {
        var readings: [GlucoseReading] = []
        var treatments: [Treatment] = []

        /// Everything before the first live value stays, the rest is replaced by the live values.
        /// So corrections in the store (merged or re-read history) reach the archive as well.
        func merged(readings live: [GlucoseReading], treatments liveTreatments: [Treatment], now: Date) -> Content {
            let cutoff = now.addingTimeInterval(-GlucoseArchive.retention)
            func join<T>(_ old: [T], _ new: [T], _ date: (T) -> Date) -> [T] {
                let first = new.first.map(date) ?? .distantFuture
                return old.filter { date($0) >= cutoff && date($0) < first } + new.filter { date($0) >= cutoff }
            }
            return Content(readings: join(readings, live, \.date), treatments: join(treatments, liveTreatments, \.date))
        }
    }

    /// A little more than the longest report.
    static let retention: TimeInterval = 92 * 86400
    static let interval: TimeInterval = 12 * 3600

    private let url: URL
    private let queue = DispatchQueue(label: "omp.archive", qos: .utility)
    private var lastSaved: Date?

    init(url: URL) {
        self.url = url
        lastSaved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Called from the main actor with every change of the store; writes at most twice a day.
    func saveIfDue(readings: [GlucoseReading], treatments: [Treatment], now: Date = Date()) {
        guard !readings.isEmpty, lastSaved.map({ abs(now.timeIntervalSince($0)) >= Self.interval }) ?? true else { return }
        lastSaved = now
        queue.async { [self] in
            // An existing file that cannot be read (damaged, or not unlocked yet) is not overwritten
            // with 14 days: that would throw away what may still be readable later.
            guard let old = read() else { return }
            let new = old.merged(readings: readings, treatments: treatments, now: now)
            guard let data = try? JSONEncoder().encode(new) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func load() async -> Content {
        await withCheckedContinuation { c in queue.async { c.resume(returning: self.read() ?? Content()) } }
    }

    private func read() -> Content? {
        guard FileManager.default.fileExists(atPath: url.path) else { return Content() }
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Content.self, from: $0) }
    }
}
