// swift-tools-version: 6.2
//
//  Package.swift
//  AllieKit
//
//  The SDK for building Wings — extensions that live inside Allie's
//  Dynamic Island, shelf, HUD, and Command Center surfaces on macOS.
//

import PackageDescription

let package = Package(
    name: "AllieKit",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AllieKit",
            targets: ["AllieKit"]
        ),
        .library(
            name: "AllieKitHarness",
            targets: ["AllieKitHarness"]
        )
    ],
    targets: [
        .target(
            name: "AllieKit",
            path: "Sources/AllieKit",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AllieKitHarness",
            dependencies: ["AllieKit"],
            path: "Sources/AllieKitHarness",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .defaultIsolation(MainActor.self)
            ]
        )
    ]
)
