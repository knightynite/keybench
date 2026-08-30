import XCTest
@testable import KeyBenchCore

final class HIDUsageTableTests: XCTestCase {

    func testLettersMapToTheirLabels() {
        XCTAssertEqual(HIDUsage.label(0x04), "A")
        XCTAssertEqual(HIDUsage.label(0x1D), "Z")
        XCTAssertEqual(HIDUsage.label(0x2C), "Space")
    }

    func testDigitsMapInHIDOrderWhereZeroComesLast() {
        XCTAssertEqual(HIDUsage.label(0x1E), "1")
        XCTAssertEqual(HIDUsage.label(0x26), "9")
        XCTAssertEqual(HIDUsage.label(0x27), "0")
    }

    func testCharacterRoundTrip() {
        for c in "abcdefghijklmnopqrstuvwxyz0123456789-=[];',./" {
            let usage = HIDUsage.usage(forANSICharacter: c)
            XCTAssertNotNil(usage, "no usage for \(c)")
            XCTAssertEqual(HIDUsage.ansiCharacter(usage!), c)
        }
    }

    /// ErrorRollOver and the POST codes are status signals, not keys. Counting them as
    /// presses would corrupt both the rollover verdict and the chatter rate.
    func testStatusCodesAreNotTreatedAsKeys() {
        for usage in UInt32(0x01)...UInt32(0x03) {
            XCTAssertFalse(HIDUsage.isRealKey(usage))
        }
        XCTAssertTrue(HIDUsage.isRealKey(0x04))
    }

    func testModifiersAreIdentified() {
        for usage in HIDUsage.firstModifier...HIDUsage.lastModifier {
            XCTAssertTrue(HIDUsage.isModifier(usage))
            XCTAssertTrue(HIDUsage.isRealKey(usage))
        }
        XCTAssertFalse(HIDUsage.isModifier(HIDUsage.a))
    }

    func testEveryLayoutKeyHasALabel() {
        for cap in KeyboardLayout.ansi {
            XCTAssertFalse(cap.label.hasPrefix("0x"), "unlabelled usage \(cap.usage)")
        }
    }

    /// Every alphanumeric and punctuation key needs a finger, or the finger-load report
    /// silently under-counts.
    func testEveryTypingKeyHasAFinger() {
        for cap in KeyboardLayout.ansi where HIDUsage.isPrintable(cap.usage) {
            XCTAssertNotNil(KeyboardLayout.finger(for: cap.usage),
                            "no finger assigned to \(cap.label)")
        }
    }

    func testLayoutKeysDoNotOverlap() {
        for a in KeyboardLayout.ansi {
            for b in KeyboardLayout.ansi where a.usage != b.usage && a.y == b.y {
                let overlap = max(0, min(a.x + a.w, b.x + b.w) - max(a.x, b.x))
                XCTAssertEqual(overlap, 0, accuracy: 0.001,
                               "\(a.label) overlaps \(b.label) on row \(a.y)")
            }
        }
    }
}
