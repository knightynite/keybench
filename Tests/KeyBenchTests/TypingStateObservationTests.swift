import XCTest
import Observation
@testable import KeyBenchCore

/// Regression tests for a bug where the prompt text and caret froze while the live
/// WPM and accuracy readouts kept updating.
///
/// The cause: `TestEngine` was `@Observable` but `TypingState` was not, and the engine
/// holds it in a property whose *reference* never changes during a test. SwiftUI saw
/// no mutation, so any view reading the words never re-rendered. These assert that the
/// properties the prompt view actually reads do notify observers.
final class TypingStateObservationTests: XCTestCase {

    private func notifies(_ read: @escaping (TypingState) -> Void,
                          whenApplying event: InputEvent,
                          to state: TypingState) -> Bool {
        var fired = false
        withObservationTracking { read(state) } onChange: { fired = true }
        state.apply(event)
        return fired
    }

    func testTypingACharacterNotifiesObserversOfTypedWords() {
        let state = TypingState(words: ["test"])
        XCTAssertTrue(notifies({ _ = $0.typedWords },
                               whenApplying: InputEvent(kind: .character("t"), timestampNS: 1),
                               to: state),
                      "the prompt view reads typedWords; without a notification the text freezes")
    }

    func testAdvancingAWordNotifiesObserversOfCurrentIndex() {
        let state = TypingState(words: ["ab", "cd"])
        state.apply(InputEvent(kind: .character("a"), timestampNS: 1))
        state.apply(InputEvent(kind: .character("b"), timestampNS: 2))
        XCTAssertTrue(notifies({ _ = $0.currentIndex },
                               whenApplying: InputEvent(kind: .character(" "), timestampNS: 3),
                               to: state),
                      "the caret position follows currentIndex")
    }

    func testBackspaceNotifiesObservers() {
        let state = TypingState(words: ["test"])
        state.apply(InputEvent(kind: .character("t"), timestampNS: 1))
        XCTAssertTrue(notifies({ _ = $0.typedWords },
                               whenApplying: InputEvent(kind: .backspace, timestampNS: 2),
                               to: state))
    }

    /// `keystrokes` is deliberately excluded from observation: it grows on every press
    /// and no view reads it mid-test, so tracking it would invalidate views well over a
    /// thousand extra times in a two-minute run.
    func testKeystrokeLogIsStillRecordedWhileNotObserved() {
        let state = TypingState(words: ["test"])
        state.apply(InputEvent(kind: .character("t"), timestampNS: 1))
        state.apply(InputEvent(kind: .character("e"), timestampNS: 2))
        XCTAssertEqual(state.keystrokes.count, 2)
    }
}
