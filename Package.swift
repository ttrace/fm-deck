// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FMDeck",
    platforms: [
        .macOS("26.0"),
        .iOS("26.0")
    ],
    products: [
        .library(name: "DeckCore", targets: ["DeckCore"]),
        .executable(name: "fmdeck", targets: ["FMDeckCLI"]),
        .executable(name: "FMDeckMacApp", targets: ["FMDeckMacApp"])
    ],
    targets: [
        .target(name: "DeckCore"),
        .executableTarget(
            name: "FMDeckCLI",
            dependencies: ["DeckCore"]
        ),
        .executableTarget(
            name: "FMDeckMacApp",
            dependencies: ["DeckCore"],
            swiftSettings: [
                .unsafeFlags(["-parse-as-library"])
            ]
        ),
        .testTarget(
            name: "DeckCoreTests",
            dependencies: ["DeckCore"]
        )
    ]
)
