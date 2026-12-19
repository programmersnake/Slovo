// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Slovo",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SlovoCore",
            targets: ["SlovoCore"]
        ),
        .executable(
            name: "Slovo",
            targets: ["Slovo"]
        ),
        .executable(
            name: "SlovoTests",
            targets: ["SlovoTests"]
        )
    ],
    targets: [
        .target(
            name: "SlovoCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Slovo",
            dependencies: ["SlovoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("AVFoundation")
            ]
        ),
        .executableTarget(
            name: "SlovoTests",
            dependencies: ["SlovoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("JavaScriptCore")
            ]
        )
    ]
)
