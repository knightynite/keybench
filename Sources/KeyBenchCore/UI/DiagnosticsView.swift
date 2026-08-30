import SwiftUI

struct DiagnosticsView: View {
    @Environment(\.palette) private var palette
    let app: AppState
    @State private var session: DiagnosticsSession?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let session {
                toolbar(session)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        explanation(session)
                        content(session)
                    }
                    .padding(24)
                    .frame(maxWidth: 900, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if session == nil { session = DiagnosticsSession(capture: app.capture) }
            session?.start()
        }
        .onDisappear { session?.stop() }
    }

    private func toolbar(_ s: DiagnosticsSession) -> some View {
        HStack(spacing: 14) {
            Picker("", selection: Binding(get: { s.instrument }, set: { s.instrument = $0 })) {
                ForEach(DiagnosticsSession.Instrument.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 380).labelsHidden()

            Picker("", selection: Binding(get: { s.deviceFilter },
                                          set: { s.deviceFilter = $0; s.reset() })) {
                Text("All keyboards").tag(String?.none)
                ForEach(app.capture.devices) { Text($0.displayName).tag(String?($0.id)) }
            }
            .frame(width: 210).labelsHidden()

            Spacer()
            Text("\(s.eventCount) events").font(.caption).foregroundStyle(.secondary)
                .monospacedDigit()
            Button("Reset") { s.reset() }
            Button("Save run") { s.save(store: app.store, profileID: app.capture.activeProfileID) }
                .disabled(s.eventCount == 0)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    private func explanation(_ s: DiagnosticsSession) -> some View {
        Text(s.instrument.explanation)
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func content(_ s: DiagnosticsSession) -> some View {
        // Reading `revision` is what subscribes this view to instrument updates: the
        // detectors themselves are plain objects, deliberately, so they stay testable
        // without SwiftUI.
        let _ = s.revision
        switch s.instrument {
        case .chatter: chatterView(s)
        case .rollover: rolloverView(s)
        case .polling: pollingView(s)
        case .sweep: sweepView(s)
        }
    }

    // MARK: - Chatter

    private func chatterView(_ s: DiagnosticsSession) -> some View {
        let rows = s.chatter.summary().filter { $0.presses > 0 }
        let suspects = rows.filter(\.isSuspect)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 28) {
                StatTile(value: "\(s.chatter.events.count)", label: "bounce events",
                         tint: s.chatter.events.isEmpty ? palette.good : palette.incorrect)
                StatTile(value: "\(s.chatter.totalPresses)", label: "key presses")
                StatTile(value: "\(suspects.count)", label: "suspect keys",
                         tint: suspects.isEmpty ? palette.good : palette.incorrect)
            }

            if s.chatter.totalPresses < 200 {
                Label("Type normally for a while. Chatter is rare, so a verdict needs a few hundred presses.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if suspects.isEmpty {
                Label("No chatter detected on \(s.chatter.totalPresses) presses.",
                      systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(palette.good)
            } else {
                Label("Suspect: \(suspects.map(\.label).joined(separator: ", "))",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(palette.incorrect)
            }

            if !rows.filter({ $0.chatters > 0 }).isEmpty {
                Table(rows.filter { $0.chatters > 0 }) {
                    TableColumn("Key") { Text($0.label).font(Theme.monoSmall).bold() }
                    TableColumn("Presses") { Text("\($0.presses)").font(Theme.monoSmall) }
                    TableColumn("Bounces") { r in
                        Text("\(r.chatters)").font(Theme.monoSmall)
                            .foregroundStyle(r.isSuspect ? palette.incorrect : .primary)
                    }
                    TableColumn("Rate") {
                        Text(String(format: "%.2f%%", $0.rate * 100)).font(Theme.monoSmall)
                    }
                }
                .frame(minHeight: 200)
            }

            if let worst = s.chatter.events.suffix(8).first {
                Text("Most recent bounce: \(worst.label) re-fired \(String(format: "%.1f", worst.gapMS)) ms after release.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Rollover

    private func rolloverView(_ s: DiagnosticsSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 28) {
                StatTile(value: "\(s.rollover.nonModifierCount)", label: "held now",
                         tint: palette.accent)
                StatTile(value: "\(s.rollover.maxNonModifiers)", label: "max keys")
                StatTile(value: "\(s.rollover.modifierCount)", label: "modifiers held")
            }
            Text(s.rollover.verdict.label).font(.title3.weight(.medium))
            Text(s.rollover.verdict.detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if s.rollover.reportedRollOverError {
                Label("The keyboard reported ErrorRollOver, its explicit signal that the matrix saturated.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            HeldKeysBoard(down: s.rollover.currentlyDown, best: Set(s.rollover.maxCombination))
        }
    }

    // MARK: - Polling

    private func pollingView(_ s: DiagnosticsSession) -> some View {
        let estimate = s.polling.estimate()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 28) {
                StatTile(value: estimate?.label ?? "--", label: "polling rate",
                         tint: palette.accent,
                         detail: estimate.map { String(format: "%.2f ms period", $0.periodMS) })
                StatTile(value: "\(s.polling.gapsMS.count)", label: "samples",
                         detail: "need \(PollingRateMeter.minimumSamples)+")
                StatTile(value: estimate.map { String(format: "%.0f%%", $0.fit * 100) } ?? "--",
                         label: "confidence",
                         tint: (estimate?.isReliable ?? false) ? palette.good : .secondary)
            }
            if let e = estimate, !e.isReliable {
                Label("Not enough clean data yet. Type a fast burst; short bursts of quick keystrokes are what reveal the poll boundaries.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("""
                This is inferred from the timing of ordinary keystrokes, not read from the \
                device, so treat it as an estimate. It cannot see a rate faster than you can \
                generate events, and Bluetooth negotiates a connection interval that varies \
                with radio conditions rather than polling at a fixed rate, so wireless \
                figures are indicative only.
                """)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Sweep

    private func sweepView(_ s: DiagnosticsSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 28) {
                StatTile(value: "\(s.sweep.seen.count)/\(KeySweep.expected.count)",
                         label: "keys seen", tint: palette.accent)
                StatTile(value: "\(s.sweep.missing.count)", label: "not yet pressed")
                StatTile(value: "\(s.sweep.stuck.count)", label: "stuck",
                         tint: s.sweep.stuck.isEmpty ? palette.good : palette.incorrect)
            }
            ProgressView(value: s.sweep.progress)
            if s.sweep.isComplete {
                Label("Every key reported.", systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(palette.good)
            }
            if !s.sweep.stuck.isEmpty {
                Label("Stuck: \(s.sweep.stuck.map { HIDUsage.label($0) }.joined(separator: ", "))",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(palette.incorrect)
            }
            SweepBoard(seen: s.sweep.seen, stuck: s.sweep.stuck,
                       held: Set(s.sweep.heldDown.keys))
        }
    }
}

/// Live keyboard picture used by the rollover test.
private struct HeldKeysBoard: View {
    @Environment(\.palette) private var palette
    let down: Set<UInt32>
    let best: Set<UInt32>

    var body: some View {
        KeyGrid { usage in
            if down.contains(usage) { return palette.accent }
            if best.contains(usage) { return palette.accent.opacity(0.28) }
            return Color.secondary.opacity(0.12)
        }
    }
}

/// Live keyboard picture used by the key sweep.
private struct SweepBoard: View {
    @Environment(\.palette) private var palette
    let seen: Set<UInt32>
    let stuck: Set<UInt32>
    let held: Set<UInt32>

    var body: some View {
        KeyGrid { usage in
            if stuck.contains(usage) { return palette.incorrect }
            if held.contains(usage) { return palette.accent }
            if seen.contains(usage) { return palette.good.opacity(0.55) }
            return Color.secondary.opacity(0.12)
        }
    }
}

/// Shared keyboard silhouette. Both diagnostics boards and the analytics heatmap draw
/// the same ANSI geometry; only the fill rule differs.
struct KeyGrid: View {
    let fill: (UInt32) -> Color

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / KeyboardLayout.widthUnits
            ZStack(alignment: .topLeading) {
                ForEach(KeyboardLayout.ansi) { cap in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(fill(cap.usage))
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(.primary.opacity(0.10)))
                        .overlay {
                            Text(cap.label)
                                .font(.system(size: min(10, unit * 0.26), weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.5).padding(1)
                        }
                        .frame(width: cap.w * unit - 3, height: unit - 3)
                        .offset(x: cap.x * unit, y: cap.y * unit)
                }
            }
        }
        .aspectRatio(KeyboardLayout.widthUnits / KeyboardLayout.heightUnits, contentMode: .fit)
        .frame(maxHeight: 250)
    }
}
