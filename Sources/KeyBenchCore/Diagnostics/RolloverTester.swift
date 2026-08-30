import Foundation

/// Measures how many keys a keyboard reports at once.
///
/// 6KRO boards report at most six non-modifier keys plus modifiers, which is the USB
/// boot-protocol limit. NKRO boards report every pressed key. Matrix blocking, where a
/// specific combination drops a key that the same board reports fine in other
/// combinations, shows up as a held key that never arrives.
public final class RolloverTester {

    public private(set) var currentlyDown: Set<UInt32> = []
    public private(set) var maxSimultaneous = 0
    public private(set) var maxCombination: [UInt32] = []
    /// Set when the keyboard reported ErrorRollOver, its explicit "matrix saturated"
    /// signal. Not all boards send it, so its absence proves nothing.
    public private(set) var reportedRollOverError = false
    public private(set) var deviceID: String?

    public init() {}

    public func reset() {
        currentlyDown.removeAll()
        maxSimultaneous = 0
        maxCombination = []
        reportedRollOverError = false
    }

    public func consume(_ e: KeyEvent) {
        deviceID = e.deviceID
        if e.isDown {
            currentlyDown.insert(e.usage)
            if currentlyDown.count > maxSimultaneous {
                maxSimultaneous = currentlyDown.count
                maxCombination = currentlyDown.sorted()
            }
        } else {
            currentlyDown.remove(e.usage)
        }
    }

    public func noteRollOverError() { reportedRollOverError = true }

    /// Modifiers sit outside the boot-protocol six-key limit, so they are counted apart.
    public var nonModifierCount: Int { currentlyDown.filter { !HIDUsage.isModifier($0) }.count }
    public var modifierCount: Int { currentlyDown.filter { HIDUsage.isModifier($0) }.count }

    public var maxNonModifiers: Int { maxCombination.filter { !HIDUsage.isModifier($0) }.count }

    public enum Verdict: Equatable {
        case untested
        case sixKeyRollover
        case nKeyRollover(Int)
        case limited(Int)

        public var label: String {
            switch self {
            case .untested: return "Not tested yet"
            case .sixKeyRollover: return "6KRO (USB boot protocol limit)"
            case .nKeyRollover(let n): return "NKRO, \(n) keys confirmed"
            case .limited(let n): return "Limited to \(n) simultaneous keys"
            }
        }

        public var detail: String {
            switch self {
            case .untested:
                return "Hold down more and more keys at once. Modifiers are counted separately."
            case .sixKeyRollover:
                return "Six non-modifier keys is the standard USB boot-protocol ceiling. Normal for many boards and for anything running through a KVM or a BIOS-compatible mode."
            case .nKeyRollover:
                return "More than six simultaneous keys, so the board is not limited to the boot protocol."
            case .limited(let n):
                return "This board stopped registering new keys at \(n). If that is below six, suspect matrix blocking on this particular combination rather than a global limit: try a different set of keys."
            }
        }
    }

    public var verdict: Verdict {
        let n = maxNonModifiers
        switch n {
        case 0: return .untested
        case 6: return .sixKeyRollover
        case 7...: return .nKeyRollover(n)
        default: return .limited(n)
        }
    }
}
