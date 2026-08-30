import SwiftUI
import Charts

struct CompareView: View {
    @Environment(\.palette) private var palette
    @Bindable var app: AppState

    @State private var profileA: Int64?
    @State private var profileB: Int64?
    @State private var samples: [PairedSample] = []
    @State private var summaryA: (n: Int, wpm: Double, accuracy: Double)?
    @State private var summaryB: (n: Int, wpm: Double, accuracy: Double)?
    @State private var detrend = true
    @State private var plannedPairs = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picker
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if app.experiment != nil {
                        experimentProgress
                    }
                    verdictSection
                    if !samples.isEmpty { differenceChart }
                    contextSection
                    if app.experiment == nil { experimentSetup }
                }
                .padding(24)
                .frame(maxWidth: 900, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: initialSelection)
        .onChange(of: profileA) { _, _ in reload() }
        .onChange(of: profileB) { _, _ in reload() }
        .onChange(of: detrend) { _, _ in reload() }
    }

    private var picker: some View {
        HStack(spacing: 12) {
            Picker("", selection: $profileA) {
                Text("Keyboard A").tag(Int64?.none)
                ForEach(app.profiles) { Text($0.name).tag(Int64?($0.id)) }
            }.labelsHidden().frame(width: 220)
            Text("vs").foregroundStyle(.secondary)
            Picker("", selection: $profileB) {
                Text("Keyboard B").tag(Int64?.none)
                ForEach(app.profiles) { Text($0.name).tag(Int64?($0.id)) }
            }.labelsHidden().frame(width: 220)
            Toggle("Remove practice trend", isOn: $detrend)
                .toggleStyle(.checkbox)
                .help("Typing speed rises with practice regardless of hardware. This fits that trend across all sessions and compares the residuals, so a keyboard used mostly recently is not credited for the improvement.")
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    // MARK: - Verdict

    @ViewBuilder
    private var verdictSection: some View {
        if profileA == nil || profileB == nil || profileA == profileB {
            ContentUnavailableView("Pick two keyboards", systemImage: "arrow.left.arrow.right",
                                   description: Text("Choose two different keyboards to compare."))
        } else if let comparison = Stats.pairedBootstrap(detrend ? Stats.detrend(samples) : samples) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 28) {
                    StatTile(value: String(format: "%+.1f", comparison.meanDifference),
                             label: "wpm difference",
                             tint: comparison.isConclusive ? palette.accent : .secondary,
                             detail: "\(nameOf(profileA)) minus \(nameOf(profileB))")
                    StatTile(value: String(format: "%+.1f to %+.1f",
                                           comparison.ciLow, comparison.ciHigh),
                             label: "95% interval")
                    StatTile(value: "\(comparison.pairs)", label: "paired blocks")
                }
                Text(Stats.verdict(comparison, nameA: nameOf(profileA), nameB: nameOf(profileB)))
                    .font(.callout)
                    .foregroundStyle(comparison.isConclusive ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("No paired data yet", systemImage: "questionmark.circle")
                    .font(.title3.weight(.medium))
                Text("""
                    A trustworthy comparison needs both keyboards to have typed the same text. \
                    Averaging whatever each board happened to be given cannot separate the \
                    keyboard from the difficulty of its passages or from when it was used.

                    Start a guided comparison below and the app will schedule matched blocks \
                    for you.
                    """)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var differenceChart: some View {
        let data = (detrend ? Stats.detrend(samples) : samples)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Per-block difference").font(.headline)
            Chart(Array(data.enumerated()), id: \.offset) { index, s in
                BarMark(x: .value("Block", index + 1), y: .value("wpm", s.difference))
                    .foregroundStyle(s.difference >= 0 ? palette.accent : palette.incorrect)
            }
            .chartYAxisLabel("wpm, A minus B")
            .frame(height: 150)
            Text("Bars above zero are blocks where \(nameOf(profileA)) was faster on identical text.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var contextSection: some View {
        HStack(alignment: .top, spacing: 40) {
            summaryColumn(nameOf(profileA), summaryA)
            summaryColumn(nameOf(profileB), summaryB)
            Spacer()
        }
    }

    private func summaryColumn(_ name: String, _ s: (n: Int, wpm: Double, accuracy: Double)?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.headline)
            if let s {
                Text(String(format: "%.1f wpm average over %d tests", s.wpm, s.n))
                    .font(Theme.monoSmall).foregroundStyle(.secondary)
                Text(String(format: "%.1f%% accuracy", s.accuracy))
                    .font(Theme.monoSmall).foregroundStyle(.secondary)
            } else {
                Text("no completed tests").font(Theme.monoSmall).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Guided experiment

    private var experimentSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Guided comparison").font(.headline)
            Text("""
                Schedules matched blocks and prompts you to swap keyboards. Both boards type \
                identical text, the order alternates so fatigue cannot favour one, and the \
                first test after each swap is discarded as warm-up.
                """)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Stepper("\(plannedPairs) paired blocks", value: $plannedPairs, in: 3...40)
                    .frame(width: 200)
                Text("\(plannedPairs * 4) tests including warm-ups")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Start comparison") {
                    guard let a = profileA, let b = profileB, a != b else { return }
                    app.beginExperiment(profileA: a, profileB: b, pairs: plannedPairs,
                                        mode: app.config.mode, corpus: app.config.corpus)
                }
                .buttonStyle(.borderedProminent)
                .disabled(profileA == nil || profileB == nil || profileA == profileB)
            }
        }
    }

    @ViewBuilder
    private var experimentProgress: some View {
        if let e = app.experiment {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Comparison in progress", systemImage: "arrow.left.arrow.right.circle.fill")
                        .font(.headline).foregroundStyle(palette.accent)
                    Spacer()
                    Button("Stop") { app.cancelExperiment() }
                }
                ProgressView(value: e.progress)
                Text("Block \(min(e.position + 1, e.blocks.count)) of \(e.blocks.count), \(e.completedPairs) paired blocks complete. Run them from the Test tab.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(palette.accent.opacity(0.10)))
        }
    }

    // MARK: - Data

    private func nameOf(_ id: Int64?) -> String { app.profileName(id) }

    private func initialSelection() {
        if profileA == nil { profileA = app.profiles.first?.id }
        if profileB == nil { profileB = app.profiles.dropFirst().first?.id }
        reload()
    }

    private func reload() {
        guard let a = profileA, let b = profileB, a != b else {
            samples = []; summaryA = nil; summaryB = nil; return
        }
        samples = (try? app.store.pairedResults(profileA: a, profileB: b)) ?? []
        summaryA = try? app.store.summaryStats(profileID: a)
        summaryB = try? app.store.summaryStats(profileID: b)
        if let e = app.experiment, e.profileA == a, e.profileB == b, !e.samples.isEmpty {
            samples = e.samples
        }
    }
}
