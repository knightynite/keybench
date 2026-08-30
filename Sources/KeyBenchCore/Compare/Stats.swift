import Foundation

/// One text seed typed on both keyboards, which is what makes the comparison paired.
public struct PairedSample: Sendable {
    public let a: Double
    public let b: Double
    /// Global session index, used to remove the long-run practice trend.
    public let indexA: Int
    public let indexB: Int

    public init(a: Double, b: Double, indexA: Int = 0, indexB: Int = 0) {
        self.a = a; self.b = b; self.indexA = indexA; self.indexB = indexB
    }
    public var difference: Double { a - b }
}

public struct Comparison: Sendable {
    public let meanDifference: Double
    public let ciLow: Double
    public let ciHigh: Double
    public let pairs: Int
    public let sdOfDifferences: Double

    /// True when the whole interval sits on one side of zero.
    public var isConclusive: Bool { (ciLow > 0 && ciHigh > 0) || (ciLow < 0 && ciHigh < 0) }

    /// Roughly how many paired blocks would be needed to resolve a difference this size.
    ///
    /// Uses the standard n = (1.96 * sd / effect)^2. It is guidance for how much more
    /// typing is worth doing, not a promise: if the true difference is smaller than the
    /// one observed so far, it will take more.
    public var suggestedPairs: Int? {
        guard abs(meanDifference) > 0.0001, sdOfDifferences > 0 else { return nil }
        let n = pow(1.96 * sdOfDifferences / abs(meanDifference), 2)
        guard n.isFinite, n > 0, n < 100_000 else { return nil }
        return max(pairs + 1, Int(n.rounded(.up)))
    }
}

public enum Stats {

    /// Bootstrap confidence interval for the mean paired difference.
    ///
    /// Paired rather than two-sample because both keyboards typed the same seeded text:
    /// pairing cancels per-text difficulty, which is a far larger source of variance
    /// than the keyboard difference being measured. Bootstrap rather than a t-test
    /// because per-test WPM is not reliably normal, particularly with few blocks.
    ///
    /// Seeded so a given dataset always produces the same interval. A verdict that
    /// changed slightly every time the view redrew would be indefensible.
    public static func pairedBootstrap(_ pairs: [PairedSample],
                                       iterations: Int = 10_000,
                                       confidence: Double = 0.95,
                                       seed: UInt64 = 0x5EED) -> Comparison? {
        let diffs = pairs.map(\.difference)
        guard diffs.count >= 2 else { return nil }

        let mean = diffs.reduce(0, +) / Double(diffs.count)
        // Sample standard deviation: this estimates the spread of a population from a
        // sample, unlike the population form used for the consistency metric.
        let variance = diffs.reduce(0) { $0 + pow($1 - mean, 2) } / Double(diffs.count - 1)
        let sd = variance.squareRoot()

        var rng = SeededRandom(seed: seed)
        var means: [Double] = []
        means.reserveCapacity(iterations)
        for _ in 0..<iterations {
            var total = 0.0
            for _ in diffs.indices { total += diffs[rng.bounded(diffs.count)] }
            means.append(total / Double(diffs.count))
        }
        means.sort()

        let alpha = (1 - confidence) / 2
        let low = percentile(means, alpha)
        let high = percentile(means, 1 - alpha)
        return Comparison(meanDifference: mean, ciLow: low, ciHigh: high,
                          pairs: diffs.count, sdOfDifferences: sd)
    }

    /// Linear-interpolated percentile of a sorted array.
    public static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let position = p * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let weight = position - Double(lower)
        return sorted[lower] * (1 - weight) + sorted[upper] * weight
    }

    /// Ordinary least squares slope and intercept of `ys` against `xs`.
    public static func linearFit(xs: [Double], ys: [Double]) -> (slope: Double, intercept: Double)? {
        guard xs.count == ys.count, xs.count >= 2 else { return nil }
        let n = Double(xs.count)
        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n
        var num = 0.0, den = 0.0
        for i in xs.indices {
            num += (xs[i] - meanX) * (ys[i] - meanY)
            den += pow(xs[i] - meanX, 2)
        }
        guard den > 0 else { return nil }
        let slope = num / den
        return (slope, meanY - slope * meanX)
    }

    /// Removes the long-run practice trend before comparing.
    ///
    /// Typing speed climbs with practice regardless of hardware. If one keyboard was
    /// used mostly early and the other mostly late, that trend alone produces a
    /// confident and completely false winner. Fitting a line against session index
    /// across all sessions and comparing residuals removes it.
    ///
    /// The interleaved A/B protocol is the primary defence; this is the second one, for
    /// data collected without it.
    public static func detrend(_ pairs: [PairedSample]) -> [PairedSample] {
        var xs: [Double] = [], ys: [Double] = []
        for p in pairs {
            xs.append(Double(p.indexA)); ys.append(p.a)
            xs.append(Double(p.indexB)); ys.append(p.b)
        }
        guard let fit = linearFit(xs: xs, ys: ys), abs(fit.slope) > 0 else { return pairs }
        return pairs.map {
            PairedSample(a: $0.a - fit.slope * Double($0.indexA),
                         b: $0.b - fit.slope * Double($0.indexB),
                         indexA: $0.indexA, indexB: $0.indexB)
        }
    }

    /// Plain-language verdict. Deliberately refuses to name a winner when the interval
    /// straddles zero, which is the failure mode of every "which keyboard is faster"
    /// comparison that just averages.
    public static func verdict(_ c: Comparison, nameA: String, nameB: String,
                               unit: String = "wpm") -> String {
        let magnitude = abs(c.meanDifference)
        let leader = c.meanDifference > 0 ? nameA : nameB
        let interval = String(format: "%+.1f to %+.1f",
                              min(c.ciLow, c.ciHigh), max(c.ciLow, c.ciHigh))
        if c.isConclusive {
            return String(format: "%@ is faster by %.1f %@ (95%% CI %@) over %d paired blocks.",
                          leader, magnitude, unit, interval, c.pairs)
        }
        var s = String(format: "No clear difference after %d paired blocks. The gap is %.1f %@ in favour of %@, but the 95%% interval (%@) includes zero, so it cannot be separated from chance.",
                       c.pairs, magnitude, unit, leader, interval)
        if let need = c.suggestedPairs {
            s += " Around \(need) paired blocks would be needed to resolve a difference this size."
        }
        return s
    }
}
