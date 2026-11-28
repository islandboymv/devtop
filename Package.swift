// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Devtop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Engine"),
        // The command-line tool, `devtop`.
        .executableTarget(name: "devtop", dependencies: ["Engine"], path: "Sources/devtop"),
        // The Mac app. Its binary is named DevtopApp so it can't clash with `devtop` on a case-insensitive disk;
        // scripts/bundle.sh installs it as Devtop.app/Contents/MacOS/Devtop.
        .executableTarget(name: "DevtopApp", dependencies: ["Engine"], path: "Sources/App"),
        .testTarget(name: "EngineTests", dependencies: ["Engine"]),
    ]
)
