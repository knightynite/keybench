import SwiftUI

public struct TestView: View {
    @Environment(\.palette) private var palette
    @Bindable var app: AppState

    public init(app: AppState) { self.app = app }

    public var body: some View {
        VStack(spacing: 0) {
            if app.capture.status.isRunning {
                header
                Divider()
            }

            if !app.capture.status.isRunning {
                PermissionView(app: app)
            } else if app.engine.phase == .finished, let r = app.engine.result {
                ResultView(app: app, result: r)
            } else {
                promptSurface
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 16) {
            ModePicker(app: app)
            Spacer()
            KeyboardBadge(app: app)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    // MARK: - Typing surface

    @ViewBuilder
    private var experimentBanner: some View {
        if let e = app.experiment, let block = e.current {
            let target = app.profileName(block.profileID)
            HStack(spacing: 10) {
                Image(systemName: app.isOnWrongKeyboardForBlock
                      ? "exclamationmark.triangle.fill" : "arrow.left.arrow.right.circle.fill")
                    .foregroundStyle(app.isOnWrongKeyboardForBlock ? .orange : palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.isOnWrongKeyboardForBlock
                         ? "Switch to \(target) before typing"
                         : "Block \(e.position + 1) of \(e.blocks.count) on \(target)")
                        .font(.system(size: 12, weight: .medium))
                    Text(block.isWarmup
                         ? "Warm-up, not counted. It absorbs the cost of changing keyboards."
                         : "Measured block, \(e.completedPairs) pairs complete")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop") { app.cancelExperiment() }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill((app.isOnWrongKeyboardForBlock ? Color.orange : palette.accent).opacity(0.12)))
            .frame(maxWidth: 980)
            .padding(.horizontal, 40)
        }
    }

    private var promptSurface: some View {
        VStack(spacing: 28) {
            experimentBanner
            liveIndicators
            PromptText(engine: app.engine)
                .padding(.horizontal, 40)
                .frame(maxWidth: 980)
            footerHints
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 32)
        .contentShape(Rectangle())
        .captureKeystrokes(
            isActive: app.engine.phase != .finished,
            onInput: { kind, ns in
                app.ensureSession()
                app.engine.input(kind, nsEventNS: ns)
            },
            onEscape: { app.repeatTest() },
            onTab: { app.nextTest() })
    }

    private var liveIndicators: some View {
        HStack(alignment: .firstTextBaseline, spacing: 32) {
            if let remaining = app.engine.remaining {
                indicator(String(Int(ceil(remaining))), "seconds left", palette.accent)
            } else {
                indicator("\(app.engine.state.currentIndex)/\(wordTarget)", "words", palette.accent)
            }
            indicator(String(Int(app.engine.liveWPM.rounded())), "wpm")
            indicator(String(format: "%.0f%%", app.engine.liveAccuracy), "accuracy",
                      app.engine.liveAccuracy >= 97 ? palette.good : .primary)
            Spacer()
            ProgressView(value: app.engine.progress)
                .frame(width: 160)
                .opacity(app.engine.phase == .running ? 1 : 0.25)
        }
        .frame(maxWidth: 980)
        .padding(.horizontal, 40)
    }

    private var wordTarget: Int {
        if case .words(let n) = app.engine.config.mode { return n }
        return app.engine.words.count
    }

    private func indicator(_ value: String, _ label: String, _ tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var footerHints: some View {
        HStack(spacing: 18) {
            hint("esc", "repeat same text")
            hint("tab", "new test")
            if app.engine.phase == .running, case .zen = app.engine.config.mode {
                Button("Finish") { app.engine.finish() }.controlSize(.small)
            }
            Spacer()
            if app.engine.phase == .running, app.engine.correlationRate < 0.9 {
                Label(String(format: "%.0f%% of keystrokes attributed",
                             app.engine.correlationRate * 100),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: 980)
        .padding(.horizontal, 40)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The prompt, coloured per character.
///
/// Only a window of words around the cursor is rendered. A 120-second test generates
/// several hundred words, and one view per character across all of them makes every
/// keystroke re-lay-out thousands of views.
struct PromptText: View {
    let engine: TestEngine

    /// Words held before the cursor once the window has started advancing.
    private static let lookBehind = 12
    private static let windowSize = 60
    /// How close the cursor may get to the end of the window before it jumps forward.
    private static let advanceMargin = 18

    /// The window advances in jumps rather than tracking the cursor word by word.
    /// A window anchored to `currentIndex` re-lays-out and shifts every single word,
    /// which is unreadable while typing.
    @State private var windowStart = 0

    var body: some View {
        let index = engine.state.currentIndex
        let end = min(engine.words.count, windowStart + Self.windowSize)

        FlowLayout(spacing: 12, lineSpacing: 14) {
            ForEach(windowStart..<max(windowStart, end), id: \.self) { i in
                WordView(word: engine.state.typedWords[i], isCurrent: i == index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(nil, value: index)
        .onChange(of: index) { _, i in reposition(for: i) }
        .onChange(of: engine.words.count) { _, _ in windowStart = 0 }
        .onAppear { reposition(for: index) }
    }

    private func reposition(for index: Int) {
        if index >= windowStart + Self.windowSize - Self.advanceMargin {
            windowStart = max(0, index - Self.lookBehind)
        } else if index < windowStart {
            // Backspacing into the previous word can walk the cursor off the top.
            windowStart = max(0, index - Self.lookBehind)
        }
    }
}

struct WordView: View {
    @Environment(\.palette) private var palette
    let word: TypedWord
    let isCurrent: Bool

    var body: some View {
        let expected = Array(word.expected)
        let typed = Array(word.typed)

        HStack(spacing: 0) {
            ForEach(0..<max(expected.count, typed.count), id: \.self) { i in
                character(i, expected, typed)
            }
            if isCurrent, typed.count >= expected.count {
                Caret()
            }
        }
        .overlay(alignment: .bottom) {
            // A finished word that is wrong keeps a marker, so errors stay visible
            // after the cursor has moved on.
            if !isCurrent, !word.typed.isEmpty, !word.isCorrect {
                Rectangle().fill(palette.incorrect.opacity(0.7)).frame(height: 2)
                    .offset(y: 3)
            }
        }
    }

    @ViewBuilder
    private func character(_ i: Int, _ expected: [Character], _ typed: [Character]) -> some View {
        if i < typed.count && i < expected.count {
            // No caret here. The cursor belongs before the *next* character, which the
            // untyped branch below draws; putting one on the last typed character too
            // renders a second caret one position behind the real one.
            charText(String(expected[i]),
                     typed[i] == expected[i] ? palette.correct : palette.incorrect)
        } else if i < typed.count {
            // Typed past the end of the word: an "extra" character.
            charText(String(typed[i]), palette.extra)
        } else {
            charText(String(expected[i]), palette.untyped,
                     showCaret: isCurrent && i == typed.count)
        }
    }

    private func charText(_ s: String, _ color: Color, showCaret: Bool = false) -> some View {
        Text(s)
            .font(Theme.mono)
            .foregroundStyle(color)
            .overlay(alignment: .leading) { if showCaret { Caret() } }
    }
}

struct Caret: View {
    @Environment(\.palette) private var palette
    @State private var on = true
    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(palette.accent)
            .frame(width: 2, height: 30)
            .opacity(on ? 1 : 0.15)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    on = false
                }
            }
    }
}

struct KeyboardBadge: View {
    @Environment(\.palette) private var palette
    let app: AppState

    var body: some View {
        let device = app.capture.activeDevice ?? app.capture.devices.first
        HStack(spacing: 7) {
            Image(systemName: device?.transport == .bluetooth ? "keyboard.badge.ellipsis" : "keyboard")
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(device?.displayName ?? "No keyboard detected")
                    .font(.system(size: 12, weight: .medium))
                if let d = device {
                    Text(app.profileName(app.capture.profileForDevice[d.id]))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if device?.isLikelyReceiver == true {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("This is a wireless receiver. Every keyboard paired to it looks identical, so attribute results by hand.")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }
}

struct ModePicker: View {
    @Bindable var app: AppState

    var body: some View {
        HStack(spacing: 14) {
            Picker("", selection: modeBinding) {
                Text("15s").tag(TestMode.time(15))
                Text("30s").tag(TestMode.time(30))
                Text("60s").tag(TestMode.time(60))
                Text("120s").tag(TestMode.time(120))
                Divider()
                Text("10 words").tag(TestMode.words(10))
                Text("25 words").tag(TestMode.words(25))
                Text("50 words").tag(TestMode.words(50))
                Text("100 words").tag(TestMode.words(100))
                Divider()
                Text("Quote").tag(TestMode.quote)
                Text("Zen").tag(TestMode.zen)
            }
            .labelsHidden().frame(width: 110)

            Picker("", selection: corpusBinding) {
                Text("English 1k").tag(CorpusKind.english1k)
                Text("English 10k").tag(CorpusKind.english10k)
                Text("Quotes").tag(CorpusKind.quotes(.all))
                Divider()
                Text("Swift").tag(CorpusKind.code("swift"))
                Text("Python").tag(CorpusKind.code("python"))
                Text("JavaScript").tag(CorpusKind.code("js"))
                Divider()
                Text("Weak pairs (drill)").tag(CorpusKind.drill)
                Text("Custom text...").tag(CorpusKind.custom("Custom"))
            }
            .labelsHidden().frame(width: 160)

            Toggle("123", isOn: numbersBinding).toggleStyle(.button).controlSize(.small)
                .help("Mix numbers into the prompt")
            Toggle("!?", isOn: punctuationBinding).toggleStyle(.button).controlSize(.small)
                .help("Add punctuation and capitalisation")

            if app.config.corpus == .drill {
                let readiness = app.drillReadiness
                Text(readiness.isReady
                     ? "\(readiness.pairs) key pairs measured"
                     : "needs more data, using common words")
                    .font(.caption2)
                    .foregroundStyle(readiness.isReady ? Color.secondary : Color.orange)
            }
        }
        .sheet(isPresented: $showCustomEditor) {
            CustomTextEditor(app: app, isPresented: $showCustomEditor)
        }
    }

    @State private var showCustomEditor = false

    private var modeBinding: Binding<TestMode> {
        Binding(get: { app.config.mode },
                set: { m in
                    // Quote mode has to switch the corpus too, or it generates words.
                    app.apply { c in
                        c.mode = m
                        if m == .quote { c.corpus = .quotes(.all) }
                        else if case .quotes = c.corpus { c.corpus = .english1k }
                    }
                })
    }
    private var corpusBinding: Binding<CorpusKind> {
        Binding(get: { app.config.corpus },
                set: { k in
                    if case .custom = k { showCustomEditor = true; return }
                    app.apply { c in
                        c.corpus = k
                        if case .quotes = k { c.mode = .quote }
                        else if c.mode == .quote { c.mode = .time(60) }
                    }
                })
    }
    private var numbersBinding: Binding<Bool> {
        Binding(get: { app.config.options.numbers },
                set: { v in app.apply { $0.options.numbers = v } })
    }
    private var punctuationBinding: Binding<Bool> {
        Binding(get: { app.config.options.punctuation },
                set: { v in app.apply { $0.options.punctuation = v } })
    }
}
