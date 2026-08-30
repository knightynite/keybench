import SwiftUI
import AppKit
import KeyBenchCore

/// Real entry point. Dispatches to the CLI probe before SwiftUI starts, so the HID
/// layer can be inspected without launching a window.
///
/// `App.main()` is called explicitly rather than putting `@main` on the App itself,
/// because a top-level `main.swift` and `@main` cannot coexist.
@main
enum KeyBenchMain {
    static func main() {
        let args = Set(CommandLine.arguments.dropFirst())
        if !args.isDisjoint(with: CLIProbe.flags) {
            CLIProbe.run(args)
            exit(0)
        }
        KeyBenchApp.main()
    }
}

struct KeyBenchApp: App {
    @State private var app: AppState
    private let startupError: String?

    init() {
        var failure: String?
        let state: AppState
        do {
            state = AppState(store: try Store())
        } catch {
            failure = String(describing: error)
            // An in-memory store keeps the app usable enough to show the error and
            // reach Settings, rather than crashing on launch.
            state = AppState(store: try! Store(path: ":memory:"))
        }
        _app = State(initialValue: state)
        startupError = failure
    }

    var body: some Scene {
        WindowGroup {
            ContentView(app: app)
                .alert("Could not open the database",
                       isPresented: .constant(startupError != nil)) {
                    Button("OK") {}
                } message: {
                    Text(startupError ?? "")
                }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Test") { app.loadTest() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Repeat Test") { app.repeatTest() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}
