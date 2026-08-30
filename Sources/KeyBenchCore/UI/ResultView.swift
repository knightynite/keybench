import SwiftUI
import Charts

public struct ResultView: View {
    @Environment(\.palette) private var palette
    let app: AppState
    let result: TestResult

    public init(app: AppState, result: TestResult) {
        self.app = app
        self.result = result
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headline
                if let warning { warningBanner(warning) }
                chart
                secondaryStats
                errorSummary
                actions
            }
            .padding(32)
            .frame(maxWidth: 980)
        }
        .frame(maxWidth: .infinity)
        .captureKeystrokes(
            onInput: { _, _ in },
            onEscape: { app.repeatTest() },
            onTab: { app.nextTest() })
    }

    private var headline: some View {
        HStack(alignment: .top, spacing: 8) {
            StatTile(value: String(Int(result.wpmNet.rounded())), label: "wpm",
                     tint: palette.accent,
                     detail: String(format: "%.0f raw", result.wpmRaw))
            StatTile(value: String(format: "%.0f%%", result.accuracy), label: "accuracy",
                     tint: result.accuracy >= 97 ? palette.good : .primary,
                     detail: "\(result.errors) errors")
            StatTile(value: String(format: "%.0f%%", result.consistency), label: "consistency",
                     detail: "raw wpm variance")
            StatTile(value: String(Int(result.cpm.rounded())), label: "cpm",
                     detail: String(format: "%.0fs", result.durationS))
        }
    }

    private var chart: some View {
        Chart {
            ForEach(result.series, id: \.second) { s in
                LineMark(x: .value("Second", s.second), y: .value("wpm", s.netWPM),
                         series: .value("Series", "net"))
                    .foregroundStyle(palette.accent)
                    .interpolationMethod(.monotone)
            }
            ForEach(result.series, id: \.second) { s in
                LineMark(x: .value("Second", s.second), y: .value("wpm", s.rawWPM),
                         series: .value("Series", "raw"))
                    .foregroundStyle(.secondary.opacity(0.55))
                    .interpolationMethod(.monotone)
            }
            ForEach(result.series.filter { $0.errors > 0 }, id: \.second) { s in
                PointMark(x: .value("Second", s.second), y: .value("wpm", s.rawWPM))
                    .foregroundStyle(palette.incorrect)
                    .symbolSize(40)
            }
        }
        .chartYAxisLabel("wpm")
        .chartXAxisLabel("seconds")
        .frame(height: 190)
        .overlay(alignment: .topTrailing) { chartLegend }
    }

    private var chartLegend: some View {
        HStack(spacing: 12) {
            legendKey(palette.accent, "net (running average)")
            legendKey(.secondary.opacity(0.55), "raw (this second)")
            legendKey(palette.incorrect, "errors")
        }
        .font(.caption2)
        .padding(6)
    }

    private func legendKey(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(c).frame(width: 12, height: 3)
            Text(t).foregroundStyle(.secondary)
        }
    }

    private var secondaryStats: some View {
        HStack(alignment: .top, spacing: 28) {
            breakdownColumn
            Divider().frame(height: 76)
            VStack(alignment: .leading, spacing: 4) {
                labelled("keyboard", keyboardName)
                labelled("corrections", "\(result.corrections)")
                if let f = result.firstKeyMS {
                    labelled("first keypress", String(format: "%.0f ms", f))
                }
                labelled("attributed", String(format: "%.0f%%", app.engine.correlationRate * 100))
            }
            Spacer()
        }
    }

    private var breakdownColumn: some View {
        let b = result.breakdown
        return VStack(alignment: .leading, spacing: 4) {
            labelled("correct", "\(b.correct)")
            labelled("incorrect", "\(b.incorrect)", b.incorrect > 0 ? palette.incorrect : nil)
            labelled("extra", "\(b.extra)")
            labelled("missed", "\(b.missed)")
        }
    }

    private func labelled(_ l: String, _ v: String, _ tint: Color? = nil) -> some View {
        HStack(spacing: 8) {
            Text(l).font(.caption).foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(v).font(Theme.monoSmall).foregroundStyle(tint ?? .primary)
        }
    }

    private var errorSummary: some View {
        let errors = ErrorClassifier.classify(words: app.engine.state.attemptedWords())
        let counts = ErrorClassifier.summary(errors)
        return Group {
            if !errors.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Error types").font(.headline)
                    HStack(spacing: 20) {
                        ForEach(ErrorKind.allCases, id: \.self) { kind in
                            if let n = counts[kind] {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(n)").font(.title3.weight(.medium)).monospacedDigit()
                                    Text(kind.displayName).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                    }
                    let worst = errors.prefix(8).map { e -> String in
                        switch e.kind {
                        case .transposition: return "\(e.expected)→\(e.typed)"
                        case .insertion: return "+\(e.typed)"
                        case .omission: return "-\(e.expected)"
                        case .substitution: return "\(e.expected)→\(e.typed)"
                        }
                    }
                    if !worst.isEmpty {
                        Text(worst.joined(separator: "   "))
                            .font(Theme.monoSmall).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var keyboardName: String {
        if let d = app.engine.correlator.dominantDevice() {
            return app.capture.device(id: d.deviceID)?.displayName ?? d.deviceID
        }
        return "unattributed"
    }

    /// A session split across two keyboards is not comparable data.
    private var warning: String? {
        let mix = app.lastSessionDeviceMix
        if mix.count > 1, let top = mix.first, top.share < 0.95 {
            let parts = mix.map { String(format: "%@ %.0f%%", $0.name, $0.share * 100) }
            return "Two keyboards were used in this test (\(parts.joined(separator: ", "))). It is recorded under the dominant one, but do not use it for comparison."
        }
        if app.engine.correlationRate < 0.9 {
            return String(format: "Only %.0f%% of keystrokes were matched to a physical key. This session is not reliable for per-keyboard comparison.",
                          app.engine.correlationRate * 100)
        }
        return nil
    }

    private func warningBanner(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(.orange.opacity(0.12)))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(app.experiment != nil ? "Next block" : "Next test") { app.nextTest() }.keyboardShortcut(.defaultAction)
            Button("Repeat same text") { app.repeatTest() }
            Spacer()
            Text("tab for next, esc to repeat").font(.caption2).foregroundStyle(.tertiary)
        }
    }
}
