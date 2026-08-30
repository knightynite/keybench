import SwiftUI
import Charts

public struct HistoryView: View {
    let app: AppState
    @State private var results: [StoredResult] = []
    @State private var filter: Int64?

    public init(app: AppState) { self.app = app }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            if results.isEmpty {
                ContentUnavailableView("No tests yet", systemImage: "clock",
                                       description: Text("Finished tests appear here."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        trendChart
                        table
                    }
                    .padding(24)
                }
            }
        }
        .onAppear(perform: reload)
        .onChange(of: filter) { _, _ in reload() }
    }

    private var toolbar: some View {
        HStack {
            Picker("Keyboard", selection: $filter) {
                Text("All keyboards").tag(Int64?.none)
                ForEach(app.profiles) { Text($0.name).tag(Int64?($0.id)) }
            }
            .frame(width: 240)
            Spacer()
            Text("\(results.count) tests").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    /// Each keyboard gets its own line, which is the whole reason for the app: a single
    /// pooled trend line hides the difference between boards inside the practice effect.
    private var trendChart: some View {
        Chart {
            ForEach(results.reversed(), id: \.sessionID) { r in
                PointMark(x: .value("When", r.startedAt), y: .value("wpm", r.wpmNet))
                    .foregroundStyle(by: .value("Keyboard", app.profileName(r.profileID)))
                    .symbolSize(28)
                    .opacity(0.65)
            }
            ForEach(results.reversed(), id: \.sessionID) { r in
                LineMark(x: .value("When", r.startedAt), y: .value("wpm", r.wpmNet))
                    .foregroundStyle(by: .value("Keyboard", app.profileName(r.profileID)))
                    .interpolationMethod(.catmullRom)
                    .opacity(0.5)
            }
        }
        .chartYAxisLabel("net wpm")
        .frame(height: 220)
    }

    private var table: some View {
        Table(results) {
            TableColumn("When") { r in
                Text(r.startedAt, format: .dateTime.month().day().hour().minute())
                    .font(Theme.monoSmall)
            }
            TableColumn("Keyboard") { r in Text(app.profileName(r.profileID)) }
            TableColumn("Mode") { r in Text(r.mode.displayName).font(Theme.monoSmall) }
            TableColumn("wpm") { r in
                Text(String(Int(r.wpmNet.rounded()))).font(Theme.monoSmall).bold()
            }
            TableColumn("raw") { r in
                Text(String(Int(r.wpmRaw.rounded()))).font(Theme.monoSmall)
            }
            TableColumn("acc") { r in
                Text(String(format: "%.0f%%", r.accuracy)).font(Theme.monoSmall)
            }
            TableColumn("cons") { r in
                Text(String(format: "%.0f%%", r.consistency)).font(Theme.monoSmall)
            }
            TableColumn("errors") { r in Text("\(r.errors)").font(Theme.monoSmall) }
        }
        .frame(minHeight: 320)
    }

    private func reload() {
        results = (try? app.store.recentResults(profileID: filter)) ?? []
    }
}
