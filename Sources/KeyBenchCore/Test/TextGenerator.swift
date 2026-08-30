import Foundation

/// Options that shape a generated word prompt. Ignored for verbatim corpora
/// (quotes, code, custom text), which are used as written.
public struct TextOptions: Sendable, Equatable, Codable {
    public var numbers = false
    public var punctuation = false
    /// Sentence-style capitalisation. Implied by `punctuation`.
    public var capitalization = false

    public init(numbers: Bool = false, punctuation: Bool = false, capitalization: Bool = false) {
        self.numbers = numbers
        self.punctuation = punctuation
        self.capitalization = capitalization
    }

    public static let plain = TextOptions()
}

public enum TextGenerator {

    /// Builds the prompt for a session.
    ///
    /// Deterministic in `seed`: the same seed and options always produce the same words.
    /// The A/B protocol depends on this, since it stores only the seed and regenerates
    /// the text when the second keyboard's block runs.
    public static func generate(corpus: CorpusKind, seed: UInt64, wordCount: Int,
                                options: TextOptions = .plain,
                                customBody: String? = nil,
                                presetWords: [String]? = nil) throws -> [String] {
        var rng = SeededRandom(seed: seed)

        if let preset = presetWords, !preset.isEmpty {
            return decorate(Array(preset.prefix(max(wordCount, 1))), options, &rng)
        }

        switch corpus {
        case .english1k:
            return decorate(try pick(from: CorpusLoader.shared.words("english-1k.txt"),
                                     count: wordCount, rng: &rng), options, &rng)
        case .english10k:
            return decorate(try pick(from: CorpusLoader.shared.words("english-10k.txt"),
                                     count: wordCount, rng: &rng), options, &rng)

        case .quotes(let length):
            let pool = try CorpusLoader.shared.quotes()
                .filter { length.range.contains($0.wordCount) }
            let usable = pool.isEmpty ? try CorpusLoader.shared.quotes() : pool
            guard !usable.isEmpty else { return [] }
            return rng.element(of: usable).text.split(separator: " ").map(String.init)

        case .code(let language):
            // Code lines are long, so several are joined until the target is reached.
            // Indentation is dropped: leading whitespace is not something a typing test
            // can score meaningfully, and it would inflate WPM with free keystrokes.
            let lines = try CorpusLoader.shared.codeLines(language)
            guard !lines.isEmpty else { return [] }
            var out: [String] = []
            while out.count < wordCount {
                out += rng.element(of: lines)
                    .trimmingCharacters(in: .whitespaces)
                    .split(separator: " ").map(String.init)
            }
            return Array(out.prefix(max(wordCount, 1)))

        case .custom(let name):
            guard let body = customBody, !body.isEmpty else {
                throw CorpusLoader.CorpusError.emptyCustom(name)
            }
            return body.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        case .drill:
            // Reached only when no bigram history exists yet, since a real drill arrives
            // as presetWords. Falling back to common words is better than an empty test.
            return decorate(try pick(from: CorpusLoader.shared.words("english-1k.txt"),
                                     count: wordCount, rng: &rng), options, &rng)
        }
    }

    /// Samples with replacement, but never repeats a word back to back: a doubled word
    /// makes the prompt read as a typo and disrupts the bigram statistics.
    static func pick(from pool: [String], count: Int, rng: inout SeededRandom) -> [String] {
        guard !pool.isEmpty, count > 0 else { return [] }
        var out: [String] = []
        out.reserveCapacity(count)
        var previous: String?
        for _ in 0..<count {
            var w = rng.element(of: pool)
            if pool.count > 1 {
                var guardCount = 0
                while w == previous, guardCount < 8 { w = rng.element(of: pool); guardCount += 1 }
            }
            out.append(w)
            previous = w
        }
        return out
    }

    private static let terminators = [".", ".", ".", "!", "?"]
    private static let internalMarks = [",", ",", ";", ":", "-"]

    static func decorate(_ words: [String], _ options: TextOptions,
                         _ rng: inout SeededRandom) -> [String] {
        guard options.numbers || options.punctuation || options.capitalization else { return words }
        var out = words
        let capitalize = options.capitalization || options.punctuation

        if options.numbers {
            // Roughly one word in eight becomes a number, which is dense enough to
            // exercise the number row without turning the test into a numeric drill.
            for i in out.indices where rng.chance(0.125) {
                let digits = 1 + rng.bounded(4)
                out[i] = (0..<digits).map { _ in String(rng.bounded(10)) }.joined()
            }
        }

        if options.punctuation {
            var sentenceStart = 0
            var i = 0
            while i < out.count {
                let sentenceLength = 5 + rng.bounded(8)
                let end = min(out.count - 1, sentenceStart + sentenceLength)
                // Occasional mid-sentence mark.
                if end > sentenceStart + 2 {
                    let at = sentenceStart + 1 + rng.bounded(max(1, end - sentenceStart - 1))
                    if rng.chance(0.5) { out[at] += rng.element(of: internalMarks) }
                }
                out[end] += rng.element(of: terminators)
                sentenceStart = end + 1
                i = sentenceStart
                if sentenceStart >= out.count { break }
            }
        }

        if capitalize {
            var capitalizeNext = true
            for i in out.indices {
                if capitalizeNext, let f = out[i].first, f.isLetter {
                    out[i] = f.uppercased() + out[i].dropFirst()
                }
                capitalizeNext = out[i].last.map { ".!?".contains($0) } ?? false
            }
            if !out.isEmpty, let f = out[0].first, f.isLetter {
                out[0] = f.uppercased() + out[0].dropFirst()
            }
        }
        return out
    }
}
