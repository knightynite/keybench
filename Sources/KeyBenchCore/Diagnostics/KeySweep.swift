import Foundation

/// Guided pass over every key, finding ones that never report or that stick down.
public final class KeySweep {
    /// Keys the sweep asks for: the printable block plus modifiers, which is what a
    /// typing tool actually depends on. Function and navigation keys are excluded so a
    /// 60% board is not reported as broken for not having them.
    public static let expected: [UInt32] = KeyboardLayout.ansi.map(\.usage)
        .filter { $0 != 0x65 && !($0 >= 0x3A && $0 <= 0x45) }

    public private(set) var seen: Set<UInt32> = []
    /// Keys that reported a press with no matching release.
    public private(set) var heldDown: [UInt32: UInt64] = [:]
    public private(set) var stuck: Set<UInt32> = []

    /// A key held longer than this during a sweep is stuck, not being held on purpose.
    public var stuckThresholdSeconds: Double = 3.0

    public init() {}

    public func reset() { seen.removeAll(); heldDown.removeAll(); stuck.removeAll() }

    public func consume(_ e: KeyEvent) {
        if e.isDown {
            seen.insert(e.usage)
            heldDown[e.usage] = e.timestampNS
        } else {
            heldDown.removeValue(forKey: e.usage)
            stuck.remove(e.usage)
        }
    }

    /// Call periodically: a stuck key is defined by the absence of an event, so it can
    /// only be found by the passage of time.
    public func checkForStuckKeys(now: UInt64 = MachClock.now()) {
        for (usage, downAt) in heldDown where now > downAt {
            if MachClock.seconds(now &- downAt) > stuckThresholdSeconds { stuck.insert(usage) }
        }
    }

    public var missing: [UInt32] { Self.expected.filter { !seen.contains($0) } }
    public var progress: Double {
        Double(Self.expected.count - missing.count) / Double(max(1, Self.expected.count))
    }
    public var isComplete: Bool { missing.isEmpty }
}
