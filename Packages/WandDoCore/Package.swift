// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WandDoCore",
    platforms: [
        .macOS("14.0"),
        .iOS("17.5"),
    ],
    products: [
        .library(name: "WandDoCore", targets: ["WandDoCore"]),
    ],
    targets: [
        .target(
            name: "WandDoCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "WandDoCoreTests",
            dependencies: ["WandDoCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
