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
        // The Mac app's code, as a library so Xcode can show live SwiftUI previews of its views.
        .target(name: "DevtopUI", dependencies: ["Engine", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/App"),
        // The Mac app itself: one line that starts DevtopUI. Its binary is named DevtopApp so it can't clash with
        // `devtop` on a case-insensitive disk; scripts/bundle.sh installs it as Devtop.app/Contents/MacOS/Devtop.
        .executableTarget(name: "DevtopApp", dependencies: ["DevtopUI"], path: "Sources/Main"),
        // The widget extension: packaged as Devtop.app/Contents/PlugIns/DevtopWidgets.appex by the build scripts.
        // Linked like Xcode's app-extension targets: with the extension entry point, which sets up the main actor
        // before WidgetKit starts (without it macOS launches the widget and it stops straight away).
        .executableTarget(name: "DevtopWidgets", dependencies: ["Engine"], path: "Sources/Widgets",
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        .testTarget(name: "EngineTests", dependencies: ["Engine"]),
        .testTarget(name: "DevtopUITests", dependencies: ["DevtopUI", "Engine"]),
    ]
)
