// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Perch",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Perch"),
        .testTarget(name: "PerchTests", dependencies: ["Perch"]),
    ],
    swiftLanguageModes: [.v5]
)
