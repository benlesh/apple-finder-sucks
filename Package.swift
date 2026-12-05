// swift-tools-version: 6.0
// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import PackageDescription

// The app is called "Apple Finder Sucks" (AppInfo.swift and scripts/build-app.sh). The targets keep short names.
let package = Package(
    name: "AppleFinderSucks",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "FilesCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "StateMachine", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "FilesLogic", dependencies: ["FilesCore", "StateMachine"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "FilesApp", dependencies: ["FilesCore", "FilesLogic", "InstallerKit", "StateMachine"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "InstallerKit", dependencies: ["FilesCore", "FilesLogic"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "MachineGraphs", dependencies: ["FilesLogic", "StateMachine"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FilesCoreTests", dependencies: ["FilesCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "InstallerKitTests", dependencies: ["InstallerKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FilesLogicTests", dependencies: ["FilesCore", "FilesLogic", "StateMachine"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
