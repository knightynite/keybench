import XCTest
@testable import KeyBenchCore

final class ExperimentPlannerTests: XCTestCase {

    func testPairsShareASeedSoBothBoardsTypeIdenticalText() {
        let plan = ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 4, seedBase: 99)
        for pair in 0..<4 {
            let measured = plan.filter { $0.pairIndex == pair && !$0.isWarmup }
            XCTAssertEqual(measured.count, 2)
            XCTAssertEqual(measured[0].seed, measured[1].seed,
                           "a paired comparison is only valid on identical text")
            XCTAssertNotEqual(measured[0].profileID, measured[1].profileID)
        }
    }

    func testOrderIsCounterbalanced() {
        let plan = ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 6, seedBase: 5)
        let firstOfEachPair = (0..<6).map { pair in
            plan.first { $0.pairIndex == pair }!.profileID
        }
        XCTAssertEqual(firstOfEachPair, [1, 2, 1, 2, 1, 2],
                       "alternating order stops fatigue favouring one board")
    }

    func testEveryMeasuredBlockIsPrecededByAWarmupOnDifferentText() {
        let plan = ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 3, seedBase: 7)
        XCTAssertEqual(plan.count, 3 * 4)
        for (i, block) in plan.enumerated() where !block.isWarmup {
            let previous = plan[i - 1]
            XCTAssertTrue(previous.isWarmup)
            XCTAssertEqual(previous.profileID, block.profileID)
            XCTAssertNotEqual(previous.seed, block.seed,
                              "warming up on the passage about to be measured is practice, not warm-up")
        }
    }

    func testPlanIsReproducibleFromItsSeed() {
        XCTAssertEqual(ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 5, seedBase: 42),
                       ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 5, seedBase: 42))
    }

    func testIncompletePairsAreDroppedNotHalfCounted() {
        let plan = ExperimentPlanner.plan(profileA: 1, profileB: 2, pairs: 3, seedBase: 1)
        let measured = plan.filter { !$0.isWarmup }
        // Supply results for every measured block except the last.
        var results: [Int: (wpm: Double, sessionIndex: Int)] = [:]
        for (i, b) in measured.dropLast().enumerated() { results[b.blockIndex] = (70 + Double(i), i) }
        let samples = ExperimentPlanner.pairResults(blocks: plan, results: results, profileA: 1)
        XCTAssertEqual(samples.count, 2, "the pair missing a side must not contribute")
    }

    func testRefusesToPlanAKeyboardAgainstItself() {
        XCTAssertTrue(ExperimentPlanner.plan(profileA: 1, profileB: 1, pairs: 4).isEmpty)
    }
}

final class DrillGeneratorTests: XCTestCase {

    private func bigram(_ a: Character, _ b: Character, ms: Double, n: Int = 20,
                        errors: Int = 0) -> BigramStat {
        BigramStat(k1: HIDUsage.usage(forANSICharacter: a)!,
                   k2: HIDUsage.usage(forANSICharacter: b)!,
                   n: n, meanMS: ms, sdMS: 10, errors: errors)
    }

    func testWeaknessIsHighestForTheSlowestPair() throws {
        let w = DrillGenerator.weaknesses([
            bigram("t", "h", ms: 90),
            bigram("q", "u", ms: 320),
            bigram("e", "r", ms: 110),
        ])
        XCTAssertEqual(try XCTUnwrap(w["qu"]), 1.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(w["th"]), 0.0, accuracy: 0.001)
    }

    func testErrorsRaiseWeaknessEvenWhenFast() {
        let w = DrillGenerator.weaknesses([
            bigram("t", "h", ms: 100),
            bigram("q", "u", ms: 100, errors: 8),
        ])
        XCTAssertGreaterThan(w["qu"] ?? 0, w["th"] ?? 1)
    }

    func testDrillFavoursWordsContainingWeakPairs() {
        let bigrams = [bigram("q", "u", ms: 400), bigram("t", "h", ms: 80),
                       bigram("e", "r", ms: 80), bigram("i", "n", ms: 80)]
        let pool = ["queen", "quick", "quiet", "there", "their", "under", "inner"]
        let words = DrillGenerator.generate(pool: pool, bigrams: bigrams,
                                            count: 400, seed: 3)
        let quShare = Double(words.filter { $0.contains("qu") }.count) / Double(words.count)
        XCTAssertGreaterThan(quShare, 0.5,
                             "the weak pair should dominate but not monopolise; got \(quShare)")
        XCTAssertLessThan(quShare, 0.95, "ordinary words must remain in the mix")
    }

    func testFallsBackToPlainSamplingWithoutData() {
        let pool = ["alpha", "bravo", "charlie"]
        let words = DrillGenerator.generate(pool: pool, bigrams: [], count: 30, seed: 1)
        XCTAssertEqual(words.count, 30)
        XCTAssertTrue(words.allSatisfy { pool.contains($0) })
    }

    func testIsDeterministicForTheSameSeed() {
        let bigrams = [bigram("q", "u", ms: 400), bigram("t", "h", ms: 80)]
        let pool = ["queen", "there", "quick", "their"]
        XCTAssertEqual(DrillGenerator.generate(pool: pool, bigrams: bigrams, count: 50, seed: 8),
                       DrillGenerator.generate(pool: pool, bigrams: bigrams, count: 50, seed: 8))
    }

    func testNoImmediateRepeats() {
        let bigrams = [bigram("q", "u", ms: 400)]
        let pool = ["queen", "quick", "there", "their", "under"]
        let words = DrillGenerator.generate(pool: pool, bigrams: bigrams, count: 200, seed: 2)
        for i in 1..<words.count { XCTAssertNotEqual(words[i], words[i - 1]) }
    }

    func testLongWordsAreNotFavouredMerelyForLength() {
        let w = ["qu": 1.0]
        // Both contain one weak pair; the score is per transition, so they tie.
        XCTAssertEqual(DrillGenerator.score(word: "qu", weaknesses: w), 1.0, accuracy: 0.001)
        XCTAssertEqual(DrillGenerator.score(word: "quxxxxxx", weaknesses: w),
                       1.0 / 7.0, accuracy: 0.001)
    }
}
