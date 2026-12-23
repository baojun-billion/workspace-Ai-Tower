// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QiTower",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "QiTowerCore",
            targets: ["QiTowerCore"]
        ),
        .executable(
            name: "qitower-hook",
            targets: ["QiTowerHookCLI"]
        ),
        .executable(
            name: "QiTower",
            targets: ["QiTowerApp"]
        )
    ],
    targets: [
        .target(
            name: "QiTowerCore",
            path: "Sources/QiTowerCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "QiTowerHookCLI",
            dependencies: ["QiTowerCore"],
            path: "Sources/QiTowerHookCLI"
        ),
        .executableTarget(
            name: "QiTowerApp",
            dependencies: ["QiTowerCore"],
            path: "Sources/QiTowerApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit")
            ]
        ),
        .testTarget(
            name: "QiTowerCoreTests",
            dependencies: ["QiTowerCore"],
            path: "Tests/QiTowerCoreTests"
        )
    ]
)
