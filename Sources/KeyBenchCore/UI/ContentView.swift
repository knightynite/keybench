import SwiftUI

public struct ContentView: View {
    @Environment(\.palette) private var palette
    @Bindable var app: AppState

    public init(app: AppState) { self.app = app }

    public var body: some View {
        NavigationSplitView {
            List(selection: $app.section) {
                ForEach(AppSection.allCases) { s in
                    Label(s.rawValue, systemImage: s.symbol).tag(s)
                }
            }
            // Pinned, not a range. With a flexible width, selecting a section whose
            // detail demands more room (Keyboards, whose grouped Form has a large
            // intrinsic minimum) squeezes the sidebar and shifts the whole window's
            // contents left. A fixed nav column cannot be squeezed.
            .navigationSplitViewColumnWidth(190)
            .safeAreaInset(edge: .bottom) { captureStatus }
        } detail: {
            switch app.section {
            case .test: TestView(app: app)
            case .history: HistoryView(app: app)
            case .analytics: AnalyticsView(app: app)
            case .diagnostics: DiagnosticsView(app: app)
            case .compare: CompareView(app: app)
            case .keyboards: KeyboardsView(app: app)
            case .settings: SettingsView(app: app)
            }
        }
        .frame(minWidth: 1020, minHeight: 640)
        .environment(\.palette, app.palette)
        .preferredColorScheme(app.palette.isDark ? .dark : .light)
        .tint(app.palette.accent)
        // Deliberately not `.onAppear`. Starting capture there runs IOHIDManagerOpen,
        // its TCC check, and the device-to-profile database writes synchronously inside
        // the window's first layout pass, which leaves the sidebar list unrendered.
        .task { app.start() }
    }

    /// Always-visible capture state. The user should never have to guess whether the
    /// app is reading the keyboard.
    private var captureStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Circle()
                    .fill(app.capture.status.isRunning ? palette.good : Color.orange)
                    .frame(width: 7, height: 7)
                Text(app.capture.status.label)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            if app.background.isEnabled {
                HStack(spacing: 7) {
                    Image(systemName: app.background.state.symbol)
                        .font(.system(size: 8))
                        .foregroundStyle(app.background.state.isRecording ? palette.incorrect : .secondary)
                    Text(app.background.state.label)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

struct SettingsView: View {
    @Environment(\.palette) private var palette
    let app: AppState
    @State private var dbPath = ""
    @State private var resetNote: String?

    private func exportData() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Export here"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            let folder = try Export.writeAll(store: app.store, to: target)
            resetNote = "Exported to \(folder.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            resetNote = "Export failed: \(error)"
        }
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(get: { app.palette.id },
                                                   set: { app.palette = Palettes.named($0) })) {
                    ForEach(Palettes.all) { Text($0.name).tag($0.id) }
                }
                HStack(spacing: 6) {
                    ForEach(Palettes.all) { p in
                        Button {
                            app.palette = p
                        } label: {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(p.background)
                                .frame(width: 44, height: 30)
                                .overlay(alignment: .bottomLeading) {
                                    HStack(spacing: 2) {
                                        Circle().fill(p.accent).frame(width: 6, height: 6)
                                        Circle().fill(p.correct).frame(width: 6, height: 6)
                                        Circle().fill(p.incorrect).frame(width: 6, height: 6)
                                    }
                                    .padding(4)
                                }
                                .overlay(RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(app.palette.id == p.id ? p.accent : .secondary.opacity(0.3),
                                                  lineWidth: app.palette.id == p.id ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(p.name)
                    }
                }
            }
            Section("Capture") {
                LabeledContent("Input Monitoring",
                               value: InputMonitoringPermission.check().rawValue)
                LabeledContent("Status", value: app.capture.status.label)
                LabeledContent("Keyboards detected", value: "\(app.capture.devices.count)")
                Button("Open Input Monitoring settings") {
                    NSWorkspace.shared.open(InputMonitoringPermission.settingsURL)
                }
            }
            Section("Background typing") {
                Toggle("Measure everyday typing", isOn: Binding(
                    get: { app.background.isEnabled },
                    set: { app.background.setEnabled($0) }))
                Text("""
                    Records aggregate statistics from typing outside of tests: per-key counts, \
                    timing, and correction rate. It never stores what you type, only counters. \
                    Capture stops entirely whenever macOS signals a password field, whenever an \
                    excluded app is in front, and whenever this switch is off.
                    """)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if app.background.isEnabled {
                    LabeledContent("Status", value: app.background.state.label)
                    LabeledContent("Recorded presses", value: "\(app.background.recordedPresses())")
                    LabeledContent("Times paused", value: "\(app.background.suspendedCount)")
                    Toggle("Letters only", isOn: Binding(
                        get: { app.background.lettersOnly },
                        set: { app.background.lettersOnly = $0 }))
                        .help("Drops digits and symbols from aggregation. A long-run per-key table is a statistical footprint of your typing even without sequences; this reduces what it can reveal.")
                    Text("Excluded: " + app.background.excludedBundleIDs.sorted()
                            .map { $0.components(separatedBy: ".").last ?? $0 }
                            .joined(separator: ", "))
                        .font(.caption2).foregroundStyle(.tertiary)
                    Button("Delete background data", role: .destructive) {
                        try? app.background.purge()
                        resetNote = "Background data deleted. Test results kept."
                    }
                }
            }
            Section("Data") {
                Button("Export CSV...") { exportData() }
                    .help("Writes results, per-key statistics and key-pair statistics as CSV.")
                Button("Reset analytics aggregates") {
                    try? app.store.resetAnalyticsAggregates()
                    resetNote = "Cleared. The heatmap and key-pair table rebuild from new tests."
                }
                .help("Clears the derived per-key and per-pair statistics. Tests, results and raw keystrokes are kept.")
                if let resetNote {
                    Text(resetNote).font(.caption).foregroundStyle(palette.good)
                }
                LabeledContent("Database") {
                    Text(dbPath).font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(dbPath, inFileViewerRootedAtPath: "")
                }
            }
            Section("About") {
                Text("""
                    KeyBench measures typing dynamics, not electrical input latency. \
                    Millisecond figures here are intervals between keystrokes, not the \
                    lag between pressing a switch and seeing a character. Measuring that \
                    needs a high-speed camera or a hardware jig.
                    """)
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { dbPath = app.store.db.path }
    }
}
