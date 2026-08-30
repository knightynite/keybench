import Foundation
import Observation

/// Owns the diagnostic instruments and feeds them from the HID stream.
@MainActor
@Observable
public final class DiagnosticsSession {

    public enum Instrument: String, CaseIterable, Identifiable {
        case chatter = "Chatter"
        case rollover = "Rollover"
        case polling = "Polling rate"
        case sweep = "Key sweep"
        public var id: String { rawValue }

        public var explanation: String {
            switch self {
            case .chatter:
                return "A failing switch bounces and fires twice from one press. This watches for a key re-firing within a few milliseconds of releasing, which no human can do. Just type normally."
            case .rollover:
                return "How many keys the board reports at once. Hold down more and more keys together. Six non-modifier keys is the USB boot-protocol ceiling; more means NKRO."
            case .polling:
                return "How often the keyboard reports to the host. Type a fast burst: reports are held until the next poll, so the gaps between events cluster on multiples of the polling period."
            case .sweep:
                return "Press every key once. Anything still unlit never reported, and a key that stays lit after you let go is stuck."
            }
        }
    }

    public var instrument: Instrument = .chatter
    public private(set) var isRunning = false
    public private(set) var eventCount = 0

    public let chatter = ChatterDetector()
    public let rollover = RolloverTester()
    public let polling = PollingRateMeter()
    public let sweep = KeySweep()

    /// Bumped on every event so the views, which read plain non-observable instrument
    /// objects, have something observable to depend on.
    public private(set) var revision = 0

    /// Restrict to one keyboard, so an experiment on a suspect board is not polluted by
    /// stray keystrokes from the built-in one.
    public var deviceFilter: String?

    private let capture: CaptureCoordinator
    private var stuckTimer: Timer?
    private static let listenerKey = "diagnostics"

    public init(capture: CaptureCoordinator) {
        self.capture = capture
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        capture.listeners[Self.listenerKey] = { [weak self] event in
            Task { @MainActor in self?.consume(event) }
        }
        capture.rollOverListeners[Self.listenerKey] = { [weak self] _ in
            Task { @MainActor in self?.rollover.noteRollOverError(); self?.revision += 1 }
        }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sweep.checkForStuckKeys()
                self?.revision += 1
            }
        }
        RunLoop.main.add(t, forMode: .common)
        stuckTimer = t
    }

    public func stop() {
        capture.listeners.removeValue(forKey: Self.listenerKey)
        capture.rollOverListeners.removeValue(forKey: Self.listenerKey)
        stuckTimer?.invalidate()
        stuckTimer = nil
        isRunning = false
    }

    private func consume(_ event: KeyEvent) {
        if let filter = deviceFilter, event.deviceID != filter { return }
        eventCount += 1
        chatter.consume(event)
        rollover.consume(event)
        polling.consume(event)
        sweep.consume(event)
        revision += 1
    }

    public func reset() {
        chatter.reset(); rollover.reset(); polling.reset(); sweep.reset()
        eventCount = 0
        revision += 1
    }

    /// Persists a finished run so a suspect board's history is on record.
    public func save(store: Store, profileID: Int64?) {
        let payload: [String: Any]
        switch instrument {
        case .chatter:
            payload = ["presses": chatter.totalPresses,
                       "events": chatter.events.count,
                       "suspects": chatter.summary().filter(\.isSuspect).map(\.label)]
        case .rollover:
            payload = ["max": rollover.maxNonModifiers,
                       "verdict": rollover.verdict.label,
                       "rollOverError": rollover.reportedRollOverError]
        case .polling:
            let e = polling.estimate()
            payload = ["hz": e?.hz ?? 0, "fit": e?.fit ?? 0, "samples": e?.samples ?? 0]
        case .sweep:
            payload = ["missing": sweep.missing.map { HIDUsage.label($0) },
                       "stuck": sweep.stuck.map { HIDUsage.label($0) }]
        }
        let json = (try? JSONSerialization.data(withJSONObject: payload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        try? store.db.run("""
            INSERT INTO diag_run (profile_id, kind, started_at, result_json)
            VALUES (?, ?, ?, ?)
            """, [.init(profileID, Database.Value.init), .text(instrument.rawValue),
                  .double(Date().timeIntervalSince1970), .text(json)])
    }
}
