import Foundation

/// Converts mach absolute time ticks (what `IOHIDValueGetTimeStamp` returns) to
/// nanoseconds on a uniform scale.
///
/// This is the timebase the whole app measures on. It is monotonic and unaffected by
/// wall-clock adjustments, which matters because a single NTP step during a 120s test
/// would otherwise corrupt every interval in it.
public enum MachClock {
    private struct Timebase {
        let numer: UInt64
        let denom: UInt64
        init() {
            var info = mach_timebase_info_data_t()
            mach_timebase_info(&info)
            numer = UInt64(info.numer)
            denom = UInt64(info.denom)
        }
    }
    private static let timebase = Timebase()

    public static func nanoseconds(fromTicks ticks: UInt64) -> UInt64 {
        let n = timebase.numer, d = timebase.denom
        if n == d { return ticks }
        // Split the multiply so a long uptime cannot overflow the intermediate.
        let high = ticks / d
        let low = ticks % d
        return high &* n &+ (low &* n) / d
    }

    public static func now() -> UInt64 { nanoseconds(fromTicks: mach_absolute_time()) }

    public static func ms(_ ns: UInt64) -> Double { Double(ns) / 1_000_000.0 }
    public static func seconds(_ ns: UInt64) -> Double { Double(ns) / 1_000_000_000.0 }
}
