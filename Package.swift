// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenFanControl",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "OpenFanControl", targets: ["OpenFanControl"])
    ],
    targets: [
        .executableTarget(
            name: "OpenFanControl",
            path: "Sources/OpenFanControl",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UserNotifications")
            ]
        )
    ]
)
