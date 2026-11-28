// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Devtop",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Software updates: signed with the project's EdDSA key, no Apple Developer ID needed.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "Engine"),
        // The command-line tool, `devtop`.
        .executableTarget(name: "devtop", dependencies: ["Engine"], path: "Sources/devtop"),
        // The Mac app. Its binary is named DevtopApp so it can't clash with `devtop` on a case-insensitive disk;
        // scripts/bundle.sh installs it as Devtop.app/Contents/MacOS/Devtop.
        .executableTarget(name: "DevtopApp", dependencies: ["Engine", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/App"),
        .testTarget(name: "EngineTests", dependencies: ["Engine"]),
    ]
)
