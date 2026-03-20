// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RadioRecorder",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RadioRecorder",
            path: "Sources/RadioRecorder"
        )
    ]
)
