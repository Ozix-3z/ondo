// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Ondo",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Ondo", path: "Sources/Ondo")
    ]
)
