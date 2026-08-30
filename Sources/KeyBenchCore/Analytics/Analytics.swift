import Foundation

public struct KeyStat: Sendable, Identifiable {
    public let hidUsage: UInt32
    public let n: Int
    public let meanIKIMS: Double
    public let sdIKIMS: Double
    public let meanDwellMS: Double?
    public let errors: Int
    public var id: UInt32 { hidUsage }
    public var errorRate: Double { n > 0 ? Double(errors) / Double(n) : 0 }
    public var label: String { HIDUsage.label(hidUsage) }
    public var finger: Finger? { KeyboardLayout.finger(for: hidUsage) }
}

public struct BigramStat: Sendable, Identifiable {
    public let k1: UInt32
    public let k2: UInt32
    public let n: Int
    public let meanMS: Double
    public let sdMS: Double
    public let errors: Int
    public var id: String { "\(k1)-\(k2)" }
    public var label: String { "\(HIDUsage.label(k1))\(HIDUsage.label(k2))" }
    public var errorRate: Double { n > 0 ? Double(errors) / Double(n) : 0 }

    /// Both characters typed by the same finger, which is the slowest and most
    /// error-prone pattern in touch typing and the first thing to look at.
    public var isSameFinger: Bool {
        guard let f1 = KeyboardLayout.finger(for: k1),
              let f2 = KeyboardLayout.finger(for: k2) else { return false }
        return f1 == f2 && k1 != k2
    }

    public var isHandAlternation: Bool {
        guard let f1 = KeyboardLayout.finger(for: k1),
              let f2 = KeyboardLayout.finger(for: k2) else { return false }
        return f1.hand != f2.hand
    }
}

public enum Analytics {

    /// Intervals longer than this are treated as a pause, not typing.
    ///
    /// Without a cap, one moment of hesitation mid-test lands entirely on whichever
    /// bigram happened to follow it and makes that pair look permanently slow. A second
    /// is far above any real inter-key interval (even 20 WPM is ~600ms) and far below a
    /// genuine pause.
    public static let pauseThresholdMS: Double = 1000

    /// Charges each error to the physical key that actually produced it.
    ///
    /// The obvious implementation, comparing the typed character to the expected
    /// character at the same index, is wrong in a way that dominates the result. One
    /// omitted letter shifts every following character, so typing "nomber" for
    /// "november" marks the perfectly good m, b, e and r presses as errors too. Real
    /// keys then show 40-60% error rates that say nothing about the key or the keyboard.
    ///
    /// Aligning with Damerau-Levenshtein first attributes that same word to a single
    /// omission and charges no key at all, which is the truth: no wrong key was pressed.
    ///
    /// Omissions deliberately charge nothing. A key that was never pressed cannot be
    /// blamed, and inventing a charge against the key that *should* have been pressed
    /// would penalise it for the typist's skipping rather than for anything physical.
    public static func attributeErrors(words: [TypedWord]) -> [UInt32: Int] {
        var charges: [UInt32: Int] = [:]
        for w in words where !w.isCorrect {
            for e in ErrorClassifier.classify(expected: w.expected, typed: w.typed) {
                guard let q = e.typedPosition else { continue }   // omission: no key pressed
                func charge(_ index: Int) {
                    guard index >= 0, index < w.typedUsages.count,
                          let usage = w.typedUsages[index] else { return }
                    charges[usage, default: 0] += 1
                }
                charge(q)
                // A transposition is two keys arriving in the wrong order, so both are
                // implicated and both are charged.
                if e.kind == .transposition { charge(q + 1) }
            }
        }
        return charges
    }

    /// Folds one finished session into the per-keyboard aggregates.
    ///
    /// Timing comes from the stored keystrokes; error attribution comes from the
    /// aligned words, which the keystroke rows alone cannot reconstruct once
    /// backspaces are involved.
    public static func rollUp(store: Store, sessionID: Int64, words: [TypedWord],
                              source: StatSource = .test) throws {
        guard let profileID = try store.db.queryOne(
            "SELECT profile_id FROM session WHERE id = ?", [.init(sessionID)],
            { $0.intOpt(0) }) ?? nil else { return }

        struct Row { let usage: UInt32; let correct: Bool; let down: UInt64; let up: UInt64? }
        let rows: [Row] = try store.db.query("""
            SELECT hid_usage, correct, t_down_ns, t_up_ns FROM keystroke
            WHERE session_id = ? AND is_correction = 0 AND hid_usage IS NOT NULL
            ORDER BY seq
            """, [.init(sessionID)]) {
            Row(usage: $0.uint32(0), correct: $0.bool(1), down: $0.uint64(2), up: $0.intOpt(3).map { UInt64(bitPattern: $0) })
        }
        guard rows.count > 1 else { return }

        let errorCharges = attributeErrors(words: words)

        var keyAgg: [UInt32: (n: Int, sum: Double, sumSq: Double, dwell: Double, nDwell: Int, err: Int)] = [:]
        var bigramAgg: [UInt64: (n: Int, sum: Double, sumSq: Double, err: Int)] = [:]

        for i in rows.indices {
            let r = rows[i]
            var a = keyAgg[r.usage] ?? (0, 0, 0, 0, 0, 0)
            a.n += 1
            if let up = r.up, up > r.down {
                a.dwell += MachClock.ms(up &- r.down)
                a.nDwell += 1
            }
            if i > 0 {
                let prev = rows[i - 1]
                let gap = r.down > prev.down ? MachClock.ms(r.down &- prev.down) : 0
                if gap > 0, gap <= pauseThresholdMS {
                    a.sum += gap
                    a.sumSq += gap * gap
                    let key = (UInt64(prev.usage) << 32) | UInt64(r.usage)
                    var b = bigramAgg[key] ?? (0, 0, 0, 0)
                    b.n += 1; b.sum += gap; b.sumSq += gap * gap
                    bigramAgg[key] = b
                }
            }
            keyAgg[r.usage] = a
        }

        // Spread each key's aligned error charges across the pairs it appeared in, so
        // the bigram error rate is driven by the same attribution as the heatmap.
        for (usage, charged) in errorCharges {
            if var a = keyAgg[usage] { a.err = charged; keyAgg[usage] = a }
            let appearances = bigramAgg.keys.filter { UInt32($0 & 0xFFFF_FFFF) == usage }
            let totalN = appearances.reduce(0) { $0 + (bigramAgg[$1]?.n ?? 0) }
            guard totalN > 0 else { continue }
            for key in appearances {
                guard var b = bigramAgg[key] else { continue }
                b.err = Int((Double(charged) * Double(b.n) / Double(totalN)).rounded())
                bigramAgg[key] = b
            }
        }

        _ = try store.db.transaction {
            for (usage, a) in keyAgg {
                try store.db.run("""
                    INSERT INTO key_stat (profile_id, source, hid_usage, n, sum_iki_ms,
                                          sum_iki_sq, sum_dwell_ms, n_dwell, errors)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(profile_id, source, hid_usage) DO UPDATE SET
                        n = n + excluded.n,
                        sum_iki_ms = sum_iki_ms + excluded.sum_iki_ms,
                        sum_iki_sq = sum_iki_sq + excluded.sum_iki_sq,
                        sum_dwell_ms = sum_dwell_ms + excluded.sum_dwell_ms,
                        n_dwell = n_dwell + excluded.n_dwell,
                        errors = errors + excluded.errors
                    """, [.init(profileID), .text(source.rawValue), .init(usage), .init(a.n),
                          .double(a.sum), .double(a.sumSq), .double(a.dwell),
                          .init(a.nDwell), .init(a.err)])
            }
            for (key, b) in bigramAgg {
                let k1 = UInt32(key >> 32), k2 = UInt32(key & 0xFFFF_FFFF)
                try store.db.run("""
                    INSERT INTO bigram_stat (profile_id, source, k1, k2, n, sum_ms, sum_sq, errors)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(profile_id, source, k1, k2) DO UPDATE SET
                        n = n + excluded.n,
                        sum_ms = sum_ms + excluded.sum_ms,
                        sum_sq = sum_sq + excluded.sum_sq,
                        errors = errors + excluded.errors
                    """, [.init(profileID), .text(source.rawValue), .init(k1), .init(k2),
                          .init(b.n), .double(b.sum), .double(b.sumSq), .init(b.err)])
            }
        }
    }

    /// Population standard deviation recovered from running sums, so the aggregates
    /// stay O(1) per key instead of retaining every sample.
    static func sd(n: Int, sum: Double, sumSq: Double) -> Double {
        guard n > 1 else { return 0 }
        let mean = sum / Double(n)
        return max(0, sumSq / Double(n) - mean * mean).squareRoot()
    }

    public static func keyStats(store: Store, profileID: Int64,
                                sources: [StatSource] = [.test]) throws -> [KeyStat] {
        let list = sources.map { "'\($0.rawValue)'" }.joined(separator: ",")
        return try store.db.query("""
            SELECT hid_usage, SUM(n), SUM(sum_iki_ms), SUM(sum_iki_sq),
                   SUM(sum_dwell_ms), SUM(n_dwell), SUM(errors)
            FROM key_stat WHERE profile_id = ? AND source IN (\(list))
            GROUP BY hid_usage
            """, [.init(profileID)]) { r in
            let n = Int(r.int(1))
            let dwellN = Int(r.int(5))
            return KeyStat(hidUsage: r.uint32(0), n: n,
                           meanIKIMS: n > 0 ? r.double(2) / Double(n) : 0,
                           sdIKIMS: sd(n: n, sum: r.double(2), sumSq: r.double(3)),
                           meanDwellMS: dwellN > 0 ? r.double(4) / Double(dwellN) : nil,
                           errors: Int(r.int(6)))
        }
    }

    public static func bigramStats(store: Store, profileID: Int64, minN: Int = 3,
                                   sources: [StatSource] = [.test]) throws -> [BigramStat] {
        let list = sources.map { "'\($0.rawValue)'" }.joined(separator: ",")
        return try store.db.query("""
            SELECT k1, k2, SUM(n) AS total, SUM(sum_ms), SUM(sum_sq), SUM(errors)
            FROM bigram_stat WHERE profile_id = ? AND source IN (\(list))
            GROUP BY k1, k2 HAVING total >= ?
            ORDER BY SUM(sum_ms) / total DESC
            """, [.init(profileID), .init(minN)]) { r in
            let n = Int(r.int(2))
            return BigramStat(k1: r.uint32(0), k2: r.uint32(1), n: n,
                              meanMS: n > 0 ? r.double(3) / Double(n) : 0,
                              sdMS: sd(n: n, sum: r.double(3), sumSq: r.double(4)),
                              errors: Int(r.int(5)))
        }
    }

    public struct FingerLoad: Sendable, Identifiable {
        public let finger: Finger
        public let presses: Int
        public let meanIKIMS: Double
        public let errors: Int
        public var id: Finger { finger }
        public var errorRate: Double { presses > 0 ? Double(errors) / Double(presses) : 0 }
    }

    public static func fingerLoad(_ keys: [KeyStat]) -> [FingerLoad] {
        var agg: [Finger: (n: Int, weighted: Double, err: Int)] = [:]
        for k in keys {
            guard let f = k.finger else { continue }
            var a = agg[f] ?? (0, 0, 0)
            a.n += k.n
            a.weighted += k.meanIKIMS * Double(k.n)
            a.err += k.errors
            agg[f] = a
        }
        return Finger.allCases.compactMap { f in
            guard let a = agg[f], a.n > 0 else { return nil }
            return FingerLoad(finger: f, presses: a.n,
                              meanIKIMS: a.weighted / Double(a.n), errors: a.err)
        }
    }

    /// Fraction of consecutive keypresses that switched hands. Higher is generally
    /// faster; a low rate with slow same-finger bigrams is the classic bottleneck.
    public static func handAlternationRate(_ bigrams: [BigramStat]) -> Double {
        let total = bigrams.reduce(0) { $0 + $1.n }
        guard total > 0 else { return 0 }
        let alternating = bigrams.filter(\.isHandAlternation).reduce(0) { $0 + $1.n }
        return Double(alternating) / Double(total)
    }

    public static func sameFingerRate(_ bigrams: [BigramStat]) -> Double {
        let total = bigrams.reduce(0) { $0 + $1.n }
        guard total > 0 else { return 0 }
        let same = bigrams.filter(\.isSameFinger).reduce(0) { $0 + $1.n }
        return Double(same) / Double(total)
    }
}
