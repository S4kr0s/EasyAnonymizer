// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EasyAnonymizer",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/S4kr0s/EasyKit.git", from: "1.0.0")
    ],
    targets: [
        // Reading, finding, replacing and checking. No UI, no network.
        .target(
            name: "AnonymizerCore",
            dependencies: ["CArchive"],
            path: "Sources/AnonymizerCore",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // Declarations for the libarchive that ships with macOS (the SDK has the library but no header).
        .systemLibrary(name: "CArchive", path: "Sources/CArchive"),
        .executableTarget(
            name: "EasyAnonymizer",
            dependencies: [
                "AnonymizerCore",
                "FinderRequest",
                .product(name: "EasyKit", package: "EasyKit"),
                .product(name: "EasyUpdater", package: "EasyKit")
            ],
            path: "Sources/EasyAnonymizer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // What the Finder menu tells the app.
        .target(name: "FinderRequest", path: "Sources/FinderRequest", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "EasyAnonymizerFinder",
            dependencies: ["FinderRequest"],
            path: "Sources/FinderExtension",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Command line version: the leak test drives it, and it works on its own.
        .executableTarget(
            name: "anonymize",
            dependencies: ["AnonymizerCore"],
            path: "Sources/anonymize",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AnonymizerCoreTests",
            dependencies: ["AnonymizerCore", "FinderRequest"],
            path: "Tests/AnonymizerCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
