import Foundation

public struct Quote: Sendable, Codable, Equatable {
    public let text: String
    public let source: String
    public var wordCount: Int { text.split(separator: " ").count }
}

public enum QuoteLength: String, Sendable, CaseIterable, Codable {
    case short, medium, long, all
    public var range: ClosedRange<Int> {
        switch self {
        case .short: return 1...20
        case .medium: return 21...45
        case .long: return 46...1000
        case .all: return 1...1000
        }
    }
}

/// Where the prompt text comes from.
public enum CorpusKind: Sendable, Equatable, Hashable, Codable {
    case english1k
    case english10k
    case quotes(QuoteLength)
    case code(String)          // language key: swift, python, js
    case custom(String)        // named custom corpus
    /// Words weighted toward the key pairs you are measurably slow on, built from this
    /// keyboard's own bigram history.
    case drill

    public var storageKey: String {
        switch self {
        case .english1k: return "english-1k"
        case .english10k: return "english-10k"
        case .quotes(let l): return "quotes:\(l.rawValue)"
        case .code(let lang): return "code:\(lang)"
        case .custom(let name): return "custom:\(name)"
        case .drill: return "drill"
        }
    }

    public var displayName: String {
        switch self {
        case .english1k: return "English 1k"
        case .english10k: return "English 10k"
        case .quotes(let l): return l == .all ? "Quotes" : "Quotes (\(l.rawValue))"
        case .code(let lang): return "Code (\(lang))"
        case .custom(let name): return name
        case .drill: return "Weak pairs"
        }
    }

    /// Code and quote prompts are fixed text: word count and the numbers/punctuation
    /// toggles do not apply to them.
    public var isVerbatim: Bool {
        switch self {
        case .quotes, .code, .custom: return true
        case .english1k, .english10k, .drill: return false
        }
    }

    public static func parse(_ key: String) -> CorpusKind? {
        switch key {
        case "english-1k": return .english1k
        case "english-10k": return .english10k
        case "drill": return .drill
        default: break
        }
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "quotes": return QuoteLength(rawValue: parts[1]).map { .quotes($0) }
        case "code": return .code(parts[1])
        case "custom": return .custom(parts[1])
        default: return nil
        }
    }
}

/// Loads corpus files from the app bundle's Resources/corpora directory.
///
/// Resources are read through `Bundle.main` rather than SPM's `Bundle.module`, because
/// the app bundle is assembled by a script rather than by Xcode, and a plain directory
/// under Contents/Resources is simpler to sign than a nested resource bundle.
public final class CorpusLoader {
    public static let shared = CorpusLoader()

    private var wordCache: [String: [String]] = [:]
    private var quoteCache: [Quote]?
    private let lock = NSLock()

    /// Where to look for corpus files.
    ///
    /// Release builds read only from the app bundle. The source-tree fallback is compiled
    /// out, because `#filePath` embeds the absolute path of the machine that built the
    /// binary, and a shipped binary should not carry someone's home directory in it.
    private var searchRoots: [URL] {
        var roots: [URL] = []
        if let r = Bundle.main.resourceURL { roots.append(r.appendingPathComponent("corpora")) }
        #if DEBUG
        // Lets `swift run` and `swift test` work without assembling an app bundle first.
        roots.append(URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Test
            .deletingLastPathComponent()   // KeyBenchCore
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Resources/corpora"))
        #endif
        return roots
    }

    private func url(_ name: String) -> URL? {
        searchRoots.map { $0.appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func words(_ file: String) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        if let c = wordCache[file] { return c }
        guard let u = url(file) else { throw CorpusError.missing(file) }
        let list = try String(contentsOf: u, encoding: .utf8)
            .split(whereSeparator: \.isNewline).map(String.init)
        wordCache[file] = list
        return list
    }

    public func quotes() throws -> [Quote] {
        lock.lock(); defer { lock.unlock() }
        if let c = quoteCache { return c }
        guard let u = url("quotes.json") else { throw CorpusError.missing("quotes.json") }
        let list = try JSONDecoder().decode([Quote].self, from: Data(contentsOf: u))
        quoteCache = list
        return list
    }

    public func codeLines(_ language: String) throws -> [String] {
        try words("code-\(language).txt")
    }

    public enum CorpusError: Error, CustomStringConvertible {
        case missing(String)
        case emptyCustom(String)
        public var description: String {
            switch self {
            case .missing(let f): return "corpus file not found: \(f)"
            case .emptyCustom(let n): return "custom corpus '\(n)' is empty"
            }
        }
    }
}
