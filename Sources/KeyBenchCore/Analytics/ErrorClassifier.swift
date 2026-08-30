import Foundation

public enum ErrorKind: String, Sendable, Codable, CaseIterable {
    /// Wrong character typed in place of the right one.
    case substitution
    /// A character that does not belong was typed.
    case insertion
    /// A character was skipped.
    case omission
    /// Two adjacent characters typed in the wrong order.
    case transposition

    public var displayName: String {
        switch self {
        case .substitution: return "Substitution"
        case .insertion: return "Insertion"
        case .omission: return "Omission"
        case .transposition: return "Transposition"
        }
    }
}

public struct TypingError: Sendable, Equatable {
    public let kind: ErrorKind
    /// Character(s) that should have been typed. Empty for an insertion.
    public let expected: String
    /// Character(s) actually typed. Empty for an omission.
    public let typed: String
    /// Index into the expected word.
    public let position: Int
    /// Index into the *typed* word, which is what identifies the physical key that
    /// produced the mistake. Nil for an omission, where no key was pressed at all.
    public let typedPosition: Int?

    public init(kind: ErrorKind, expected: String, typed: String,
                position: Int, typedPosition: Int? = nil) {
        self.kind = kind
        self.expected = expected
        self.typed = typed
        self.position = position
        self.typedPosition = typedPosition
    }
}

public enum ErrorClassifier {

    /// Classifies the difference between an expected and a typed word.
    ///
    /// Uses optimal string alignment (Damerau-Levenshtein restricted to adjacent
    /// transpositions) rather than a positional diff. That distinction is the whole
    /// point: typing "teh" for "the" is one transposition, and a positional comparison
    /// reports it as two substitutions, which would make every swap look twice as
    /// costly as it is and hide the most common and most fixable error class there is.
    public static func classify(expected: String, typed: String) -> [TypingError] {
        let e = Array(expected), t = Array(typed)
        let m = e.count, n = t.count
        if m == 0 && n == 0 { return [] }

        // d[i][j] = edit distance between e[0..<i] and t[0..<j]
        var d = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { d[i][0] = i }
        for j in 0...n { d[0][j] = j }

        for i in 1...max(m, 1) where m > 0 {
            for j in 1...max(n, 1) where n > 0 {
                let cost = e[i - 1] == t[j - 1] ? 0 : 1
                var best = min(d[i - 1][j] + 1,        // omission
                               d[i][j - 1] + 1,        // insertion
                               d[i - 1][j - 1] + cost) // match or substitution
                if i > 1, j > 1, e[i - 1] == t[j - 2], e[i - 2] == t[j - 1] {
                    best = min(best, d[i - 2][j - 2] + 1)   // transposition
                }
                d[i][j] = best
            }
        }

        // Backtrace, preferring the transposition edge so a swap is reported as one
        // error rather than decomposed into cheaper-looking pieces.
        var errors: [TypingError] = []
        var i = m, j = n
        while i > 0 || j > 0 {
            if i > 1, j > 1,
               e[i - 1] == t[j - 2], e[i - 2] == t[j - 1],
               d[i][j] == d[i - 2][j - 2] + 1 {
                errors.append(TypingError(kind: .transposition,
                                          expected: String([e[i - 2], e[i - 1]]),
                                          typed: String([t[j - 2], t[j - 1]]),
                                          position: i - 2, typedPosition: j - 2))
                i -= 2; j -= 2
                continue
            }
            if i > 0, j > 0, e[i - 1] == t[j - 1], d[i][j] == d[i - 1][j - 1] {
                i -= 1; j -= 1
                continue
            }
            if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + 1 {
                errors.append(TypingError(kind: .substitution,
                                          expected: String(e[i - 1]), typed: String(t[j - 1]),
                                          position: i - 1, typedPosition: j - 1))
                i -= 1; j -= 1
                continue
            }
            if j > 0, d[i][j] == d[i][j - 1] + 1 {
                errors.append(TypingError(kind: .insertion, expected: "",
                                          typed: String(t[j - 1]), position: i,
                                          typedPosition: j - 1))
                j -= 1
                continue
            }
            if i > 0 {
                // An omission has no typed position: the key was never pressed, so no
                // physical key can be charged for it.
                errors.append(TypingError(kind: .omission, expected: String(e[i - 1]),
                                          typed: "", position: i - 1, typedPosition: nil))
                i -= 1
                continue
            }
            break
        }
        return errors.reversed()
    }

    public static func classify(words: [TypedWord]) -> [TypingError] {
        words.filter { !$0.isCorrect }
             .flatMap { classify(expected: $0.expected, typed: $0.typed) }
    }

    public static func summary(_ errors: [TypingError]) -> [ErrorKind: Int] {
        var counts: [ErrorKind: Int] = [:]
        for e in errors { counts[e.kind, default: 0] += 1 }
        return counts
    }
}
