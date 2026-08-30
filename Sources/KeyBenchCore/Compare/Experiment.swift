import Foundation

/// One scheduled test in an A/B experiment.
public struct PlannedBlock: Sendable, Equatable {
    public let pairIndex: Int
    public let blockIndex: Int
    public let profileID: Int64
    public let seed: UInt64
    public let isWarmup: Bool
}

public enum ExperimentPlanner {

    /// Builds the full schedule for comparing two keyboards.
    ///
    /// Three things are deliberate here, and each one exists to close a way of getting
    /// a confident wrong answer:
    ///
    /// 1. **Shared seed within a pair.** Both keyboards type identical text, so the
    ///    comparison is paired and per-text difficulty cancels instead of adding noise.
    /// 2. **ABBA counterbalancing.** Pairs alternate which board goes first, so a
    ///    within-session warm-up or fatigue trend cannot systematically favour one.
    /// 3. **A warm-up block after every swap, on different text.** Moving between
    ///    keyboards costs a few seconds of re-adaptation that belongs to the swap, not
    ///    to the board. It is excluded from analysis. Different text so the warm-up is
    ///    not practice on the passage about to be measured.
    public static func plan(profileA: Int64, profileB: Int64, pairs: Int,
                            seedBase: UInt64 = SeededRandom.newSeed()) -> [PlannedBlock] {
        guard pairs > 0, profileA != profileB else { return [] }
        var rng = SeededRandom(seed: seedBase)
        var blocks: [PlannedBlock] = []
        var index = 0

        for pair in 0..<pairs {
            let seed = rng.next()
            let order = pair % 2 == 0 ? [profileA, profileB] : [profileB, profileA]
            for profile in order {
                blocks.append(PlannedBlock(pairIndex: pair, blockIndex: index,
                                           profileID: profile, seed: rng.next(),
                                           isWarmup: true))
                index += 1
                blocks.append(PlannedBlock(pairIndex: pair, blockIndex: index,
                                           profileID: profile, seed: seed,
                                           isWarmup: false))
                index += 1
            }
        }
        return blocks
    }

    /// Pairs up completed measured blocks by pair index.
    ///
    /// A pair where one side is missing is dropped rather than half-counted: an
    /// unmatched result carries the text's difficulty with no partner to cancel it.
    public static func pairResults(blocks: [PlannedBlock],
                                   results: [Int: (wpm: Double, sessionIndex: Int)],
                                   profileA: Int64) -> [PairedSample] {
        var byPair: [Int: (a: (Double, Int)?, b: (Double, Int)?)] = [:]
        for block in blocks where !block.isWarmup {
            guard let r = results[block.blockIndex] else { continue }
            var entry = byPair[block.pairIndex] ?? (nil, nil)
            if block.profileID == profileA { entry.a = (r.wpm, r.sessionIndex) }
            else { entry.b = (r.wpm, r.sessionIndex) }
            byPair[block.pairIndex] = entry
        }
        return byPair.keys.sorted().compactMap { key in
            guard let e = byPair[key], let a = e.a, let b = e.b else { return nil }
            return PairedSample(a: a.0, b: b.0, indexA: a.1, indexB: b.1)
        }
    }
}
