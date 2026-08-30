import Foundation
import Observation

/// App-level owner of the HID layer. Holds the permission state, the live device list,
/// the device-to-profile resolution, and fans key events out to whoever is listening.
@MainActor
@Observable
public final class CaptureCoordinator {

    public enum Status: Equatable {
        case notStarted
        case needsPermission
        case running
        case failed(String)

        public var isRunning: Bool { self == .running }

        public var label: String {
            switch self {
            case .notStarted: return "Not started"
            case .needsPermission: return "Input Monitoring required"
            case .running: return "Capturing"
            case .failed(let m): return "Failed: \(m)"
            }
        }
    }

    public private(set) var status: Status = .notStarted
    public private(set) var devices: [KeyboardDevice] = []
    /// deviceID -> profile id, resolved on sight.
    public private(set) var profileForDevice: [String: Int64] = [:]
    /// The keyboard most recently used, which is what the UI badge shows.
    public private(set) var activeDeviceID: String?

    /// Consumers. The test engine subscribes while a test is open; the diagnostics and
    /// background monitor subscribe on their own schedules.
    public var listeners: [String: (KeyEvent) -> Void] = [:]
    public var rollOverListeners: [String: (String) -> Void] = [:]

    private let capture = HIDCapture()
    private let store: Store

    public init(store: Store) {
        self.store = store
        capture.onDevicesChanged = { [weak self] in
            Task { @MainActor in self?.refreshDevices() }
        }
        capture.onKeyEvent = { [weak self] event in
            // The HID callback runs on the main run loop already, but hop explicitly
            // so the actor isolation is honoured rather than assumed.
            Task { @MainActor in self?.dispatch(event) }
        }
        capture.onRollOver = { [weak self] deviceID in
            Task { @MainActor in
                for l in self?.rollOverListeners.values ?? [:].values { l(deviceID) }
            }
        }
    }

    public func start() {
        guard !status.isRunning else { return }
        do {
            try capture.start()
            status = .running
            refreshDevices()
        } catch HIDCapture.StartError.permissionDenied {
            status = .needsPermission
        } catch {
            status = .failed(String(describing: error))
        }
    }

    public func stop() {
        capture.stop()
        status = .notStarted
    }

    /// Shows the system prompt, then retries. Once the user has denied it, the prompt
    /// never reappears, so the UI has to offer System Settings instead.
    public func requestPermissionAndStart() {
        InputMonitoringPermission.request()
        // The grant lands asynchronously after the user answers the sheet.
        Task { @MainActor in
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if InputMonitoringPermission.check() == .granted { start(); return }
            }
        }
    }

    public var permissionWasDenied: Bool {
        InputMonitoringPermission.check() == .denied
    }

    private func dispatch(_ event: KeyEvent) {
        if event.isDown { activeDeviceID = event.deviceID }
        for l in listeners.values { l(event) }
    }

    public func refreshDevices() {
        devices = capture.logicalDevices()
        for d in devices {
            do { profileForDevice[d.id] = try store.resolveProfile(for: d) }
            catch { /* a device that cannot be persisted is still usable for capture */ }
        }
    }

    public func device(id: String?) -> KeyboardDevice? {
        guard let id else { return nil }
        return devices.first { $0.id == id }
    }

    public var activeDevice: KeyboardDevice? { device(id: activeDeviceID) }
    public var activeProfileID: Int64? { activeDeviceID.flatMap { profileForDevice[$0] } }
}
