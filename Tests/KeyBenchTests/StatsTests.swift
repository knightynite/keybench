import XCTest
@testable import KeyBenchCore

final class StatsTests: XCTestCase {

    private func pairs(_ diffs: [Double], base: Double = 70) -> [PairedSample] {
        diffs.enumerated().map { i, d in
            PairedSample(a: base + d, b: base, indexA: i * 2, indexB: i * 2 + 1)
        }
    }

    /// A real, consistent difference must be reported as conclusive.
    func testDetectsAGenuineDifference() {
        let c = Stats.pairedBootstrap(pairs([5.2, 4.8, 6.1, 5.5, 4.4, 5.9, 5.0, 6.3,
                                             4.9, 5.7, 5.1, 5.4]))!
        XCTAssertEqual(c.meanDifference, 5.36, accuracy: 0.2)
        XCTAssertTrue(c.isConclusive)
        XCTAssertGreaterThan(c.ciLow, 0)
    }

    /// The important half: noise must NOT produce a winner. A tool that always names
    /// one is worse than useless, because it sounds authoritative while being random.
    func testRefusesToNameAWinnerFromNoise() {
        var rng = SeededRandom(seed: 12345)
        // Differences centred on zero with substantial spread.
        let diffs = (0..<14).map { _ in Double(rng.bounded(2001) - 1000) / 100.0 }
        let c = Stats.pairedBootstrap(pairs(diffs))!
        XCTAssertFalse(c.isConclusive, "CI \(c.ciLow)...\(c.ciHigh) should straddle zero")
        let text = Stats.verdict(c, nameA: "A", nameB: "B")
        XCTAssertTrue(text.contains("No clear difference"))
        XCTAssertTrue(text.contains("includes zero"))
    }

    func testVerdictNamesTheFasterBoardWhenConclusive() {
        let c = Stats.pairedBootstrap(pairs([6, 5, 7, 6, 5, 6, 7, 5, 6, 6]))!
        let text = Stats.verdict(c, nameA: "Board A", nameB: "Board B")
        XCTAssertTrue(text.contains("Board A is faster"), text)
        XCTAssertTrue(text.contains("95% CI"), text)
    }

    func testNegativeDifferenceNamesTheOtherBoard() {
        let c = Stats.pairedBootstrap(pairs([-6, -5, -7, -6, -5, -6, -7, -5, -6, -6]))!
        XCTAssertTrue(Stats.verdict(c, nameA: "A", nameB: "B").hasPrefix("B is faster"))
    }

    func testIsDeterministicForTheSameData() {
        let p = pairs([3, 4, 2, 5, 3, 4, 3, 4])
        let a = Stats.pairedBootstrap(p)!
        let b = Stats.pairedBootstrap(p)!
        XCTAssertEqual(a.ciLow, b.ciLow, accuracy: 1e-12)
        XCTAssertEqual(a.ciHigh, b.ciHigh, accuracy: 1e-12)
    }

    func testTooFewPairsReturnsNothing() {
        XCTAssertNil(Stats.pairedBootstrap([PairedSample(a: 70, b: 65)]))
    }

    func testSuggestedPairsGrowsAsTheEffectShrinks() {
        let big = Stats.pairedBootstrap(pairs([8, 7, 9, 8, 7, 8]))!
        let small = Stats.pairedBootstrap(pairs([0.4, -0.2, 0.6, 0.1, -0.3, 0.5]))!
        XCTAssertLessThan(big.suggestedPairs ?? .max, small.suggestedPairs ?? .max)
    }

    // MARK: - Detrending

    func testLinearFitRecoversAKnownSlope() {
        let xs = (0..<20).map(Double.init)
        let ys = xs.map { 3.0 * $0 + 10 }
        let fit = Stats.linearFit(xs: xs, ys: ys)!
        XCTAssertEqual(fit.slope, 3, accuracy: 1e-9)
        XCTAssertEqual(fit.intercept, 10, accuracy: 1e-9)
    }

    /// The trap this exists for: one keyboard used early, the other late, with no real
    /// difference between them. Practice alone makes the later one look faster.
    func testDetrendingRemovesAFalseWinnerCausedByPracticeEffect() {
        // Identical keyboards. WPM rises 0.5 per session purely from practice, and A is
        // always typed one session before B.
        let raw = (0..<16).map { i in
            PairedSample(a: 60 + 0.5 * Double(i * 2),
                         b: 60 + 0.5 * Double(i * 2 + 1),
                         indexA: i * 2, indexB: i * 2 + 1)
        }
        let before = Stats.pairedBootstrap(raw)!
        XCTAssertTrue(before.isConclusive,
                      "untreated, the practice trend alone produces a confident verdict")
        XCTAssertEqual(before.meanDifference, -0.5, accuracy: 0.01)

        let after = Stats.pairedBootstrap(Stats.detrend(raw))!
        XCTAssertEqual(after.meanDifference, 0, accuracy: 0.01)
        XCTAssertFalse(after.isConclusive, "after detrending there is nothing to report")
    }

    func testDetrendingPreservesARealDifference() {
        // A genuine 4 wpm advantage on top of the same practice trend.
        let raw = (0..<16).map { i in
            PairedSample(a: 60 + 0.5 * Double(i * 2) + 4,
                         b: 60 + 0.5 * Double(i * 2 + 1),
                         indexA: i * 2, indexB: i * 2 + 1)
        }
        let after = Stats.pairedBootstrap(Stats.detrend(raw))!
        XCTAssertEqual(after.meanDifference, 4, accuracy: 0.1)
        XCTAssertTrue(after.isConclusive)
    }

    func testPercentileInterpolates() {
        let xs = [1.0, 2.0, 3.0, 4.0, 5.0]
        XCTAssertEqual(Stats.percentile(xs, 0.0), 1, accuracy: 1e-9)
        XCTAssertEqual(Stats.percentile(xs, 0.5), 3, accuracy: 1e-9)
        XCTAssertEqual(Stats.percentile(xs, 1.0), 5, accuracy: 1e-9)
        XCTAssertEqual(Stats.percentile(xs, 0.25), 2, accuracy: 1e-9)
    }
}
