// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MeetingCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MeetingCore", targets: ["MeetingCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1")
    ],
    targets: [
        .target(
            name: "MeetingCore",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift")
            ]
        ),
        .testTarget(
            name: "MeetingCoreTests",
            dependencies: ["MeetingCore"]
        )
    ]
)
