// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WazirControlCenter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WazirControlCenter", targets: ["WazirControlCenter"]),
        .executable(name: "WazirControlCenterSmoke", targets: ["WazirControlCenterSmoke"])
    ],
    targets: [
        .target(
            name: "WazirControlCenterCore",
            path: "Sources/WazirControlCenterCore"
        ),
        .executableTarget(
            name: "WazirControlCenter",
            dependencies: ["WazirControlCenterCore"],
            path: "Sources/WazirControlCenterApp"
        ),
        .executableTarget(
            name: "WazirControlCenterSmoke",
            dependencies: ["WazirControlCenterCore"],
            path: "Sources/WazirControlCenterSmoke"
        ),
        .testTarget(
            name: "WazirControlCenterTests",
            dependencies: ["WazirControlCenterCore"],
            path: "Tests/WazirControlCenterTests"
        )
    ]
)
