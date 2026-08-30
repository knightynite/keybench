import Foundation
import Observation

/// Named `AppSection` rather than `Section` because SwiftUI has a `Section` view
/// and a same-module type of that name shadows it inside every `List` and `Form`.
public enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case test = "Test"
    case history = "History"
    case analytics = "Analytics"
    case diagnostics = "Diagnostics"
    case compare = "Compare"
    case keyboards = "Keyboards"
    case settings = "Settings"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .test: return "keyboard"
        case .history: return "clock.arrow.circlepath"
        case .analytics: return "chart.bar.xaxis"
        case .diagnostics: return "stethoscope"
        case .compare: return "arrow.left.arrow.right"
        case .keyboards: return "square.grid.3x3"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
@Observable
public final class AppState {
    public let store: Store
    public let capture: CaptureCoordinator
    public let engine: TestEngine
    public let background: BackgroundMonitor

    public var section: AppSection = .test
    /// Chosen theme, persisted in the settings table so it survives relaunch.
    public var palette: Palette = Palettes.carbon {
        didSet { try? store.setSetting("palette", palette.id) }
    }
    public var config: TestConfig
    public var profiles: [Profile] = []
    public var lastError: String?

    /// Session currently being recorded, created on the first keystroke so an abandoned
    /// prompt never leaves an empty row behind.
    private var currentSessionID: Int64?

    /// A running A/B experiment, if any. While set, the Test tab runs scheduled blocks
    /// instead of free-choice tests.
    public var experiment: RunningExperiment?

    public init(store: Store) {
        self.store = store
        let coordinator = CaptureCoordinator(store: store)
        self.capture = coordinator
        self.engine = TestEngine()
        self.background = BackgroundMonitor(capture: coordinator, store: store)
        self.config = TestConfig()
        if let stored = (try? store.setting("palette")) ?? nil { palette = Palettes.named(stored) }
        reloadProfiles()
    }

    public func start() {
        capture.start()
        capture.listeners["test-engine"] = { [weak self] event in
            self?.engine.recordPhysical(event)
        }
        // Only resumes if it was explicitly switched on before. It never starts on its own.
        if background.wasEnabledPreviously { background.setEnabled(true) }
        loadTest()
    }

    public func reloadProfiles() {
        do { profiles = try store.profiles() }
        catch { lastError = String(describing: error) }
    }

    public func profileName(_ id: Int64?) -> String {
        guard let id else { return "Unassigned" }
        return profiles.first { $0.id == id }?.name ?? "Keyboard \(id)"
    }

    // MARK: - Experiments

    public func beginExperiment(profileA: Int64, profileB: Int64, pairs: Int,
                                mode: TestMode, corpus: CorpusKind) {
        let blocks = ExperimentPlanner.plan(profileA: profileA, profileB: profileB, pairs: pairs)
        guard !blocks.isEmpty else { return }
        experiment = RunningExperiment(profileA: profileA, profileB: profileB,
                                       blocks: blocks, mode: mode, corpus: corpus)
        section = .test
        loadCurrentBlock()
    }

    public func cancelExperiment() {
        experiment = nil
        loadTest()
    }

    /// Loads the prompt for the current scheduled block, using that block's fixed seed
    /// so both keyboards get identical text.
    public func loadCurrentBlock() {
        guard let e = experiment, let block = e.current else {
            experiment = nil
            loadTest()
            return
        }
        var c = TestConfig(mode: e.mode, corpus: e.corpus, options: config.options,
                           seed: block.seed)
        c.customBody = config.customBody
        config = c
        currentSessionID = nil
        do {
            try engine.load(config: c) { [weak self] result in self?.persist(result) }
        } catch { lastError = String(describing: error) }
    }

    /// True when the keyboard being typed on is not the one this block is scheduled for.
    public var isOnWrongKeyboardForBlock: Bool {
        guard let e = experiment, let block = e.current,
              let active = capture.activeProfileID else { return false }
        return active != block.profileID
    }

    // MARK: - Test lifecycle

    public func loadTest(newSeed: Bool = true) {
        var c = config
        if newSeed { c.seed = SeededRandom.newSeed() }
        c.presetWords = c.corpus == .drill ? buildDrill(seed: c.seed, count: c.mode.wordBudget) : nil
        config = c
        currentSessionID = nil
        do {
            try engine.load(config: c) { [weak self] result in
                self?.persist(result)
            }
        } catch {
            lastError = String(describing: error)
        }
    }

    /// Advances an experiment if one is running, otherwise loads a fresh free-choice test.
    public func nextTest() {
        if experiment != nil { loadCurrentBlock() } else { loadTest() }
    }

    /// Builds a weakness-weighted drill from the active keyboard's own bigram history.
    ///
    /// Returns nil when there is nothing measured yet, which makes the test fall back to
    /// ordinary common words rather than presenting a drill built on no evidence.
    public func buildDrill(seed: UInt64, count: Int) -> [String]? {
        guard let profileID = capture.activeProfileID ?? profiles.first?.id,
              let bigrams = try? Analytics.bigramStats(store: store, profileID: profileID, minN: 5),
              bigrams.count >= 10,
              let pool = try? CorpusLoader.shared.words("english-1k.txt")
        else { return nil }
        return DrillGenerator.generate(pool: pool, bigrams: bigrams, count: count, seed: seed)
    }

    /// How much measured material the drill has to work from.
    public var drillReadiness: (pairs: Int, isReady: Bool) {
        guard let profileID = capture.activeProfileID ?? profiles.first?.id,
              let bigrams = try? Analytics.bigramStats(store: store, profileID: profileID, minN: 5)
        else { return (0, false) }
        return (bigrams.count, bigrams.count >= 10)
    }

    public func repeatTest() {
        currentSessionID = nil
        do { try engine.restart() } catch { lastError = String(describing: error) }
    }

    public func apply(_ change: (inout TestConfig) -> Void) {
        var c = config
        change(&c)
        config = c
        loadTest()
    }

    /// Called on the first keystroke, so the session row records the keyboard that was
    /// actually used rather than whichever one happened to be active when the prompt
    /// was drawn.
    public func ensureSession() {
        guard currentSessionID == nil else { return }
        let deviceID = engine.activeDeviceID ?? capture.activeDeviceID
        let profileID = deviceID.flatMap { capture.profileForDevice[$0] }
        do {
            currentSessionID = try store.createSession(
                profileID: profileID, deviceID: deviceID, config: config,
                promptText: engine.words.joined(separator: " "))
        } catch {
            lastError = String(describing: error)
        }
    }

    private func persist(_ result: TestResult) {
        ensureSession()
        guard let id = currentSessionID else { return }
        // Attribute to whichever keyboard did most of the typing, which is only
        // knowable once the test is over.
        if let dominant = engine.correlator.dominantDevice(),
           let profileID = capture.profileForDevice[dominant.deviceID] {
            _ = try? store.db.run("UPDATE session SET profile_id = ?, device_id = ? WHERE id = ?",
                                  [.init(profileID), .text(dominant.deviceID), .init(id)])
        }
        do {
            try store.finish(sessionID: id, result: result, keystrokes: engine.state.keystrokes)
            try Analytics.rollUp(store: store, sessionID: id,
                                 words: engine.state.attemptedWords())
        } catch {
            lastError = String(describing: error)
        }
        if experiment != nil { recordBlockResult(sessionID: id, wpm: result.wpmNet) }
        reloadProfiles()
    }

    private func recordBlockResult(sessionID: Int64, wpm: Double) {
        guard var e = experiment, let block = e.current else { return }
        _ = try? store.db.run("UPDATE session SET is_warmup = ?, block_id = ? WHERE id = ?",
                              [.init(block.isWarmup), .init(block.blockIndex), .init(sessionID)])
        if !block.isWarmup { e.results[block.blockIndex] = (wpm, Int(sessionID)) }
        e.position += 1
        experiment = e
    }

    /// Keyboards used in the finished test, when more than one contributed. A split
    /// session is not comparable data and the result view says so.
    public var lastSessionDeviceMix: [(name: String, share: Double)] {
        engine.correlator.deviceMix().map { entry in
            let name = capture.device(id: entry.deviceID)?.displayName
                ?? profileName(capture.profileForDevice[entry.deviceID])
            return (name, entry.share)
        }
    }
}
