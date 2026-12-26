// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ETCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ETCore", targets: ["ETCore"]),
        .library(name: "ETOnboarding", targets: ["ETOnboarding"]),
    ],
    targets: [
        /// Saved servers, manymux names, Claude transcripts. No dependencies, no I/O.
        .target(name: "ETCore"),
        /// E.T. for macOS: drives the bundled `etd` CLI (docs/PLAN-macos.md §4.2).
        /// Shared by the app and scripts/mac-onboarding-test.
        .target(name: "ETOnboarding"),
        .testTarget(
            name: "ETCoreTests",
            dependencies: ["ETCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "ETOnboardingTests", dependencies: ["ETOnboarding"]),
        /// The app's types for etd's JSON (links to App/Shared) read etd's own
        /// examples (Vendor/etd, Board #307). The app's transcript follower
        /// and its Read page (links too) read a simulated archive (Board #344, #345).
        .testTarget(name: "AppTypesTests", dependencies: ["ETCore"]),
    ]
)
