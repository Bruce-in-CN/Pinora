// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pinora",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pinora",
            path: "Sources/Pinora",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        )
    ]
)
