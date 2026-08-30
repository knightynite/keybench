import Foundation
import IOKit
import IOKit.hid

/// Reads physical key transitions from every attached keyboard, per device.
///
/// This is the only source of device identity: `NSEvent` carries no information about
/// which keyboard produced a keystroke. It is also the only source of driver-level
/// timestamps, and the only stream free of window-server auto-repeat.
public final class HIDCapture {

    public struct RawDevice {
        let ref: IOHIDDevice
        let vendorID: Int
        let productID: Int
        let serial: String?
        let product: String?
        let manufacturer: String?
        let transport: Transport
        let locationID: Int?
        /// Identity shared by every HID interface belonging to one physical keyboard.
        let logicalID: String
        let identityBasis: IdentityBasis
    }

    public var onKeyEvent: ((KeyEvent) -> Void)?
    public var onDevicesChanged: (() -> Void)?
    /// Fired when a keyboard reports ErrorRollOver, meaning its matrix saturated.
    /// The rollover tester needs this; every other consumer should ignore it.
    public var onRollOver: ((String) -> Void)?

    private var manager: IOHIDManager?
    /// Keyed by the IOHIDDevice pointer, since that is what arrives in the value callback.
    private var devicesByRef: [UnsafeMutableRawPointer: RawDevice] = [:]
    private let lock = NSLock()

    public private(set) var isRunning = false

    public init() {}

    deinit { stop() }

    // MARK: - Lifecycle

    public enum StartError: Error, CustomStringConvertible {
        case permissionDenied
        case openFailed(IOReturn)

        public var description: String {
            switch self {
            case .permissionDenied:
                return "Input Monitoring permission was not granted."
            case .openFailed(let r):
                return "IOHIDManagerOpen failed (0x\(String(r, radix: 16)))."
            }
        }
    }

    public func start() throws {
        guard !isRunning else { return }

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        // Match keyboards and keypads on the Generic Desktop page. Matching on the
        // Keyboard/Keypad usage page instead would also pull in devices that merely
        // carry a few keyboard usages, such as some mice and headsets.
        let matching: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey: HIDUsage.genericDesktopPage,
             kIOHIDDeviceUsageKey: HIDUsage.keyboardUsage],
            [kIOHIDDeviceUsagePageKey: HIDUsage.genericDesktopPage,
             kIOHIDDeviceUsageKey: HIDUsage.keypadUsage],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(mgr, matching as CFArray)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, HIDCapture.deviceAddedCallback, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, HIDCapture.deviceRemovedCallback, ctx)
        IOHIDManagerRegisterInputValueCallback(mgr, HIDCapture.inputValueCallback, ctx)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

        // This is the call that triggers the Input Monitoring prompt.
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            // kIOReturnNotPermitted is what a denied TCC grant looks like here.
            if result == kIOReturnNotPermitted || InputMonitoringPermission.check() != .granted {
                throw StartError.permissionDenied
            }
            throw StartError.openFailed(result)
        }

        manager = mgr
        isRunning = true
    }

    public func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        lock.lock(); devicesByRef.removeAll(); lock.unlock()
        isRunning = false
    }

    // MARK: - Device inventory

    /// Every HID property on every matched interface. Debug aid for odd keyboards.
    public func rawPropertyDump() -> [(logicalID: String, props: [String: String])] {
        lock.lock(); let raws = Array(devicesByRef.values); lock.unlock()
        let keys = [kIOHIDVendorIDKey, kIOHIDProductIDKey, kIOHIDSerialNumberKey,
                    kIOHIDProductKey, kIOHIDManufacturerKey, kIOHIDTransportKey,
                    kIOHIDLocationIDKey, kIOHIDVersionNumberKey, kIOHIDPrimaryUsageKey,
                    kIOHIDPrimaryUsagePageKey, kIOHIDPhysicalDeviceUniqueIDKey,
                    kIOHIDDeviceUsagePairsKey, kIOHIDCountryCodeKey]
        return raws.map { r in
            var out: [String: String] = [:]
            for k in keys {
                if let v = IOHIDDeviceGetProperty(r.ref, k as CFString) {
                    out[k] = String(describing: v)
                }
            }
            return (r.logicalID, out)
        }
    }

    /// Physical keyboards, with sibling HID interfaces folded together.
    public func logicalDevices() -> [KeyboardDevice] {
        lock.lock(); let raws = Array(devicesByRef.values); lock.unlock()
        return HIDCapture.coalesce(raws)
    }

    /// Folds the several HID interfaces a physical keyboard exposes into one device.
    ///
    /// A Bluetooth keyboard typically publishes a keyboard interface, a consumer-control
    /// interface and a vendor-defined one. They share vendor/product/serial but only some
    /// of them carry `kIOHIDProductKey`, so naming has to be taken from whichever sibling
    /// actually has a name. Without this you get three profiles for one board.
    static func coalesce(_ raws: [RawDevice]) -> [KeyboardDevice] {
        var grouped: [String: [RawDevice]] = [:]
        for r in raws { grouped[r.logicalID, default: []].append(r) }

        return grouped.map { id, siblings in
            let named = siblings.first { ($0.product?.isEmpty == false) }
            let anchor = named ?? siblings[0]
            return KeyboardDevice(
                id: id,
                vendorID: anchor.vendorID,
                productID: anchor.productID,
                serial: siblings.compactMap { $0.serial }.first { !$0.isEmpty },
                productName: named?.product ?? "",
                manufacturer: siblings.compactMap { $0.manufacturer }.first { !$0.isEmpty },
                transport: anchor.transport,
                interfaceCount: siblings.count,
                identityBasis: anchor.identityBasis
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Property reading

    private static func intProperty(_ device: IOHIDDevice, _ key: String) -> Int? {
        guard let v = IOHIDDeviceGetProperty(device, key as CFString) else { return nil }
        return (v as? NSNumber)?.intValue
    }

    private static func stringProperty(_ device: IOHIDDevice, _ key: String) -> String? {
        guard let v = IOHIDDeviceGetProperty(device, key as CFString) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func makeRawDevice(_ device: IOHIDDevice) -> RawDevice {
        let vendor = intProperty(device, kIOHIDVendorIDKey) ?? 0
        let product = intProperty(device, kIOHIDProductIDKey) ?? 0
        let serial = stringProperty(device, kIOHIDSerialNumberKey)
        let name = stringProperty(device, kIOHIDProductKey)
        let manufacturer = stringProperty(device, kIOHIDManufacturerKey)
        let transport = Transport(rawTransportString: stringProperty(device, kIOHIDTransportKey))
        let location = intProperty(device, kIOHIDLocationIDKey)

        let identity = logicalIdentity(vendor: vendor, product: product, serial: serial,
                                       locationID: location, transport: transport)
        return RawDevice(
            ref: device, vendorID: vendor, productID: product,
            serial: serial, product: name, manufacturer: manufacturer,
            transport: transport, locationID: location,
            logicalID: identity.id, identityBasis: identity.basis
        )
    }

    /// Stable identity for a physical keyboard, most specific source first.
    ///
    /// The built-in keyboard is special-cased because on Apple Silicon it reports
    /// `Transport = FIFO` with no vendor or product ID at all, so every other scheme
    /// would key it on a location ID that is not meaningfully more stable than a
    /// constant. There is only ever one internal keyboard, so a constant is correct.
    ///
    /// Otherwise: serial survives replugging into a different port; location ID is
    /// port-derived and does not; bare vendor/product cannot separate two identical
    /// boards at all. `IdentityBasis` records which one was used so the UI can say so.
    static func logicalIdentity(vendor: Int, product: Int, serial: String?,
                                locationID: Int?, transport: Transport)
        -> (id: String, basis: IdentityBasis) {
        if transport == .builtIn { return ("builtin", .builtIn) }
        let base = String(format: "%04x:%04x", vendor, product)
        if let s = serial, !s.isEmpty { return ("s:\(base):\(s)", .serial) }
        if let l = locationID { return ("l:\(base):\(String(format: "%08x", l))", .location) }
        return ("v:\(base)", .vendorProduct)
    }

    // MARK: - C callbacks

    private static let deviceAddedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        let me = Unmanaged<HIDCapture>.fromOpaque(context).takeUnretainedValue()
        let raw = makeRawDevice(device)
        let key = Unmanaged.passUnretained(device).toOpaque()
        me.lock.lock(); me.devicesByRef[key] = raw; me.lock.unlock()
        me.onDevicesChanged?()
    }

    private static let deviceRemovedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        let me = Unmanaged<HIDCapture>.fromOpaque(context).takeUnretainedValue()
        let key = Unmanaged.passUnretained(device).toOpaque()
        me.lock.lock(); me.devicesByRef.removeValue(forKey: key); me.lock.unlock()
        me.onDevicesChanged?()
    }

    private static let inputValueCallback: IOHIDValueCallback = { context, _, _, value in
        guard let context else { return }
        let me = Unmanaged<HIDCapture>.fromOpaque(context).takeUnretainedValue()

        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        guard usagePage == HIDUsage.keyboardPage else { return }
        let usage = IOHIDElementGetUsage(element)

        let device = IOHIDElementGetDevice(element)
        let key = Unmanaged.passUnretained(device).toOpaque()
        me.lock.lock(); let raw = me.devicesByRef[key]; me.lock.unlock()
        guard let raw else { return }

        let pressed = IOHIDValueGetIntegerValue(value) != 0

        if usage == HIDUsage.errorRollOver {
            if pressed { me.onRollOver?(raw.logicalID) }
            return
        }
        guard HIDUsage.isRealKey(usage) else { return }

        let ns = MachClock.nanoseconds(fromTicks: IOHIDValueGetTimeStamp(value))
        me.onKeyEvent?(KeyEvent(deviceID: raw.logicalID,
                                usagePage: usagePage,
                                usage: usage,
                                isDown: pressed,
                                timestampNS: ns))
    }
}
