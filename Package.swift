// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Halcyon",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "halcyon-check", targets: ["Qualification"]),
        .executable(name: "halcyon", targets: ["Halcyon"]),
    ],
    targets: [
        .target(name: "DesktopCore", path: "packages/core"),
        .target(
            name: "LocalSystem", dependencies: ["DesktopCore"], path: "packages/system",
            linkerSettings: [.linkedLibrary("bsm")]),
        .target(
            name: "AeroSpaceReader", dependencies: ["DesktopCore", "LocalSystem"],
            path: "integrations/aerospace"),
        .target(name: "Observer", dependencies: ["DesktopCore", "LocalSystem"], path: "packages/runtime"),
        .executableTarget(
            name: "Halcyon", dependencies: ["DesktopCore", "LocalSystem", "Observer", "AeroSpaceReader"],
            path: "apps/cli"),
        .executableTarget(
            name: "Qualification",
            dependencies: ["DesktopCore", "AeroSpaceReader", "LocalSystem", "Observer"],
            path: "tests/qualification"),
    ],
    swiftLanguageModes: [.v6]
)
