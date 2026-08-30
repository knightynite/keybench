import Foundation

/// HID Keyboard/Keypad usage page (0x07) constants and lookup tables.
public enum HIDUsage {
    public static let keyboardPage: UInt32 = 0x07
    public static let genericDesktopPage: UInt32 = 0x01
    public static let keyboardUsage: UInt32 = 0x06
    public static let keypadUsage: UInt32 = 0x07

    public static let errorRollOver: UInt32 = 0x01
    public static let a: UInt32 = 0x04
    public static let z: UInt32 = 0x1D
    public static let one: UInt32 = 0x1E
    public static let zero: UInt32 = 0x27
    public static let returnKey: UInt32 = 0x28
    public static let escape: UInt32 = 0x29
    public static let backspace: UInt32 = 0x2A
    public static let tab: UInt32 = 0x2B
    public static let space: UInt32 = 0x2C
    public static let capsLock: UInt32 = 0x39
    public static let firstModifier: UInt32 = 0xE0
    public static let lastModifier: UInt32 = 0xE7

    /// A real key, as opposed to a status code.
    ///
    /// 0x01 ErrorRollOver, 0x02 POSTFail and 0x03 ErrorUndefined are emitted by some
    /// keyboards when the matrix saturates. Counting those as keypresses would corrupt
    /// both the rollover test and the chatter rate, so they are excluded here.
    public static func isRealKey(_ usage: UInt32) -> Bool {
        (usage >= 0x04 && usage <= 0xA4) || (usage >= firstModifier && usage <= lastModifier)
    }

    public static func isModifier(_ usage: UInt32) -> Bool {
        usage >= firstModifier && usage <= lastModifier
    }

    /// True for keys that produce a character in the typing stream (not a modifier,
    /// not a function or navigation key).
    public static func isPrintable(_ usage: UInt32) -> Bool {
        (usage >= 0x04 && usage <= 0x38) || (usage == 0x64) || (usage >= 0x54 && usage <= 0x63)
    }

    /// Short label used on the heatmap and in the bigram tables.
    public static func label(_ usage: UInt32) -> String {
        if let l = labels[usage] { return l }
        return String(format: "0x%02X", usage)
    }

    /// The unshifted US-ANSI character a usage produces, or nil for non-character keys.
    /// Only used to label background-collected data, where there is no `NSEvent` to
    /// consult. The in-test path takes characters from `NSEvent` instead, so it is
    /// correct on every layout.
    public static func ansiCharacter(_ usage: UInt32) -> Character? {
        switch usage {
        case 0x04...0x1D:
            return Character(UnicodeScalar(UInt8(97 + (usage - 0x04))))
        case 0x1E...0x26:
            return Character(UnicodeScalar(UInt8(49 + (usage - 0x1E))))
        case 0x27: return "0"
        case 0x2C: return " "
        case 0x2D: return "-"
        case 0x2E: return "="
        case 0x2F: return "["
        case 0x30: return "]"
        case 0x31: return "\\"
        case 0x33: return ";"
        case 0x34: return "'"
        case 0x35: return "`"
        case 0x36: return ","
        case 0x37: return "."
        case 0x38: return "/"
        default: return nil
        }
    }

    /// Reverse lookup: US-ANSI character to usage. Used to map an `NSEvent` character
    /// back onto the physical key for heatmap purposes when correlation is unavailable.
    public static func usage(forANSICharacter c: Character) -> UInt32? {
        let lower = Character(c.lowercased())
        return reverseANSI[lower]
    }

    private static let reverseANSI: [Character: UInt32] = {
        var m: [Character: UInt32] = [:]
        for u in UInt32(0x04)...UInt32(0x38) {
            if let c = ansiCharacter(u) { m[c] = u }
        }
        m["0"] = 0x27
        return m
    }()

    static let labels: [UInt32: String] = {
        var m: [UInt32: String] = [:]
        for u in UInt32(0x04)...UInt32(0x1D) {
            m[u] = String(UnicodeScalar(UInt8(65 + (u - 0x04))))
        }
        for u in UInt32(0x1E)...UInt32(0x26) {
            m[u] = String(UnicodeScalar(UInt8(49 + (u - 0x1E))))
        }
        let named: [UInt32: String] = [
            0x27: "0", 0x28: "Return", 0x29: "Esc", 0x2A: "Delete", 0x2B: "Tab",
            0x2C: "Space", 0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]", 0x31: "\\",
            0x32: "#", 0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".",
            0x38: "/", 0x39: "Caps",
            0x3A: "F1", 0x3B: "F2", 0x3C: "F3", 0x3D: "F4", 0x3E: "F5", 0x3F: "F6",
            0x40: "F7", 0x41: "F8", 0x42: "F9", 0x43: "F10", 0x44: "F11", 0x45: "F12",
            0x46: "PrtSc", 0x47: "ScrLk", 0x48: "Pause",
            0x49: "Ins", 0x4A: "Home", 0x4B: "PgUp", 0x4C: "Fwd Del", 0x4D: "End", 0x4E: "PgDn",
            0x4F: "Right", 0x50: "Left", 0x51: "Down", 0x52: "Up",
            0x53: "NumLk", 0x54: "KP /", 0x55: "KP *", 0x56: "KP -", 0x57: "KP +",
            0x58: "KP Enter", 0x59: "KP 1", 0x5A: "KP 2", 0x5B: "KP 3", 0x5C: "KP 4",
            0x5D: "KP 5", 0x5E: "KP 6", 0x5F: "KP 7", 0x60: "KP 8", 0x61: "KP 9",
            0x62: "KP 0", 0x63: "KP .", 0x64: "\\", 0x65: "App",
            0xE0: "L Ctrl", 0xE1: "L Shift", 0xE2: "L Opt", 0xE3: "L Cmd",
            0xE4: "R Ctrl", 0xE5: "R Shift", 0xE6: "R Opt", 0xE7: "R Cmd",
        ]
        m.merge(named) { a, _ in a }
        return m
    }()
}
