// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "KeyBench",
    platforms: [.macOS(.v14)],
    targets: [
        // All logic lives in the library so the test target can import it.
        // Executable targets are not reliably @testable-importable.
        .target(
            name: "KeyBenchCore",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "KeyBench",
            dependencies: ["KeyBenchCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "KeyBenchTests",
            dependencies: ["KeyBenchCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
