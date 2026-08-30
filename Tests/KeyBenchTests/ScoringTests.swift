import XCTest
@testable import KeyBenchCore

/// Feeds a `TypingState` at a controlled rate so timing-derived metrics are exact.
private func type(_ text: String, into state: TypingState,
                  charsPerSecond: Double = 10, startNS: UInt64 = 1_000_000_000) {
    let stepNS = UInt64(1_000_000_000.0 / charsPerSecond)
    var t = startNS
    for c in text {
        state.apply(InputEvent(kind: .character(c), timestampNS: t))
        t += stepNS
    }
}

final class ScoringTests: XCTestCase {

    // MARK: - Character breakdown

    func testBreakdownCountsSubstitutions() {
        // "teh" for "the" is a transposition, which at the character level reads as
        // two substitutions in positions 1 and 2.
        let b = Scoring.breakdown([TypedWord(expected: "the", typed: "teh")])
        XCTAssertEqual(b, CharBreakdown(correct: 1, incorrect: 2, extra: 0, missed: 0))
    }

    func testBreakdownCountsExtraCharacters() {
        let b = Scoring.breakdown([TypedWord(expected: "the", typed: "thee")])
        XCTAssertEqual(b, CharBreakdown(correct: 3, incorrect: 0, extra: 1, missed: 0))
    }

    func testBreakdownCountsMissedCharacters() {
        let b = Scoring.breakdown([TypedWord(expected: "quick", typed: "qui")])
        XCTAssertEqual(b, CharBreakdown(correct: 3, incorrect: 0, extra: 0, missed: 2))
    }

    // MARK: - WPM

    /// The canonical definition: 300 characters of correctly typed words, including
    /// their spaces, in 60 seconds is exactly 60 WPM.
    func testSixtyWPMIsThreeHundredCharsInAMinute() {
        let words = Array(repeating: "test", count: 60)   // 4 chars + 1 space = 5 each
        let state = TypingState(words: words)
        type(words.map { $0 + " " }.joined(), into: state)
        let r = Scoring.score(state: state, durationS: 60)
        XCTAssertEqual(r.wpmNet, 60, accuracy: 0.001)
        XCTAssertEqual(r.wpmRaw, 60, accuracy: 0.001)
        XCTAssertEqual(r.accuracy, 100, accuracy: 0.001)
        XCTAssertEqual(r.cpm, 300, accuracy: 0.001)
    }

    /// An incorrect word contributes nothing to net WPM but everything to raw WPM.
    /// The gap between the two is the whole point of showing both.
    func testIncorrectWordDropsNetButNotRaw() {
        let state = TypingState(words: ["test", "test"])
        type("test tesr ", into: state)
        let r = Scoring.score(state: state, durationS: 60)
        // Only the first word counts: 4 chars + 1 space = 5 -> 5/5/1 = 1 WPM.
        XCTAssertEqual(r.wpmNet, 1, accuracy: 0.001)
        // Raw counts all 10 keypresses -> 10/5/1 = 2 WPM.
        XCTAssertEqual(r.wpmRaw, 2, accuracy: 0.001)
    }

    func testTrailingInProgressWordGetsNoSpaceCredit() {
        let state = TypingState(words: ["test", "test"])
        type("test test", into: state)   // no trailing space
        let r = Scoring.score(state: state, durationS: 60)
        // 5 for the completed word, 4 for the in-progress one that earned no space.
        XCTAssertEqual(r.wpmNet, 9.0 / 5.0, accuracy: 0.001)
    }

    // MARK: - Accuracy

    func testAccuracyCountsEveryCharacterPressIncludingCorrectedOnes() {
        let state = TypingState(words: ["test"])
        type("tesr", into: state)
        state.apply(InputEvent(kind: .backspace, timestampNS: 2_000_000_000))
        type("t", into: state, startNS: 2_100_000_000)
        let r = Scoring.score(state: state, durationS: 60)
        // 5 character presses, 4 correct. The backspace fixed the word but the
        // mistake still happened, so accuracy stays at 80%.
        XCTAssertEqual(r.accuracy, 80, accuracy: 0.001)
        XCTAssertEqual(r.corrections, 1)
        XCTAssertEqual(state.typedWords[0].typed, "test")
    }

    func testBackspacesDoNotCountAgainstAccuracyDenominator() {
        let state = TypingState(words: ["ab"])
        type("ab", into: state)
        for i in 0..<5 {
            state.apply(InputEvent(kind: .backspace, timestampNS: UInt64(3_000_000_000 + i)))
        }
        let r = Scoring.score(state: state, durationS: 60)
        XCTAssertEqual(r.accuracy, 100, accuracy: 0.001)
        XCTAssertEqual(r.corrections, 5)
    }

    // MARK: - Consistency

    func testKogasaMapsZeroVariationToOneHundred() {
        XCTAssertEqual(Scoring.kogasa(0), 100, accuracy: 0.0001)
    }

    func testKogasaIsMonotonicallyDecreasing() {
        let xs = stride(from: 0.0, through: 2.0, by: 0.1).map(Scoring.kogasa)
        for i in 1..<xs.count { XCTAssertLessThan(xs[i], xs[i - 1]) }
    }

    func testPerfectlySteadyTypingIsFullyConsistent() {
        XCTAssertEqual(Scoring.consistency(rawPerSecond: [60, 60, 60, 60]), 100, accuracy: 0.001)
    }

    func testErraticTypingScoresLowerThanSteady() {
        let steady = Scoring.consistency(rawPerSecond: [60, 58, 62, 60])
        let erratic = Scoring.consistency(rawPerSecond: [20, 100, 15, 105])
        XCTAssertGreaterThan(steady, erratic)
        XCTAssertGreaterThan(steady, 90)
        XCTAssertLessThan(erratic, 50)
    }

    func testPopulationStandardDeviation() {
        // Population sd of [2,4,4,4,5,5,7,9] is exactly 2. Sample sd would be ~2.138,
        // so this pins down which convention we use.
        XCTAssertEqual(Scoring.stdDev([2, 4, 4, 4, 5, 5, 7, 9]), 2, accuracy: 0.0001)
    }

    // MARK: - Series

    func testSeriesRawIsInstantaneousAndDropsToZeroWhenIdle() {
        let state = TypingState(words: ["aaaaa", "bbbbb"])
        // Ten characters in second 0, nothing in second 1, ten in second 2.
        type("aaaaa ", into: state, charsPerSecond: 100, startNS: 1_000_000_000)
        type("bbbbb ", into: state, charsPerSecond: 100, startNS: 3_000_000_000)
        let r = Scoring.score(state: state, durationS: 3)
        XCTAssertEqual(r.series.count, 3)
        XCTAssertEqual(r.series[0].rawWPM, 6 * 12, accuracy: 0.001)
        XCTAssertEqual(r.series[1].rawWPM, 0, accuracy: 0.001)   // idle second
        XCTAssertEqual(r.series[2].rawWPM, 6 * 12, accuracy: 0.001)
    }

    func testSeriesNetIsARunningAverage() {
        let words = Array(repeating: "test", count: 12)
        let state = TypingState(words: words)
        type(words.map { $0 + " " }.joined(), into: state, charsPerSecond: 5)
        let r = Scoring.score(state: state, durationS: 12)
        // Running average must be non-decreasing under a constant typing rate.
        for i in 1..<r.series.count {
            XCTAssertGreaterThanOrEqual(r.series[i].netWPM, r.series[i - 1].netWPM - 0.0001)
        }
    }
}
