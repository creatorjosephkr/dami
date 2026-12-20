// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ShotCraft",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ShotCraft", targets: ["ShotCraft"])
    ],
    targets: [
        .executableTarget(
            name: "ShotCraft",
            path: "Sources/ShotCraft"
        )
    ]
)
