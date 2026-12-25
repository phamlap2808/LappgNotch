// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LappgNotch",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/MrKai77/DynamicNotchKit", from: "1.1.0")
    ],
    targets: [
        // Phần lõi không phụ thuộc giao diện: đo hệ thống, sự kiện Claude, cài hook.
        .target(name: "LappgCore"),
        .executableTarget(
            name: "LappgNotch",
            dependencies: ["LappgCore", "DynamicNotchKit"]
        ),
        .testTarget(name: "LappgCoreTests", dependencies: ["LappgCore"])
    ]
)
