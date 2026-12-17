// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SecondDock",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "SecondDock", path: "Sources/SecondDock")
    ]
)
