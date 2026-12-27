// swift-tools-version: 6.2
import PackageDescription

// scripts/fetch-engine.sh unpacks the pinned engine here.
let engineFrameworks = "\(Context.packageDirectory)/vendor/engine"

let package = Package(
    name: "Voussoir",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "VoussoirCore", targets: ["VoussoirCore"]),
        .executable(name: "Voussoir", targets: ["Voussoir"]),
    ],
    targets: [
        // Models, importers and decisions. No AppKit and no engine, so tests run without either.
        .target(name: "VoussoirCore"),
        // The engine's Objective-C header. Its classes are implemented inside the prebuilt framework.
        .target(
            name: "CraEngine",
            linkerSettings: [
                .unsafeFlags(["-F", engineFrameworks]),
                .linkedFramework("Cra Framework"),
                .linkedFramework("AppKit"),
            ]
        ),
        .executableTarget(
            name: "Voussoir",
            dependencies: ["CraEngine", "VoussoirCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "VoussoirCoreTests", dependencies: ["VoussoirCore"]),
    ]
)
