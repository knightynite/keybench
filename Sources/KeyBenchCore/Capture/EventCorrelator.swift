import Foundation

/// Joins the character stream (`NSEvent`) to the physical stream (`IOHIDManager`).
///
/// Neither source is sufficient alone. `NSEvent` knows what character was produced,
/// correctly, on any layout, through dead keys and IME, but not which keyboard produced
/// it. HID knows the device and carries a driver timestamp, but only reports usage codes.
/// Matching them on time gives both.
///
/// `NSEvent.timestamp` and `IOHIDValueGetTimeStamp` are both derived from the mach
/// absolute timebase, measured from boot, so they are directly comparable once the HID
/// ticks are converted to nanoseconds.
public final class EventCorrelator {

    /// How far apart a HID event and an NSEvent may be and still be considered the same
    /// keystroke. Generous enough to absorb window-server scheduling delay under load,
    /// tight enough that it cannot span two keystrokes even at 200 WPM (~60ms apart at
    /// the very fastest, and that is per character not per key).
    public var matchWindowNS: UInt64 = 40_000_000   // 40 ms

    private struct Pending {
        let usage: UInt32
        let deviceID: String
        let downNS: UInt64
        var upNS: UInt64?
        var consumed = false
    }

    private var recent: [Pending] = []
    private let maxRecent = 64
    private let lock = NSLock()

    public private(set) var matchedCount = 0
    public private(set) var unmatchedCount = 0
    /// Running tally across the whole session. `recent` is a bounded ring buffer, so
    /// it cannot answer which keyboard did most of the work over a two-minute test.
    private var matchedPerDevice: [String: Int] = [:]

    public init() {}

    public func reset() {
        lock.lock()
        recent.removeAll()
        matchedCount = 0
        unmatchedCount = 0
        matchedPerDevice.removeAll()
        lock.unlock()
    }

    /// Feed every HID key event here.
    public func record(_ event: KeyEvent) {
        // Modifiers never produce a character of their own, so they must not be
        // candidates: otherwise Shift would be matched to the capital letter that
        // the following key actually produced.
        guard !HIDUsage.isModifier(event.usage) else { return }

        lock.lock(); defer { lock.unlock() }
        if event.isDown {
            recent.append(Pending(usage: event.usage, deviceID: event.deviceID,
                                  downNS: event.timestampNS))
            if recent.count > maxRecent { recent.removeFirst(recent.count - maxRecent) }
        } else {
            // Attach the release to the most recent unreleased press of the same key,
            // which is what gives dwell time.
            for i in recent.indices.reversed()
            where recent[i].usage == event.usage
                && recent[i].deviceID == event.deviceID
                && recent[i].upNS == nil {
                recent[i].upNS = event.timestampNS
                break
            }
        }
    }

    public struct Attribution {
        public let hidUsage: UInt32?
        public let deviceID: String?
        /// HID timestamp when matched, the NSEvent timestamp otherwise.
        public let timestampNS: UInt64
        public let dwellNS: UInt64?
        public var isMatched: Bool { hidUsage != nil }
    }

    /// Resolve a character keypress observed at `nsEventNS` to a physical key.
    ///
    /// Falls back cleanly when there is no match: pasted text, dictation, and synthetic
    /// events have no HID origin, and are recorded with device and usage nil rather than
    /// being dropped or misattributed to whatever key happened to be nearby.
    public func attribute(nsEventNS: UInt64) -> Attribution {
        lock.lock(); defer { lock.unlock() }

        var bestIndex: Int?
        var bestDelta = UInt64.max
        for i in recent.indices where !recent[i].consumed {
            let d = recent[i].downNS > nsEventNS
                ? recent[i].downNS - nsEventNS
                : nsEventNS - recent[i].downNS
            if d < bestDelta { bestDelta = d; bestIndex = i }
        }

        guard let idx = bestIndex, bestDelta <= matchWindowNS else {
            unmatchedCount += 1
            return Attribution(hidUsage: nil, deviceID: nil,
                               timestampNS: nsEventNS, dwellNS: nil)
        }

        recent[idx].consumed = true
        matchedCount += 1
        let p = recent[idx]
        matchedPerDevice[p.deviceID, default: 0] += 1
        return Attribution(hidUsage: p.usage, deviceID: p.deviceID,
                           timestampNS: p.downNS,
                           dwellNS: p.upNS.map { $0 &- p.downNS })
    }

    /// Fraction of character keypresses that were successfully attributed to a device.
    /// Surfaced in the UI: a session with poor correlation should not be trusted for
    /// per-keyboard comparison.
    public var matchRate: Double {
        let total = matchedCount + unmatchedCount
        return total == 0 ? 1 : Double(matchedCount) / Double(total)
    }

    /// The keyboard that produced most of the matched keystrokes. Sessions are attributed
    /// to one board, so a session where you swapped hands between keyboards mid-test
    /// resolves to whichever did most of the work, and `deviceMix` reports the split.
    public func dominantDevice() -> (deviceID: String, share: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let top = matchedPerDevice.max(by: { $0.value < $1.value }) else { return nil }
        let total = matchedPerDevice.values.reduce(0, +)
        return (top.key, total > 0 ? Double(top.value) / Double(total) : 1)
    }

    /// Every keyboard that contributed, with its share. A session split across two
    /// boards is not comparable data, and the result view says so.
    public func deviceMix() -> [(deviceID: String, share: Double)] {
        lock.lock(); defer { lock.unlock() }
        let total = matchedPerDevice.values.reduce(0, +)
        guard total > 0 else { return [] }
        return matchedPerDevice
            .map { ($0.key, Double($0.value) / Double(total)) }
            .sorted { $0.1 > $1.1 }
    }
}
