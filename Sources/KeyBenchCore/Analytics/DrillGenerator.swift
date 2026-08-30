import Foundation

/// Builds practice text weighted toward the key pairs you are actually slow on.
///
/// The idea is keybr's and it is the single most effective feature in that class of
/// tool: random words spread practice evenly across keys you already have, while
/// weighted text spends your time where the gain is. Here the weakness signal comes
/// from measured bigram latency and error rate on a specific keyboard, so a drill built
/// on one board targets that board's weak transitions.
public enum DrillGenerator {

    /// How much a pair's error rate counts relative to its latency.
    ///
    /// Errors are weighted heavily because a pair you get wrong costs far more than one
    /// you merely type slowly: the mistake has to be noticed, corrected, and retyped.
    private static let errorWeight: Double = 400

    /// Scores each pair's weakness, normalised to 0...1.
    public static func weaknesses(_ bigrams: [BigramStat], minN: Int = 5) -> [String: Double] {
        let usable = bigrams.filter { $0.n >= minN }
        guard !usable.isEmpty else { return [:] }
        let scores = usable.map { $0.meanMS + $0.errorRate * errorWeight }
        guard let lo = scores.min(), let hi = scores.max(), hi > lo else {
            return Dictionary(usable.map { (pairKey($0.k1, $0.k2), 1.0) },
                              uniquingKeysWith: { a, _ in a })
        }
        var out: [String: Double] = [:]
        for (b, score) in zip(usable, scores) {
            out[pairKey(b.k1, b.k2)] = (score - lo) / (hi - lo)
        }
        return out
    }

    private static func pairKey(_ k1: UInt32, _ k2: UInt32) -> String {
        guard let a = HIDUsage.ansiCharacter(k1), let b = HIDUsage.ansiCharacter(k2) else {
            return "\(k1)-\(k2)"
        }
        return "\(a)\(b)"
    }

    /// Scores a word by how much weak material it contains, per character, so long
    /// words are not favoured simply for being long.
    public static func score(word: String, weaknesses: [String: Double]) -> Double {
        let chars = Array(word.lowercased())
        guard chars.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(chars.count - 1) {
            total += weaknesses["\(chars[i])\(chars[i + 1])"] ?? 0
        }
        return total / Double(chars.count - 1)
    }

    /// Picks words weighted toward weak pairs.
    ///
    /// Sampling is weighted rather than "take the worst N words": a drill made only of
    /// the very worst words becomes a short repeating loop that you memorise instead of
    /// learning the transition. The floor keeps ordinary words in the mix so the text
    /// still reads like English.
    public static func generate(pool: [String], bigrams: [BigramStat], count: Int,
                                seed: UInt64, floor: Double = 0.15) -> [String] {
        let weak = weaknesses(bigrams)
        guard !weak.isEmpty, !pool.isEmpty, count > 0 else {
            var rng = SeededRandom(seed: seed)
            return TextGenerator.pick(from: pool, count: count, rng: &rng)
        }

        let weights = pool.map { max(floor, score(word: $0, weaknesses: weak)) }
        var cumulative: [Double] = []
        cumulative.reserveCapacity(weights.count)
        var running = 0.0
        for w in weights { running += w; cumulative.append(running) }
        guard running > 0 else {
            var rng = SeededRandom(seed: seed)
            return TextGenerator.pick(from: pool, count: count, rng: &rng)
        }

        var rng = SeededRandom(seed: seed)
        var out: [String] = []
        out.reserveCapacity(count)
        var previous: String?
        for _ in 0..<count {
            var word = pool[sample(cumulative, total: running, rng: &rng)]
            var guardCount = 0
            while word == previous, guardCount < 8 {
                word = pool[sample(cumulative, total: running, rng: &rng)]
                guardCount += 1
            }
            out.append(word)
            previous = word
        }
        return out
    }

    private static func sample(_ cumulative: [Double], total: Double,
                               rng: inout SeededRandom) -> Int {
        let target = Double(rng.bounded(1_000_000)) / 1_000_000.0 * total
        var low = 0, high = cumulative.count - 1
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] < target { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
