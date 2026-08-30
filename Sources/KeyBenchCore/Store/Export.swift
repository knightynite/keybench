import Foundation

/// Exports measured data as plain files.
///
/// Everything the app records is yours and lives in one local SQLite file. These give
/// you the same data in formats other tools read, so a keyboard comparison can be taken
/// somewhere else rather than being trapped in the app.
public enum Export {

    public static func resultsCSV(store: Store) throws -> String {
        var out = "started_at,keyboard,switch,mode,target,corpus,wpm_net,wpm_raw,accuracy,consistency,duration_s,errors,corrections,is_warmup\n"
        let rows = try store.db.query("""
            SELECT s.started_at, COALESCE(p.name, ''), COALESCE(p.switch_type, ''),
                   s.mode, s.target, s.corpus,
                   r.wpm_net, r.wpm_raw, r.accuracy, r.consistency, r.duration_s,
                   r.errors, r.corrections, s.is_warmup
            FROM result r
            JOIN session s ON s.id = r.session_id
            LEFT JOIN profile p ON p.id = s.profile_id
            WHERE s.completed = 1
            ORDER BY s.started_at
            """, []) { r -> String in
            let date = ISO8601DateFormatter().string(from: r.date(0))
            let fields = [date, csv(r.text(1)), csv(r.text(2)), r.text(3), r.text(4), r.text(5),
                          fmt(r.double(6)), fmt(r.double(7)), fmt(r.double(8)), fmt(r.double(9)),
                          fmt(r.double(10)), String(r.int(11)), String(r.int(12)), String(r.int(13))]
            return fields.joined(separator: ",")
        }
        out += rows.joined(separator: "\n")
        return out + "\n"
    }

    public static func keyStatsCSV(store: Store, profileID: Int64) throws -> String {
        var out = "key,presses,mean_interval_ms,sd_ms,mean_dwell_ms,errors,error_rate\n"
        for k in try Analytics.keyStats(store: store, profileID: profileID) {
            out += [csv(k.label), String(k.n), fmt(k.meanIKIMS), fmt(k.sdIKIMS),
                    k.meanDwellMS.map(fmt) ?? "", String(k.errors), fmt(k.errorRate * 100)]
                .joined(separator: ",") + "\n"
        }
        return out
    }

    public static func bigramsCSV(store: Store, profileID: Int64) throws -> String {
        var out = "pair,n,mean_ms,sd_ms,errors,error_rate,same_finger,hand_alternation\n"
        for b in try Analytics.bigramStats(store: store, profileID: profileID) {
            out += [csv(b.label), String(b.n), fmt(b.meanMS), fmt(b.sdMS), String(b.errors),
                    fmt(b.errorRate * 100), b.isSameFinger ? "1" : "0",
                    b.isHandAlternation ? "1" : "0"].joined(separator: ",") + "\n"
        }
        return out
    }

    /// Writes every export into a dated folder and returns it.
    public static func writeAll(store: Store, to directory: URL) throws -> URL {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmm"
        let folder = directory.appendingPathComponent("KeyBench-export-\(stamp.string(from: Date()))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        try resultsCSV(store: store)
            .write(to: folder.appendingPathComponent("results.csv"), atomically: true, encoding: .utf8)
        for profile in try store.profiles(includeRetired: true) {
            let safe = profile.name.replacingOccurrences(of: "/", with: "-")
            try keyStatsCSV(store: store, profileID: profile.id)
                .write(to: folder.appendingPathComponent("keys-\(safe).csv"),
                       atomically: true, encoding: .utf8)
            try bigramsCSV(store: store, profileID: profile.id)
                .write(to: folder.appendingPathComponent("pairs-\(safe).csv"),
                       atomically: true, encoding: .utf8)
        }
        return folder
    }

    private static func fmt(_ v: Double) -> String { String(format: "%.3f", v) }

    /// Quotes a field only when it needs it, and doubles embedded quotes per RFC 4180.
    private static func csv(_ s: String) -> String {
        guard s.contains(",") || s.contains("\"") || s.contains("\n") else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
