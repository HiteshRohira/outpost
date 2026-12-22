import Foundation
import os

/// Unified logging. View on a connected device in Console.app (filter: subsystem com.hiteshrohira.outpost),
/// or from a Mac with `log stream --predicate 'subsystem == "com.hiteshrohira.outpost"'` for a simulator.
enum Log {
    private static let subsystem = "com.hiteshrohira.outpost"
    static let sparring = Logger(subsystem: subsystem, category: "sparring")
    static let review = Logger(subsystem: subsystem, category: "review")
    static let engine = Logger(subsystem: subsystem, category: "engine")
    static let storage = Logger(subsystem: subsystem, category: "storage")
    static let nav = Logger(subsystem: subsystem, category: "nav")
    static let hang = Logger(subsystem: subsystem, category: "hang")
}

/// Logs when the main thread stops responding for a while, so a frozen screen leaves a trace.
/// A background timer pings the main queue; if a ping goes unanswered past the threshold,
/// it's logged once when noticed and again with the total length once the app recovers.
final class HangWatch: @unchecked Sendable {
    static let shared = HangWatch()

    private let queue = DispatchQueue(label: "hang-watch", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pingSentAt: Date?
    private var reported = false
    private let threshold: TimeInterval = 1.0

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 2, repeating: 1, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    private func tick() {
        if let sent = pingSentAt {
            let waited = Date().timeIntervalSince(sent)
            if waited > threshold, !reported {
                reported = true
                Log.hang.error("Main thread unresponsive for \(waited, format: .fixed(precision: 1))s so far")
            }
            return
        }
        pingSentAt = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queue.async {
                if let sent = self.pingSentAt, self.reported {
                    Log.hang.error("Main thread recovered after \(Date().timeIntervalSince(sent), format: .fixed(precision: 1))s")
                }
                self.pingSentAt = nil
                self.reported = false
            }
        }
    }
}
