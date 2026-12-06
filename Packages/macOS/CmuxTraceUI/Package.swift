// swift-tools-version: 6.0

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "CmuxTraceUI",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "CmuxTraceUI",
            targets: ["CmuxTraceUI"]
        ),
    ],
    dependencies: [
        .package(path: "../CmuxFoundation"),
        .package(path: "../CmuxTrace"),
        // LaTeX formulas in hub messages, drawn natively (agreed plan, item 57). MIT.
        .package(url: "https://github.com/mgriebling/SwiftMath", from: "1.7.3"),
    ],
    targets: [
        .target(
            name: "CmuxTraceUI",
            dependencies: [
                .product(name: "CmuxFoundation", package: "CmuxFoundation"),
                .product(name: "CmuxTrace", package: "CmuxTrace"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ],
            resources: [
                .process("Resources/Localizable.xcstrings"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CmuxTraceUITests",
            dependencies: ["CmuxTraceUI"],
            swiftSettings: swiftSettings
        ),
    ]
)
