// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Halcyon",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "halcyon-ui-check", targets: ["DesktopUIChecks"]),
        .executable(name: "halcyon-activity", targets: ["ActivityTool"]),
        .executable(name: "halcyon-activity-check", targets: ["ActivityChecks"]),
        .executable(name: "halcyon-capture", targets: ["CaptureApp"]),
        .executable(name: "halcyon-capture-check", targets: ["CaptureChecks"]),
        .executable(name: "halcyon-profile", targets: ["ProfileTool"]),
        .executable(name: "halcyon-wm", targets: ["WindowManager"]),
        .executable(name: "halcyon-wm-check", targets: ["WindowManagerChecks"]),
        .executable(name: "halcyon-bar", targets: ["StatusBar"]),
        .executable(name: "halcyon-bar-check", targets: ["BarChecks"]),
        .executable(name: "halcyon-meters", targets: ["Meters"]),
        .executable(name: "halcyon-meters-check", targets: ["MeterChecks"]),
        .executable(name: "halcyon-inventory-check", targets: ["InventoryChecks"]),
        .executable(name: "halcyon-shadow-check", targets: ["ShadowChecks"]),
        .executable(name: "halcyon-delegation-ipc-check", targets: ["DelegationIPCChecks"]),
        .executable(name: "halcyon-workflows-check", targets: ["WorkflowChecks"]),
        .executable(name: "halcyon-shadow", targets: ["ShadowDesktop"]),
        .executable(name: "halcyon-plan-fixtures", targets: ["PlannerFixtures"]),
        .executable(name: "halcyon-delegation-check", targets: ["DelegationChecks"]),
        .executable(name: "halcyon-simulator-check", targets: ["SimulatorChecks"]),
        .executable(name: "halcyon-desktop-check", targets: ["DesktopChecks"]),
        .executable(name: "halcyon-preview", targets: ["DesktopPreview"]),
        .executable(name: "halcyon-check", targets: ["Qualification"]),
        .executable(name: "halcyon", targets: ["Halcyon"]),
    ],
    targets: [
        .target(name: "HalcyonNotifications", dependencies: ["HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents"],
                path: "packages/notifications"),
        .executableTarget(name: "DesktopUIChecks",
                          dependencies: ["HalcyonUI", "HalcyonAppearance", "HalcyonActivity", "HalcyonEvents", "HalcyonNotifications", "OfflineMetrics"],
                          path: "tests/desktop-ui"),
        .target(name: "HalcyonEvents", path: "packages/events"),
        .target(name: "HalcyonActivity", dependencies: ["HalcyonEvents"], path: "packages/activity"),
        .target(name: "ActivityRead", dependencies: ["HalcyonActivity"], path: "tools/activity-read"),
        .executableTarget(name: "ActivityTool", dependencies: ["HalcyonEvents", "HalcyonActivity", "ActivityRead"], path: "apps/activity"),
        .executableTarget(name: "ActivityChecks", dependencies: ["HalcyonEvents", "HalcyonActivity", "ActivityRead"], path: "tests/activity"),
        .target(name: "CaptureMedia", path: "packages/capture"),
        .target(name: "CaptureUI", dependencies: ["CaptureMedia", "HalcyonUI", "HalcyonAppearance"], path: "integrations/capture-ui"),
        .executableTarget(name: "CaptureApp", dependencies: ["HalcyonEvents", "HalcyonActivity", "CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "DesktopProfile"],
                          path: "apps/capture"),
        .executableTarget(name: "CaptureChecks", dependencies: ["CaptureMedia", "CaptureUI", "HalcyonUI", "HalcyonAppearance", "OfflineMetrics"],
                          path: "tests/capture"),
        .target(name: "DesktopProfile", path: "packages/profile"),
        .executableTarget(name: "ProfileTool", dependencies: ["DesktopProfile", "OwnerDesktop"], path: "apps/profile"),
        .target(name: "OwnerDesktop", dependencies: ["DesktopCore", "WindowPlanner"], path: "packages/wm"),
        .target(name: "WindowSession", dependencies: ["HalcyonActivity", "HalcyonAppearance", "HalcyonUI", "DesktopProfile", "OwnerDesktop", "DesktopCore", "WindowPlanner",
            "WorkspaceReports", "BarChild", "BarSession"], path: "apps/wm-session"),
        .executableTarget(name: "WindowManager", dependencies: ["WindowSession"], path: "apps/wm"),
        .executableTarget(name: "WindowManagerChecks", dependencies: ["DesktopProfile", "OwnerDesktop", "WindowPlanner",
            "DesktopCore", "WindowSession", "WorkspaceReports", "OfflineMetrics"], path: "tests/wm"),
        .target(
            name: "WindowInventory",
            dependencies: ["DesktopCore"],
            path: "packages/inventory"),
        .executableTarget(
            name: "StatusBar",
            dependencies: ["HalcyonNotifications", "HalcyonEvents", "HalcyonActivity", "DesktopProfile", "BarSession", "BarChild", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters"],
            path: "apps/bar"),
        .target(name: "BarSession", dependencies: ["BarChild"], path: "integrations/bar-session",
            linkerSettings: [.linkedLibrary("bsm")]),
        .target(name: "BarMemory", dependencies: ["HalcyonUI"], path: "integrations/bar-memory"),
        .target(name: "BarChild", path: "integrations/bar-child"),
        .target(name: "BarHardware", dependencies: ["DesktopProfile", "NativeBar", "BarChild"], path: "integrations/bar"),
        .executableTarget(name: "BarChecks", dependencies: ["BarSession", "BarChild", "BarTrial", "BarHardware", "BarMemory", "NativeBar", "HalcyonUI", "HalcyonAppearance", "SystemMeters", "WorkspaceReports"], path: "tests/bar"),
        .target(name: "HalcyonUI", dependencies: ["HalcyonAppearance"], path: "packages/ui",
                resources: [.embedInCode("Rooftops/Title.svg"), .embedInCode("Rooftops/Rail.svg"),
                            .embedInCode("Rooftops/Links.svg")]),
        .target(name: "HalcyonAppearance", dependencies: ["HalcyonEvents"], path: "packages/appearance"),
        .target(name: "NativeBar", dependencies: ["SystemMeters", "HalcyonUI", "HalcyonAppearance"], path: "packages/bar"),
        .target(name: "SystemMeters", path: "integrations/meters"),
        .target(name: "BarTrial", dependencies: ["SystemMeters", "BarChild"], path: "integrations/sketchybar"),
        .executableTarget(name: "Meters", dependencies: ["SystemMeters", "BarTrial"], path: "apps/meters"),
        .executableTarget(name: "MeterChecks", dependencies: ["SystemMeters", "BarTrial"], path: "tests/meters"),
        .target(
            name: "NativeObservation",
            dependencies: ["WindowInventory", "DesktopCore", "SystemMeters"],
            path: "integrations/native"),
        .executableTarget(
            name: "InventoryChecks",
            dependencies: ["NativeObservation", "WindowInventory", "DesktopCore", "OfflineMetrics"],
            path: "tests/inventory"),
        .target(
            name: "ShadowPlanning",
            dependencies: ["DesktopCore", "WindowInventory", "WindowPlanner"],
            path: "packages/shadow"),
        .executableTarget(
            name: "ShadowChecks",
            dependencies: ["DesktopCore", "WindowInventory", "WindowPlanner", "ShadowPlanning", "OfflineMetrics"],
            path: "tests/shadow"),
        .executableTarget(
            name: "DelegationIPCChecks",
            dependencies: ["DesktopCore", "LocalSystem", "Delegation", "OfflineDesktop", "WindowPlanner", "PlatformSimulator", "OfflineMetrics"],
            path: "tests/delegation-ipc"),
        .target(
            name: "AppWorkflows",
            dependencies: ["DesktopCore"],
            path: "packages/workflows"),
        .executableTarget(
            name: "WorkflowChecks",
            dependencies: ["DesktopCore", "AppWorkflows"],
            path: "tests/workflows"),
        .target(
            name: "DesktopPresentation",
            dependencies: ["DesktopProfile", "HalcyonAppearance", "OfflineDesktop", "DesktopCore", "WindowInventory", "WindowPlanner", "ShadowPlanning"],
            path: "packages/presentation"),
        .executableTarget(
            name: "ShadowDesktop",
            dependencies: ["HalcyonActivity", "DesktopPresentation", "WindowInventory", "NativeObservation"],
            path: "apps/shadow"),
        .target(name: "DesktopCore", path: "packages/core"),
        .target(
            name: "LocalSystem", dependencies: ["DesktopCore"], path: "packages/system",
            linkerSettings: [.linkedLibrary("bsm")]),
        .target(name: "WorkspaceReports", dependencies: ["DesktopCore"], path: "integrations/publication"),
        .target(
            name: "AeroSpaceReader", dependencies: ["DesktopCore", "LocalSystem", "WorkspaceReports"],
            path: "integrations/aerospace"),
        .target(name: "Observer", dependencies: ["DesktopCore", "LocalSystem"], path: "packages/runtime"),
        .executableTarget(
            name: "Halcyon", dependencies: ["DesktopCore", "LocalSystem", "Observer", "AeroSpaceReader"],
            path: "apps/cli"),
        .executableTarget(
            name: "Qualification",
            dependencies: ["DesktopCore", "AeroSpaceReader", "LocalSystem", "Observer"],
            path: "tests/qualification"),
        .target(
            name: "OfflineMetrics", dependencies: [],
            path: "tests/metrics"),
        .target(
            name: "WindowPlanner", dependencies: ["DesktopCore"],
            path: "packages/planner"),
        .executableTarget(
            name: "PlannerFixtures", dependencies: ["DesktopCore", "WindowPlanner"],
            path: "tests/planner"),
        .target(
            name: "Delegation", dependencies: ["DesktopCore"],
            path: "packages/delegation"),
        .executableTarget(
            name: "DelegationChecks", dependencies: ["DesktopCore", "Delegation", "OfflineMetrics"],
            path: "tests/delegation"),
        .target(
            name: "PlatformSimulator", dependencies: ["DesktopCore"],
            path: "packages/simulator"),
        .executableTarget(
            name: "SimulatorChecks", dependencies: ["PlatformSimulator", "DesktopCore", "OfflineMetrics"],
            path: "tests/simulator"),
        .target(
            name: "OfflineDesktop", dependencies: ["DesktopCore", "WindowPlanner", "Delegation", "PlatformSimulator", "AppWorkflows"],
            path: "packages/offline"),
        .executableTarget(
            name: "DesktopChecks", dependencies: ["OfflineDesktop", "DesktopCore", "WindowPlanner", "Delegation", "PlatformSimulator", "OfflineMetrics"],
            path: "tests/offline"),
        .executableTarget(
            name: "DesktopPreview", dependencies: ["HalcyonActivity", "DesktopPresentation", "OfflineDesktop", "OfflineMetrics", "DesktopCore", "WindowInventory", "WindowPlanner", "ShadowPlanning"],
            path: "apps/preview"),
    ],
    swiftLanguageModes: [.v6]
)
