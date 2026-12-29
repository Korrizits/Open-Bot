// swift-tools-version: 6.2
import PackageDescription

// The same platform-neutral sources are built directly into the iPhone app.
// Tests run on macOS without a phone, simulator runtime, or signing account.
let package = Package(
    name: "OpenBotCore",
    platforms: [.macOS(.v26), .iOS(.v26)],
    targets: [
        .target(name: "OpenBotCore", path: "Core"),
        .testTarget(name: "OpenBotCoreTests", dependencies: ["OpenBotCore"], path: "Tests"),
    ]
)
