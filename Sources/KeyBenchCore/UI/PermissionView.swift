import SwiftUI

/// Shown until the HID layer is running. Everything that makes KeyBench different from
/// a browser typing test depends on this grant, so the explanation is worth the space.
public struct PermissionView: View {
    @Environment(\.palette) private var palette
    let app: AppState

    public init(app: AppState) { self.app = app }

    public var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "keyboard.badge.eye")
                .font(.system(size: 44))
                .foregroundStyle(palette.accent)

            Text("KeyBench needs Input Monitoring")
                .font(.title2.weight(.semibold))

            Text("""
                macOS does not tell an app which keyboard produced a keystroke, and it \
                rounds off event timings. Reading the HID layer directly is the only way \
                to attribute results to a specific board, measure inter-key intervals \
                accurately, and detect switch chatter.

                Nothing typed is sent anywhere. Test text and aggregates are stored in a \
                local SQLite file and never leave this Mac.
                """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                // An explicit width, not a maximum.
                //
                // `fixedSize(horizontal:vertical:)` asks a Text for its ideal height at
                // its ideal width, and a paragraph's ideal width is the whole string on
                // one line. Under `maxWidth` that enormous ideal still propagates up, and
                // the enclosing NavigationSplitView sizes its detail column to it, which
                // collapses the sidebar to blank. A definite width has no ideal to inflate.
                .frame(width: 520)

            if case .failed(let message) = app.capture.status {
                Text(message).font(.caption).foregroundStyle(.red)
            }

            HStack(spacing: 12) {
                if app.capture.permissionWasDenied {
                    // Once denied, the system prompt never reappears.
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(InputMonitoringPermission.settingsURL)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Retry") { app.capture.start() }
                } else {
                    Button("Grant Access") { app.capture.requestPermissionAndStart() }
                        .buttonStyle(.borderedProminent)
                }
            }

            if app.capture.permissionWasDenied {
                Text("Enable KeyBench under Privacy & Security → Input Monitoring, then click Retry.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
