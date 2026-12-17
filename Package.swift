// swift-tools-version: 6.0

import PackageDescription

// The standalone Mac app stages resources in Contents/Resources itself.
// Ordinary SwiftPM clients and Xcode's iOS build keep their resource bundles.
let standaloneMac = Context.environment["ATLAS_STANDALONE_MAC_RESOURCES"] == "1"
let appSettings: [SwiftSetting] = standaloneMac ? [.define("ATLAS_STANDALONE_MAC")] : []
let appExcludes = standaloneMac ? ["Resources"] : []

let package = Package(
    name: "RailwayAtlas",
    defaultLocalization: "zh-Hans",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "RailwayCore", targets: ["RailwayCore"]),
        .executable(name: "RailwayAtlasCheck", targets: ["RailwayAtlasCheck"]),
        .executable(
            name: "RailwayAtlas",
            targets: ["RailwayAtlas"]
        )
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "RailwayCore", dependencies: ["CSQLite"], exclude: appExcludes,
                resources: standaloneMac ? [] : [.process("Resources")], swiftSettings: appSettings),
        .executableTarget(
            name: "RailwayAtlas",
            dependencies: ["RailwayCore"],
            path: "Sources/RailwayAtlas",
            exclude: appExcludes,
            resources: standaloneMac ? [] : [.copy("Resources")], swiftSettings: appSettings
        ),
        .executableTarget(
            name: "RailwayAtlasCheck",
            dependencies: ["RailwayCore", "CSQLite"],
            path: "Checks",
            exclude: ["check-rail-games-installed.cjs", "iOSStationBoardUITests.swift"]
        )
    ]
)
