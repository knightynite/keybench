import XCTest
@testable import KeyBenchCore

final class ErrorClassifierTests: XCTestCase {

    /// The case the whole classifier exists for. A positional diff scores "teh" for
    /// "the" as two substitutions; it is one transposition, which is a different habit
    /// with a different fix.
    func testTranspositionIsOneErrorNotTwoSubstitutions() {
        let errs = ErrorClassifier.classify(expected: "the", typed: "teh")
        XCTAssertEqual(errs.count, 1)
        XCTAssertEqual(errs[0].kind, .transposition)
        XCTAssertEqual(errs[0].expected, "he")
        XCTAssertEqual(errs[0].typed, "eh")
        XCTAssertEqual(errs[0].position, 1)
    }

    func testCorrectWordHasNoErrors() {
        XCTAssertTrue(ErrorClassifier.classify(expected: "keyboard", typed: "keyboard").isEmpty)
    }

    func testSubstitution() {
        let errs = ErrorClassifier.classify(expected: "test", typed: "tesr")
        XCTAssertEqual(errs.map(\.kind), [.substitution])
        XCTAssertEqual(errs[0].expected, "t")
        XCTAssertEqual(errs[0].typed, "r")
        XCTAssertEqual(errs[0].position, 3)
    }

    func testInsertion() {
        let errs = ErrorClassifier.classify(expected: "test", typed: "tesst")
        XCTAssertEqual(errs.map(\.kind), [.insertion])
        XCTAssertEqual(errs[0].typed, "s")
    }

    func testOmission() {
        let errs = ErrorClassifier.classify(expected: "test", typed: "tst")
        XCTAssertEqual(errs.map(\.kind), [.omission])
        XCTAssertEqual(errs[0].expected, "e")
    }

    func testMultipleIndependentErrors() {
        // "keyboard" -> "keybaord": 'oa' swapped for 'ao'.
        let errs = ErrorClassifier.classify(expected: "keyboard", typed: "keybaord")
        XCTAssertEqual(errs.map(\.kind), [.transposition])
    }

    func testEmptyTypedIsAllOmissions() {
        let errs = ErrorClassifier.classify(expected: "abc", typed: "")
        XCTAssertEqual(errs.count, 3)
        XCTAssertTrue(errs.allSatisfy { $0.kind == .omission })
    }

    func testEmptyExpectedIsAllInsertions() {
        let errs = ErrorClassifier.classify(expected: "", typed: "abc")
        XCTAssertEqual(errs.count, 3)
        XCTAssertTrue(errs.allSatisfy { $0.kind == .insertion })
    }

    func testErrorsAreReportedInLeftToRightOrder() {
        let errs = ErrorClassifier.classify(expected: "abcdef", typed: "xbcdez")
        XCTAssertEqual(errs.map(\.position), [0, 5])
    }

    func testSummaryCountsByKind() {
        let errs = ErrorClassifier.classify(words: [
            TypedWord(expected: "the", typed: "teh"),
            TypedWord(expected: "test", typed: "tesr"),
            TypedWord(expected: "word", typed: "word"),
        ])
        let s = ErrorClassifier.summary(errs)
        XCTAssertEqual(s[.transposition], 1)
        XCTAssertEqual(s[.substitution], 1)
        XCTAssertNil(s[.omission])
    }

    /// Doubling a letter is one insertion, not a substitution plus an insertion.
    func testDoubledLetterIsASingleInsertion() {
        let errs = ErrorClassifier.classify(expected: "letter", typed: "lettter")
        XCTAssertEqual(errs.map(\.kind), [.insertion])
    }
}
