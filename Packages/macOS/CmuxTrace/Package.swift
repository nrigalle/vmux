// swift-tools-version: 6.0

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "CmuxTrace",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "CmuxTrace",
            targets: ["CmuxTrace"]
        ),
    ],
    targets: [
        .target(
            name: "CmuxTrace",
            resources: [.copy("Resources/TeamRoles"), .copy("Resources/ClaudeTransport")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CmuxTraceTests",
            dependencies: ["CmuxTrace"],
            swiftSettings: swiftSettings
        ),
    ]
)
