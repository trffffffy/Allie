// swift-tools-version: 6.2
//
//  Package.swift
//  AllieKit
//
//  The SDK for building Wings — extensions that live inside Allie's
//  Dynamic Island, shelf, HUD, and Command Center surfaces on macOS.
//  Also retains the DroppyKit compatibility product so existing .droplet
//  extensions continue to build and run without changes.
//

import PackageDescription

let package = Package(
    name: "AllieKit",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        // Modern AllieKit SDK for building Wings (.wing bundles).
        .library(
            name: "AllieKit",
            targets: ["AllieKit"]
        ),
        // Legacy compatibility target for existing .droplet bundles.
        .library(
            name: "DroppyKit",
            targets: ["DroppyKit"]
        ),
        // Local development harness for testing Wings and droplets.
        .library(
            name: "DroppyKitHarness",
            targets: ["DroppyKitHarness"]
        )
    ],
    targets: [
        .target(
            name: "AllieKit",
            dependencies: ["DroppyKit"],
            path: "Sources/AllieKit",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "DroppyKit",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "DroppyKitHarness",
            dependencies: ["DroppyKit"],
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
