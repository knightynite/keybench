import Foundation

public enum TestMode: Sendable, Equatable, Hashable, Codable {
    case time(Int)      // seconds
    case words(Int)
    case quote
    /// No limit. Ends when the user stops.
    case zen

    public var storageKey: String {
        switch self {
        case .time: return "time"
        case .words: return "words"
        case .quote: return "quote"
        case .zen: return "zen"
        }
    }

    public var targetKey: String {
        switch self {
        case .time(let s): return String(s)
        case .words(let w): return String(w)
        case .quote, .zen: return ""
        }
    }

    public var displayName: String {
        switch self {
        case .time(let s): return s >= 60 ? "\(s / 60)m" : "\(s)s"
        case .words(let w): return "\(w) words"
        case .quote: return "quote"
        case .zen: return "zen"
        }
    }

    public static func parse(mode: String, target: String) -> TestMode {
        switch mode {
        case "time": return .time(Int(target) ?? 60)
        case "words": return .words(Int(target) ?? 25)
        case "quote": return .quote
        default: return .zen
        }
    }

    /// How many words to generate. Timed tests generate generously and top up, since
    /// there is no way to know in advance how far the typist will get.
    public var wordBudget: Int {
        switch self {
        case .time(let s): return max(60, s * 4)
        case .words(let w): return w
        case .quote: return 0
        case .zen: return 200
        }
    }
}

public struct TestConfig: Sendable, Equatable {
    public var mode: TestMode
    public var corpus: CorpusKind
    public var options: TextOptions
    public var seed: UInt64
    public var customBody: String?
    /// Words computed by the caller, used verbatim. Drills are built from measured
    /// bigram statistics, which live in the store, so they cannot be generated inside
    /// `TextGenerator` without giving it a database.
    public var presetWords: [String]?

    public init(mode: TestMode = .time(60), corpus: CorpusKind = .english1k,
                options: TextOptions = .plain, seed: UInt64 = SeededRandom.newSeed(),
                customBody: String? = nil, presetWords: [String]? = nil) {
        self.mode = mode
        self.corpus = corpus
        self.options = options
        self.seed = seed
        self.customBody = customBody
        self.presetWords = presetWords
    }
}
