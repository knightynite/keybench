import XCTest
@testable import KeyBenchCore

final class TextGeneratorTests: XCTestCase {

    /// The A/B protocol stores only a seed and regenerates the prompt for the second
    /// keyboard's block. If this is ever false, paired comparisons silently compare
    /// two different texts and the confidence intervals become meaningless.
    func testSameSeedProducesIdenticalText() throws {
        let a = try TextGenerator.generate(corpus: .english1k, seed: 424242, wordCount: 50)
        let b = try TextGenerator.generate(corpus: .english1k, seed: 424242, wordCount: 50)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 50)
    }

    func testDifferentSeedsProduceDifferentText() throws {
        let a = try TextGenerator.generate(corpus: .english1k, seed: 1, wordCount: 50)
        let b = try TextGenerator.generate(corpus: .english1k, seed: 2, wordCount: 50)
        XCTAssertNotEqual(a, b)
    }

    func testOptionsAreAlsoDeterministic() throws {
        let o = TextOptions(numbers: true, punctuation: true, capitalization: true)
        let a = try TextGenerator.generate(corpus: .english1k, seed: 7, wordCount: 40, options: o)
        let b = try TextGenerator.generate(corpus: .english1k, seed: 7, wordCount: 40, options: o)
        XCTAssertEqual(a, b)
    }

    func testNoImmediateWordRepeats() throws {
        for seed in UInt64(0)..<40 {
            let w = try TextGenerator.generate(corpus: .english1k, seed: seed, wordCount: 120)
            for i in 1..<w.count {
                XCTAssertNotEqual(w[i], w[i - 1], "repeat at \(i) for seed \(seed)")
            }
        }
    }

    func testPunctuationAddsTerminatorsAndCapitals() throws {
        let w = try TextGenerator.generate(
            corpus: .english1k, seed: 99, wordCount: 60,
            options: TextOptions(punctuation: true))
        XCTAssertTrue(w.contains { $0.hasSuffix(".") || $0.hasSuffix("!") || $0.hasSuffix("?") })
        XCTAssertTrue(w[0].first!.isUppercase)
    }

    func testNumbersModeInsertsDigits() throws {
        let w = try TextGenerator.generate(
            corpus: .english1k, seed: 5, wordCount: 200,
            options: TextOptions(numbers: true))
        XCTAssertTrue(w.contains { $0.allSatisfy(\.isNumber) })
    }

    func testBoundedIsUniformEnoughAndNeverOutOfRange() {
        var rng = SeededRandom(seed: 12345)
        var counts = [Int](repeating: 0, count: 10)
        for _ in 0..<100_000 {
            let v = rng.bounded(10)
            XCTAssertTrue((0..<10).contains(v))
            counts[v] += 1
        }
        // Rejection sampling should keep every bucket within a few percent of 10,000.
        for c in counts { XCTAssertTrue(abs(c - 10_000) < 700, "bucket skew: \(counts)") }
    }

    func testQuotesRespectLengthFilter() throws {
        let short = try TextGenerator.generate(corpus: .quotes(.short), seed: 3, wordCount: 0)
        XCTAssertTrue(QuoteLength.short.range.contains(short.count), "got \(short.count) words")
    }

    func testCodeCorpusProducesRequestedLength() throws {
        let w = try TextGenerator.generate(corpus: .code("swift"), seed: 11, wordCount: 30)
        XCTAssertEqual(w.count, 30)
        XCTAssertFalse(w.contains(""))
    }

    func testCorpusKindRoundTripsThroughStorageKey() {
        let kinds: [CorpusKind] = [.english1k, .english10k, .quotes(.medium),
                                   .code("python"), .custom("my notes")]
        for k in kinds { XCTAssertEqual(CorpusKind.parse(k.storageKey), k) }
    }
}
