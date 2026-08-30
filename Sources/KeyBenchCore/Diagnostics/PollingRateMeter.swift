import Foundation

/// Estimates how often a keyboard reports to the host.
///
/// A USB device only gets to speak when the host polls it, so state changes are held
/// until the next poll boundary. Event timestamps therefore cluster on multiples of the
/// polling period, and the period can be recovered from the gaps between events without
/// any special access.
///
/// This is an estimate and the UI says so. It needs a burst of fast keypresses to have
/// anything to measure, it cannot see a rate faster than the typist can generate events,
/// and Bluetooth has a negotiated connection interval that varies with radio conditions
/// rather than a fixed poll, so wireless numbers are indicative at best.
public final class PollingRateMeter {

    /// Gaps longer than this are pauses between keystrokes, not polling structure.
    private static let maxUsefulGapMS: Double = 40
    /// Below this the reading is noise rather than a measurement.
    public static let minimumSamples = 60

    private var lastNS: UInt64?
    public private(set) var gapsMS: [Double] = []

    public init() {}

    public func reset() { lastNS = nil; gapsMS.removeAll() }

    public func consume(_ e: KeyEvent) {
        // Both presses and releases are reports, and using both roughly doubles the
        // sample count for the same amount of typing.
        defer { lastNS = e.timestampNS }
        guard let last = lastNS, e.timestampNS > last else { return }
        let gap = MachClock.ms(e.timestampNS &- last)
        if gap > 0, gap <= Self.maxUsefulGapMS { gapsMS.append(gap) }
    }

    public struct Estimate: Sendable {
        public let periodMS: Double
        public let hz: Int
        public let samples: Int
        /// Share of gaps that sit close to a whole multiple of the estimated period.
        /// A clean poll produces tight quantisation; a low score means the estimate is
        /// not trustworthy.
        public let fit: Double

        public var isReliable: Bool { fit >= 0.6 && samples >= PollingRateMeter.minimumSamples }

        public var label: String {
            // Report the nearest standard rate rather than a false-precision number:
            // the measurement is not accurate enough to distinguish 950Hz from 1000Hz.
            let standard = [125, 250, 500, 1000]
            let nearest = standard.min { abs($0 - hz) < abs($1 - hz) } ?? hz
            return abs(nearest - hz) <= max(20, nearest / 8) ? "~\(nearest) Hz" : "~\(hz) Hz"
        }
    }

    /// Recovers the polling period as the quantum that best explains the observed gaps.
    ///
    /// Each candidate period is scored by how far the gaps sit from whole multiples of
    /// it, averaged. A true period drives that to nearly zero; a wrong one leaves gaps
    /// scattered between multiples.
    ///
    /// Every divisor of the true period scores just as well (if gaps are multiples of
    /// 8ms they are also multiples of 4, 2 and 1), so among candidates that score
    /// equally the largest wins. Scoring by distance rather than by a pass/fail
    /// tolerance matters: a tolerance wide enough to absorb jitter also lets an
    /// inflated period slip through, which reported 8.7ms for a clean 8ms poll.
    public func estimate() -> Estimate? {
        guard gapsMS.count >= 12 else { return nil }
        let sorted = gapsMS.sorted()
        // Trim the tail so a few long gaps cannot dominate the search.
        let usable = Array(sorted.prefix(max(12, Int(Double(sorted.count) * 0.95))))

        func deviation(period: Double) -> Double {
            var total = 0.0
            for g in usable {
                let multiples = g / period
                total += abs(multiples - multiples.rounded())
            }
            return total / Double(usable.count)
        }

        var best: (period: Double, deviation: Double)?
        var candidate = 0.25
        while candidate <= 12.0 {
            let d = deviation(period: candidate)
            if best == nil || d < best!.deviation - 0.005
                || (abs(d - best!.deviation) <= 0.005 && candidate > best!.period) {
                best = (candidate, d)
            }
            candidate += 0.05
        }

        guard let b = best, b.period > 0 else { return nil }
        // Deviation runs from 0 (perfectly on-grid) to 0.25 (uniformly scattered, which
        // is what unquantised timing produces). Map that onto a 0...1 confidence.
        let fit = max(0, min(1, 1 - b.deviation * 4))
        return Estimate(periodMS: b.period, hz: Int((1000.0 / b.period).rounded()),
                        samples: usable.count, fit: fit)
    }
}
