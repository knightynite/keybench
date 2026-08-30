import Foundation
import Observation

/// Drives one typing test: owns the prompt, the typing state, the clock, and the
/// live indicators the UI reads.
///
/// The engine never touches HID directly. It is fed characters by the view (from
/// `NSEvent`, which is the only correct source of characters) and physical events by
/// `CaptureCoordinator`, and the `EventCorrelator` joins them.
@MainActor
@Observable
public final class TestEngine {

    public enum Phase: Equatable { case idle, running, finished }

    public private(set) var phase: Phase = .idle
    public private(set) var config: TestConfig
    public private(set) var words: [String] = []
    public private(set) var state: TypingState
    public private(set) var result: TestResult?

    // Live indicators.
    public private(set) var elapsed: Double = 0
    public private(set) var liveWPM: Double = 0
    public private(set) var liveAccuracy: Double = 100
    public private(set) var liveRawWPM: Double = 0

    /// Which keyboard is doing the typing, resolved live from correlated events.
    public private(set) var activeDeviceID: String?
    /// Fraction of keystrokes attributed to a physical key. Below ~0.9 the session
    /// should not be trusted for per-keyboard comparison.
    public var correlationRate: Double { correlator.matchRate }

    public let correlator = EventCorrelator()

    private var promptShownAtNS: UInt64 = 0
    private var startNS: UInt64?
    private var endNS: UInt64?
    private var ticker: Timer?
    private var onFinish: ((TestResult) -> Void)?

    public init(config: TestConfig = TestConfig()) {
        self.config = config
        self.state = TypingState(words: [])
    }

    // MARK: - Lifecycle

    public func load(config: TestConfig, onFinish: ((TestResult) -> Void)? = nil) throws {
        stopTicker()
        self.config = config
        self.onFinish = onFinish
        self.words = try TextGenerator.generate(
            corpus: config.corpus, seed: config.seed,
            wordCount: config.mode.wordBudget, options: config.options,
            customBody: config.customBody, presetWords: config.presetWords)
        self.state = TypingState(words: words)
        self.result = nil
        self.phase = .idle
        self.elapsed = 0
        self.liveWPM = 0
        self.liveRawWPM = 0
        self.liveAccuracy = 100
        self.startNS = nil
        self.endNS = nil
        self.activeDeviceID = nil
        self.promptShownAtNS = MachClock.now()
        correlator.reset()
    }

    /// Regenerates the same test with a new seed. "Next test" in the UI.
    public func reroll() throws {
        var c = config
        c.seed = SeededRandom.newSeed()
        try load(config: c, onFinish: onFinish)
    }

    /// Repeats the exact same text. Used by the A/B protocol and by "retry".
    public func restart() throws {
        try load(config: config, onFinish: onFinish)
    }

    // MARK: - Input

    /// Feed a physical key event. Safe to call before the test starts.
    public func recordPhysical(_ event: KeyEvent) {
        correlator.record(event)
    }

    /// Feed a character or correction from `NSEvent`.
    public func input(_ kind: InputEvent.Kind, nsEventNS: UInt64) {
        guard phase != .finished else { return }

        let attribution = correlator.attribute(nsEventNS: nsEventNS)
        let event = InputEvent(kind: kind, timestampNS: attribution.timestampNS,
                               hidUsage: attribution.hidUsage,
                               dwellNS: attribution.dwellNS,
                               deviceID: attribution.deviceID)

        if phase == .idle {
            // A correction before anything has been typed should not start the clock.
            if case .backspace = kind { return }
            if case .deleteWord = kind { return }
            begin(at: event.timestampNS)
        }
        if let d = attribution.deviceID { activeDeviceID = d }

        state.apply(event)
        updateLive(now: event.timestampNS)

        if shouldFinish() { finish() }
    }

    private func begin(at ns: UInt64) {
        startNS = ns
        phase = .running
        startTicker()
    }

    private func shouldFinish() -> Bool {
        switch config.mode {
        case .time(let seconds): return elapsed >= Double(seconds)
        case .words(let count): return state.currentIndex >= min(count, words.count)
        case .quote: return state.currentIndex >= words.count
        case .zen: return false
        }
    }

    public func finish() {
        guard phase == .running else { return }
        stopTicker()
        let now = MachClock.now()
        endNS = now
        phase = .finished

        // A timed test is scored over its nominal duration, not the moment the last key
        // landed, so ending 40ms into the final second cannot inflate WPM.
        let duration: Double
        switch config.mode {
        case .time(let seconds): duration = Double(seconds)
        default: duration = startNS.map { MachClock.seconds(now &- $0) } ?? 0
        }

        let r = Scoring.score(state: state, durationS: max(duration, 0.001),
                              promptShownAtNS: promptShownAtNS)
        result = r
        onFinish?(r)
    }

    // MARK: - Live indicators

    private func startTicker() {
        stopTicker()
        // 10 Hz: fast enough that the live WPM readout does not look frozen, slow
        // enough not to cause visible layout churn while typing.
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard phase == .running else { return }
        updateLive(now: MachClock.now())
        if shouldFinish() { finish() }
    }

    private func updateLive(now: UInt64) {
        guard let start = startNS else { return }
        elapsed = MachClock.seconds(now >= start ? now &- start : 0)
        guard elapsed > 0.05 else { return }

        let attempted = state.attemptedWords()
        let inProgress = state.currentIndex < state.typedWords.count
            && !state.typedWords[state.currentIndex].typed.isEmpty
        let minutes = elapsed / 60.0
        liveWPM = Double(Scoring.netChars(attempted, lastWordInProgress: inProgress)) / 5.0 / minutes
        liveRawWPM = Double(state.rawCharsTyped) / 5.0 / minutes
        liveAccuracy = state.totalCharPresses > 0
            ? Double(state.correctCharPresses) / Double(state.totalCharPresses) * 100
            : 100
    }

    /// Seconds left, or nil for untimed modes.
    public var remaining: Double? {
        guard case .time(let seconds) = config.mode else { return nil }
        return max(0, Double(seconds) - elapsed)
    }

    /// 0...1 through the test, for the progress bar.
    public var progress: Double {
        switch config.mode {
        case .time(let seconds): return min(1, elapsed / Double(seconds))
        case .words(let count): return min(1, Double(state.currentIndex) / Double(max(count, 1)))
        case .quote: return min(1, Double(state.currentIndex) / Double(max(words.count, 1)))
        case .zen: return 0
        }
    }
}
