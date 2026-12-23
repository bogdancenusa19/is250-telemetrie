// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "Core",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "Core", path: "Sources/Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests")
    ]
)
