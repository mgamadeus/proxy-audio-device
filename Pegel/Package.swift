// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pegel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Pegel", path: "Sources/Pegel")
    ]
)
