// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BAASCapture",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "BAASCaptureCore", targets: ["BAASCaptureCore"]),
        .executable(name: "BAASCapture", targets: ["BAASCapture"])
    ],
    targets: [
        .target(
            name: "BAASCaptureCore",
            path: "Sources/BAASCaptureCore"
        ),
        .executableTarget(
            name: "BAASCapture",
            dependencies: ["BAASCaptureCore"],
            path: "Sources/BAASCapture",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "BAASCaptureCoreTests",
            dependencies: ["BAASCaptureCore"],
            path: "Tests/BAASCaptureCoreTests"
        )
    ]
)
