// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Allie",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(path: "Extentiones/Alliekit-main")
    ],
    targets: [
        .executableTarget(
            name: "Allie",
            dependencies: [
                .product(name: "DroppyKit", package: "Alliekit-main")
            ],
            path: "Sources/Allie",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
