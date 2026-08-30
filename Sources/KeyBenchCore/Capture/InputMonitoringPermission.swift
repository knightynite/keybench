import Foundation
import IOKit
import IOKit.hid

public enum InputMonitoringStatus: String, Sendable {
    case granted, denied, unknown

    public var isUsable: Bool { self == .granted }
}

/// Wrapper around the Input Monitoring (`kIOHIDRequestTypeListenEvent`) TCC gate.
///
/// The grant is keyed to the code signature, so a dev build re-signed with a different
/// identity loses it. Reset with `tccutil reset ListenEvent com.alcybr.KeyBench`.
public enum InputMonitoringPermission {
    public static func check() -> InputMonitoringStatus {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        default: return .unknown
        }
    }

    /// Shows the system prompt if the user has never answered. Returns true if granted.
    /// Once denied, the prompt never reappears and the user must use System Settings,
    /// so callers should fall back to `openSettings()`.
    @discardableResult
    public static func request() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
}
