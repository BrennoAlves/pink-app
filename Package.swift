// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Pink",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pink",
            path: "Sources/Pink",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "PinkTests", dependencies: ["Pink"], path: "Tests/PinkTests"),
    ]
)
