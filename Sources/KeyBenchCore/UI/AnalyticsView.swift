import SwiftUI

public struct AnalyticsView: View {
    @Environment(\.palette) private var palette
    let app: AppState
    @State private var profileID: Int64?
    @State private var keys: [KeyStat] = []
    @State private var bigrams: [BigramStat] = []
    @State private var heatMode: HeatMode = .latency

    enum HeatMode: String, CaseIterable, Identifiable {
        case latency = "Speed"
        case errors = "Errors"
        var id: String { rawValue }
    }

    public init(app: AppState) { self.app = app }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            if keys.isEmpty {
                ContentUnavailableView("Not enough data yet", systemImage: "chart.bar.xaxis",
                                       description: Text("Run a few tests on this keyboard."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        Heatmap(keys: keys, mode: heatMode)
                        fingerLoad
                        bigramTable
                    }
                    .padding(24)
                }
            }
        }
        .onAppear { if profileID == nil { profileID = app.capture.activeProfileID ?? app.profiles.first?.id }; reload() }
        .onChange(of: profileID) { _, _ in reload() }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            Picker("Keyboard", selection: $profileID) {
                ForEach(app.profiles) { Text($0.name).tag(Int64?($0.id)) }
            }
            .frame(width: 240)
            Picker("", selection: $heatMode) {
                ForEach(HeatMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 160)
            Spacer()
            let alt = Analytics.handAlternationRate(bigrams)
            let same = Analytics.sameFingerRate(bigrams)
            Text(String(format: "hand alternation %.0f%%  ·  same finger %.0f%%", alt * 100, same * 100))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    private var fingerLoad: some View {
        let loads = Analytics.fingerLoad(keys)
        let maxPresses = max(1, loads.map(\.presses).max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Finger load").font(.headline)
            ForEach(loads) { l in
                HStack(spacing: 10) {
                    Text(l.finger.displayName).font(.caption)
                        .frame(width: 76, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(palette.accent.opacity(0.75))
                            .frame(width: geo.size.width * Double(l.presses) / Double(maxPresses))
                    }
                    .frame(height: 12)
                    Text("\(l.presses)").font(Theme.monoSmall).frame(width: 56, alignment: .trailing)
                    Text(String(format: "%.0f ms", l.meanIKIMS))
                        .font(Theme.monoSmall).foregroundStyle(.secondary)
                        .frame(width: 62, alignment: .trailing)
                    Text(String(format: "%.1f%%", l.errorRate * 100))
                        .font(Theme.monoSmall)
                        .foregroundStyle(l.errorRate > 0.04 ? palette.incorrect : .secondary)
                        .frame(width: 52, alignment: .trailing)
                }
            }
        }
    }

    private var bigramTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Slowest key pairs").font(.headline)
            Text("Where a keyboard difference shows up first. Same-finger pairs are marked; those are the ones worth drilling.")
                .font(.caption).foregroundStyle(.secondary)
            Table(Array(bigrams.prefix(40))) {
                TableColumn("Pair") { b in
                    HStack(spacing: 5) {
                        Text(b.label).font(Theme.monoSmall).bold()
                        if b.isSameFinger {
                            Text("SF").font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 3).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 3).fill(.orange.opacity(0.3)))
                        }
                    }
                }
                TableColumn("Mean") { b in
                    Text(String(format: "%.0f ms", b.meanMS)).font(Theme.monoSmall)
                }
                TableColumn("SD") { b in
                    Text(String(format: "%.0f", b.sdMS)).font(Theme.monoSmall).foregroundStyle(.secondary)
                }
                TableColumn("n") { b in Text("\(b.n)").font(Theme.monoSmall) }
                TableColumn("Errors") { b in
                    Text(String(format: "%.1f%%", b.errorRate * 100))
                        .font(Theme.monoSmall)
                        .foregroundStyle(b.errorRate > 0.05 ? palette.incorrect : .secondary)
                }
            }
            .frame(minHeight: 320)
        }
    }

    private func reload() {
        guard let id = profileID else { keys = []; bigrams = []; return }
        keys = (try? Analytics.keyStats(store: app.store, profileID: id)) ?? []
        bigrams = (try? Analytics.bigramStats(store: app.store, profileID: id)) ?? []
    }
}

/// Physical keyboard drawn to scale, coloured by speed or error rate.
struct Heatmap: View {
    @Environment(\.palette) private var palette
    let keys: [KeyStat]
    let mode: AnalyticsView.HeatMode

    var body: some View {
        let byUsage = Dictionary(keys.map { ($0.hidUsage, $0) }, uniquingKeysWith: { a, _ in a })
        let latencies = keys.filter { $0.n >= 3 }.map(\.meanIKIMS)
        let lo = latencies.min() ?? 0
        let hi = latencies.max() ?? 1

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Key heatmap").font(.headline)
                Spacer()
                legend(lo: lo, hi: hi)
            }
            GeometryReader { geo in
                let unit = geo.size.width / KeyboardLayout.widthUnits
                ZStack(alignment: .topLeading) {
                    ForEach(KeyboardLayout.ansi) { cap in
                        keyView(cap, byUsage[cap.usage], lo: lo, hi: hi, unit: unit)
                            .frame(width: cap.w * unit - 3, height: unit - 3)
                            .offset(x: cap.x * unit, y: cap.y * unit)
                    }
                }
            }
            .frame(height: 260)
            .aspectRatio(KeyboardLayout.widthUnits / KeyboardLayout.heightUnits, contentMode: .fit)
        }
    }

    @ViewBuilder
    private func keyView(_ cap: KeyCap, _ stat: KeyStat?, lo: Double, hi: Double,
                         unit: CGFloat) -> some View {
        let fill: Color = {
            guard let s = stat, s.n >= 3 else { return Color.secondary.opacity(0.10) }
            switch mode {
            case .latency:
                let t = hi > lo ? (s.meanIKIMS - lo) / (hi - lo) : 0.5
                return palette.latencyColor(t).opacity(0.75)
            case .errors:
                return palette.errorColor(s.errorRate)
            }
        }()
        RoundedRectangle(cornerRadius: 4)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.10)))
            .overlay {
                VStack(spacing: 0) {
                    Text(cap.label)
                        .font(.system(size: min(11, unit * 0.28), weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let s = stat, s.n >= 3, unit > 30 {
                        Text(mode == .latency
                             ? String(format: "%.0f", s.meanIKIMS)
                             : String(format: "%.0f%%", s.errorRate * 100))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(2)
            }
            .help(stat.map {
                String(format: "%@  n=%d  %.0f ms  %.1f%% errors",
                       cap.label, $0.n, $0.meanIKIMS, $0.errorRate * 100)
            } ?? "\(cap.label)  no data")
    }

    private func legend(lo: Double, hi: Double) -> some View {
        HStack(spacing: 6) {
            if mode == .latency {
                Text(String(format: "%.0f ms", lo)).font(.caption2).foregroundStyle(.secondary)
                LinearGradient(colors: (0...10).map { palette.latencyColor(Double($0) / 10) },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 90, height: 8).clipShape(Capsule())
                Text(String(format: "%.0f ms", hi)).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("0%").font(.caption2).foregroundStyle(.secondary)
                LinearGradient(colors: [palette.errorColor(0), palette.errorColor(0.25)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 90, height: 8).clipShape(Capsule())
                Text("25%").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
