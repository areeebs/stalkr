// swift-tools-version:6.2
import PackageDescription

// Swift language mode stays .v5 (not the new Swift 6 strict-concurrency
// default that 6.2 tools-version would otherwise imply) — this app predates
// Swift Concurrency and doesn't need the new checking; only the newer
// platform/tools version is needed here, for SwiftUI's Liquid Glass APIs.
let package = Package(
    name: "Sentinel",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "SentinelCore",
            path: "Sources/SentinelCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SentinelCLI",
            dependencies: ["SentinelCore"],
            path: "Sources/SentinelCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Sentinel",
            dependencies: ["SentinelCore"],
            path: "Sources/Sentinel",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "StalkrDNSHelper",
            dependencies: ["SentinelCore"],
            path: "Sources/StalkrDNSHelper",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
