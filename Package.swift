// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeskPulse",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "DeskPulse", targets: ["DeskPulse"])
    ],
    targets: [
        .target(name: "DeskPulseKit"),
        .executableTarget(name: "DeskPulse", dependencies: ["DeskPulseKit"]),
        .testTarget(name: "DeskPulseTests", dependencies: ["DeskPulseKit"])
    ],
    swiftLanguageModes: [.v5]
)
