// swift-tools-version: 6.0
// The app's own adapters of EtLink's generated types (App/Shared/Iroh.swift,
// App/Shared/EtLinkTurns.swift) and the live state that Home and Read build
// on them, against Vendor/etd's fixtures, with the real EtLink library
// (Board #402). ETCore's own tests stay without the binary. scripts/check
// protocol-contract runs it on this Mac and on the iOS Simulator.
import PackageDescription

let package = Package(
    name: "EtLinkAdapterTests",
    platforms: [.macOS(.v15), .iOS(.v18)],
    dependencies: [
        .package(path: "../../ETCore"),
        .package(path: "../../Vendor/etd/apple/EtLink"),
    ],
    targets: [
        /// App/Shared's files, compiled as the app compiles them (links).
        .target(
            name: "AppShared",
            dependencies: [
                .product(name: "ETCore", package: "ETCore"),
                .product(name: "EtLink", package: "EtLink"),
            ]
        ),
        .testTarget(
            name: "AdapterTests",
            dependencies: [
                "AppShared",
                .product(name: "ETCore", package: "ETCore"),
                .product(name: "EtLink", package: "EtLink"),
            ]
        ),
    ]
)
