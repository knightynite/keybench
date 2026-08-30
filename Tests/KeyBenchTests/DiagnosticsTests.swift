import XCTest
@testable import KeyBenchCore

private func ev(_ usage: UInt32, _ down: Bool, msSinceStart: Double,
                device: String = "kbd") -> KeyEvent {
    KeyEvent(deviceID: device, usagePage: HIDUsage.keyboardPage, usage: usage,
             isDown: down, timestampNS: UInt64(msSinceStart * 1_000_000))
}

final class ChatterDetectorTests: XCTestCase {

    func testCleanTypingProducesNoChatter() {
        let d = ChatterDetector()
        var t = 0.0
        for _ in 0..<20 {
            d.consume(ev(HIDUsage.a, true, msSinceStart: t))
            d.consume(ev(HIDUsage.a, false, msSinceStart: t + 60))
            t += 200
        }
        XCTAssertTrue(d.events.isEmpty)
        XCTAssertEqual(d.totalPresses, 20)
    }

    func testBounceInsideTheWindowIsFlagged() {
        let d = ChatterDetector()
        d.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        d.consume(ev(HIDUsage.a, false, msSinceStart: 50))
        d.consume(ev(HIDUsage.a, true, msSinceStart: 54))   // 4ms after release
        XCTAssertEqual(d.events.count, 1)
        XCTAssertEqual(d.events[0].gapMS, 4, accuracy: 0.001)
        XCTAssertEqual(d.events[0].usage, HIDUsage.a)
    }

    /// A deliberate fast double letter must not be reported as a failing switch.
    func testDeliberateDoubleLetterIsNotChatter() {
        let d = ChatterDetector()
        d.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        d.consume(ev(HIDUsage.a, false, msSinceStart: 45))
        d.consume(ev(HIDUsage.a, true, msSinceStart: 165))  // 120ms gap, human speed
        XCTAssertTrue(d.events.isEmpty)
    }

    func testChatterIsTrackedPerKeyNotGlobally() {
        let d = ChatterDetector()
        d.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        d.consume(ev(HIDUsage.a, false, msSinceStart: 40))
        d.consume(ev(0x05, true, msSinceStart: 42))   // different key, 2ms later
        XCTAssertTrue(d.events.isEmpty, "a different key pressed soon after is just fast typing")
    }

    func testSuspectRequiresRepeatedMisbehaviour() {
        let d = ChatterDetector()
        var t = 0.0
        for i in 0..<200 {
            d.consume(ev(HIDUsage.a, true, msSinceStart: t))
            d.consume(ev(HIDUsage.a, false, msSinceStart: t + 40))
            if i % 20 == 0 { d.consume(ev(HIDUsage.a, true, msSinceStart: t + 43)) }
            t += 200
        }
        let a = d.summary().first { $0.usage == HIDUsage.a }!
        XCTAssertGreaterThanOrEqual(a.chatters, 3)
        XCTAssertTrue(a.isSuspect)

        let clean = ChatterDetector()
        clean.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        clean.consume(ev(HIDUsage.a, false, msSinceStart: 40))
        clean.consume(ev(HIDUsage.a, true, msSinceStart: 43))
        XCTAssertFalse(clean.summary().first!.isSuspect,
                       "one stray bounce is not grounds for condemning a switch")
    }
}

final class RolloverTesterTests: XCTestCase {

    func testCountsSimultaneousKeys() {
        let r = RolloverTester()
        for (i, u) in [UInt32(0x04), 0x05, 0x06, 0x07].enumerated() {
            r.consume(ev(u, true, msSinceStart: Double(i) * 10))
        }
        XCTAssertEqual(r.maxSimultaneous, 4)
        XCTAssertEqual(r.verdict, .limited(4))
    }

    func testSixNonModifiersReadsAsBootProtocolLimit() {
        let r = RolloverTester()
        for (i, u) in [UInt32(0x04), 0x05, 0x06, 0x07, 0x08, 0x09].enumerated() {
            r.consume(ev(u, true, msSinceStart: Double(i) * 10))
        }
        XCTAssertEqual(r.verdict, .sixKeyRollover)
    }

    /// Modifiers sit outside the six-key boot limit, so they must not count toward it.
    func testModifiersAreCountedSeparately() {
        let r = RolloverTester()
        for u in [UInt32(0xE0), 0xE1, 0xE2] { r.consume(ev(u, true, msSinceStart: 0)) }
        for (i, u) in [UInt32(0x04), 0x05, 0x06, 0x07, 0x08, 0x09].enumerated() {
            r.consume(ev(u, true, msSinceStart: Double(i) * 10))
        }
        XCTAssertEqual(r.modifierCount, 3)
        XCTAssertEqual(r.verdict, .sixKeyRollover, "three modifiers plus six keys is still 6KRO")
    }

    func testReleasingKeysDoesNotLowerTheRecordedMaximum() {
        let r = RolloverTester()
        for (i, u) in [UInt32(0x04), 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A].enumerated() {
            r.consume(ev(u, true, msSinceStart: Double(i) * 10))
        }
        for u in [UInt32(0x04), 0x05] { r.consume(ev(u, false, msSinceStart: 200)) }
        XCTAssertEqual(r.verdict, .nKeyRollover(7))
    }
}

final class PollingRateMeterTests: XCTestCase {

    /// Events quantised to 1ms should read as roughly 1000 Hz.
    func testRecoversOneThousandHertz() {
        let m = PollingRateMeter()
        var t = 0.0
        var rng = SeededRandom(seed: 4)
        for i in 0..<400 {
            // Gaps land on whole multiples of the 1ms poll period.
            t += Double(1 + rng.bounded(9))
            m.consume(ev(UInt32(0x04 + UInt32(i % 20)), i % 2 == 0, msSinceStart: t))
        }
        let e = m.estimate()
        XCTAssertNotNil(e)
        XCTAssertEqual(e!.periodMS, 1.0, accuracy: 0.3)
        XCTAssertTrue(e!.isReliable, "fit \(e!.fit) samples \(e!.samples)")
    }

    func testRecoversOneHundredTwentyFiveHertz() {
        let m = PollingRateMeter()
        var t = 0.0
        var rng = SeededRandom(seed: 9)
        for i in 0..<400 {
            t += 8.0 * Double(1 + rng.bounded(3))   // multiples of an 8ms period
            m.consume(ev(UInt32(0x04 + UInt32(i % 20)), i % 2 == 0, msSinceStart: t))
        }
        let e = m.estimate()
        XCTAssertNotNil(e)
        XCTAssertEqual(e!.periodMS, 8.0, accuracy: 0.5)
        XCTAssertEqual(e!.label, "~125 Hz")
    }

    func testTooLittleDataReturnsNothingRatherThanAGuess() {
        let m = PollingRateMeter()
        m.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        m.consume(ev(HIDUsage.a, false, msSinceStart: 3))
        XCTAssertNil(m.estimate())
    }

    func testUnquantisedTimingIsReportedAsUnreliable() {
        let m = PollingRateMeter()
        var t = 0.0
        var rng = SeededRandom(seed: 77)
        for i in 0..<400 {
            // Continuous jitter with no polling structure at all.
            t += 1.0 + Double(rng.bounded(1000)) / 1000.0 * 20.0
            m.consume(ev(UInt32(0x04 + UInt32(i % 20)), i % 2 == 0, msSinceStart: t))
        }
        if let e = m.estimate() {
            XCTAssertLessThan(e.fit, 0.95, "random gaps must not score as a clean poll")
        }
    }
}

final class KeySweepTests: XCTestCase {

    func testTracksWhichKeysHaveBeenSeen() {
        let s = KeySweep()
        XCTAssertFalse(s.isComplete)
        for u in KeySweep.expected { s.consume(ev(u, true, msSinceStart: 0)) }
        XCTAssertTrue(s.isComplete)
        XCTAssertEqual(s.progress, 1.0, accuracy: 0.0001)
    }

    func testStuckKeyIsFoundOnlyAfterTheThreshold() {
        let s = KeySweep()
        s.stuckThresholdSeconds = 1.0
        s.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        s.checkForStuckKeys(now: UInt64(0.5 * 1_000_000_000))
        XCTAssertTrue(s.stuck.isEmpty, "half a second is a normal keypress")
        s.checkForStuckKeys(now: UInt64(2.0 * 1_000_000_000))
        XCTAssertEqual(s.stuck, [HIDUsage.a])
    }

    func testReleasingClearsAStuckKey() {
        let s = KeySweep()
        s.stuckThresholdSeconds = 1.0
        s.consume(ev(HIDUsage.a, true, msSinceStart: 0))
        s.checkForStuckKeys(now: UInt64(2.0 * 1_000_000_000))
        XCTAssertFalse(s.stuck.isEmpty)
        s.consume(ev(HIDUsage.a, false, msSinceStart: 2100))
        XCTAssertTrue(s.stuck.isEmpty)
    }
}
