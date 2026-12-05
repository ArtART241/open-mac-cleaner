// swift-tools-version: 6.0
import PackageDescription

// Size matters for a cleanup app: optimise release builds for size and strip dead code.
let sizeSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Osize"], .when(configuration: .release)),
]
let deadStrip: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release)),
]

let package = Package(
    name: "OpenMacCleaner",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OpenMacCleaner", targets: ["OpenMacCleaner"]),
        .executable(name: "omc", targets: ["omc"]),
    ],
    targets: [
        .target(name: "CleanerCore", swiftSettings: sizeSettings),
        .executableTarget(name: "OpenMacCleaner", dependencies: ["CleanerCore"],
                          swiftSettings: sizeSettings, linkerSettings: deadStrip),
        .executableTarget(name: "omc", dependencies: ["CleanerCore"],
                          swiftSettings: sizeSettings, linkerSettings: deadStrip),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
