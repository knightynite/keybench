import Foundation

/// A single physical key transition as reported by the HID driver.
///
/// These come from `IOHIDManager`, which sees only genuine switch transitions.
/// macOS auto-repeat is synthesised by the window server and never appears here,
/// which is what makes chatter detection on this stream trustworthy.
public struct KeyEvent: Sendable, Equatable {
    /// Stable identity of the logical keyboard that produced this event.
    public let deviceID: String
    /// HID usage page. Keyboard/Keypad is 0x07.
    public let usagePage: UInt32
    /// HID usage within the page. See `HIDUsage`.
    public let usage: UInt32
    public let isDown: Bool
    /// Nanoseconds on the mach absolute timebase, converted to a uniform scale.
    public let timestampNS: UInt64

    public init(deviceID: String, usagePage: UInt32, usage: UInt32, isDown: Bool, timestampNS: UInt64) {
        self.deviceID = deviceID
        self.usagePage = usagePage
        self.usage = usage
        self.isDown = isDown
        self.timestampNS = timestampNS
    }
}

/// How a keyboard is attached. Affects how reliably we can identify it.
public enum Transport: String, Sendable, Codable, CaseIterable {
    case usb = "USB"
    case bluetooth = "Bluetooth"
    case builtIn = "Built-in"
    case unknown = "Unknown"

    public init(rawTransportString: String?) {
        guard let s = rawTransportString?.lowercased() else { self = .unknown; return }
        if s.contains("bluetooth") { self = .bluetooth }
        else if s.contains("usb") { self = .usb }
        // Apple Silicon internal keyboards report "FIFO"; Intel ones report "SPI".
        else if s.contains("spi") || s.contains("fifo") || s.contains("built") { self = .builtIn }
        else { self = .unknown }
    }
}

/// What the device's stable identity is derived from, worst case last.
public enum IdentityBasis: String, Sendable, Codable {
    /// Exactly one internal keyboard exists, so its identity is trivially stable.
    case builtIn
    /// Serial number. Survives replugging into a different port.
    case serial
    /// Location ID, which is derived from the USB port. Moving the board to another
    /// port makes it look like a new device.
    case location
    /// Vendor and product ID only. Two identical boards are indistinguishable.
    case vendorProduct

    public var isStableAcrossPorts: Bool { self == .builtIn || self == .serial }

    public var caveat: String? {
        switch self {
        case .builtIn, .serial: return nil
        case .location:
            return "Identified by USB port. Plugging this keyboard into a different port will create a new profile; use Merge to fix that."
        case .vendorProduct:
            return "Identified by model only. Two identical keyboards of this model cannot be told apart."
        }
    }
}

/// A logical keyboard, after sibling HID interfaces have been coalesced.
///
/// A Bluetooth keyboard exposes several IOKit entries (keyboard, consumer control,
/// vendor-defined) for one physical board, and some of them carry no product name.
/// `DeviceRegistry` folds those into a single `KeyboardDevice`.
public struct KeyboardDevice: Sendable, Identifiable, Equatable {
    public let id: String
    public let vendorID: Int
    public let productID: Int
    public let serial: String?
    public let productName: String
    public let manufacturer: String?
    public let transport: Transport
    /// Number of underlying HID interfaces folded into this logical device.
    public var interfaceCount: Int
    public let identityBasis: IdentityBasis

    public init(id: String, vendorID: Int, productID: Int, serial: String?,
                productName: String, manufacturer: String?, transport: Transport,
                interfaceCount: Int = 1, identityBasis: IdentityBasis = .vendorProduct) {
        self.id = id
        self.vendorID = vendorID
        self.productID = productID
        self.serial = serial
        self.productName = productName
        self.manufacturer = manufacturer
        self.transport = transport
        self.interfaceCount = interfaceCount
        self.identityBasis = identityBasis
    }

    /// Human-readable fallback when the device reports no product name.
    public var displayName: String {
        if !productName.isEmpty { return productName }
        if let m = manufacturer, !m.isEmpty {
            return "\(m) keyboard \(String(format: "%04x:%04x", vendorID, productID))"
        }
        return "Keyboard \(String(format: "%04x:%04x", vendorID, productID))"
    }

    /// True when identity is not stable across ports or across identical units.
    public var identityIsAmbiguous: Bool { !identityBasis.isStableAcrossPorts }

    /// Wireless receivers present their own identity, not the keyboard's. Every board
    /// paired to one Unifying or Bolt dongle looks like the same device, so results
    /// have to be attributed by hand.
    public var isLikelyReceiver: Bool {
        let n = productName.lowercased()
        return n.contains("receiver") || n.contains("dongle") || n.contains("unifying")
            || n.contains("bolt") || n.contains("2.4g")
    }
}
