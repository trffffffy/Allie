// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Allie",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(path: "Packages/AllieKit")
    ],
    targets: [
        .target(
            name: "MusiqueBridge",
            path: "Sources/MusiqueBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("ScriptingBridge")
            ]
        ),
        .executableTarget(
            name: "Allie",
            dependencies: [
                "MusiqueBridge",
                .product(name: "AllieKit", package: "AllieKit"),
                .product(name: "DroppyKit", package: "AllieKit")
            ],
            path: "Sources/Allie",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("MusicKit"),
                .linkedFramework("ScriptingBridge")
            ]
        ),
        .testTarget(
            name: "AllieTests",
            dependencies: ["Allie"],
            path: "Tests/AllieTests"
        )
    ]
)
