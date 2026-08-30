import Foundation

/// SplitMix64. Seeded, deterministic, and implemented here rather than taken from the
/// standard library on purpose.
///
/// The A/B protocol compares two keyboards on identical text, and it stores only the
/// seed, regenerating the prompt on demand. That contract breaks the moment the
/// generator's algorithm changes underneath it, so the arithmetic is pinned here where
/// a Swift release cannot alter it. `bounded` likewise uses explicit rejection sampling
/// rather than `random(in:using:)`, whose distribution algorithm is not a stability
/// guarantee.
public struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    public init(seed: UInt64) { self.state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in `0..<upper`, by rejection sampling to avoid modulo bias.
    public mutating func bounded(_ upper: Int) -> Int {
        precondition(upper > 0)
        let u = UInt64(upper)
        let limit = UInt64.max - (UInt64.max % u) - 1
        var r = next()
        while r > limit { r = next() }
        return Int(r % u)
    }

    public mutating func element<T>(of array: [T]) -> T {
        array[bounded(array.count)]
    }

    /// True with probability `p`.
    public mutating func chance(_ p: Double) -> Bool {
        Double(next() >> 11) * (1.0 / 9007199254740992.0) < p
    }

    public static func newSeed() -> UInt64 {
        var g = SystemRandomNumberGenerator()
        return g.next()
    }
}
