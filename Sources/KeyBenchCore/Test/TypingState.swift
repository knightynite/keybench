import Foundation
import Observation

/// One thing the user did: a character, or a correction.
public struct InputEvent: Sendable {
    public enum Kind: Sendable, Equatable {
        case character(Character)
        case backspace
        /// Option-Delete / Ctrl-W: delete the whole current word.
        case deleteWord
    }
    public let kind: Kind
    public let timestampNS: UInt64
    /// Physical key, from HID correlation. Nil when correlation failed or the
    /// keystroke came from somewhere other than a keyboard (paste, dictation).
    public let hidUsage: UInt32?
    /// Key-down to key-up, from HID. Nil when unavailable.
    public let dwellNS: UInt64?
    /// Which keyboard produced it, from HID.
    public let deviceID: String?

    public init(kind: Kind, timestampNS: UInt64, hidUsage: UInt32? = nil,
                dwellNS: UInt64? = nil, deviceID: String? = nil) {
        self.kind = kind
        self.timestampNS = timestampNS
        self.hidUsage = hidUsage
        self.dwellNS = dwellNS
        self.deviceID = deviceID
    }
}

/// A resolved keystroke, after the state machine decided what it meant.
public struct Keystroke: Sendable {
    public let seq: Int
    public let expected: Character?
    public let typed: Character?
    public let correct: Bool
    public let isCorrection: Bool
    public let timestampNS: UInt64
    public let hidUsage: UInt32?
    public let dwellNS: UInt64?
    /// Word index this keystroke belongs to, for per-word attribution.
    public let wordIndex: Int
}

public struct TypedWord: Sendable, Equatable {
    public let expected: String
    public var typed: String
    /// The physical key that produced each character of `typed`, same length and order.
    ///
    /// Kept in lockstep through backspaces so that after the fact, a character at
    /// position q can be traced back to the key that actually produced it. Without this
    /// there is no correct way to charge an error to a key: the naive alternative is to
    /// compare positionally, which makes one omitted letter charge an error to every
    /// correctly-pressed key that follows it in the word.
    public var typedUsages: [UInt32?] = []
    public var isCorrect: Bool { expected == typed }
}

/// The typing model. Pure and deterministic: feed it `InputEvent`s, read state out.
///
/// The word model follows Monkeytype's, because matching an established tool's
/// definitions is what makes KeyBench's numbers comparable to scores you already have:
/// characters beyond a word's length are "extra", characters skipped by pressing space
/// early are "missed", and a word counts toward net WPM only if it matches exactly.
///
/// `@Observable` is load-bearing, not decoration. The prompt view reads `typedWords`
/// and `currentIndex` directly, and this is a reference type held in a property that
/// never changes identity while a test runs. Without observation on the class itself,
/// SwiftUI sees no change and the text and caret freeze while the numbers, which live
/// on `TestEngine`, keep updating.
@Observable
public final class TypingState {
    public let words: [String]
    /// Whether backspacing past the start of a word can return to the previous one.
    /// Monkeytype allows this only when the previous word was typed incorrectly.
    public let allowBackToPreviousWord: Bool

    public private(set) var typedWords: [TypedWord]
    public private(set) var currentIndex: Int = 0
    @ObservationIgnored public private(set) var keystrokes: [Keystroke] = []
    @ObservationIgnored public private(set) var startedAtNS: UInt64?
    @ObservationIgnored public private(set) var lastEventNS: UInt64?
    /// Character keypresses only. Backspaces are tracked separately and do not
    /// count against accuracy, matching Monkeytype.
    public private(set) var totalCharPresses: Int = 0
    public private(set) var correctCharPresses: Int = 0
    public private(set) var corrections: Int = 0

    public init(words: [String], allowBackToPreviousWord: Bool = true) {
        self.words = words
        self.allowBackToPreviousWord = allowBackToPreviousWord
        self.typedWords = words.map { TypedWord(expected: $0, typed: "") }
    }

    public var isFinished: Bool { currentIndex >= words.count }

    public var currentTyped: String {
        currentIndex < typedWords.count ? typedWords[currentIndex].typed : ""
    }

    /// Total characters typed including spaces. Drives raw WPM.
    public private(set) var rawCharsTyped: Int = 0

    public func apply(_ event: InputEvent) {
        if startedAtNS == nil, case .character = event.kind { startedAtNS = event.timestampNS }
        lastEventNS = event.timestampNS

        switch event.kind {
        case .character(let c):
            if c == " " { applySpace(event) } else { applyCharacter(c, event) }
        case .backspace:
            applyBackspace(event)
        case .deleteWord:
            applyDeleteWord(event)
        }
    }

    private func applyCharacter(_ c: Character, _ event: InputEvent) {
        guard currentIndex < words.count else { return }
        let expectedWord = words[currentIndex]
        let pos = typedWords[currentIndex].typed.count
        let expected: Character? = pos < expectedWord.count
            ? expectedWord[expectedWord.index(expectedWord.startIndex, offsetBy: pos)]
            : nil                                   // beyond the word: an "extra" character
        let correct = (expected == c)

        typedWords[currentIndex].typed.append(c)
        typedWords[currentIndex].typedUsages.append(event.hidUsage)
        totalCharPresses += 1
        rawCharsTyped += 1
        if correct { correctCharPresses += 1 }

        keystrokes.append(Keystroke(seq: keystrokes.count, expected: expected, typed: c,
                                    correct: correct, isCorrection: false,
                                    timestampNS: event.timestampNS, hidUsage: event.hidUsage,
                                    dwellNS: event.dwellNS, wordIndex: currentIndex))
    }

    private func applySpace(_ event: InputEvent) {
        guard currentIndex < words.count else { return }
        // A space before anything has been typed for this word is a no-op, not an error.
        guard !typedWords[currentIndex].typed.isEmpty else { return }

        let wordWasCorrect = typedWords[currentIndex].isCorrect
        totalCharPresses += 1
        rawCharsTyped += 1
        if wordWasCorrect { correctCharPresses += 1 }

        keystrokes.append(Keystroke(seq: keystrokes.count, expected: " ", typed: " ",
                                    correct: wordWasCorrect, isCorrection: false,
                                    timestampNS: event.timestampNS, hidUsage: event.hidUsage,
                                    dwellNS: event.dwellNS, wordIndex: currentIndex))
        currentIndex += 1
    }

    private func applyBackspace(_ event: InputEvent) {
        corrections += 1
        if currentIndex < typedWords.count, !typedWords[currentIndex].typed.isEmpty {
            typedWords[currentIndex].typed.removeLast()
            if !typedWords[currentIndex].typedUsages.isEmpty {
                typedWords[currentIndex].typedUsages.removeLast()
            }
        } else if allowBackToPreviousWord, currentIndex > 0,
                  !typedWords[currentIndex - 1].isCorrect {
            currentIndex -= 1
        }
        keystrokes.append(Keystroke(seq: keystrokes.count, expected: nil, typed: nil,
                                    correct: true, isCorrection: true,
                                    timestampNS: event.timestampNS, hidUsage: event.hidUsage,
                                    dwellNS: event.dwellNS, wordIndex: currentIndex))
    }

    private func applyDeleteWord(_ event: InputEvent) {
        corrections += 1
        if currentIndex < typedWords.count, !typedWords[currentIndex].typed.isEmpty {
            typedWords[currentIndex].typed = ""
            typedWords[currentIndex].typedUsages = []
        } else if allowBackToPreviousWord, currentIndex > 0,
                  !typedWords[currentIndex - 1].isCorrect {
            currentIndex -= 1
            typedWords[currentIndex].typed = ""
            typedWords[currentIndex].typedUsages = []
        }
        keystrokes.append(Keystroke(seq: keystrokes.count, expected: nil, typed: nil,
                                    correct: true, isCorrection: true,
                                    timestampNS: event.timestampNS, hidUsage: event.hidUsage,
                                    dwellNS: event.dwellNS, wordIndex: currentIndex))
    }

    /// Words the user actually engaged with: everything before the cursor, plus the
    /// current one if anything has been typed into it. Untouched trailing words in a
    /// timed test are not scored as missed.
    public func attemptedWords() -> [TypedWord] {
        var out = Array(typedWords.prefix(currentIndex))
        if currentIndex < typedWords.count, !typedWords[currentIndex].typed.isEmpty {
            out.append(typedWords[currentIndex])
        }
        return out
    }
}
