// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Rune",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(name: "RuneCore", targets: ["RuneCore"]),
        .executable(name: "Rune", targets: ["RuneApp"]),
        .executable(name: "rune-cli", targets: ["RuneCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        .target(
            name: "RuneCore",
            path: "Sources/RuneCore"
        ),
        .executableTarget(
            name: "RuneApp",
            dependencies: [
                "RuneCore",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS]))
            ],
            path: "Sources/RuneApp",
            linkerSettings: [
                .linkedFramework("Carbon", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "RuneCLI",
            dependencies: ["RuneCore"],
            path: "Sources/RuneCLI"
        ),
        .testTarget(
            name: "RuneCoreTests",
            dependencies: ["RuneCore"],
            path: "Tests/RuneCoreTests"
        )
    ]
)
