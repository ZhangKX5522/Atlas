// swift-tools-version: 6.0
import PackageDescription

// The Xcode project builds the signed app and disk image. SwiftPM provides a local
// test entry point that can run the same sources without systemwide UI automation.
let package = Package(
    name: "Atlas",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Atlas", path: "Atlas", exclude: ["Assets.xcassets"], resources: [.process("Resources")]),
        .testTarget(name: "AtlasTests", dependencies: ["Atlas"], path: "AtlasTests")
    ]
)
