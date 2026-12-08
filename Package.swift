// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocalTranscribeTools",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CaptureSmoke", targets: ["CaptureSmoke"])
    ],
    dependencies: [
        .package(path: "MeetingCore")
    ],
    targets: [
        .executableTarget(
            name: "CaptureSmoke",
            dependencies: [
                .product(name: "MeetingCore", package: "MeetingCore")
            ],
            path: "Tools/CaptureSmoke"
        )
    ]
)
