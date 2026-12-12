// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TimeCraft",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "TimeCraft",
            path: "Sources/TimeCraft"
        )
    ]
)
