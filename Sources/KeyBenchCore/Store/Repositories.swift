import Foundation

/// Typed accessors over the SQLite store.
public final class Store {
    public let db: Database

    public init(db: Database) { self.db = db }

    public convenience init(path: String? = nil) throws {
        let p = try path ?? Database.defaultPath()
        let db = try Database(path: p)
        try Schema.migrate(db)
        self.init(db: db)
    }

    // MARK: - Devices

    /// Records a device sighting. Idempotent: re-seeing a known keyboard only advances
    /// `last_seen` and refreshes the name, which can change when a board's firmware
    /// is updated or it is renamed over Bluetooth.
    @discardableResult
    public func upsertDevice(_ d: KeyboardDevice, at now: Date = Date()) throws -> Bool {
        let existed = try db.queryOne("SELECT 1 FROM device WHERE id = ?",
                                      [.text(d.id)]) { _ in true } ?? false
        if existed {
            try db.run("""
                UPDATE device SET last_seen = ?, product_name = ?, manufacturer = ?,
                                  transport = ?, identity_basis = ?
                WHERE id = ?
                """, [.double(now.timeIntervalSince1970), .text(d.productName),
                      .init(d.manufacturer, Database.Value.text), .text(d.transport.rawValue),
                      .text(d.identityBasis.rawValue), .text(d.id)])
        } else {
            try db.run("""
                INSERT INTO device (id, vendor_id, product_id, serial, product_name,
                                    manufacturer, transport, identity_basis, first_seen, last_seen)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [.text(d.id), .init(d.vendorID), .init(d.productID),
                      .init(d.serial, Database.Value.text), .text(d.productName),
                      .init(d.manufacturer, Database.Value.text), .text(d.transport.rawValue),
                      .text(d.identityBasis.rawValue),
                      .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970)])
        }
        return !existed
    }

    public func profileID(forDevice deviceID: String) throws -> Int64? {
        try db.queryOne("SELECT profile_id FROM device_profile WHERE device_id = ? LIMIT 1",
                        [.text(deviceID)]) { $0.int(0) }
    }

    public func linkDevice(_ deviceID: String, toProfile profileID: Int64) throws {
        try db.run("""
            INSERT OR IGNORE INTO device_profile (device_id, profile_id) VALUES (?, ?)
            """, [.text(deviceID), .init(profileID)])
    }

    public func unlinkDevice(_ deviceID: String, fromProfile profileID: Int64) throws {
        try db.run("DELETE FROM device_profile WHERE device_id = ? AND profile_id = ?",
                   [.text(deviceID), .init(profileID)])
    }

    public func devices(forProfile profileID: Int64) throws -> [String] {
        try db.query("SELECT device_id FROM device_profile WHERE profile_id = ?",
                     [.init(profileID)]) { $0.text(0) }
    }

    /// Resolves a sighted device to a profile, creating one on first sight.
    ///
    /// Auto-creation is the behaviour that makes the app usable without setup: plug in
    /// a keyboard, type, and the results land somewhere sensible. The name and specs
    /// can be edited afterwards.
    @discardableResult
    public func resolveProfile(for device: KeyboardDevice) throws -> Int64 {
        try upsertDevice(device)
        if let existing = try profileID(forDevice: device.id) { return existing }
        let id = try createProfile(Profile(name: device.displayName))
        try linkDevice(device.id, toProfile: id)
        return id
    }

    // MARK: - Profiles

    @discardableResult
    public func createProfile(_ p: Profile) throws -> Int64 {
        try db.run("""
            INSERT INTO profile (name, switch_type, spring_g, keycap, layout, actuation_mm,
                                 firmware, mounting, lube, notes, photo_path, retired, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(p.name), .init(p.switchType, Database.Value.text),
                  .init(p.springG, Database.Value.double), .init(p.keycap, Database.Value.text),
                  .text(p.layout), .init(p.actuationMM, Database.Value.double),
                  .init(p.firmware, Database.Value.text), .init(p.mounting, Database.Value.text),
                  .init(p.lube, Database.Value.text), .init(p.notes, Database.Value.text),
                  .init(p.photoPath, Database.Value.text), .init(p.retired),
                  .double(p.createdAt.timeIntervalSince1970)])
    }

    public func updateProfile(_ p: Profile) throws {
        try db.run("""
            UPDATE profile SET name = ?, switch_type = ?, spring_g = ?, keycap = ?, layout = ?,
                               actuation_mm = ?, firmware = ?, mounting = ?, lube = ?,
                               notes = ?, photo_path = ?, retired = ?
            WHERE id = ?
            """, [.text(p.name), .init(p.switchType, Database.Value.text),
                  .init(p.springG, Database.Value.double), .init(p.keycap, Database.Value.text),
                  .text(p.layout), .init(p.actuationMM, Database.Value.double),
                  .init(p.firmware, Database.Value.text), .init(p.mounting, Database.Value.text),
                  .init(p.lube, Database.Value.text), .init(p.notes, Database.Value.text),
                  .init(p.photoPath, Database.Value.text), .init(p.retired), .init(p.id)])
    }

    private static let profileColumns = """
        id, name, switch_type, spring_g, keycap, layout, actuation_mm, firmware,
        mounting, lube, notes, photo_path, retired, created_at
        """

    private func mapProfile(_ r: Database.Row) -> Profile {
        Profile(id: r.int(0), name: r.text(1), switchType: r.textOpt(2), springG: r.doubleOpt(3),
                keycap: r.textOpt(4), layout: r.text(5), actuationMM: r.doubleOpt(6),
                firmware: r.textOpt(7), mounting: r.textOpt(8), lube: r.textOpt(9),
                notes: r.textOpt(10), photoPath: r.textOpt(11), retired: r.bool(12),
                createdAt: r.date(13))
    }

    public func profiles(includeRetired: Bool = false) throws -> [Profile] {
        let filter = includeRetired ? "" : "WHERE retired = 0"
        return try db.query(
            "SELECT \(Store.profileColumns) FROM profile \(filter) ORDER BY name COLLATE NOCASE",
            [], mapProfile)
    }

    public func profile(id: Int64) throws -> Profile? {
        try db.queryOne("SELECT \(Store.profileColumns) FROM profile WHERE id = ?",
                        [.init(id)], mapProfile)
    }

    /// Folds `source` into `target`: all sessions, links and stats move over, then the
    /// source profile is deleted. This is the fix for one keyboard that got two profiles
    /// because it was plugged into a different USB port.
    public func mergeProfile(_ source: Int64, into target: Int64) throws {
        guard source != target else { return }
        _ = try db.transaction {
            try db.run("UPDATE session SET profile_id = ? WHERE profile_id = ?",
                       [.init(target), .init(source)])
            try db.run("UPDATE OR IGNORE device_profile SET profile_id = ? WHERE profile_id = ?",
                       [.init(target), .init(source)])
            try db.run("UPDATE chatter_event SET profile_id = ? WHERE profile_id = ?",
                       [.init(target), .init(source)])
            try db.run("UPDATE diag_run SET profile_id = ? WHERE profile_id = ?",
                       [.init(target), .init(source)])
            // Aggregates are additive, so they are summed rather than reassigned.
            try db.run("""
                INSERT INTO key_stat (profile_id, source, hid_usage, n, sum_iki_ms, sum_iki_sq,
                                      sum_dwell_ms, n_dwell, errors)
                SELECT ?, source, hid_usage, n, sum_iki_ms, sum_iki_sq, sum_dwell_ms, n_dwell, errors
                FROM key_stat WHERE profile_id = ?
                ON CONFLICT(profile_id, source, hid_usage) DO UPDATE SET
                    n = n + excluded.n, sum_iki_ms = sum_iki_ms + excluded.sum_iki_ms,
                    sum_iki_sq = sum_iki_sq + excluded.sum_iki_sq,
                    sum_dwell_ms = sum_dwell_ms + excluded.sum_dwell_ms,
                    n_dwell = n_dwell + excluded.n_dwell, errors = errors + excluded.errors
                """, [.init(target), .init(source)])
            try db.run("""
                INSERT INTO bigram_stat (profile_id, source, k1, k2, n, sum_ms, sum_sq, errors)
                SELECT ?, source, k1, k2, n, sum_ms, sum_sq, errors
                FROM bigram_stat WHERE profile_id = ?
                ON CONFLICT(profile_id, source, k1, k2) DO UPDATE SET
                    n = n + excluded.n, sum_ms = sum_ms + excluded.sum_ms,
                    sum_sq = sum_sq + excluded.sum_sq, errors = errors + excluded.errors
                """, [.init(target), .init(source)])
            try db.run("DELETE FROM profile WHERE id = ?", [.init(source)])
        }
    }

    // MARK: - Sessions

    @discardableResult
    public func createSession(profileID: Int64?, deviceID: String?, config: TestConfig,
                              promptText: String, experimentID: Int64? = nil,
                              blockID: Int64? = nil, isWarmup: Bool = false,
                              startedAt: Date = Date()) throws -> Int64 {
        try db.run("""
            INSERT INTO session (profile_id, device_id, started_at, mode, target, corpus,
                                 text_seed, prompt_text, experiment_id, block_id, is_warmup)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.init(profileID, Database.Value.init), .init(deviceID, Database.Value.text),
                  .double(startedAt.timeIntervalSince1970),
                  .text(config.mode.storageKey), .text(config.mode.targetKey),
                  .text(config.corpus.storageKey), .init(config.seed), .text(promptText),
                  .init(experimentID, Database.Value.init),
                  .init(blockID, Database.Value.init), .init(isWarmup)])
    }

    /// Writes the result and every keystroke in one transaction. A 120s test produces
    /// well over a thousand rows, which is a thousand fsyncs if committed individually.
    public func finish(sessionID: Int64, result: TestResult, keystrokes: [Keystroke],
                       endedAt: Date = Date()) throws {
        _ = try db.transaction {
            try db.run("UPDATE session SET completed = 1, ended_at = ? WHERE id = ?",
                       [.double(endedAt.timeIntervalSince1970), .init(sessionID)])

            let series = (try? JSONEncoder().encode(result.series)) ?? Data()
            try db.run("""
                INSERT OR REPLACE INTO result
                    (session_id, wpm_net, wpm_raw, cpm, accuracy, consistency, duration_s,
                     errors, corrections, chars_correct, chars_incorrect, chars_extra,
                     chars_missed, first_key_ms, wpm_series)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [.init(sessionID), .double(result.wpmNet), .double(result.wpmRaw),
                      .double(result.cpm), .double(result.accuracy), .double(result.consistency),
                      .double(result.durationS), .init(result.errors), .init(result.corrections),
                      .init(result.breakdown.correct), .init(result.breakdown.incorrect),
                      .init(result.breakdown.extra), .init(result.breakdown.missed),
                      .init(result.firstKeyMS, Database.Value.double), .blob(series)])

            for k in keystrokes {
                try db.run("""
                    INSERT OR REPLACE INTO keystroke
                        (session_id, seq, hid_usage, expected_char, typed_char, correct,
                         is_correction, t_down_ns, t_up_ns, word_index)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.init(sessionID), .init(k.seq),
                          .init(k.hidUsage, Database.Value.init),
                          .init(k.expected.map(String.init), Database.Value.text),
                          .init(k.typed.map(String.init), Database.Value.text),
                          .init(k.correct), .init(k.isCorrection),
                          .init(k.timestampNS),
                          .init(k.dwellNS.map { k.timestampNS &+ $0 }, Database.Value.init),
                          .init(k.wordIndex)])
            }
        }
    }

    /// Drops the derived per-key and per-gram aggregates.
    ///
    /// These are recomputed from tests going forward. Sessions, results and raw
    /// keystrokes are untouched, so nothing measured is lost.
    public func resetAnalyticsAggregates(sources: [StatSource] = StatSource.allCases) throws {
        let list = sources.map { "'\($0.rawValue)'" }.joined(separator: ",")
        _ = try db.transaction {
            try db.run("DELETE FROM key_stat WHERE source IN (\(list))")
            try db.run("DELETE FROM bigram_stat WHERE source IN (\(list))")
        }
    }

    /// Results where both keyboards typed the same generated text.
    ///
    /// Matching on `text_seed` is what makes the comparison paired. Sessions are also
    /// given a global chronological index so the practice trend can be removed.
    public func pairedResults(profileA: Int64, profileB: Int64) throws -> [PairedSample] {
        var order: [Int64: Int] = [:]
        for (i, id) in try db.query(
            "SELECT id FROM session WHERE completed = 1 ORDER BY started_at", [], { $0.int(0) }
        ).enumerated() { order[id] = i }

        return try db.query("""
            SELECT sa.id, sb.id, ra.wpm_net, rb.wpm_net
            FROM session sa
            JOIN result  ra ON ra.session_id = sa.id
            JOIN session sb ON sb.text_seed = sa.text_seed AND sb.profile_id = ?
            JOIN result  rb ON rb.session_id = sb.id
            WHERE sa.profile_id = ? AND sa.completed = 1 AND sb.completed = 1
              AND sa.is_warmup = 0 AND sb.is_warmup = 0
              AND sa.mode = sb.mode AND sa.target = sb.target
            GROUP BY sa.text_seed
            """, [.init(profileB), .init(profileA)]) { r in
            PairedSample(a: r.double(2), b: r.double(3),
                         indexA: order[r.int(0)] ?? 0, indexB: order[r.int(1)] ?? 0)
        }
    }

    /// Plain per-keyboard averages. Shown alongside a paired verdict as context, never
    /// as the verdict itself: unpaired averages cannot separate the keyboard from the
    /// text it happened to be given or from when it was used.
    public func summaryStats(profileID: Int64) throws -> (n: Int, wpm: Double, accuracy: Double)? {
        try db.queryOne("""
            SELECT COUNT(*), AVG(r.wpm_net), AVG(r.accuracy)
            FROM result r JOIN session s ON s.id = r.session_id
            WHERE s.profile_id = ? AND s.completed = 1 AND s.is_warmup = 0
            """, [.init(profileID)]) { r in
            (Int(r.int(0)), r.double(1), r.double(2))
        }.flatMap { $0.n > 0 ? $0 : nil }
    }

    // MARK: - Settings

    public func setting(_ key: String) throws -> String? {
        try db.queryOne("SELECT value FROM setting WHERE key = ?", [.text(key)]) { $0.text(0) }
    }

    public func setSetting(_ key: String, _ value: String) throws {
        try db.run("INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)",
                   [.text(key), .text(value)])
    }

    // MARK: - History

    public func recentResults(profileID: Int64? = nil, limit: Int = 200) throws -> [StoredResult] {
        let filter = profileID != nil ? "AND s.profile_id = ?" : ""
        let params: [Database.Value] = profileID.map { [.init($0)] } ?? []
        return try db.query("""
            SELECT r.session_id, r.wpm_net, r.wpm_raw, r.accuracy, r.consistency, r.duration_s,
                   r.errors, r.corrections, s.started_at, s.profile_id, s.mode, s.target
            FROM result r JOIN session s ON s.id = r.session_id
            WHERE s.completed = 1 \(filter)
            ORDER BY s.started_at DESC LIMIT \(limit)
            """, params) { r in
            StoredResult(sessionID: r.int(0), wpmNet: r.double(1), wpmRaw: r.double(2),
                         accuracy: r.double(3), consistency: r.double(4), durationS: r.double(5),
                         errors: Int(r.int(6)), corrections: Int(r.int(7)), startedAt: r.date(8),
                         profileID: r.intOpt(9),
                         mode: TestMode.parse(mode: r.text(10), target: r.text(11)))
        }
    }

    /// Best net WPM per mode for one keyboard.
    public func personalBests(profileID: Int64) throws -> [(mode: TestMode, wpm: Double, at: Date)] {
        try db.query("""
            SELECT s.mode, s.target, MAX(r.wpm_net) AS best, s.started_at
            FROM result r JOIN session s ON s.id = r.session_id
            WHERE s.profile_id = ? AND s.completed = 1 AND s.is_warmup = 0
            GROUP BY s.mode, s.target
            ORDER BY best DESC
            """, [.init(profileID)]) {
            (TestMode.parse(mode: $0.text(0), target: $0.text(1)), $0.double(2), $0.date(3))
        }
    }
}
