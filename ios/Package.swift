// swift-tools-version: 6.0
import PackageDescription

// Only for testing the app's rules without a simulator: `swift test` works on a Mac or on Linux.
// The app itself is built from project.yml.
let package = Package(
    name: "AirTVCore",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "AirTVCore", path: "AirTV/Core", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AirTVCoreTests", dependencies: ["AirTVCore"], path: "CoreTests", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
