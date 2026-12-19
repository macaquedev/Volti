// swift-tools-version: 6.0

import PackageDescription

// Keep optimized builds for playback and drawing measurements. During rapid
// layout work, opt into SwiftPM's default debug settings for shorter rebuilds.
let fastDebug = Context.environment["VOLTI_FAST_DEBUG"] == "1"

let package = Package(
    name: "Volti",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "Volti",
            targets: ["Volti"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "Volti",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Resources/Fonts"), .copy("Resources/GRDB-LICENSE.txt")],
            swiftSettings: [
                .define("VOLTI_REMOTE", .when(configuration: .debug)),
            ] + (fastDebug ? [] : [.unsafeFlags(["-O"], .when(configuration: .debug))])
        ),
    ]
)
