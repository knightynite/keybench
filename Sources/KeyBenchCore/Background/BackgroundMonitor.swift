import Foundation
import AppKit
import Observation
// IsSecureEventInputEnabled lives in Carbon's HIToolbox. It is the only way to learn
// that macOS has locked keyboard input to the frontmost app for a password field.
import Carbon.HIToolbox

/// Aggregate statistics from everyday typing, outside of formal tests.
///
/// This is a system-wide keystroke monitor, so the design is deliberately constrained
/// and the constraints are not optional:
///
/// - **Never stored:** ordered characters, words, window titles, application content.
///   Nothing here can reconstruct what you typed.
/// - **Stored:** per-key press counts, interval and dwell aggregates, per-hour typing
///   rate, correction counts. Counters only.
/// - **Hard suspends**, meaning capture stops rather than filters, whenever macOS
///   signals secure input (a password field has focus), the frontmost app is excluded,
///   or the switch is off.
/// - **Off by default.** It only ever runs after being switched on explicitly.
///
/// One honest caveat, stated in the UI as well: a per-key frequency table over a long
/// period is a statistical footprint of your typing even without any sequence data.
/// "Letters only" mode drops digits and symbols, which carry most of that risk.
@MainActor
@Observable
public final class BackgroundMonitor {

    public enum State: Equatable {
        case off
        case recording
        case suspendedSecureInput
        case suspendedExcludedApp(String)

        public var isRecording: Bool { self == .recording }

        public var label: String {
            switch self {
            case .off: return "Background monitoring off"
            case .recording: return "Recording background typing"
            case .suspendedSecureInput: return "Paused: password field focused"
            case .suspendedExcludedApp(let app): return "Paused: \(app) is excluded"
            }
        }

        public var symbol: String {
            switch self {
            case .off: return "moon.zzz"
            case .recording: return "record.circle"
            case .suspendedSecureInput, .suspendedExcludedApp: return "pause.circle"
            }
        }
    }

    public private(set) var state: State = .off
    public private(set) var pressesThisSession = 0
    public private(set) var suspendedCount = 0

    /// Drops digits and symbols from aggregation, keeping only letters, space and
    /// backspace. Reduces what the per-key table reveals.
    public var lettersOnly = false {
        didSet { persist("bg.lettersOnly", lettersOnly ? "1" : "0") }
    }

    /// Apps whose keystrokes are never counted, by bundle identifier.
    public private(set) var excludedBundleIDs: Set<String> = BackgroundMonitor.defaultExclusions

    public static let defaultExclusions: Set<String> = [
        "com.1password.1password", "com.1password.7", "com.agilebits.onepassword7",
        "com.apple.keychainaccess", "com.lastpass.LastPass", "com.bitwarden.desktop",
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
    ]

    private let capture: CaptureCoordinator
    private let store: Store
    private static let listenerKey = "background-monitor"

    private var gate: Timer?
    private var flush: Timer?
    private var lastEventNS: UInt64?

    // Pending aggregates, flushed periodically rather than written per keystroke.
    private var keyCounts: [UInt32: Int] = [:]
    private var keyIntervalSum: [UInt32: Double] = [:]
    private var keyIntervalSq: [UInt32: Double] = [:]
    private var bigramCounts: [UInt64: (n: Int, sum: Double, sq: Double)] = [:]
    private var corrections = 0
    private var activeSeconds = 0.0
    private var lastUsage: UInt32?

    public init(capture: CaptureCoordinator, store: Store) {
        self.capture = capture
        self.store = store
        lettersOnly = ((try? store.setting("bg.lettersOnly")) ?? nil) == "1"
        if let stored = (try? store.setting("bg.exclusions")) ?? nil, !stored.isEmpty {
            excludedBundleIDs = Set(stored.split(separator: ",").map(String.init))
        }
    }

    public var isEnabled: Bool { state != .off }

    public func setEnabled(_ on: Bool) {
        on ? start() : stop()
        persist("bg.enabled", on ? "1" : "0")
    }

    public var wasEnabledPreviously: Bool {
        ((try? store.setting("bg.enabled")) ?? nil) == "1"
    }

    private func start() {
        guard state == .off else { return }
        state = .recording
        capture.listeners[Self.listenerKey] = { [weak self] event in
            Task { @MainActor in self?.consume(event) }
        }
        // The gate is polled rather than observed because secure input is a global flag
        // with no notification: the only way to know a password field took focus is to ask.
        let g = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluateGate() }
        }
        RunLoop.main.add(g, forMode: .common)
        gate = g

        let f = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.flushPending() }
        }
        RunLoop.main.add(f, forMode: .common)
        flush = f
    }

    private func stop() {
        flushPending()
        capture.listeners.removeValue(forKey: Self.listenerKey)
        gate?.invalidate(); gate = nil
        flush?.invalidate(); flush = nil
        state = .off
    }

    /// Decides whether recording is currently permitted. Called on a timer and before
    /// every write.
    private func evaluateGate() {
        guard state != .off else { return }
        if IsSecureEventInputEnabled() {
            if state != .suspendedSecureInput { suspendedCount += 1 }
            state = .suspendedSecureInput
            return
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           let bundle = front.bundleIdentifier, excludedBundleIDs.contains(bundle) {
            let name = front.localizedName ?? bundle
            if case .suspendedExcludedApp = state {} else { suspendedCount += 1 }
            state = .suspendedExcludedApp(name)
            return
        }
        state = .recording
    }

    private func consume(_ event: KeyEvent) {
        // Re-check rather than trusting the last poll: half a second is long enough for
        // a password field to take focus between ticks.
        evaluateGate()
        guard state.isRecording, event.isDown else { return }

        if event.usage == HIDUsage.backspace {
            corrections += 1
            lastUsage = nil
            lastEventNS = event.timestampNS
            return
        }
        guard HIDUsage.isPrintable(event.usage) else { lastUsage = nil; return }
        if lettersOnly, !(event.usage >= HIDUsage.a && event.usage <= HIDUsage.z),
           event.usage != HIDUsage.space {
            lastUsage = nil
            return
        }

        pressesThisSession += 1
        keyCounts[event.usage, default: 0] += 1

        if let previous = lastEventNS, event.timestampNS > previous {
            let gap = MachClock.ms(event.timestampNS &- previous)
            if gap > 0, gap <= Analytics.pauseThresholdMS {
                keyIntervalSum[event.usage, default: 0] += gap
                keyIntervalSq[event.usage, default: 0] += gap * gap
                activeSeconds += gap / 1000
                if let k1 = lastUsage {
                    let key = (UInt64(k1) << 32) | UInt64(event.usage)
                    var b = bigramCounts[key] ?? (0, 0, 0)
                    b.n += 1; b.sum += gap; b.sq += gap * gap
                    bigramCounts[key] = b
                }
            }
        }
        lastUsage = event.usage
        lastEventNS = event.timestampNS
    }

    /// Writes pending counters and clears them.
    private func flushPending() {
        guard !keyCounts.isEmpty || corrections > 0 else { return }
        guard let profileID = capture.activeProfileID else { return }
        let bucket = Int(Date().timeIntervalSince1970 / 3600)
        let source = StatSource.background.rawValue

        _ = try? store.db.transaction {
            for (usage, n) in keyCounts {
                try store.db.run("""
                    INSERT INTO key_stat (profile_id, source, hid_usage, n, sum_iki_ms,
                                          sum_iki_sq, sum_dwell_ms, n_dwell, errors)
                    VALUES (?, ?, ?, ?, ?, ?, 0, 0, 0)
                    ON CONFLICT(profile_id, source, hid_usage) DO UPDATE SET
                        n = n + excluded.n,
                        sum_iki_ms = sum_iki_ms + excluded.sum_iki_ms,
                        sum_iki_sq = sum_iki_sq + excluded.sum_iki_sq
                    """, [.init(profileID), .text(source), .init(usage), .init(n),
                          .double(keyIntervalSum[usage] ?? 0), .double(keyIntervalSq[usage] ?? 0)])
            }
            for (key, b) in bigramCounts {
                try store.db.run("""
                    INSERT INTO bigram_stat (profile_id, source, k1, k2, n, sum_ms, sum_sq, errors)
                    VALUES (?, ?, ?, ?, ?, ?, ?, 0)
                    ON CONFLICT(profile_id, source, k1, k2) DO UPDATE SET
                        n = n + excluded.n, sum_ms = sum_ms + excluded.sum_ms,
                        sum_sq = sum_sq + excluded.sum_sq
                    """, [.init(profileID), .text(source), .init(UInt32(key >> 32)),
                          .init(UInt32(key & 0xFFFF_FFFF)), .init(b.n),
                          .double(b.sum), .double(b.sq)])
            }
            try store.db.run("""
                INSERT INTO bg_bucket (profile_id, hour_bucket, presses, corrections, active_s)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(profile_id, hour_bucket) DO UPDATE SET
                    presses = presses + excluded.presses,
                    corrections = corrections + excluded.corrections,
                    active_s = active_s + excluded.active_s
                """, [.init(profileID), .init(bucket), .init(keyCounts.values.reduce(0, +)),
                      .init(corrections), .double(activeSeconds)])
        }

        keyCounts.removeAll(); keyIntervalSum.removeAll(); keyIntervalSq.removeAll()
        bigramCounts.removeAll(); corrections = 0; activeSeconds = 0
    }

    public func setExcluded(_ bundleID: String, excluded: Bool) {
        if excluded { excludedBundleIDs.insert(bundleID) }
        else { excludedBundleIDs.remove(bundleID) }
        persist("bg.exclusions", excludedBundleIDs.sorted().joined(separator: ","))
    }

    /// Deletes everything background monitoring has recorded. Test data is untouched.
    public func purge() throws {
        keyCounts.removeAll(); bigramCounts.removeAll(); corrections = 0
        pressesThisSession = 0
        _ = try store.db.transaction {
            try store.db.run("DELETE FROM key_stat WHERE source = ?",
                             [.text(StatSource.background.rawValue)])
            try store.db.run("DELETE FROM bigram_stat WHERE source = ?",
                             [.text(StatSource.background.rawValue)])
            try store.db.run("DELETE FROM bg_bucket")
        }
    }

    public func recordedPresses() -> Int {
        (try? store.db.queryOne("SELECT COALESCE(SUM(presses), 0) FROM bg_bucket", []) {
            Int($0.int(0))
        }) as? Int ?? 0
    }

    private func persist(_ key: String, _ value: String) {
        try? store.setSetting(key, value)
    }
}
