import Foundation

public enum Hand: String, Sendable, Codable { case left, right }

public enum Finger: String, Sendable, Codable, CaseIterable {
    case leftPinky, leftRing, leftMiddle, leftIndex, leftThumb
    case rightThumb, rightIndex, rightMiddle, rightRing, rightPinky

    public var hand: Hand {
        switch self {
        case .leftPinky, .leftRing, .leftMiddle, .leftIndex, .leftThumb: return .left
        case .rightThumb, .rightIndex, .rightMiddle, .rightRing, .rightPinky: return .right
        }
    }

    public var displayName: String {
        switch self {
        case .leftPinky: return "L pinky"
        case .leftRing: return "L ring"
        case .leftMiddle: return "L middle"
        case .leftIndex: return "L index"
        case .leftThumb: return "L thumb"
        case .rightThumb: return "R thumb"
        case .rightIndex: return "R index"
        case .rightMiddle: return "R middle"
        case .rightRing: return "R ring"
        case .rightPinky: return "R pinky"
        }
    }
}

/// One key's physical placement, in key units (1u = one alpha keycap).
public struct KeyCap: Sendable, Identifiable, Equatable {
    public let usage: UInt32
    public let x: Double
    public let y: Double
    public let w: Double
    public let h: Double
    public var id: UInt32 { usage }
    public var label: String { HIDUsage.label(usage) }

    init(_ usage: UInt32, _ x: Double, _ y: Double, _ w: Double = 1, _ h: Double = 1) {
        self.usage = usage; self.x = x; self.y = y; self.w = w; self.h = h
    }
}

/// Physical geometry and finger assignment for the heatmap and the finger-load report.
///
/// This is ANSI. It is a display and analysis model only: nothing in the capture path
/// depends on it, so a non-ANSI board still records correct timings, it just draws on
/// an ANSI silhouette until other layouts are added.
public enum KeyboardLayout {
    public static let widthUnits: Double = 15.0
    public static let heightUnits: Double = 6.0

    public static let ansi: [KeyCap] = {
        var keys: [KeyCap] = []

        // Function row
        keys.append(KeyCap(0x29, 0, 0))                       // Esc
        let fnX: [Double] = [2, 3, 4, 5, 6.5, 7.5, 8.5, 9.5, 11, 12, 13, 14]
        for (i, x) in fnX.enumerated() { keys.append(KeyCap(UInt32(0x3A + i), x, 0)) }

        // Number row: ` 1..0 - = Backspace
        keys.append(KeyCap(0x35, 0, 1))
        for i in 0..<9 { keys.append(KeyCap(UInt32(0x1E + i), Double(1 + i), 1)) }
        keys.append(KeyCap(0x27, 10, 1))                      // 0
        keys.append(KeyCap(0x2D, 11, 1))                      // -
        keys.append(KeyCap(0x2E, 12, 1))                      // =
        keys.append(KeyCap(0x2A, 13, 1, 2))                   // Backspace

        // Top alpha row
        keys.append(KeyCap(0x2B, 0, 2, 1.5))                  // Tab
        let top: [UInt32] = [0x14, 0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18, 0x0C, 0x12, 0x13] // QWERTYUIOP
        for (i, u) in top.enumerated() { keys.append(KeyCap(u, 1.5 + Double(i), 2)) }
        keys.append(KeyCap(0x2F, 11.5, 2))                    // [
        keys.append(KeyCap(0x30, 12.5, 2))                    // ]
        keys.append(KeyCap(0x31, 13.5, 2, 1.5))               // backslash

        // Home row
        keys.append(KeyCap(0x39, 0, 3, 1.75))                 // Caps
        let home: [UInt32] = [0x04, 0x16, 0x07, 0x09, 0x0A, 0x0B, 0x0D, 0x0E, 0x0F] // ASDFGHJKL
        for (i, u) in home.enumerated() { keys.append(KeyCap(u, 1.75 + Double(i), 3)) }
        keys.append(KeyCap(0x33, 10.75, 3))                   // ;
        keys.append(KeyCap(0x34, 11.75, 3))                   // '
        keys.append(KeyCap(0x28, 12.75, 3, 2.25))             // Return

        // Bottom alpha row
        keys.append(KeyCap(0xE1, 0, 4, 2.25))                 // L Shift
        let bottom: [UInt32] = [0x1D, 0x1B, 0x06, 0x19, 0x05, 0x11, 0x10] // ZXCVBNM
        for (i, u) in bottom.enumerated() { keys.append(KeyCap(u, 2.25 + Double(i), 4)) }
        keys.append(KeyCap(0x36, 9.25, 4))                    // ,
        keys.append(KeyCap(0x37, 10.25, 4))                   // .
        keys.append(KeyCap(0x38, 11.25, 4))                   // /
        keys.append(KeyCap(0xE5, 12.25, 4, 2.75))             // R Shift

        // Modifier row
        keys.append(KeyCap(0xE0, 0, 5, 1.25))                 // L Ctrl
        keys.append(KeyCap(0xE2, 1.25, 5, 1.25))              // L Opt
        keys.append(KeyCap(0xE3, 2.5, 5, 1.25))               // L Cmd
        keys.append(KeyCap(0x2C, 3.75, 5, 6.25))              // Space
        keys.append(KeyCap(0xE7, 10, 5, 1.25))                // R Cmd
        keys.append(KeyCap(0xE6, 11.25, 5, 1.25))             // R Opt
        keys.append(KeyCap(0x65, 12.5, 5, 1.25))              // App
        keys.append(KeyCap(0xE4, 13.75, 5, 1.25))             // R Ctrl

        return keys
    }()

    public static func cap(for usage: UInt32) -> KeyCap? {
        capIndex[usage]
    }
    private static let capIndex: [UInt32: KeyCap] = {
        Dictionary(ansi.map { ($0.usage, $0) }, uniquingKeysWith: { a, _ in a })
    }()

    /// Standard touch-typing finger assignment.
    public static func finger(for usage: UInt32) -> Finger? { fingerMap[usage] }

    private static let fingerMap: [UInt32: Finger] = {
        var m: [UInt32: Finger] = [:]
        func assign(_ f: Finger, _ usages: [UInt32]) { for u in usages { m[u] = f } }
        assign(.leftPinky,   [0x35, 0x1E, 0x2B, 0x14, 0x39, 0x04, 0xE1, 0x1D, 0xE0, 0x29])
        assign(.leftRing,    [0x1F, 0x1A, 0x16, 0x1B])
        assign(.leftMiddle,  [0x20, 0x08, 0x07, 0x06])
        assign(.leftIndex,   [0x21, 0x22, 0x15, 0x17, 0x09, 0x0A, 0x19, 0x05])
        assign(.leftThumb,   [0x2C])
        assign(.rightIndex,  [0x23, 0x24, 0x1C, 0x18, 0x0B, 0x0D, 0x11, 0x10])
        assign(.rightMiddle, [0x25, 0x0C, 0x0E, 0x36])
        assign(.rightRing,   [0x26, 0x12, 0x0F, 0x37])
        assign(.rightPinky,  [0x27, 0x2D, 0x2E, 0x2A, 0x13, 0x2F, 0x30, 0x31,
                              0x33, 0x34, 0x28, 0x38, 0xE5, 0xE6, 0xE7, 0xE4])
        return m
    }()
}
