// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "ClaudeBar",
    platforms: [
        .macOS(.v12)
    ],
    targets: [
        // Pure logic — no AppKit — so it can be unit-tested on any toolchain.
        .target(
            name: "ClaudeBarCore",
            path: "Sources/ClaudeBarCore"
        ),
        // The headless daemon: sockets, AppKit, BetterTouchTool bridge.
        .executableTarget(
            name: "ClaudeBar",
            dependencies: ["ClaudeBarCore"],
            path: "Sources/ClaudeBar"
        ),
        .testTarget(
            name: "ClaudeBarCoreTests",
            dependencies: ["ClaudeBarCore"],
            path: "Tests/ClaudeBarCoreTests"
        ),
    ]
)
