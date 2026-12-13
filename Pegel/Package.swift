// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pegel",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(name: "Pegel", path: "Sources/Pegel")
    ]
)
