import Foundation

/// A key that fired again suspiciously soon after being released.
public struct ChatterEvent: Sendable, Identifiable {
    public let id = UUID()
    public let deviceID: String
    public let usage: UInt32
    public let atNS: UInt64
    /// Time from the key's release to its next press.
    public let gapMS: Double
    public var label: String { HIDUsage.label(usage) }
}

/// Finds switch bounce: a key releasing and immediately re-firing on its own.
///
/// This works on the HID stream specifically because macOS key auto-repeat is
/// synthesised by the window server and never reaches it. Every event here is a real
/// physical transition, so a press arriving a few milliseconds after a release is the
/// switch bouncing past its firmware debounce filter, not the OS repeating.
public final class ChatterDetector {

    /// A press this soon after a release is treated as bounce rather than typing.
    ///
    /// 80ms is the threshold the common online chatter testers use. Genuine repeated
    /// presses of one key are far slower than this: even a fast double-letter in normal
    /// typing lands around 100 to 150ms.
    public static let defaultThresholdMS: Double = 80

    public var thresholdMS: Double

    private var lastUpNS: [Key: UInt64] = [:]
    private var pressCounts: [Key: Int] = [:]
    private struct Key: Hashable { let device: String; let usage: UInt32 }

    public private(set) var events: [ChatterEvent] = []

    public init(thresholdMS: Double = ChatterDetector.defaultThresholdMS) {
        self.thresholdMS = thresholdMS
    }

    public func reset() {
        lastUpNS.removeAll(); pressCounts.removeAll(); events.removeAll()
    }

    public func consume(_ e: KeyEvent) {
        let key = Key(device: e.deviceID, usage: e.usage)
        if e.isDown {
            pressCounts[key, default: 0] += 1
            if let up = lastUpNS[key], e.timestampNS > up {
                let gap = MachClock.ms(e.timestampNS &- up)
                if gap < thresholdMS {
                    events.append(ChatterEvent(deviceID: e.deviceID, usage: e.usage,
                                               atNS: e.timestampNS, gapMS: gap))
                }
            }
        } else {
            lastUpNS[key] = e.timestampNS
        }
    }

    public struct KeySummary: Sendable, Identifiable {
        public let usage: UInt32
        public let presses: Int
        public let chatters: Int
        public var id: UInt32 { usage }
        public var label: String { HIDUsage.label(usage) }
        public var rate: Double { presses > 0 ? Double(chatters) / Double(presses) : 0 }
        /// One stray event can happen on any switch. A key that misbehaves repeatedly
        /// and on a meaningful share of its presses is the one worth replacing.
        public var isSuspect: Bool { chatters >= 3 && rate >= 0.01 }
    }

    /// Per-key results, worst first.
    public func summary(deviceID: String? = nil) -> [KeySummary] {
        var presses: [UInt32: Int] = [:]
        for (k, n) in pressCounts where deviceID == nil || k.device == deviceID {
            presses[k.usage, default: 0] += n
        }
        var chatters: [UInt32: Int] = [:]
        for e in events where deviceID == nil || e.deviceID == deviceID {
            chatters[e.usage, default: 0] += 1
        }
        return presses.map { KeySummary(usage: $0.key, presses: $0.value,
                                        chatters: chatters[$0.key] ?? 0) }
            .sorted { ($0.chatters, $0.rate) > ($1.chatters, $1.rate) }
    }

    public var totalPresses: Int { pressCounts.values.reduce(0, +) }
}
