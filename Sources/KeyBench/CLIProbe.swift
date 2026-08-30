import Foundation
import KeyBenchCore

/// Terminal diagnostics for the HID layer.
///
/// Kept in the shipping binary rather than a separate tool because it is the fastest
/// way to inspect a keyboard that is behaving oddly, and because running it from a
/// terminal resolves the Input Monitoring grant against the terminal, which sidesteps
/// the app's own TCC state while debugging.
enum CLIProbe {
    static let flags: Set<String> = ["--devices", "--watch", "--raw", "--help"]

    static func run(_ args: Set<String>) {
        if args.contains("--help") { printUsage(); return }

        print("Input Monitoring: \(InputMonitoringPermission.check().rawValue)")
        let capture = HIDCapture()
        do {
            try capture.start()
        } catch {
            print("start failed: \(error)")
            print("Grant Input Monitoring to your terminal, then retry:")
            print("  \(InputMonitoringPermission.settingsURL.absoluteString)")
            exit(1)
        }

        // Device callbacks arrive on the run loop, so spin briefly to let them land.
        CFRunLoopRunInMode(.defaultMode, 0.6, false)

        if args.contains("--raw") {
            for (id, props) in capture.rawPropertyDump() {
                print("\n== \(id)")
                for k in props.keys.sorted() { print("   \(k) = \(props[k]!)") }
            }
            return
        }

        let devices = capture.logicalDevices()
        print("\n\(devices.count) logical keyboard(s):\n")
        devices.forEach { print(describe($0)); print("") }

        guard args.contains("--watch") else { return }
        watch(capture)
    }

    private static func watch(_ capture: HIDCapture) {
        var count = 0
        var lastDown: [String: UInt64] = [:]
        capture.onKeyEvent = { e in
            guard e.isDown else { return }
            count += 1
            let key = "\(e.deviceID)#\(e.usage)"
            var gap = ""
            if let prev = lastDown[key] {
                let ms = MachClock.ms(e.timestampNS - prev)
                gap = String(format: "   %.1f ms since last press%@", ms,
                             ms < 80 ? "  <-- inside the chatter window" : "")
            }
            lastDown[key] = e.timestampNS
            print(String(format: "%5d  %-9@ usage 0x%02X  dev …%@%@",
                         count, HIDUsage.label(e.usage) as NSString, e.usage,
                         String(e.deviceID.suffix(20)) as NSString, gap as NSString))
        }
        capture.onRollOver = { print("  !! ErrorRollOver from …\($0.suffix(20)) (matrix saturated)") }
        capture.onDevicesChanged = {
            print("\n-- devices changed --")
            capture.logicalDevices().forEach { print(describe($0)) }
        }
        print("Watching. Hold a key down: OS auto-repeat is synthesised by the window")
        print("server, so a held key should produce exactly ONE line here.")
        print("Ctrl-C to stop.\n")
        CFRunLoopRun()
    }

    private static func describe(_ d: KeyboardDevice) -> String {
        var lines = """
          \(d.displayName)
            id           \(d.id)
            identified   by \(d.identityBasis.rawValue)
            vendor:prod  \(String(format: "%04x:%04x", d.vendorID, d.productID))
            serial       \(d.serial ?? "(none)")
            manufacturer \(d.manufacturer ?? "(none)")
            transport    \(d.transport.rawValue)
            interfaces   \(d.interfaceCount)
        """
        if let c = d.identityBasis.caveat { lines += "\n        note         \(c)" }
        if d.isLikelyReceiver {
            lines += "\n        WARNING      wireless receiver: this is the dongle's identity, not the keyboard's"
        }
        return lines
    }

    private static func printUsage() {
        print("""
        KeyBench HID probe

          --devices   list logical keyboards and exit
          --watch     stream key events with device attribution and repeat gaps
          --raw       dump every HID property on every matched interface
          --help      this text

        With no flags, KeyBench launches the app.
        """)
    }
}
