// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AlertCalendar",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v13),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
    ],
    targets: [
        .target(name: "AlertCalendarDomain"),
        .executableTarget(
            name: "AlertCalendar",
            dependencies: [
                "AlertCalendarDomain",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/AlertCalendar",
            resources: [
                .process("Resources/Images"),
                .process("Resources/SlackEmojiCatalog.json"),
                .process("Resources/Localization"),
            ]
        ),
        .testTarget(
            name: "AlertCalendarTests",
            dependencies: ["AlertCalendar", "AlertCalendarDomain"],
            path: "Tests/AlertCalendarTests",
            resources: [.process("Fixtures")]
        ),
    ]
)
