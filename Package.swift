// swift-tools-version:5.9
// Runs the tests for everything outside the user interface, without launching the app: `swift test`.
// The app itself is built from "IKEMEN Lab.xcodeproj".
import PackageDescription

let package = Package(
    name: "IKEMEN-Lab-Core",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "IKEMEN_Lab",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            path: "IKEMEN Lab",
            exclude: [
                "Core/EmulatorBridge.swift",
                "Core/IkemenConfigManager.swift",
                "Core/InstallCoordinator.swift",
                "Core/StageCreationController.swift",
            ],
            sources: ["Core", "Models"]
        ),
        .testTarget(
            name: "IKEMEN_Lab_Tests",
            dependencies: ["IKEMEN_Lab"],
            path: "IKEMEN Lab Tests"
        ),
    ]
)
