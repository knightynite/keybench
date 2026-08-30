import SwiftUI
import AppKit

/// Installs a local `NSEvent` monitor while the test view is on screen.
///
/// `NSEvent` is the authoritative source of *characters*: it applies the active layout,
/// resolves dead keys and IME composition, and handles modifiers. HID cannot do any of
/// that without reimplementing `UCKeyTranslate`. The device attribution and precise
/// timing come from the HID stream instead, joined in `EventCorrelator`.
public struct KeyCaptureModifier: ViewModifier {
    let onInput: (InputEvent.Kind, UInt64) -> Void
    let onEscape: () -> Void
    let onTab: () -> Void
    var isActive: Bool = true

    @State private var monitor: Any?

    public func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onDisappear { remove() }
            .onChange(of: isActive) { _, active in active ? install() : remove() }
    }

    private func install() {
        guard monitor == nil, isActive else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Never swallow menu shortcuts: Cmd-Q and friends have to keep working.
            if event.modifierFlags.contains(.command) { return event }

            // NSEvent.timestamp is seconds since boot on the same mach timebase that
            // IOHIDValueGetTimeStamp reports, so the two streams are directly comparable.
            let ns = UInt64(max(0, event.timestamp) * 1_000_000_000)

            switch event.keyCode {
            case 53:   // Escape
                onEscape(); return nil
            case 48:   // Tab
                onTab(); return nil
            case 51:   // Delete / Backspace
                let kind: InputEvent.Kind =
                    event.modifierFlags.contains(.option) ? .deleteWord : .backspace
                onInput(kind, ns)
                return nil
            case 36, 76:   // Return, keypad Enter
                return nil
            default:
                break
            }

            guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else {
                return nil
            }
            // Use `characters` so shifted and option-modified characters are correct;
            // fall back when it is empty (dead-key composition in progress).
            let produced = event.characters?.isEmpty == false ? event.characters! : chars
            for c in produced where !c.isNewline {
                onInput(.character(c), ns)
            }
            return nil
        }
    }

    private func remove() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}

public extension View {
    func captureKeystrokes(isActive: Bool = true,
                           onInput: @escaping (InputEvent.Kind, UInt64) -> Void,
                           onEscape: @escaping () -> Void = {},
                           onTab: @escaping () -> Void = {}) -> some View {
        modifier(KeyCaptureModifier(onInput: onInput, onEscape: onEscape,
                                    onTab: onTab, isActive: isActive))
    }
}
