import Foundation

public struct CharBreakdown: Sendable, Equatable {
    public var correct = 0
    /// Wrong character in a position the word actually has.
    public var incorrect = 0
    /// Typed past the end of the word.
    public var extra = 0
    /// Skipped by pressing space before finishing the word.
    public var missed = 0

    public var total: Int { correct + incorrect + extra + missed }
}

public struct WPMSample: Sendable, Equatable, Codable {
    public let second: Int
    /// Running average over the whole test so far.
    public let netWPM: Double
    /// Instantaneous, for this second only. Drops to zero when you stop.
    public let rawWPM: Double
    public let errors: Int
}

public struct TestResult: Sendable {
    public let wpmNet: Double
    public let wpmRaw: Double
    public let cpm: Double
    public let accuracy: Double
    public let consistency: Double
    public let durationS: Double
    public let errors: Int
    public let corrections: Int
    public let breakdown: CharBreakdown
    /// Delay from test start to the first keypress. Excluded from WPM so a slow
    /// start does not read as slow typing.
    public let firstKeyMS: Double?
    public let series: [WPMSample]
}

public enum Scoring {

    /// Monkeytype's `kogasa`: maps a coefficient of variation onto 0...100.
    ///
    /// The series expansion `x + x^3/3 + x^5/5` is `artanh(x)` truncated at the fifth
    /// term, so this is very nearly `100 * (1 - tanh(artanh(cov)))` = `100 * (1 - cov)`
    /// for small cov, but falls off more gently for erratic typing. Reproduced exactly
    /// rather than simplified, so consistency scores match the tool people compare against.
    public static func kogasa(_ cov: Double) -> Double {
        guard cov.isFinite else { return 0 }
        let x = cov
        return 100 * (1 - tanh(x + pow(x, 3) / 3 + pow(x, 5) / 5))
    }

    /// Population standard deviation, matching Monkeytype (divides by n, not n-1).
    public static func stdDev(_ xs: [Double]) -> Double {
        guard xs.count > 0 else { return 0 }
        let mean = xs.reduce(0, +) / Double(xs.count)
        let sq = xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return (sq / Double(xs.count)).squareRoot()
    }

    public static func consistency(rawPerSecond: [Double]) -> Double {
        guard rawPerSecond.count > 1 else { return 100 }
        let mean = rawPerSecond.reduce(0, +) / Double(rawPerSecond.count)
        guard mean > 0 else { return 0 }
        return max(0, min(100, kogasa(stdDev(rawPerSecond) / mean)))
    }

    public static func breakdown(_ words: [TypedWord]) -> CharBreakdown {
        var b = CharBreakdown()
        for w in words {
            let e = Array(w.expected), t = Array(w.typed)
            let overlap = min(e.count, t.count)
            for i in 0..<overlap {
                if e[i] == t[i] { b.correct += 1 } else { b.incorrect += 1 }
            }
            if t.count > e.count { b.extra += t.count - e.count }
            if e.count > t.count { b.missed += e.count - t.count }
        }
        return b
    }

    /// Characters that count toward net WPM: every character of every exactly-correct
    /// word, plus one for the space that followed it.
    ///
    /// The space is credited for each correct word except a final word still in progress,
    /// because no space was actually typed after that one yet.
    static func netChars(_ words: [TypedWord], lastWordInProgress: Bool) -> Int {
        var chars = 0
        for (i, w) in words.enumerated() where w.isCorrect {
            chars += w.expected.count
            let isTrailingInProgress = lastWordInProgress && i == words.count - 1
            if !isTrailingInProgress { chars += 1 }
        }
        return chars
    }

    /// Scores a finished test.
    ///
    /// `durationS` is elapsed time from the first keypress, not from when the prompt
    /// appeared, so reaction time does not depress WPM.
    public static func score(state: TypingState, durationS: Double,
                             promptShownAtNS: UInt64? = nil) -> TestResult {
        let attempted = state.attemptedWords()
        let inProgress = state.currentIndex < state.typedWords.count
            && !state.typedWords[state.currentIndex].typed.isEmpty
        let b = breakdown(attempted)

        let minutes = max(durationS, 0.001) / 60.0
        let net = Double(netChars(attempted, lastWordInProgress: inProgress)) / 5.0 / minutes
        let raw = Double(state.rawCharsTyped) / 5.0 / minutes

        let accuracy = state.totalCharPresses > 0
            ? Double(state.correctCharPresses) / Double(state.totalCharPresses) * 100
            : 100

        let series = buildSeries(state: state, durationS: durationS)
        // The final partial second is dropped from the consistency input: a test cut off
        // 200ms into a second shows an artificially low raw value there, which would
        // read as inconsistency that the typist did not produce.
        let full = series.count > 1 ? Array(series.dropLast()) : series
        let cons = consistency(rawPerSecond: full.map(\.rawWPM))

        var firstKeyMS: Double?
        if let shown = promptShownAtNS, let first = state.startedAtNS, first >= shown {
            firstKeyMS = MachClock.ms(first - shown)
        }

        return TestResult(
            wpmNet: net, wpmRaw: raw, cpm: net * 5,
            accuracy: accuracy, consistency: cons, durationS: durationS,
            errors: b.incorrect + b.extra + b.missed,
            corrections: state.corrections,
            breakdown: b, firstKeyMS: firstKeyMS, series: series
        )
    }

    /// Per-second samples. `netWPM` is a running average, `rawWPM` is that second only,
    /// which is the pairing Monkeytype's result chart uses.
    static func buildSeries(state: TypingState, durationS: Double) -> [WPMSample] {
        guard let start = state.startedAtNS else { return [] }
        let buckets = max(1, Int(ceil(durationS)))
        var rawPerBucket = [Int](repeating: 0, count: buckets)
        var errPerBucket = [Int](repeating: 0, count: buckets)
        var netCharsPerBucket = [Int](repeating: 0, count: buckets)

        // A word's contribution to net WPM lands in the bucket where its final
        // character was typed, so the running average moves when the word completes.
        var lastKeystrokeOfWord: [Int: (bucket: Int, correct: Bool, length: Int)] = [:]

        for k in state.keystrokes {
            guard k.timestampNS >= start else { continue }
            let idx = min(buckets - 1, Int(MachClock.seconds(k.timestampNS - start)))
            if k.isCorrection { continue }
            rawPerBucket[idx] += 1
            if !k.correct { errPerBucket[idx] += 1 }
            if k.typed == " " {
                lastKeystrokeOfWord[k.wordIndex] = (idx, k.correct, state.words[k.wordIndex].count)
            }
        }
        for (_, v) in lastKeystrokeOfWord where v.correct {
            netCharsPerBucket[v.bucket] += v.length + 1
        }

        var out: [WPMSample] = []
        var cumulativeNet = 0
        for i in 0..<buckets {
            cumulativeNet += netCharsPerBucket[i]
            let elapsed = Double(i + 1)
            out.append(WPMSample(
                second: i + 1,
                netWPM: Double(cumulativeNet) / 5.0 / (elapsed / 60.0),
                rawWPM: Double(rawPerBucket[i]) * 12.0,   // chars/s -> (chars/5)*60
                errors: errPerBucket[i]))
        }
        return out
    }
}
