import XCTest
@testable import KeyBenchCore

final class EventCorrelatorTests: XCTestCase {

    private func down(_ usage: UInt32, _ ns: UInt64, _ dev: String = "kbd-a") -> KeyEvent {
        KeyEvent(deviceID: dev, usagePage: HIDUsage.keyboardPage, usage: usage,
                 isDown: true, timestampNS: ns)
    }
    private func up(_ usage: UInt32, _ ns: UInt64, _ dev: String = "kbd-a") -> KeyEvent {
        KeyEvent(deviceID: dev, usagePage: HIDUsage.keyboardPage, usage: usage,
                 isDown: false, timestampNS: ns)
    }

    func testMatchesNearestKeypress() {
        let c = EventCorrelator()
        c.record(down(HIDUsage.a, 1_000_000_000))
        let a = c.attribute(nsEventNS: 1_002_000_000)   // 2 ms later
        XCTAssertEqual(a.hidUsage, HIDUsage.a)
        XCTAssertEqual(a.deviceID, "kbd-a")
        // The HID timestamp wins, since it is closer to the physical event.
        XCTAssertEqual(a.timestampNS, 1_000_000_000)
    }

    func testReportsDwellTime() {
        let c = EventCorrelator()
        c.record(down(HIDUsage.a, 1_000_000_000))
        c.record(up(HIDUsage.a, 1_080_000_000))
        let a = c.attribute(nsEventNS: 1_001_000_000)
        XCTAssertEqual(a.dwellNS, 80_000_000)
    }

    /// Pasted text and dictation have no HID origin. They must come back unattributed
    /// rather than being matched to whatever key happened to be nearby.
    func testUnmatchedEventFallsBackCleanly() {
        let c = EventCorrelator()
        c.record(down(HIDUsage.a, 1_000_000_000))
        let a = c.attribute(nsEventNS: 5_000_000_000)   // 4 s later, far outside the window
        XCTAssertNil(a.hidUsage)
        XCTAssertNil(a.deviceID)
        XCTAssertEqual(a.timestampNS, 5_000_000_000)
        XCTAssertEqual(c.matchRate, 0)
    }

    /// Shift produces no character. If it were a match candidate it would be consumed
    /// by the capital letter that the next key actually produced.
    func testModifiersAreNotMatchCandidates() {
        let c = EventCorrelator()
        c.record(down(0xE1, 1_000_000_000))            // Left Shift
        c.record(down(HIDUsage.a, 1_010_000_000))      // A
        let a = c.attribute(nsEventNS: 1_011_000_000)
        XCTAssertEqual(a.hidUsage, HIDUsage.a)
    }

    func testEachKeypressIsConsumedOnlyOnce() {
        let c = EventCorrelator()
        c.record(down(HIDUsage.a, 1_000_000_000))
        c.record(down(HIDUsage.a, 1_100_000_000))
        let first = c.attribute(nsEventNS: 1_001_000_000)
        let second = c.attribute(nsEventNS: 1_101_000_000)
        XCTAssertEqual(first.timestampNS, 1_000_000_000)
        XCTAssertEqual(second.timestampNS, 1_100_000_000)
        XCTAssertEqual(c.matchedCount, 2)
    }

    /// The ring buffer holds only the last 64 presses, so the device tally has to be
    /// kept separately or a long test reports the wrong keyboard.
    func testDominantDeviceSurvivesBeyondRingBufferCapacity() {
        let c = EventCorrelator()
        var t: UInt64 = 1_000_000_000
        for i in 0..<300 {
            let dev = i < 250 ? "kbd-a" : "kbd-b"
            c.record(down(HIDUsage.a, t, dev))
            _ = c.attribute(nsEventNS: t + 1_000_000)
            t += 100_000_000
        }
        let dom = c.dominantDevice()
        XCTAssertEqual(dom?.deviceID, "kbd-a")
        XCTAssertEqual(dom?.share ?? 0, 250.0 / 300.0, accuracy: 0.001)
        XCTAssertEqual(c.deviceMix().count, 2)
    }

    func testMatchRateIsReported() {
        let c = EventCorrelator()
        for i in 0..<10 {
            let t = UInt64(1_000_000_000 + i * 100_000_000)
            c.record(down(HIDUsage.a, t))
            _ = c.attribute(nsEventNS: t)
        }
        _ = c.attribute(nsEventNS: 99_000_000_000)   // one unattributable
        XCTAssertEqual(c.matchRate, 10.0 / 11.0, accuracy: 0.0001)
    }
}
