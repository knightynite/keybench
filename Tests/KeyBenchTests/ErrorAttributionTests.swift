import XCTest
@testable import KeyBenchCore

/// Regression tests for the defect that made the key heatmap show 40-60% error rates
/// on ordinary keys.
///
/// Cause: errors were charged by comparing the typed character to the expected
/// character at the same index. One omitted letter shifts every character after it, so
/// a whole word's worth of correctly-pressed keys were each charged an error.
final class ErrorAttributionTests: XCTestCase {

    private let m: UInt32 = 0x10, b: UInt32 = 0x05, e: UInt32 = 0x08, r: UInt32 = 0x15
    private let n: UInt32 = 0x11, o: UInt32 = 0x12, v: UInt32 = 0x19

    private func word(_ expected: String, _ typed: String,
                      _ usages: [UInt32?]) -> TypedWord {
        TypedWord(expected: expected, typed: typed, typedUsages: usages)
    }

    /// The exact case observed on the real device: "nomber" for "november".
    /// Two letters were skipped; every key that was pressed was pressed correctly.
    func testOmissionChargesNoKey() {
        let w = word("november", "nomber", [n, o, m, b, e, r])
        let charges = Analytics.attributeErrors(words: [w])
        XCTAssertTrue(charges.isEmpty,
                      "no wrong key was pressed, so no key should be charged; got \(charges)")
    }

    func testSubstitutionChargesTheKeyActuallyPressed() {
        // "tesr" for "test": r was pressed where t belonged.
        let t: UInt32 = 0x17, s: UInt32 = 0x16, eK: UInt32 = 0x08
        let w = word("test", "tesr", [t, eK, s, r])
        XCTAssertEqual(Analytics.attributeErrors(words: [w]), [r: 1])
    }

    func testInsertionChargesTheExtraKey() {
        // "tesst" for "test": one extra s.
        let t: UInt32 = 0x17, s: UInt32 = 0x16, eK: UInt32 = 0x08
        let w = word("test", "tesst", [t, eK, s, s, t])
        XCTAssertEqual(Analytics.attributeErrors(words: [w]), [s: 1])
    }

    /// A swap implicates both keys: one arrived early and the other late.
    func testTranspositionChargesBothKeys() {
        let t: UInt32 = 0x17, h: UInt32 = 0x0B, eK: UInt32 = 0x08
        let w = word("the", "teh", [t, eK, h])
        XCTAssertEqual(Analytics.attributeErrors(words: [w]), [eK: 1, h: 1])
    }

    func testCorrectWordChargesNothing() {
        let t: UInt32 = 0x17, s: UInt32 = 0x16, eK: UInt32 = 0x08
        XCTAssertTrue(Analytics.attributeErrors(words: [word("test", "test", [t, eK, s, t])]).isEmpty)
    }

    /// The headline comparison: the naive positional rule charges four keys for the
    /// "november" case, the aligned rule charges none.
    func testAlignedAttributionBeatsPositionalOnTheObservedCase() {
        let expected = Array("november"), typed = Array("nomber")
        var positionalCharges = 0
        for i in 0..<min(expected.count, typed.count) where expected[i] != typed[i] {
            positionalCharges += 1
        }
        XCTAssertEqual(positionalCharges, 4, "the old rule charged four good keys")
        XCTAssertEqual(
            Analytics.attributeErrors(words: [word("november", "nomber", [n, o, m, b, e, r])]).count,
            0, "the aligned rule charges none")
    }

    /// Backspaces must keep `typedUsages` in step with `typed`, or every attribution
    /// after a correction points at the wrong key.
    func testTypedUsagesStayAlignedThroughBackspaces() {
        let state = TypingState(words: ["test"])
        func press(_ c: Character, _ usage: UInt32, _ t: UInt64) {
            state.apply(InputEvent(kind: .character(c), timestampNS: t, hidUsage: usage))
        }
        press("t", 0x17, 1); press("e", 0x08, 2); press("s", 0x16, 3)
        press("r", 0x15, 4)                                   // wrong
        state.apply(InputEvent(kind: .backspace, timestampNS: 5))
        press("t", 0x17, 6)

        let w = state.typedWords[0]
        XCTAssertEqual(w.typed, "test")
        XCTAssertEqual(w.typedUsages.count, w.typed.count)
        XCTAssertEqual(w.typedUsages, [0x17, 0x08, 0x16, 0x17])
    }

    func testUnattributedKeystrokesAreSkippedNotMisattributed() {
        // Pasted or dictated text has no HID origin; nil usages must not be charged.
        let w = word("test", "tesr", [nil, nil, nil, nil])
        XCTAssertTrue(Analytics.attributeErrors(words: [w]).isEmpty)
    }
}
