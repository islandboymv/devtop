// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Devtop",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Software updates: signed with the project's EdDSA key, no Apple Developer ID needed.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
        // Local domains: the proxy, HTTPS and DNS that run in devtopd.
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.30.0"),
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.10.0"),
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.3.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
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
        // Local domains: a reverse proxy with HTTPS from Devtop's own certificate authority, a DNS server for the names, and the
        // control API the app and the command-line tool use. It runs in devtopd, a LaunchAgent, so domains work while the app is closed.
        .target(name: "LocalDomains", dependencies: [
            "Engine",
            .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"), .product(name: "NIOSSL", package: "swift-nio-ssl"),
            .product(name: "X509", package: "swift-certificates"), .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "SwiftASN1", package: "swift-asn1"),
        ]),
        .executableTarget(name: "devtopd", dependencies: ["LocalDomains"], path: "Sources/devtopd"),
        // The one part that runs as root: per-domain resolver files and forwarding ports 80 and 443 on Devtop's loopback address.
        .executableTarget(name: "devtop-helper", dependencies: ["Engine"], path: "Sources/Helper"),
        .testTarget(name: "EngineTests", dependencies: ["Engine"]),
        .testTarget(name: "LocalDomainsTests", dependencies: ["LocalDomains", .product(name: "X509", package: "swift-certificates"), .product(name: "SwiftASN1", package: "swift-asn1"),
                                                     .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio"),
                                                     .product(name: "NIOHTTP1", package: "swift-nio")]),
        .testTarget(name: "DevtopUITests", dependencies: ["DevtopUI", "Engine"]),
    ]
)
