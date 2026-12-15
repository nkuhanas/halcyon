// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Halcyon",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "halcyon-check", targets: ["Qualification"])
    ],
    targets: [
        .target(name: "DesktopCore", path: "packages/core"),
        .executableTarget(name: "Qualification", dependencies: ["DesktopCore"], path: "tests/qualification"),
    ],
    swiftLanguageModes: [.v6]
)
